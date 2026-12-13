//
//  MessageReadState.swift
//  Read / unread for conversations, saved on the person's own user record (users/{uid}.smsThreadRead)
//  so it is the same on the iPhone app and the web. Only the client's messages make a conversation
//  unread; a reply from anywhere (app, web, Instagram app) counts as read.
//

import Foundation
import Combine
import FirebaseAuth
import FirebaseFirestore

@MainActor
final class MessageReadState: ObservableObject {
    static let shared = MessageReadState()

    /// Conversation key → when it was read (milliseconds), or -1 for "Mark as unread".
    @Published private(set) var readMap: [String: Double] = [:]
    /// Conversations from before read tracking started count as read.
    @Published private(set) var readSince: Double = 0

    private var listener: ListenerRegistration?
    private var listeningUid: String?
    private var setReadSince = false
    private var authHandle: AuthStateDidChangeListenerHandle?

    private init() {
        // Signing out (or into another account) ends the old listener, so start() makes a new one.
        authHandle = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            let uid = user?.uid
            Task { @MainActor in
                guard let self, self.listeningUid != nil, self.listeningUid != uid else { return }
                self.stop()
            }
        }
    }

    private var userRef: DocumentReference? {
        guard let uid = Auth.auth().currentUser?.uid else { return nil }
        return Firestore.firestore().collection("users").document(uid)
    }

    /// Same key the web uses.
    static func key(for summary: SmsThreadSummary) -> String {
        let raw = summary.docId.isEmpty ? summary.threadId : summary.docId
        return raw.replacingOccurrences(of: "[./\\[\\]*~]", with: "_", options: .regularExpression)
    }

    func start() {
        guard let uid = Auth.auth().currentUser?.uid, let ref = userRef else { return }
        if listeningUid == uid, listener != nil { return }
        stop()
        listeningUid = uid
        listener = ref.addSnapshotListener { [weak self] snap, error in
            guard let self else { return }
            guard error == nil, let snap else {
                // Firestore ends a listener after an error; forget it so start() can make a new one.
                Task { @MainActor in if self.listeningUid == uid { self.stop() } }
                return
            }
            let data = snap.data() ?? [:]
            let fromCache = snap.metadata.isFromCache
            var map: [String: Double] = [:]
            for (key, value) in (data["smsThreadRead"] as? [String: Any]) ?? [:] {
                if let n = value as? NSNumber { map[key] = n.doubleValue }
            }
            Task { @MainActor in
                guard self.listeningUid == uid else { return }
                self.readMap = map
                if let since = data["smsReadSince"] as? NSNumber {
                    self.readSince = since.doubleValue
                } else if !self.setReadSince, !fromCache, snap.exists {
                    // Only when the server says it isn't set: an old saved copy may just be missing it.
                    self.setReadSince = true
                    let now = Date().timeIntervalSince1970 * 1000
                    self.readSince = now
                    ref.setData(["smsReadSince": now], merge: true)
                }
            }
        }
    }

    func stop() {
        listener?.remove()
        listener = nil
        listeningUid = nil
        readMap = [:]
        readSince = 0
        setReadSince = false
    }

    func isUnread(_ summary: SmsThreadSummary) -> Bool {
        let value = readMap[Self.key(for: summary)]
        if value == -1 { return true }
        guard let inbound = summary.lastInboundAt else { return false }
        let replied = (summary.lastOutboundAt?.timeIntervalSince1970 ?? 0) * 1000
        let seen = max(value ?? 0, readSince, replied)
        return seen > 0 && inbound.timeIntervalSince1970 * 1000 > seen
    }

    func markRead(_ summary: SmsThreadSummary) {
        guard isUnread(summary) else { return }
        // A phone clock running behind must not leave the dot on.
        let inbound = (summary.lastInboundAt?.timeIntervalSince1970 ?? 0) * 1000
        save(summary, value: max(Date().timeIntervalSince1970 * 1000, inbound))
    }

    func markUnread(_ summary: SmsThreadSummary) {
        save(summary, value: -1)
    }

    private func save(_ summary: SmsThreadSummary, value: Double) {
        guard let ref = userRef else { return }
        let key = Self.key(for: summary)
        readMap[key] = value
        ref.setData(["smsThreadRead": [key: value]], merge: true)
    }
}
