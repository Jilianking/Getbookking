//
//  AuthService.swift
//  Test
//
//  Provider auth via Firebase Auth: sign in, sign up, sign out.
//

import Foundation
import Combine
import FirebaseAuth
import FirebaseFunctions

/// Subscription plan chosen at sign-up (stored in Firestore; payment later).
enum SubscriptionPlan: String, CaseIterable {
    case solo = "solo"
    case studio = "studio"
    case shop = "shop"
    /// Fishing / boat charter subscription (1 seat; shop + SMS included).
    case charter = "charter"

    var displayName: String {
        switch self {
        case .solo: return "Solo"
        case .studio: return "Studio"
        case .shop: return "Shop"
        case .charter: return "Charter"
        }
    }

    var shortDescription: String {
        switch self {
        case .solo: return "Just you"
        case .studio: return "2–5 people"
        case .shop: return "6–10 people"
        case .charter: return "Fishing charters"
        }
    }

    var monthlyPriceLabel: String {
        switch self {
        case .solo: return "$39.99/mo"
        case .studio: return "$79.99/mo"
        case .shop: return "$149.99/mo"
        case .charter: return "$24.99/mo"
        }
    }

    /// Solo and Charter are owner-only; team invites require Studio or Shop.
    var allowsTeamInvites: Bool {
        self == .studio || self == .shop
    }

    /// Studio and Shop teammates can connect a personal Instagram. Solo and Charter stay on the business account.
    var allowsPersonalInstagram: Bool {
        self == .studio || self == .shop
    }

    /// Solo and Charter owners use Business settings (not Team settings) in the app.
    var usesBusinessSettingsHub: Bool {
        self == .solo || self == .charter
    }

    /// Fishing charter subscription (locked fishing template + Manage page names).
    var isCharterPlan: Bool { self == .charter }

    /// Total members (owner + staff) allowed for this plan tier.
    var maxSeats: Int {
        switch self {
        case .solo, .charter: return 1
        case .studio: return 5
        case .shop: return 10
        }
    }

    /// Free client texting lines included (studio number + optional personal lines).
    var freeIncludedSmsLines: Int {
        switch self {
        case .solo, .charter: return 1
        case .studio, .shop: return 2
        }
    }

    /// Max texting lines = seat cap (Studio 5, Shop 10, Solo/Charter 1).
    var maxSmsLines: Int { maxSeats }

    /// Aligns with `normalizeSubscriptionPlan` in Cloud Functions / web sign-up.
    static func normalized(fromFirestore raw: String?) -> SubscriptionPlan {
        let p = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch p {
        case "basic", "solo", "free", "starter": return .solo
        case "growth", "pro": return .studio
        case "enterprise": return .shop
        case "charter", "charters", "boat", "fishing", "boating": return .charter
        case SubscriptionPlan.solo.rawValue: return .solo
        case SubscriptionPlan.studio.rawValue: return .studio
        case SubscriptionPlan.shop.rawValue: return .shop
        case SubscriptionPlan.charter.rawValue: return .charter
        default: return .solo
        }
    }
}

@MainActor
class AuthViewModel: ObservableObject {
    @Published var isAuthenticated = false
    /// Signup stays on screen after the Firebase user exists, until Apple’s sheet and the business are done.
    @Published var isCreatingAccount = false
    /// Signed in to a login whose sign-up stopped before the business was created (the app was
    /// closed at the payment sheet, or the connection dropped). The app finishes sign-up instead
    /// of opening onto screens with nothing to load.
    @Published var needsToFinishSignup = false
    /// True while the app is finding out whether a login it hasn't seen before has a business.
    /// The dashboard waits for this, so an unfinished sign-up never flashes the main app first.
    @Published var isCheckingSignupState = false

    /// Remembered per login once the server confirms a business, so later launches open at once.
    private static func hasBusinessKey(_ uid: String) -> String { "auth.hasBusiness.\(uid)" }

