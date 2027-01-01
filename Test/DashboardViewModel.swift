import Foundation
import Combine
import FirebaseAuth
import FirebaseFunctions

class DashboardViewModel: ObservableObject {
    @Published var pendingRequestsCount = 0
    @Published var unreadRequestsCount = 0
    @Published var upcomingBookingsCount = 0
    @Published var confirmedThisMonthCount = 0
    @Published var totalClientsCount = 0
    @Published var monthlyRevenue: Double = 0
    @Published var businessDisplayName: String = ""
    @Published var tenantIndustry: String = BookingTemplate.custom.rawValue
    @Published var recentRequests: [Request] = []
    @Published var recentBookingRequests: [BookingRequest] = []
    @Published var useTenantData = false
    @Published var isLoading = false

    /// Every payment the Home chart can show, up to two years back.
    @Published var revenueEntries: [(date: Date, amount: Double)] = []
    @Published var hasRecordedPayments = false
    
    private let firebaseService = FirebaseService()
    private let functions = Functions.functions(region: Constants.Firebase.cloudFunctionsRegion)
    
    /// Clears metrics before demo bootstrap so a prior real account does not flash on screen.
    func resetForNewSession() {
        pendingRequestsCount = 0
        unreadRequestsCount = 0
        upcomingBookingsCount = 0
        confirmedThisMonthCount = 0
        totalClientsCount = 0
        monthlyRevenue = 0
        businessDisplayName = ""
        tenantIndustry = BookingTemplate.custom.rawValue
        recentRequests = []
        recentBookingRequests = []
        useTenantData = false
        revenueEntries = []
        isLoading = true
    }

