//
//  PushNotificationManager.swift
//  APNs + FCM device tokens → Firestore users/{uid}/deviceTokens/{sha256}
//

import CryptoKit
import FirebaseAuth
import FirebaseFirestore
import FirebaseMessaging
import UIKit
import UserNotifications

@MainActor
final class PushNotificationManager: NSObject {
    static let shared = PushNotificationManager()

    private let db = Firestore.firestore()
    /// The last save couldn't check the sign-in (usually offline); tried again on opening the app.
    private var needsSave = false
    /// Saves run one after another, so a sign-in and a token arriving together don't save twice.
    private var saveTask: Task<Void, Never>?
    private var lastSaved: (uid: String, token: String)?
    /// Turning off this phone's token at Firebase. A new sign-in waits for it, so its own token isn't the one removed.
    private var tokenRemoval: Task<Void, Never>?
    /// True from the tap on "Log out" until the login is gone; nothing may be saved in between.
    private var isSigningOut = false
    /// Goes up each time this phone is taken off a list, so a save started before that is dropped.
    private var signOutCount = 0

    /// Set once this phone's token is off, so a signed-out phone isn't turned off again on every open.
    /// Missing on phones that signed out with an older version: those get turned off on the next open.
    private static let tokenIsOffKey = "push.tokenIsOff"
    /// Longest a sign-out waits for the server; offline, it finishes on a later open.
    private static let signOutWaitSeconds: Double = 3

    /// Conversation from a tapped notification, kept until the main screen has appeared. On a cold
    /// launch the tap arrives before anything is listening, so the posted event alone was lost.
    private var pendingOpenThreadId: String?

    /// Hands over (once) the conversation a tapped notification asked to open.
    func takePendingOpenThreadId() -> String? {
        defer { pendingOpenThreadId = nil }
        return pendingOpenThreadId
    }

    private override init() {
        super.init()
    }

    func configure(application: UIApplication) {
        UNUserNotificationCenter.current().delegate = self
        Messaging.messaging().delegate = self
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )

