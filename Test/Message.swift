import Foundation
import FirebaseFirestore

struct SmsThreadSummary: Identifiable, Equatable {
    var id: String { threadId }
    let threadId: String
    let clientName: String
    let lastMessageBody: String
    let lastMessageAt: Date?
    let assignedMemberUid: String?
    let smsLineScope: String?
    let counterpartPhone: String?
    var channel: String = "sms"
    var igUsername: String? = nil
    var igScopedUserId: String? = nil
    var igWindowExpiresAt: Date? = nil
    /// When the client last read the shop's Instagram messages ("Seen 2:14 PM").
    var igClientSeenAt: Date? = nil
    /// "Delete from Get Bookking" on the whole conversation; a newer message brings it back.
    var hiddenAt: Date? = nil
    /// Firestore document id (the key for read / unread, shared with the web app).
    var docId: String = ""
    /// When the client last wrote. Only the client's messages make a conversation unread.
    var lastInboundAt: Date? = nil
    /// When the shop last replied (from the app, the web, or the Instagram app); counts as read.
    var lastOutboundAt: Date? = nil

    var isHiddenFromInbox: Bool {
        guard let hiddenAt else { return false }
        guard let lastMessageAt else { return true }
        return lastMessageAt <= hiddenAt
    }

    var isInstagram: Bool {
        channel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "instagram"
            || threadId.hasPrefix("ig:")
    }

    /// Studio / owner inbox threads (not a teammate personal line).
    var isStudioLine: Bool {
        let scope = (smsLineScope ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if scope == "member" { return false }
        if let assigned = assignedMemberUid,
           !assigned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return false
        }
        if PhoneFormatting.isLineScopedThreadId(threadId) { return false }
        return true
    }