    func loadData(
        sessionStore: TenantSessionStore,
        isDemoMode: Bool = false,
        teamAccess: EffectiveTeamAccess = .ownerFullAccess,
        currentUserUid: String? = nil
    ) async {
        await MainActor.run { isLoading = true }
        
        if isDemoMode {
            await MainActor.run { isLoading = true }
            if sessionStore.isDemoSession {
                let roster = sessionStore.teamMembers
                let bookingReqs = sessionStore.bookingRequests.scopedForTeamAccess(
                    teamAccess,
                    currentUserUid: currentUserUid,
                    roster: roster
                )
                let newReqs = TenantSessionStore.filterNewWorkflowRequests(bookingReqs)
                let upcoming = bookingReqs.filter { $0.status.lowercased() == "confirmed" }
                let monthStart = Calendar.current.date(
                    from: Calendar.current.dateComponents([.year, .month], from: Date())
                ) ?? Date()
                let confirmedMonth = bookingReqs.filter { req in
                    guard req.status.lowercased() == "confirmed" else { return false }
                    guard let created = req.createdAt else { return false }
                    return created >= monthStart
                }
                let demoEntries = Self.demoRevenueEntries(sessionStore.demoPayments)
                await MainActor.run {
                    useTenantData = true
                    pendingRequestsCount = newReqs.count
                    unreadRequestsCount = newReqs.filter { $0.readAt == nil }.count
                    upcomingBookingsCount = upcoming.count
                    confirmedThisMonthCount = confirmedMonth.count
                    totalClientsCount = sessionStore.customers.count
                    monthlyRevenue = Self.thisMonthTotal(demoEntries)
                    businessDisplayName = sessionStore.businessDisplayName
                    tenantIndustry = sessionStore.tenantIndustry
                    recentBookingRequests = Array(bookingReqs.prefix(10))
                    recentRequests = []
                    if Self.shouldUseDemoRevenueFallback(demoEntries) {
                        applyDemoRevenueChart()
                    } else {
                        revenueEntries = demoEntries
                    }
                    isLoading = false
                }
                return
            }
            await MainActor.run {
                pendingRequestsCount = 0
                unreadRequestsCount = 0
                upcomingBookingsCount = 0
                confirmedThisMonthCount = 0
                totalClientsCount = 0
                monthlyRevenue = 0
                businessDisplayName = ""
                tenantIndustry = BookingTemplate.custom.rawValue
                recentRequests = []
                recentBookingRequests = []
                useTenantData = false
                applyDemoRevenueChart()
                isLoading = false
            }
            return
        }
        
        do {
            guard Auth.auth().currentUser?.uid != nil else {
                await MainActor.run { isLoading = false }
                return
            }
            await sessionStore.ensureSessionLoaded(isDemoMode: false)
            async let dashboardBookings: () = sessionStore.loadDashboardBookingsIfNeeded(isDemoMode: false)
            async let newBookings: () = sessionStore.loadNewBookingsIfNeeded(isDemoMode: false)
            async let teamLoad: () = sessionStore.loadTeamMembersIfNeeded(isDemoMode: false)
            async let customerTotal = sessionStore.customerCount(isDemoMode: false)
            _ = await (dashboardBookings, newBookings, teamLoad)
            let clientsCount = await customerTotal
            
            if sessionStore.tenantId != nil {
                let roster = sessionStore.teamMembers
                let bookingReqs = sessionStore.bookingRequests.scopedForTeamAccess(
                    teamAccess,
                    currentUserUid: currentUserUid ?? Auth.auth().currentUser?.uid,
                    roster: roster
                )
                let newReqs = TenantSessionStore.filterNewWorkflowRequests(bookingReqs)
                let upcoming = bookingReqs.filter { $0.status.lowercased() == "confirmed" }
                let monthStart = Calendar.current.date(
                    from: Calendar.current.dateComponents([.year, .month], from: Date())
                ) ?? Date()
                let confirmedMonth = bookingReqs.filter { req in
                    guard req.status.lowercased() == "confirmed" else { return false }
                    guard let created = req.createdAt else { return false }
                    return created >= monthStart
                }
                let isDemoTenant = sessionStore.tenant?["isDemoAccount"] as? Bool == true

                await MainActor.run {
                    useTenantData = true
                    pendingRequestsCount = newReqs.count
                    unreadRequestsCount = newReqs.filter { $0.readAt == nil }.count
                    upcomingBookingsCount = upcoming.count
                    confirmedThisMonthCount = confirmedMonth.count
                    totalClientsCount = clientsCount
                    businessDisplayName = sessionStore.businessDisplayName
                    tenantIndustry = sessionStore.tenantIndustry
                    recentBookingRequests = Array(bookingReqs.prefix(10))
                    recentRequests = []
                    isLoading = false
                }

                Task {
                    var entries = await RevenueHistory.cardCharges(functions: functions)
                        .map { (date: $0.0, amount: $0.1) }
                    // Plus payments recorded by hand, from every booking this person can see.
                    if let tid = sessionStore.tenantId,
                       let all = try? await firebaseService.fetchTenantBookingRequests(tenantId: tid) {
                        let visible = all.scopedForTeamAccess(
                            teamAccess,
                            currentUserUid: currentUserUid ?? Auth.auth().currentUser?.uid,
                            roster: roster
                        )
                        let recorded = BookingPaymentEntry.recorded(in: visible)
                        entries += recorded.map { (date: $0.date, amount: $0.amount) }
                        if !recorded.isEmpty { await MainActor.run { hasRecordedPayments = true } }
                    }
                    let loaded = entries
                    await MainActor.run {
                        monthlyRevenue = Self.thisMonthTotal(loaded)
                        if isDemoTenant, Self.shouldUseDemoRevenueFallback(loaded) {
                            applyDemoRevenueChart()
                        } else {
                            revenueEntries = loaded
                        }
                    }
                }
            } else {
                let requests = try await firebaseService.fetchRequests()
                let clients = try await firebaseService.fetchClients()
                let pending = requests.filter { $0.status == .pending }
                let upcoming = requests.filter {
                    if let date = $0.appointmentDate {
                        return date >= Date() && $0.status == .confirmed
                    }
                    return false
                }
                let calendar = Calendar.current
                let now = Date()
                let startOfMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now))!
                let monthlyRequests = requests.filter {
                    if let date = $0.completedAt {
                        return date >= startOfMonth && $0.status == .completed
                    }
                    return false
                }
                let revenue = monthlyRequests.reduce(0.0) { total, request in
                    total + (request.price ?? 0) + (request.cashTips ?? 0)
                }
                let legacyEntries = legacyRevenueEntries(from: requests)
                await MainActor.run {
                    useTenantData = false
                    pendingRequestsCount = pending.count
                    unreadRequestsCount = pending.filter { $0.reviewedAt == nil }.count
                    upcomingBookingsCount = upcoming.count
                    confirmedThisMonthCount = upcoming.count
                    totalClientsCount = clients.count
                    monthlyRevenue = revenue
                    businessDisplayName = sessionStore.businessDisplayName
                    tenantIndustry = sessionStore.tenantIndustry
                    recentRequests = Array(requests.prefix(10))
                    recentBookingRequests = []
                    revenueEntries = legacyEntries
                    isLoading = false
                }
            }
        } catch {
            await MainActor.run { isLoading = false }
            print("Error loading dashboard data: \(error)")
        }
    }
    
    func refresh(
        sessionStore: TenantSessionStore,
        isDemoMode: Bool = false,
        teamAccess: EffectiveTeamAccess = .ownerFullAccess,
        currentUserUid: String? = nil
    ) async {
        sessionStore.invalidateBookings()
        await loadData(
            sessionStore: sessionStore,
            isDemoMode: isDemoMode,
            teamAccess: teamAccess,
            currentUserUid: currentUserUid
        )
    }

    // MARK: - Revenue chart

    private static func thisMonthTotal(_ entries: [(date: Date, amount: Double)]) -> Double {
        let now = Date()
        let cal = Calendar.current
        let monthStart = cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? now
        return RevenueChartMath.sumEntries(entries, start: monthStart, end: now)
    }

    @MainActor
    private func applyDemoRevenueChart() {
        let demoAmounts = [820.0, 940, 880, 1020, 960, 1100, 1050, 1280]
        let cal = Calendar.current
        let endWeekStart = cal.date(
            from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: Date())
        ) ?? Date()
        revenueEntries = demoAmounts.enumerated().map { index, amount in
            let weekStart = cal.date(byAdding: .weekOfYear, value: index - (demoAmounts.count - 1), to: endWeekStart) ?? endWeekStart
            return (date: weekStart, amount: amount)
        }
    }

    /// Use baked-in positive chart when seeded payments bucket poorly (stale session or week boundary drift).
    private static func shouldUseDemoRevenueFallback(_ entries: [(date: Date, amount: Double)]) -> Bool {
        let week = RevenueChartMath.makeWeeklySnapshot(from: entries)
        let priorWeek = week.weekly.count >= 2 ? week.weekly[week.weekly.count - 2].amount : 0
        if week.thisWeek <= 0, priorWeek > 0 { return true }
        if let pct = week.weekOverWeekPct, pct < 0 { return true }
        return false
    }

    private static func chargeAmountCents(from item: [String: Any]) -> Int {
        (item["netCents"] as? NSNumber)?.intValue
            ?? (item["net"] as? NSNumber)?.intValue
            ?? (item["amountCents"] as? NSNumber)?.intValue
            ?? (item["amount"] as? NSNumber)?.intValue
            ?? 0
    }

    private static func chargeCreatedDate(from item: [String: Any]) -> Date? {
        let created = (item["created"] as? NSNumber)?.intValue ?? 0
        if created > 0 {
            return Date(timeIntervalSince1970: TimeInterval(created))
        }
        return DemoSnapshotParser.parseDate(item["createdAt"])
    }

    private static func demoRevenueEntries(_ payments: DemoPaymentsSnapshot?) -> [(date: Date, amount: Double)] {
        guard let payments else { return [] }
        let entries: [(date: Date, amount: Double)] = payments.transactions.compactMap { item in
            let typeStr = (item["type"] as? String ?? "").lowercased()
            guard typeStr == "charge" else { return nil }
            guard let date = chargeCreatedDate(from: item) else { return nil }
            let amountCents = chargeAmountCents(from: item)
            guard amountCents > 0 else { return nil }
            return (date, Double(amountCents) / 100)
        }
        return entries
    }

    private func legacyRevenueEntries(from requests: [Request]) -> [(date: Date, amount: Double)] {
        requests.compactMap { request in
            guard request.status == .completed else { return nil }
            let date = request.completedAt ?? request.submittedAt
            let amount = (request.price ?? 0) + (request.cashTips ?? 0)
            guard amount > 0 else { return nil }
            return (date, amount)
        }
    }
}