        // Someone who already answered Apple's prompt is registered at every launch. A new visitor
        // isn't asked here; `askForNotifications()` does that once they're signed in.
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            guard settings.authorizationStatus != .notDetermined else { return }
            await requestAuthorizationAndRegister(application: application)
        }
    }

    /// Call when the signed-in app appears: shows Apple's notification prompt the first time.
    func askForNotifications() async {
        await requestAuthorizationAndRegister(application: .shared)
    }

    private func requestAuthorizationAndRegister(application: UIApplication) async {
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(
                options: [.alert, .badge, .sound]
            )
            guard granted else { return }
            application.registerForRemoteNotifications()
        } catch {
            #if DEBUG
            print("Push authorization failed:", error.localizedDescription)
            #endif
        }
    }

    func setAPNSToken(_ deviceToken: Data) {
        Messaging.messaging().apnsToken = deviceToken
    }

    // MARK: Signing in

    /// Puts this phone on the signed-in person's list. Safe to call more than once. Always asks
    /// Firebase for the current token: signing out erases it, and Firebase only makes a new one by
    /// itself the next time the app starts.
    func syncTokenAfterSignIn() {
        let previous = saveTask
        saveTask = Task {
            await previous?.value
            await tokenRemoval?.value
            let round = signOutCount
            guard !isSigningOut, let user = Auth.auth().currentUser else { return }
            let uid = user.uid
            let token = (try? await Messaging.messaging().token()) ?? Messaging.messaging().fcmToken ?? ""
            // No token yet: Firebase calls the delegate once the phone is registered.
            guard !token.isEmpty else { return }
            if let lastSaved, lastSaved == (uid, token) { return }

            // Ask the server whether this sign-in still counts. After a password change it doesn't:
            // Firebase then signs this phone out, and it must not be saved as if it had just signed in.
            do {
                _ = try await user.getIDTokenResult(forcingRefresh: true)
            } catch {
                needsSave = true
                return
            }
            // Signed out while waiting: that token is gone.
            guard round == signOutCount, Auth.auth().currentUser?.uid == uid else { return }

            needsSave = false
            lastSaved = (uid, token)
            UserDefaults.standard.set(false, forKey: Self.tokenIsOffKey)
            // Not waited for: offline, Firestore keeps the save and sends it later.
            Task {
                do {
                    try await db.collection("users").document(uid)
                        .collection("deviceTokens").document(Self.documentId(for: token))
                        .setData([
                            "token": token,
                            "platform": "ios",
                            "updatedAt": FieldValue.serverTimestamp(),
                        ], merge: true)
                } catch {
                    #if DEBUG
                    print("Failed to save FCM token:", error.localizedDescription)
                    #endif
                }
            }
        }
    }

    // MARK: Signing out

    /// Takes this phone off the signed-in person's list. Must finish before the login ends, because
    /// only they may change their list. Call `signOutEnded()` right after the sign-out.
    func prepareForSignOut() async {
        isSigningOut = true
        signOutCount += 1
        needsSave = false
        let token = Messaging.messaging().fcmToken ?? lastSaved?.token
        lastSaved = nil
        UserDefaults.standard.set(false, forKey: Self.tokenIsOffKey)

        let uid = Auth.auth().currentUser?.uid
        let removal = startTokenRemoval()
        let finished = Task {
            if let uid, let token {
                try? await db.collection("users").document(uid)
                    .collection("deviceTokens").document(Self.documentId(for: token)).delete()
            }
            await removal.value
        }
        await Self.wait(for: finished, atMost: Self.signOutWaitSeconds)
    }

    func signOutEnded() {
        isSigningOut = false
        AppIconBadge.set(0)
    }

    /// Opening the app signed out turns this phone's notifications off. Covers a sign-out that
    /// couldn't finish offline, a login that ended by itself, and sign-outs from older versions.
    func turnOffIfSignedOut() {
        guard UIApplication.shared.applicationState == .active,
              Auth.auth().currentUser == nil, !isSigningOut, tokenRemoval == nil,
              !UserDefaults.standard.bool(forKey: Self.tokenIsOffKey) else { return }
        signOutCount += 1
        AppIconBadge.set(0)
        lastSaved = nil
        needsSave = false
        startTokenRemoval()
    }

    @objc private func appDidBecomeActive() {
        if Auth.auth().currentUser == nil {
            turnOffIfSignedOut()
        } else if needsSave {
            syncTokenAfterSignIn()
        }
    }

    /// Once this succeeds, nothing sent to the old token arrives, whoever's list it is still on.
    @discardableResult
    private func startTokenRemoval() -> Task<Void, Never> {
        if let tokenRemoval { return tokenRemoval }
        let task = Task {
            do {
                try await Messaging.messaging().deleteToken()
                UserDefaults.standard.set(true, forKey: Self.tokenIsOffKey)
            } catch {
                #if DEBUG
                print("Failed to turn off FCM token:", error.localizedDescription)
                #endif
            }
            tokenRemoval = nil
        }
        tokenRemoval = task
        return task
    }

    /// Waits for the work or the time limit, whichever comes first. The work carries on either way.
    private static func wait(for work: Task<Void, Never>, atMost seconds: Double) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var waiting: CheckedContinuation<Void, Never>? = continuation
            func finish() {
                waiting?.resume()
                waiting = nil
            }
            Task {
                await work.value
                finish()
            }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                finish()
            }
        }
    }

    private static func documentId(for token: String) -> String {
        let digest = SHA256.hash(data: Data(token.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

// Completion-handler versions, not the async ones: iOS must be told "done" on the main thread.
// The async didReceive finished on a background thread, which UIKit aborts on when the app is
// launched by tapping a notification (crash in builds 11, 16 and 18).
extension PushNotificationManager: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let finish = UncheckedSendableBox(completionHandler)
        DispatchQueue.main.async {
            finish.value([.banner, .sound, .badge])
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        let type = Self.stringValue(userInfo["type"])?.lowercased() ?? ""
        let threadId = (type == "sms_message" || type == "instagram_message")
            ? Self.stringValue(userInfo["threadId"])
            : nil
        let finish = UncheckedSendableBox(completionHandler)
        DispatchQueue.main.async {
            if let threadId, !threadId.isEmpty {
                MainActor.assumeIsolated {
                    PushNotificationManager.shared.pendingOpenThreadId = threadId
                }
                NotificationCenter.default.post(
                    name: .pushOpenMessagesThread,
                    object: nil,
                    userInfo: ["threadId": threadId]
                )
            }
            finish.value()
        }
    }

    private nonisolated static func stringValue(_ raw: Any?) -> String? {
        if let s = raw as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        if let n = raw as? NSNumber {
            return n.stringValue
        }
        return nil
    }
}

extension PushNotificationManager: MessagingDelegate {
    nonisolated func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        guard fcmToken != nil else { return }
        Task { @MainActor in
            syncTokenAfterSignIn()
        }
    }
}

extension Notification.Name {
    static let pushOpenMessagesThread = Notification.Name("pushOpenMessagesThread")
}

/// Carries a UIKit completion handler onto the main queue; it is only ever called there.
nonisolated private struct UncheckedSendableBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}
