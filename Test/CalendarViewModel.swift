import Foundation
import Combine
import FirebaseAuth

class CalendarViewModel: ObservableObject {
    @Published var events: [Event] = []
    @Published private(set) var bookingRequestsById: [String: BookingRequest] = [:]
    @Published var isLoading = false

    private let firebaseService = FirebaseService()
    private var loadedMonthKey: String?

    func bookingRequest(for event: Event) -> BookingRequest? {
        guard let id = event.id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        return bookingRequestsById[id]
    }

    func loadEvents(forMonthAround anchor: Date = Date(), isDemoMode: Bool = false, sessionStore: TenantSessionStore? = nil) async {
        let calendar = Calendar.current
        let monthKey = Self.monthKey(for: anchor, calendar: calendar)
        let startOfMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: anchor))!
        let endOfMonth = calendar.date(byAdding: .month, value: 1, to: startOfMonth)!

        await MainActor.run { isLoading = true }

        if isDemoMode {
            if let sessionStore, sessionStore.isDemoSession {
                let bookings = sessionStore.bookingRequests
                await MainActor.run {
                    applyMonthEvents(
                        from: bookings,
                        startOfMonth: startOfMonth,
                        endOfMonth: endOfMonth,
                        monthKey: monthKey,
                        isCharterPlan: SubscriptionPlan.normalized(
                            fromFirestore: sessionStore.tenant?["subscriptionPlan"] as? String
                        ).isCharterPlan
                    )
                }
                return
            }
            await MainActor.run {
                events = Self.demoEvents(calendar: calendar, anchor: anchor)
                bookingRequestsById = [:]
                loadedMonthKey = monthKey
                isLoading = false
            }
            return
        }

        do {
            guard let uid = Auth.auth().currentUser?.uid else {
                await MainActor.run {
                    events = []
                    bookingRequestsById = [:]
                    loadedMonthKey = monthKey
                    isLoading = false
                }
                return
            }
            let profile = try await firebaseService.fetchProviderProfile(uid: uid)
            guard let tenantId = profile?.tenantId, !tenantId.isEmpty else {
                await MainActor.run {
                    events = []
                    bookingRequestsById = [:]
                    loadedMonthKey = monthKey
                    isLoading = false
                }
                return
            }

            let bookings = try await firebaseService.fetchTenantBookingRequests(tenantId: tenantId)
            // Service prices back the "$ due" tag when a booking has a deposit but no price of its own.
            await BookingBalance.loadServicePrices(tenantId: tenantId)
            let tenant = try? await firebaseService.fetchTenant(tenantId: tenantId)
            let isCharter = SubscriptionPlan.normalized(
                fromFirestore: tenant?["subscriptionPlan"] as? String
            ).isCharterPlan
            await MainActor.run {
                applyMonthEvents(
                    from: bookings,
                    startOfMonth: startOfMonth,
                    endOfMonth: endOfMonth,
                    monthKey: monthKey,
                    isCharterPlan: isCharter
                )
            }
        } catch {
            await MainActor.run { isLoading = false }
            print("Error loading calendar appointments: \(error)")
        }
    }

    private func applyMonthEvents(
        from bookings: [BookingRequest],
        startOfMonth: Date,
        endOfMonth: Date,
        monthKey: String,
        isCharterPlan: Bool = false
    ) {
        var byId: [String: BookingRequest] = [:]
        for booking in bookings {
            if let docId = booking.documentId?.trimmingCharacters(in: .whitespacesAndNewlines), !docId.isEmpty {
                byId[docId] = booking
            }
        }
        let inMonth = bookings.compactMap { Self.event(from: $0, isCharterPlan: isCharterPlan) }
            .filter { $0.start >= startOfMonth && $0.start < endOfMonth }
            .sorted { $0.start < $1.start }
        events = inMonth
        bookingRequestsById = byId
        loadedMonthKey = monthKey
        isLoading = false
    }

    /// Skips reload when the visible month is unchanged (day taps within the same month).
    func loadEventsIfMonthChanged(forMonthAround anchor: Date, isDemoMode: Bool, sessionStore: TenantSessionStore? = nil) async {
        let key = Self.monthKey(for: anchor)
        if key == loadedMonthKey, !events.isEmpty || isDemoMode { return }
        await loadEvents(forMonthAround: anchor, isDemoMode: isDemoMode, sessionStore: sessionStore)
    }

    // MARK: - BookingRequest → Event

    static func event(from booking: BookingRequest, isCharterPlan: Bool = false) -> Event? {
        let statusRaw = booking.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isHold = statusRaw == BookingRequestStatus.pendingDeposit
            || statusRaw == BookingRequestStatus.pendingPayment
        let occupies = statusRaw == BookingRequestStatus.confirmed || isHold
            || (isCharterPlan && (statusRaw == "new" || statusRaw == "pending" || statusRaw == "pending_consultation"))
        guard occupies else { return nil }
        guard let start = appointmentStart(for: booking) else { return nil }

        let service = (booking.serviceName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let client = (booking.customerName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        let fallbackMinutes = isCharterPlan ? 240 : 60
        let endMinutes = booking.durationMinutes.flatMap { $0 > 0 ? $0 : nil } ?? fallbackMinutes
        let end = start.addingTimeInterval(TimeInterval(endMinutes * 60))

        let money = BookingBalance.scheduleTags(booking)

        return Event(
            id: booking.documentId ?? booking.id,
            title: service.isEmpty ? "Appointment" : service,
            start: start,
            end: end,
            type: .appointment,
            status: isHold || statusRaw == "new" || statusRaw == "pending" ? .pending : .confirmed,
            clientId: booking.customerId ?? booking.id,
            clientName: client.isEmpty ? "Client" : client,
            notes: booking.notes,
            color: ServiceColors.hex(serviceId: booking.serviceId, serviceName: booking.serviceName),
            documents: nil,
            reminderReply: booking.rescheduleRequestedAt != nil ? "reschedule" : (booking.clientConfirmedAt != nil ? "confirmed" : nil),
            balanceDueCents: money.due,
            depositPaidCents: money.deposit,
            paidInFull: money.paidInFull
        )
    }

    static func appointmentStart(for booking: BookingRequest) -> Date? {
        if let start = booking.departureStart { return start }
        guard let slot = booking.preferredTime?.trimmingCharacters(in: .whitespacesAndNewlines), !slot.isEmpty else {
            return nil
        }
        let referenceDay = booking.createdAt ?? Date()
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: referenceDay)
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.defaultDate = dayStart
        guard let time = formatter.date(from: slot) else { return nil }
        return time
    }

    private static func monthKey(for date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return "\(parts.year ?? 0)-\(parts.month ?? 0)"
    }

    private static func demoEvents(calendar: Calendar, anchor: Date) -> [Event] {
        let startOfMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: anchor))!
        let endOfMonth = calendar.date(byAdding: .month, value: 1, to: startOfMonth)!
        let today = calendar.startOfDay(for: Date())
        let demoDay = (today >= startOfMonth && today < endOfMonth) ? today : startOfMonth

        func at(hour: Int, minute: Int) -> Date {
            calendar.date(bySettingHour: hour, minute: minute, second: 0, of: demoDay) ?? demoDay
        }

        return [
            Event(
                id: "demo-1",
                title: "Custom piece",
                start: at(hour: 9, minute: 0),
                end: at(hour: 10, minute: 0),
                type: .appointment,
                status: .confirmed,
                clientId: "demo-client-1",
                clientName: "Blake Brooks",
                notes: nil,
                color: nil,
                documents: nil
            ),
            Event(
                id: "demo-2",
                title: "Custom piece",
                start: at(hour: 10, minute: 30),
                end: at(hour: 11, minute: 30),
                type: .appointment,
                status: .confirmed,
                clientId: "demo-client-2",
                clientName: "Phoenix Wilson",
                notes: nil,
                color: nil,
                documents: nil
            ),
        ].filter { $0.start >= startOfMonth && $0.start < endOfMonth }
    }
}