    /// Sign-up finished on this device: open straight to the app from now on.
    func markSignupFinished() {
        needsToFinishSignup = false
        if let uid = currentUserUid {
            UserDefaults.standard.set(true, forKey: Self.hasBusinessKey(uid))
        }
    }
    @Published private(set) var currentUserUid: String?
    @Published var currentUserEmail: String?
    @Published var currentUserDisplayName: String?
    /// True for the moment between tapping "Log out" and being signed out.
    @Published private(set) var isSigningOut = false
    @Published var isDemoMode = false
    @Published private(set) var demoPersona: DemoPersona?
    /// Cached tenant logo (Web Page Design). Prefetched on sign-in; updated via notification after uploads.
    @Published var tenantLogoUrl: String?
    /// Firebase Auth profile photo (fallback when tenant logo is unset).
    @Published var accountPhotoUrl: String?
    /// Team role + manager toggles + tenant booking policy (from `getMyTeamAccess`).
    @Published var teamAccess: EffectiveTeamAccess = .ownerFullAccess
    @Published var tenantSubscriptionPlan: SubscriptionPlan = .solo

    private var authStateHandle: AuthStateDidChangeListenerHandle?
    private let firebaseService = FirebaseService()

    init() {
        authStateHandle = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            Task { @MainActor in
                guard let self = self else { return }
                if let user {
                    let newUid = user.uid
                    if let previousUid = self.currentUserUid, previousUid != newUid {
                        self.tenantLogoUrl = nil
                        self.teamAccess = EffectiveTeamAccess()
                        self.tenantSubscriptionPlan = .solo
                        NotificationCenter.default.post(name: .authUserDidChange, object: nil)
                    }
                    self.currentUserUid = newUid
                    let knownBusiness = UserDefaults.standard.bool(forKey: Self.hasBusinessKey(newUid))
                    let mustCheck = !knownBusiness && !self.isCreatingAccount
                    if mustCheck { self.isCheckingSignupState = true }
                    self.isAuthenticated = true
                    self.isDemoMode = false
                    self.currentUserEmail = user.email
                    self.currentUserDisplayName = user.displayName
                    self.accountPhotoUrl = user.photoURL?.absoluteString
                    PushNotificationManager.shared.syncTokenAfterSignIn()
                    if (user.displayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !user.isAnonymous {
                        Task { await self.copyProfileNameToLogin(user) }
                    }
                    if mustCheck {
                        // Decide between the app and "Finish setting up" before showing either.
                        let noBusiness = await self.loginHasNoBusiness()
                        self.needsToFinishSignup = noBusiness == true
                        // Only a definite answer is remembered; offline, the check runs again next launch.
                        if noBusiness == false {
                            UserDefaults.standard.set(true, forKey: Self.hasBusinessKey(newUid))
                        }
                        self.isCheckingSignupState = false
                    }
                    await self.refreshTenantLogoFromServer()
                    await self.refreshTeamAccess()
                    // Picks up an App Store plan this device paid for but the server never recorded.
                    if self.teamAccess.isOwner, !self.isCreatingAccount,
                       await BookkingSubscriptionStore.shared.syncActiveEntitlements() {
                        await self.refreshTeamAccess()
                    }
                } else if !self.isDemoMode {
                    PushNotificationManager.shared.turnOffIfSignedOut()
                    self.needsToFinishSignup = false
                    self.isCheckingSignupState = false
                    if self.currentUserUid != nil {
                        NotificationCenter.default.post(name: .authUserDidChange, object: nil)
                    }
                    self.currentUserUid = nil
                    self.isAuthenticated = false
                    self.isCreatingAccount = false
                    self.currentUserEmail = nil
                    self.currentUserDisplayName = nil
                    self.tenantLogoUrl = nil
                    self.accountPhotoUrl = nil
                    self.teamAccess = EffectiveTeamAccess()
                    self.tenantSubscriptionPlan = .solo
                }
            }
        }
    }
    
    deinit {
        if let handle = authStateHandle {
            Auth.auth().removeStateDidChangeListener(handle)
        }
    }
    
    func signIn(email: String, password: String) async throws {
        _ = try await Auth.auth().signIn(withEmail: email, password: password)
        PushNotificationManager.shared.syncTokenAfterSignIn()
    }