    var clientPhoneForSend: String {
        if isInstagram { return "" }
        if let counterpart = counterpartPhone?.trimmingCharacters(in: .whitespacesAndNewlines),
           !counterpart.isEmpty,
           let e164 = PhoneFormatting.e164US(counterpart) {
            return e164
        }
        return PhoneFormatting.clientPhoneFromThreadId(threadId)
            ?? threadId.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func fromFirestore(document: QueryDocumentSnapshot) -> SmsThreadSummary? {
        let data = document.data()
        let threadId = ((data["threadId"] as? String) ?? document.documentID)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !threadId.isEmpty else { return nil }
        let channel = ((data["channel"] as? String) ?? "sms")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let isInstagram = channel.lowercased() == "instagram" || threadId.hasPrefix("ig:")
        let igUsername = (data["igUsername"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let storedName = (data["clientName"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let counterpart = (data["counterpartPhone"] as? String) ?? threadId
        let handle = (igUsername?.isEmpty == false)
            ? (igUsername!.hasPrefix("@") ? igUsername! : "@\(igUsername!)")
            : ""
        let clientName: String = {
            if isInstagram {
                if !handle.isEmpty { return handle }
                if !storedName.isEmpty, !ClientsViewModel.isPlaceholderContactName(storedName) {
                    return storedName
                }
                return "Instagram"
            }
            return storedName.isEmpty || ClientsViewModel.isPlaceholderContactName(storedName)
                ? PhoneFormatting.displayUS(counterpart)
                : storedName
        }()
        let lastMessageBody = (data["lastMessageBody"] as? String) ?? ""
        let lastMessageAt = (data["lastMessageAt"] as? Timestamp)?.dateValue()
        let assignedMemberUid = (data["assignedMemberUid"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let smsLineScope = (data["smsLineScope"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let counterpartPhone = (data["counterpartPhone"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let igScopedUserId = (data["igScopedUserId"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return SmsThreadSummary(
            threadId: threadId,
            clientName: clientName,
            lastMessageBody: lastMessageBody,
            lastMessageAt: lastMessageAt,
            assignedMemberUid: assignedMemberUid?.isEmpty == false ? assignedMemberUid : nil,
            smsLineScope: smsLineScope?.isEmpty == false ? smsLineScope : nil,
            counterpartPhone: counterpartPhone?.isEmpty == false ? counterpartPhone : nil,
            channel: channel.isEmpty ? "sms" : channel,
            igUsername: igUsername?.isEmpty == false ? igUsername : nil,
            igScopedUserId: igScopedUserId?.isEmpty == false ? igScopedUserId : nil,
            igWindowExpiresAt: (data["igWindowExpiresAt"] as? Timestamp)?.dateValue(),
            igClientSeenAt: (data["igClientSeenAt"] as? Timestamp)?.dateValue(),
            hiddenAt: (data["hiddenAt"] as? Timestamp)?.dateValue(),
            docId: document.documentID,
            lastInboundAt: (data["lastInboundAt"] as? Timestamp)?.dateValue()
                ?? ((data["lastDirection"] as? String) == "inbound" ? lastMessageAt : nil),
            lastOutboundAt: (data["lastOutboundAt"] as? Timestamp)?.dateValue()
        )
    }
}

/// Instagram label for a message's media: a shared reel or post, or a story reply / mention.
/// The files themselves are in the message's mediaUrls.
struct InstagramShare: Codable, Equatable {
    var kind: String
    /// "shared", "reply" (replied to your story) or "mention" (mentioned you in their story).
    var context: String?
    /// Instagram link, when Instagram gave one instead of a file.
    var url: String?
    var title: String?
    var mediaId: String?

    var isReel: Bool { kind == "reel" }
    var isStory: Bool { kind == "story" }

    var tagLabel: String {
        switch kind {
        case "reel": return "Reel"
        case "story": return "Story"
        default: return "Post"
        }
    }

    /// Line under a story ("Replied to your story"); nil for reels and posts.
    var storyCaption: String? {
        guard isStory else { return nil }
        return context == "mention" ? "Mentioned you in their story" : "Replied to your story"
    }

    var unavailableLabel: String { "\(tagLabel) no longer available" }

    static func from(_ raw: Any?) -> InstagramShare? {
        guard let d = raw as? [String: Any] else { return nil }
        func str(_ key: String) -> String? {
            let v = (d[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return v.isEmpty ? nil : v
        }
        return InstagramShare(
            kind: str("kind") ?? "post",
            context: str("context"),
            url: str("url"),
            title: str("title"),
            mediaId: str("mediaId")
        )
    }
}

enum MessagePaymentKind: String, Codable, Equatable {
    case deposit
    case payment

    var title: String {
        switch self {
        case .deposit: return "Deposit"
        case .payment: return "Payment"
        }
    }

    var requestVerb: String {
        switch self {
        case .deposit: return "Deposit request"
        case .payment: return "Payment request"
        }
    }
}

struct Message: Codable, Identifiable {
    var id: String?
    var clientId: String
    var clientName: String
    var content: String
    var sender: MessageSender
    var createdAt: Date
    var read: Bool
    var threadId: String
    /// When set, Messages UI shows an Apple Pay–style amount card.
    var paymentKind: MessagePaymentKind? = nil
    var amountCents: Int? = nil
    var paymentUrl: String? = nil
    /// Public HTTPS image URLs for MMS (Firebase Storage).
    var mediaUrls: [String] = []
    /// Twilio reported the text never reached the client (failed / undelivered).
    var deliveryFailed: Bool = false
    /// Automatic texts (opt-in request, opt-in confirmation) rather than ones the shop typed.
    var systemKind: String? = nil
    /// Instagram: the client unsent this message (shows "Message unsent").
    var igUnsent: Bool = false
    /// Instagram: a reel or post shared in the conversation, or a story reply / mention.
    var igShare: InstagramShare? = nil
    /// Per file in mediaUrls: "image", "video", "audio", or "missing" (Instagram deleted it). Empty on older messages.
    var mediaKinds: [String] = []
    /// "Delete from Get Bookking": hidden in the inbox only.
    var hiddenFromInbox: Bool = false
    /// Shown right away while an Instagram reply is still being sent ("Sending…"); never saved.
    var isPending: Bool = false

    enum MessageSender: String, Codable {
        case client = "client"
        case admin = "admin"
    }

    /// Stable id for SwiftUI when backend id is nil
    var stableId: String {
        id ?? "\(clientId)-\(createdAt.timeIntervalSince1970)"
    }

    var isConsentSystemText: Bool {
        guard let kind = systemKind else { return false }
        return kind == "inbound_consent" || kind == "consent_resend"
    }

    var hasMedia: Bool {
        mediaUrls.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var isPaymentRequest: Bool {
        guard let kind = paymentKind,
              let cents = amountCents, cents > 0,
              let url = paymentUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              !url.isEmpty else { return false }
        return kind == .deposit || kind == .payment
    }

    var formattedPaymentAmount: String? {
        guard let cents = amountCents, cents > 0 else { return nil }
        return String(format: "$%.2f", Double(cents) / 100.0)
    }

    static var photoThreadPreview: String { "Photo" }
    /// Most photos one text can carry (the server allows the same).
    static let maxPhotosPerText = 10
    /// "Photo" or "3 photos" for a text with no words.
    static func photoThreadPreview(count: Int) -> String {
        count > 1 ? "\(count) photos" : photoThreadPreview
    }

    /// SMS body the client receives (and fallback plain-text content).
    static func paymentRequestSMSBody(
        kind: MessagePaymentKind,
        amountCents: Int,
        url: String
    ) -> String {
        let amount = String(format: "$%.2f", Double(amountCents) / 100.0)
        return "\(kind.requestVerb): \(amount)\nPay here: \(url)"
    }

    static func paymentRequestPreview(
        kind: MessagePaymentKind,
        amountCents: Int
    ) -> String {
        let amount = String(format: "$%.2f", Double(amountCents) / 100.0)
        return "\(kind.title) · \(amount)"
    }
}

/// Where a conversation stands on texting consent (from `getSmsConsentStatus`).
struct SmsConsentStatus: Equatable {
    enum State: String {
        case optedIn = "opted_in"
        case optedOut = "opted_out"
        /// Client texted the shop but hasn't replied YES yet.
        case waiting
        /// Client never texted and never opted in at booking.
        case needsOptIn = "needs_opt_in"
    }

    let state: State
    let canResendAt: Date?

    var allowsSending: Bool { state == .optedIn }
    var canResendNow: Bool { state == .waiting && canResendAt == nil }

    init(state: State, canResendAt: Date? = nil) {
        self.state = state
        self.canResendAt = canResendAt
    }

    init?(callableData: [String: Any]) {
        guard let raw = callableData["state"] as? String,
              let state = State(rawValue: raw) else { return nil }
        self.state = state
        if let ms = (callableData["canResendAtMs"] as? NSNumber)?.doubleValue, ms > 0 {
            self.canResendAt = Date(timeIntervalSince1970: ms / 1000)
        } else {
            self.canResendAt = nil
        }
    }
}
