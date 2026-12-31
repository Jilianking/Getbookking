import Foundation

struct Event: Codable, Identifiable {
    var id: String?
    var title: String
    var start: Date
    var end: Date?
    var type: EventType
    var status: EventStatus
    var clientId: String
    var clientName: String
    var notes: String?
    var color: String?
    var documents: [String]?
    /// "confirmed" (client replied C) or "reschedule" (replied R) to a reminder text.
    var reminderReply: String? = nil
    /// Money still to pay on the booking ("$100 due"), when the shop is tracking it.
    var balanceDueCents: Int? = nil
    /// Deposit taken so far, and whether nothing is left to pay.
    var depositPaidCents: Int? = nil
    var paidInFull: Bool? = nil
    
    enum EventType: String, Codable {
        case appointment = "appointment"
        case consultation = "consultation"
        case touchup = "touchup"
        case flash = "flash"
    }
    
    enum EventStatus: String, Codable {
        case confirmed = "confirmed"
        case pending = "pending"
        case cancelled = "cancelled"

        var calendarLabel: String {
            switch self {
            case .confirmed: return "Confirmed"
            case .pending: return "Hold"
            case .cancelled: return "Cancelled"
            }
        }
    }
}