    /// Sends branded password reset email via Cloud Function (Resend + custom reset page).
    func sendPasswordReset(email: String) async throws {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NSError(
                domain: "AuthViewModel",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Enter your email address first."]
            )
        }
        let functions = Functions.functions(region: Constants.Firebase.cloudFunctionsRegion)
        do {
            _ = try await functions.httpsCallable("sendPasswordResetLink").call([
                "email": trimmed,
                "portal": "marketing",
            ])
        } catch {
            throw NSError(
                domain: "AuthViewModel",
                code: 4,
                userInfo: [
                    NSLocalizedDescriptionKey: FirebaseFunctionsErrorHelper.message(
                        from: error,
                        fallback: "Could not send reset email."
                    ),
                ]
            )
        }
    }

    /// Required before sensitive actions such as account deletion.
    func reauthenticate(password: String) async throws {
        guard let user = Auth.auth().currentUser else {
            throw NSError(
                domain: "AuthViewModel",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "You are not signed in."]
            )
        }
        guard let email = currentUserEmail?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty else {
            throw NSError(
                domain: "AuthViewModel",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "No email on this account."]
            )
        }
        let credential = EmailAuthProvider.credential(withEmail: email, password: password)
        try await user.reauthenticate(with: credential)
    }
    
    /// A login with no name (some sign-ups missed it) takes the name from the profile,
    /// so the dashboard greets the owner by first name.
    private func copyProfileNameToLogin(_ user: User) async {
        guard let data = try? await firebaseService.fetchUserDocument(uid: user.uid) else { return }
        let first = (data["firstName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let last = (data["lastName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var name = [first, last].filter { !$0.isEmpty }.joined(separator: " ")
        if name.isEmpty {
            name = (data["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !name.isEmpty else { return }
        let change = user.createProfileChangeRequest()
        change.displayName = name
        try? await change.commitChanges()
        if currentUserUid == user.uid {
            currentUserDisplayName = name
        }
    }

    func signUp(
        email: String,
        password: String,
        firstName: String,
        lastName: String,
        business: String,
        industry: String,
        subscriptionPlan: SubscriptionPlan
    ) async throws {
        let result = try await Auth.auth().createUser(withEmail: email, password: password)
        let fullName = "\(firstName) \(lastName)".trimmingCharacters(in: .whitespacesAndNewlines)
        let changeRequest = result.user.createProfileChangeRequest()
        changeRequest.displayName = fullName
        do {
            try await changeRequest.commitChanges()
            try await firebaseService.createProviderProfile(
                uid: result.user.uid,
                email: email,
                name: fullName,
                firstName: firstName,
                lastName: lastName,
                business: business,
                industry: industry,
                subscriptionPlan: subscriptionPlan.rawValue
            )
        } catch {
            try? await result.user.delete()
            throw error
        }
    }
    
    /// Takes this phone off the notification list, then ends the sign-in. Offline, it waits
    /// about 3 seconds and signs out anyway.
    func signOut() async throws {
        guard !isSigningOut else { return }
        isSigningOut = true
        defer { isSigningOut = false }
        await PushNotificationManager.shared.prepareForSignOut()
        defer { PushNotificationManager.shared.signOutEnded() }
        do {
            try Auth.auth().signOut()
        } catch {
            // Still signed in: put the phone back on the list.
            PushNotificationManager.shared.signOutEnded()
            PushNotificationManager.shared.syncTokenAfterSignIn()
            throw error
        }
    }

    /// Call from UI (e.g. Settings); ignores errors.
    func logout() {
        isDemoMode = false
        demoPersona = nil
        Task { try? await signOut() }
    }

    /// Demo mode: full app experience without Firebase sign-in (read-only seeded snapshot).
    /// Opening it ends a real sign-in, notifications included.
    func demoLogin(persona: DemoPersona) async {
        if Auth.auth().currentUser != nil {
            try? await signOut()
        }
        isDemoMode = true
        demoPersona = persona
        isAuthenticated = true
        currentUserUid = "demo-\(persona.slug)"
        currentUserEmail = persona.ownerEmail
        currentUserDisplayName = persona.ownerDisplayName
        tenantLogoUrl = nil
        accountPhotoUrl = nil
        teamAccess = .ownerFullAccess
        tenantSubscriptionPlan = .solo
    }

    func exitDemo() {
        isDemoMode = false
        demoPersona = nil
        isAuthenticated = false
        currentUserUid = nil
        currentUserEmail = nil
        currentUserDisplayName = nil
        tenantLogoUrl = nil
        accountPhotoUrl = nil
        teamAccess = EffectiveTeamAccess()
        tenantSubscriptionPlan = .solo
    }

    /// Legacy entry point — prefer `demoLogin(persona:)`.
    func demoLogin() async {
        await demoLogin(persona: .salon)
    }

    /// true: the server says this login has no business yet. false: it has one.
    /// nil: couldn't tell (offline or another failure), which is never treated as unfinished.
    private func loginHasNoBusiness() async -> Bool? {
        let functions = Functions.functions(region: Constants.Firebase.cloudFunctionsRegion)
        do {
            _ = try await functions.httpsCallable("getMyTeamAccess").call([:])
            return false
        } catch {
            let message = FirebaseFunctionsErrorHelper.message(from: error)
            if message.localizedCaseInsensitiveContains("No tenant linked")
                || message.localizedCaseInsensitiveContains("User profile not found") {
                return true
            }
            return nil
        }
    }

    func refreshTeamAccess() async {
        if isDemoMode {
            teamAccess = .ownerFullAccess
            tenantSubscriptionPlan = .solo
            return
        }
        guard let uid = Auth.auth().currentUser?.uid else {
            teamAccess = EffectiveTeamAccess()
            tenantSubscriptionPlan = .solo
            return
        }
        var access = await TenantTeamAccessService.fetchCurrentAccess(isDemoMode: false)
        if !access.isOwner {
            access = await TenantTeamAccessService.reconcileOwnerAccess(
                uid: uid,
                current: access,
                firebaseService: firebaseService
            )
        }
        teamAccess = access
        tenantSubscriptionPlan = access.subscriptionPlan
    }

    /// Prefer tenant document plan after Design/Settings load (e.g. Harbor Charters → charter).
    func applyLoadedSubscriptionPlan(_ plan: SubscriptionPlan) {
        tenantSubscriptionPlan = plan
    }

    /// Loads `logoUrl` from Firestore (profile → tenant). Prefer `applyTenantLogoCache` when URL is already known.
    /// On network/Firestore failure, keeps the previous `tenantLogoUrl` so the drawer avatar doesn’t flicker empty.
    func refreshTenantLogoFromServer() async {
        if isDemoMode || !isAuthenticated {
            tenantLogoUrl = nil
            return
        }
        guard let uid = Auth.auth().currentUser?.uid else {
            tenantLogoUrl = nil
            return
        }
        accountPhotoUrl = Auth.auth().currentUser?.photoURL?.absoluteString
        do {
            let profile = try await firebaseService.fetchProviderProfile(uid: uid)
            let storedProfilePhoto = profile?.profilePhotoUrl.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !storedProfilePhoto.isEmpty {
                accountPhotoUrl = storedProfilePhoto
            }
            guard let tid = profile?.tenantId else {
                tenantLogoUrl = nil
                return
            }
            let tenant = try await firebaseService.fetchTenant(tenantId: tid)
            let raw = tenant?["logoUrl"] as? String
            let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            tenantLogoUrl = trimmed.isEmpty ? nil : trimmed
        } catch {
            // Keep existing tenantLogoUrl; user still sees last good logo until refresh succeeds.
        }
    }

    /// Update cache without a network round-trip (e.g. after logo upload in Design).
    func applyTenantLogoCache(_ url: String) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        tenantLogoUrl = trimmed.isEmpty ? nil : trimmed
    }
}

extension Notification.Name {
    /// Posted when Firebase Auth uid changes (sign-in, sign-out, or account switch).
    static let authUserDidChange = Notification.Name("authUserDidChange")
    /// Posted with `userInfo["logoUrl"]` when the tenant logo changes in Firestore from this app.
    static let tenantLogoDidChange = Notification.Name("tenantLogoDidChange")
    /// Posted with `userInfo["businessName"]` when the studio business name changes in Firestore from this app.
    static let tenantBusinessNameDidChange = Notification.Name("tenantBusinessNameDidChange")
    /// Posted after custom domain buy/transfer so Design reloads blank template + domain.
    static let customDomainDidChange = Notification.Name("customDomainDidChange")
}
