//
//  InsightsViewModel.swift
//
//  Dashboard metrics with configurable time range and period-over-period trends.
//

import Foundation
import Combine
import FirebaseAuth
import FirebaseFunctions

enum InsightsTimeRange: String, Hashable, CaseIterable, Identifiable {
    case thisWeek
    case thisMonth
    case thisYear
    case custom

    var id: String { rawValue }

    var menuLabel: String {
        switch self {
        case .thisWeek: return "This week"
        case .thisMonth: return "This month"
        case .thisYear: return "This year"
        case .custom: return "Custom range"
        }
    }

    /// Short label for chart subtitles and card trails.
    var periodLabel: String {
        switch self {
        case .thisWeek: return "this week"
        case .thisMonth: return "this month"
        case .thisYear: return "this year"
        case .custom: return "custom range"
        }
    }

    /// Inclusive period `[start, end]` for metrics and charts.
    func resolvedBounds(
        customStart: Date,
        customEnd: Date,
        relativeTo now: Date = Date()
    ) -> (start: Date, end: Date) {
        let cal = Calendar.current
        let endOfToday = cal.date(bySettingHour: 23, minute: 59, second: 59, of: now) ?? now
        switch self {
        case .thisWeek:
            let start = cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)) ?? now
            return (start, endOfToday)
        case .thisMonth:
            let start = cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? now
            return (start, endOfToday)
        case .thisYear:
            let start = cal.date(from: cal.dateComponents([.year], from: now)) ?? now
            return (start, endOfToday)
        case .custom:
            let start = cal.startOfDay(for: min(customStart, customEnd))
            let endDay = cal.startOfDay(for: max(customStart, customEnd))
            let end = cal.date(bySettingHour: 23, minute: 59, second: 59, of: endDay) ?? endDay
            return (start, end)
        }
    }

    /// Prior period of equal duration ending at current start (for trends).
    func priorPeriodBounds(
        customStart: Date,
        customEnd: Date,
        relativeTo now: Date = Date()
    ) -> (start: Date, end: Date) {
        let cal = Calendar.current
        let current = resolvedBounds(customStart: customStart, customEnd: customEnd, relativeTo: now)
        let duration = current.end.timeIntervalSince(current.start)
        let priorEnd = current.start
        let priorStart = priorEnd.addingTimeInterval(-max(duration, 24 * 60 * 60))
        return (cal.startOfDay(for: priorStart), priorEnd)
    }

    func suggestedWeeklyMaxWeeks(
        customStart: Date,
        customEnd: Date,
        relativeTo now: Date = Date()
    ) -> Int {
        let bounds = resolvedBounds(customStart: customStart, customEnd: customEnd, relativeTo: now)
        let cal = Calendar.current
        let weeks = (cal.dateComponents([.weekOfYear], from: bounds.start, to: bounds.end).weekOfYear ?? 0) + 1
        return min(16, max(1, weeks))
    }
}

struct InsightsBookingBreakdown {
    var newCount = 0
    var confirmed = 0
    var cancelledOrDeclined = 0
    var other = 0

    var total: Int { newCount + confirmed + cancelledOrDeclined + other }

    func percent(_ value: Int, total: Int) -> Int {
        guard total > 0 else { return 0 }
        return Int((Double(value) / Double(total) * 100).rounded())
    }
}

struct InsightsClientSeriesPoint: Identifiable, Equatable {
    let id: Int
    let date: Date
    let count: Int

    var label: String {
        date.formatted(.dateTime.month(.abbreviated).day())
    }

    var monthLabel: String {
        date.formatted(.dateTime.month(.abbreviated))
    }
}

final class InsightsViewModel: ObservableObject {
    @Published var selectedRange: InsightsTimeRange = .thisMonth
    @Published var customRangeStart: Date = Calendar.current.date(byAdding: .day, value: -29, to: Date()) ?? Date()
    @Published var customRangeEnd: Date = Date()
    @Published var useTenantData = false
    @Published var tenantId: String?
    @Published var isLoading = false
    @Published var loadError: String?

    // KPI tiles
    @Published var bookingsInRange = 0
    @Published var bookingsTrendText = ""
    @Published var revenueInRange: Double = 0
    @Published var revenueTrendText = ""
    @Published var clientsTotal = 0
    @Published var clientsNewInRange = 0
    @Published var clientsExistingInRange = 0
    @Published var clientsTrendText = ""
    /// New-client signups over the selected period (for bar / line charts).
    @Published var clientsSeriesPoints: [InsightsClientSeriesPoint] = []
    @Published var noShowsInRange = 0
    @Published var noShowsTrendText = ""

    @Published var bookingBreakdown = InsightsBookingBreakdown()
    @Published var topServiceLabels: [(label: String, count: Int)] = []

    // Clients & Stripe revenue source
    @Published var stripeConnected = false

    // Revenue chart (real Stripe / legacy booking revenue only)
    @Published var revenueWeeklyPoints: [WeeklyRevenuePoint] = []
    @Published var revenueDailyPoints: [DailyRevenuePoint] = []
    @Published var revenueMonthlyPoints: [MonthlyRevenuePoint] = []

    // Insights redesign (matches the web).
    @Published var window: InsightsWindow = .days30
    @Published var snapshot = InsightsSnapshot()
    /// What the period is compared with (remembered on this phone).
    @Published var compare: InsightsCompare = InsightsCompare(rawValue: UserDefaults.standard.string(forKey: "insights.compare") ?? "") ?? .previous {
        didSet { UserDefaults.standard.set(compare.rawValue, forKey: "insights.compare") }
    }
    @Published var compareStart: Date = Calendar.current.date(byAdding: .day, value: -59, to: Date()) ?? Date()
    @Published var compareEnd: Date = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
    /// nil = pick from the range length.
    @Published var grain: InsightsGrain?
    /// Team member uid, or "" for everyone.
    @Published var staffFilter = ""
    /// Service name, or "" for all services.
    @Published var serviceFilter = ""

    var periodBounds: (from: Date, to: Date) { window.bounds(customStart: customRangeStart, customEnd: customRangeEnd) }

    var compareBounds: (from: Date, to: Date)? {
        compare.bounds(for: periodBounds, customStart: compareStart, customEnd: compareEnd)
    }

    /// "Oct 20 – Nov 19 · compared with Sep 20 – Oct 19".
    var periodLine: String {
        func label(_ b: (from: Date, to: Date)) -> String {
            let last = b.to.addingTimeInterval(-1)
            let thisYear = Calendar.current.component(.year, from: Date())
            let withYear = Calendar.current.component(.year, from: b.from) != thisYear || Calendar.current.component(.year, from: last) != thisYear
            let f: Date.FormatStyle = withYear ? .dateTime.month(.abbreviated).day().year() : .dateTime.month(.abbreviated).day()
            return "\(b.from.formatted(f)) – \(last.formatted(f))"
        }
        var t = label(periodBounds)
        if let c = compareBounds { t += " · compared with " + label(c) }
        if !staffFilter.isEmpty || !serviceFilter.isEmpty { t += " · filtered" }
        return t
    }

    /// "vs last 30 days", or the custom dates.
    var periodLabel: String {
        guard window == .custom else { return "last \(window.label)" }
        let b = window.bounds(customStart: customRangeStart, customEnd: customRangeEnd)
        let end = Calendar.current.date(byAdding: .day, value: -1, to: b.to) ?? b.to
        return "\(b.from.formatted(.dateTime.month(.abbreviated).day())) – \(end.formatted(.dateTime.month(.abbreviated).day()))"
    }
    private var cachedServicePrices: [String: Int] = [:]
    private var cachedTips: [InsightsTipEntry]?

    /// Rebuilds the redesigned Insights from what's loaded. `canSeeMoney` hides revenue and tips.
    func recomputeSnapshot(tenant: [String: Any]?, staffCount: Int, memberNames: [String: String], teamMode: Bool, canSeeMoney: Bool) {
        let b = periodBounds
        snapshot = InsightsEngine.compute(
            bookings: cachedTenantBookings,
            charges: revenueCharges(canSeeMoney),
            tips: canSeeMoney ? (cachedTips ?? []) : nil,
            servicePrices: cachedServicePrices,
            tenant: tenant,
            staffCount: staffCount,
            memberNames: memberNames,
            teamMode: teamMode,
            from: b.from,
            to: b.to,
            compare: compareBounds,
            grain: grain,
            staffFilter: staffFilter,
            serviceFilter: serviceFilter
        )
    }

    /// In-app card payments; empty (not nil) without Stripe when payments were recorded by hand.
    private func revenueCharges(_ canSeeMoney: Bool) -> [(date: Date, amount: Double)]? {
        guard canSeeMoney else { return nil }
        if stripeConnected { return cachedStripeCharges.map { (date: $0.date, amount: $0.amount) } }
        return BookingPaymentEntry.recorded(in: cachedTenantBookings).isEmpty ? nil : []
    }

    /// A snapshot for a report's own dates, compare, and filters (doesn't change the screen).
    func reportSnapshot(
        from: Date, to: Date, compare: InsightsCompare, compareStart: Date, compareEnd: Date,
        staffFilter: String, serviceFilter: String,
        tenant: [String: Any]?, staffCount: Int, memberNames: [String: String], teamMode: Bool, canSeeMoney: Bool
    ) -> InsightsSnapshot {
        let p = InsightsWindow.custom.bounds(customStart: from, customEnd: to)
        return InsightsEngine.compute(
            bookings: cachedTenantBookings,
            charges: revenueCharges(canSeeMoney),
            tips: canSeeMoney ? (cachedTips ?? []) : nil,
            servicePrices: cachedServicePrices,
            tenant: tenant,
            staffCount: staffCount,
            memberNames: memberNames,
            teamMode: teamMode,
            from: p.from,
            to: p.to,
            compare: compare.bounds(for: p, customStart: compareStart, customEnd: compareEnd),
            grain: nil,
            staffFilter: staffFilter,
            serviceFilter: serviceFilter
        )
    }

    private func loadServicePrices(tenantId: String) async -> [String: Int] {
        guard let services = try? await firebaseService.fetchTenantServices(tenantId: tenantId) else { return [:] }
        var map: [String: Int] = [:]
        for s in services {
            guard let p = s.price, p > 0 else { continue }
            let cents = Int((p * 100).rounded())
            map[s.id] = cents
            map["name:" + s.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] = cents
        }
        return map
    }

    /// Tips (owner, or managers who can see earnings) from the server; nil when not allowed.
    private func loadTips() async -> [InsightsTipEntry]? {
        let fromMs = (Date().addingTimeInterval(-730 * 86400).timeIntervalSince1970 * 1000).rounded()
        guard let result = try? await functions.httpsCallable("getTipsSummary").call(["fromMs": fromMs]),
              let data = result.data as? [String: Any] else { return nil }
        let rows = data["tips"] as? [[String: Any]] ?? []
        return rows.map { r in
            InsightsTipEntry(
                date: Date(timeIntervalSince1970: ((r["createdMs"] as? NSNumber)?.doubleValue ?? 0) / 1000),
                tipCents: (r["tipCents"] as? NSNumber)?.intValue ?? 0,
                serviceCents: (r["serviceCents"] as? NSNumber)?.intValue ?? 0,
                staffUid: r["staffUid"] as? String ?? ""
            )
        }
    }

    private var cachedTenantBookings: [BookingRequest] = []
    private var cachedLegacyRequests: [Request] = []
    private var cachedCustomerDates: [Date] = []
    private var cachedStripeCharges: [(date: Date, amount: Double)] = []
    private var cachedLegacyRevenueEntries: [(date: Date, amount: Double)] = []

    private let firebaseService = FirebaseService()
    private let functions = Functions.functions(region: Constants.Firebase.cloudFunctionsRegion)

    /// Label for chart/card trails (uses formatted dates when custom).
    var displayPeriodLabel: String {
        guard selectedRange == .custom else { return selectedRange.periodLabel }
        let start = customRangeStart.formatted(.dateTime.month(.abbreviated).day().year())
        let end = customRangeEnd.formatted(.dateTime.month(.abbreviated).day().year())
        return "\(start) – \(end)"
    }

    private var currentPeriodBounds: (start: Date, end: Date) {
        selectedRange.resolvedBounds(
            customStart: customRangeStart,
            customEnd: customRangeEnd
        )
    }

    func loadData(isDemoMode: Bool = false, sessionStore: TenantSessionStore? = nil) async {
        await MainActor.run {
            isLoading = true
            loadError = nil
        }

        if isDemoMode {
            if let sessionStore, sessionStore.isDemoSession, let tid = sessionStore.tenantId {
                let reqs = sessionStore.bookingRequests
                let custs = sessionStore.customers
                let payments = sessionStore.demoPayments
                let charges: [(Date, Double)] = (payments?.transactions ?? []).compactMap { item in
                    let typeStr = (item["type"] as? String ?? "").lowercased()
                    guard typeStr == "charge" else { return nil }
                    let created = (item["created"] as? NSNumber)?.intValue ?? 0
                    guard created > 0 else { return nil }
                    let amountCents = (item["net"] as? NSNumber)?.intValue
                        ?? (item["amountCents"] as? NSNumber)?.intValue
                        ?? 0
                    return (Date(timeIntervalSince1970: TimeInterval(created)), Double(abs(amountCents)) / 100)
                }
                await MainActor.run {
                    useTenantData = true
                    tenantId = tid
                    cachedTenantBookings = reqs
                    cachedLegacyRequests = []
                    cachedCustomerDates = custs.map(\.createdAt)
                    cachedStripeCharges = charges
                    cachedLegacyRevenueEntries = []
                    stripeConnected = true
                    isLoading = false
                    recomputeForSelectedRange()
                }
                return
            }
            await MainActor.run {
                applyDemoSnapshot()
                isLoading = false
            }
            return
        }

        guard let uid = Auth.auth().currentUser?.uid else {
            await MainActor.run { isLoading = false }
            return
        }

        do {
            let profile = try await firebaseService.fetchProviderProfile(uid: uid)

            if let tid = profile?.tenantId {
                async let bookingReqs = firebaseService.fetchTenantBookingRequests(tenantId: tid)
                async let customers = firebaseService.fetchTenantCustomers(tenantId: tid)
                let reqs = try await bookingReqs
                let custs = try await customers

                let stripeAccountId = try await firebaseService.fetchTenantStripeAccountId(tenantId: tid)
                let connected = stripeAccountId != nil && !(stripeAccountId ?? "").isEmpty

                var charges: [(Date, Double)] = []
                if connected {
                    charges = await loadStripeCharges()
                }
                let prices = await loadServicePrices(tenantId: tid)
                let tips = await loadTips()

                await MainActor.run {
                    useTenantData = true
                    tenantId = tid
                    cachedTenantBookings = reqs
                    cachedLegacyRequests = []
                    cachedCustomerDates = custs.map(\.createdAt)
                    cachedStripeCharges = charges
                    cachedLegacyRevenueEntries = []
                    cachedServicePrices = prices
                    cachedTips = tips
                    stripeConnected = connected
                    isLoading = false
                    recomputeForSelectedRange()
                }
            } else {
                async let requests = firebaseService.fetchRequests()
                async let clients = firebaseService.fetchClients()
                let reqs = try await requests
                let cls = try await clients

                let since90 = Self.startOfRollingDays(90)
                let end = Date()
                let events = try await firebaseService.fetchEvents(startDate: since90, endDate: end)
                _ = events

                let revenueEntries: [(Date, Double)] = reqs.compactMap { r in
                    guard r.status == .completed else { return nil }
                    let d = r.completedAt ?? r.submittedAt
                    let amt = (r.price ?? 0) + (r.cashTips ?? 0)
                    guard amt > 0 else { return nil }
                    return (d, amt)
                }

                await MainActor.run {
                    useTenantData = false
                    tenantId = nil
                    cachedTenantBookings = []
                    cachedLegacyRequests = reqs
                    cachedCustomerDates = cls.map(\.createdAt)
                    cachedStripeCharges = []
                    cachedLegacyRevenueEntries = revenueEntries
                    stripeConnected = false
                    isLoading = false
                    recomputeForSelectedRange()
                }
            }
        } catch {
            await MainActor.run {
                loadError = error.localizedDescription
                isLoading = false
            }
        }
    }

    func refresh(isDemoMode: Bool = false, sessionStore: TenantSessionStore? = nil) async {
        await loadData(isDemoMode: isDemoMode, sessionStore: sessionStore)
    }

    func recomputeForSelectedRange() {
        let bounds = currentPeriodBounds
        let priorBounds = selectedRange.priorPeriodBounds(
            customStart: customRangeStart,
            customEnd: customRangeEnd
        )

        if useTenantData {
            applyTenantMetrics(periodStart: bounds.start, periodEnd: bounds.end, priorBounds: priorBounds)
        } else {
            applyLegacyMetrics(periodStart: bounds.start, periodEnd: bounds.end, priorBounds: priorBounds)
        }
    }

    // MARK: - Private

    private func applyDemoSnapshot() {
        useTenantData = true
        tenantId = "demo"
        stripeConnected = true
        bookingsInRange = 12
        bookingsTrendText = "↗ +4 vs last period"
        revenueInRange = 840
        revenueTrendText = "↗ +12% vs last period"
        clientsTotal = 24
        clientsNewInRange = 3
        clientsExistingInRange = 21
        clientsTrendText = "↗ 3 new"
        clientsSeriesPoints = []
        noShowsInRange = 1
        noShowsTrendText = "↗ same as prior"
        bookingBreakdown = InsightsBookingBreakdown(newCount: 4, confirmed: 7, cancelledOrDeclined: 1, other: 0)
        topServiceLabels = [
            ("Haircut", 7),
            ("Color", 3),
            ("Beard trim", 2)
        ]
        revenueWeeklyPoints = []
        revenueDailyPoints = []
        revenueMonthlyPoints = []
    }

    private func applyTenantMetrics(
        periodStart: Date,
        periodEnd: Date,
        priorBounds: (start: Date, end: Date)
    ) {
        let inPeriod = cachedTenantBookings.filter { bookingInPeriod($0, start: periodStart, end: periodEnd) }
        let priorPeriod = cachedTenantBookings.filter {
            bookingInPeriod($0, start: priorBounds.start, end: priorBounds.end)
        }

        bookingsInRange = inPeriod.count
        bookingsTrendText = trendText(current: inPeriod.count, prior: priorPeriod.count)

        bookingBreakdown = breakdownTenant(inPeriod)

        topServiceLabels = Self.topServices(from: inPeriod, limit: 5)

        clientsTotal = cachedCustomerDates.count
        clientsNewInRange = countDatesInPeriod(cachedCustomerDates, start: periodStart, end: periodEnd)
        clientsExistingInRange = max(0, clientsTotal - clientsNewInRange)
        let priorNew = countDatesInPeriod(cachedCustomerDates, start: priorBounds.start, end: priorBounds.end)
        clientsTrendText = clientsNewInRange > 0
            ? "↗ \(clientsNewInRange) new"
            : trendText(current: clientsNewInRange, prior: priorNew, sameLabel: "same as prior")
        clientsSeriesPoints = bucketClientSignups(
            cachedCustomerDates,
            periodStart: periodStart,
            periodEnd: periodEnd
        )

        noShowsInRange = 0
        noShowsTrendText = "↗ same as prior"

        let chargesCurrent = filterCharges(start: periodStart, end: periodEnd)
        let chargesPrior = filterCharges(start: priorBounds.start, end: priorBounds.end)
        revenueInRange = chargesCurrent.reduce(0) { $0 + $1.amount }
        let priorRevenue = chargesPrior.reduce(0) { $0 + $1.amount }
        revenueTrendText = trendTextDouble(current: revenueInRange, prior: priorRevenue)

        applyRevenueChart(periodStart: periodStart, periodEnd: periodEnd)
    }

    private func applyLegacyMetrics(
        periodStart: Date,
        periodEnd: Date,
        priorBounds: (start: Date, end: Date)
    ) {
        let inPeriod = cachedLegacyRequests.filter { legacyInPeriod($0, start: periodStart, end: periodEnd) }
        let priorPeriod = cachedLegacyRequests.filter {
            legacyInPeriod($0, start: priorBounds.start, end: priorBounds.end)
        }

        bookingsInRange = inPeriod.count
        bookingsTrendText = trendText(current: inPeriod.count, prior: priorPeriod.count)
        bookingBreakdown = breakdownLegacy(inPeriod)
        topServiceLabels = Self.topLegacyServices(from: inPeriod, limit: 5)

        clientsTotal = cachedCustomerDates.count
        clientsNewInRange = countDatesInPeriod(cachedCustomerDates, start: periodStart, end: periodEnd)
        clientsExistingInRange = max(0, clientsTotal - clientsNewInRange)
        let priorNew = countDatesInPeriod(cachedCustomerDates, start: priorBounds.start, end: priorBounds.end)
        clientsTrendText = clientsNewInRange > 0
            ? "↗ \(clientsNewInRange) new"
            : trendText(current: clientsNewInRange, prior: priorNew, sameLabel: "same as prior")
        clientsSeriesPoints = bucketClientSignups(
            cachedCustomerDates,
            periodStart: periodStart,
            periodEnd: periodEnd
        )

        noShowsInRange = 0
        noShowsTrendText = "↗ same as prior"

        let revenueCurrent = filterLegacyRevenue(start: periodStart, end: periodEnd)
        let revenuePrior = filterLegacyRevenue(start: priorBounds.start, end: priorBounds.end)
        revenueInRange = revenueCurrent.reduce(0) { $0 + $1.amount }
        let priorRev = revenuePrior.reduce(0) { $0 + $1.amount }
        revenueTrendText = trendTextDouble(current: revenueInRange, prior: priorRev)

        applyRevenueChart(periodStart: periodStart, periodEnd: periodEnd)
    }

    private func applyRevenueChart(periodStart: Date, periodEnd: Date) {
        let entries = revenueEntriesForChart()
        let filtered = RevenueChartMath.filterEntries(entries, start: periodStart, end: periodEnd)
        let maxWeeks = selectedRange.suggestedWeeklyMaxWeeks(
            customStart: customRangeStart,
            customEnd: customRangeEnd
        )
        revenueWeeklyPoints = RevenueChartMath.bucketWeekly(
            filtered,
            maxWeeks: maxWeeks,
            now: periodEnd,
            periodStart: periodStart
        )
        revenueDailyPoints = RevenueChartMath.bucketDaily(
            filtered,
            now: periodEnd,
            periodStart: periodStart
        )
        revenueMonthlyPoints = RevenueChartMath.bucketMonthly(
            filtered,
            now: periodEnd,
            periodStart: periodStart,
            maxMonths: selectedRange == .thisYear ? 12 : 24
        )
    }

    private func revenueEntriesForChart() -> [(date: Date, amount: Double)] {
        if useTenantData {
            return cachedStripeCharges.map { (date: $0.date, amount: $0.amount) }
        }
        return cachedLegacyRevenueEntries.map { (date: $0.date, amount: $0.amount) }
    }

    private func bookingInPeriod(_ r: BookingRequest, start: Date?, end: Date) -> Bool {
        guard let created = r.createdAt else { return start == nil }
        if let start { return created >= start && created <= end }
        return created <= end
    }

    private func legacyInPeriod(_ r: Request, start: Date?, end: Date) -> Bool {
        let d = r.submittedAt
        if let start { return d >= start && d <= end }
        return d <= end
    }

    private func countDatesInPeriod(_ dates: [Date], start: Date?, end: Date) -> Int {
        dates.filter { d in
            if let start { return d >= start && d <= end }
            return d <= end
        }.count
    }

    /// New-client signups bucketed for charts (daily for short ranges, monthly for year).
    private func bucketClientSignups(
        _ dates: [Date],
        periodStart: Date,
        periodEnd: Date
    ) -> [InsightsClientSeriesPoint] {
        let cal = Calendar.current
        let useMonthly = selectedRange == .thisYear
            || (cal.dateComponents([.day], from: periodStart, to: periodEnd).day ?? 0) > 60

        if useMonthly {
            let endMonth = cal.date(from: cal.dateComponents([.year, .month], from: periodEnd)) ?? periodEnd
            let startMonth = cal.date(from: cal.dateComponents([.year, .month], from: periodStart)) ?? periodStart
            let monthCount = max(1, (cal.dateComponents([.month], from: startMonth, to: endMonth).month ?? 0) + 1)
            return (0..<monthCount).map { index in
                let monthStart = cal.date(byAdding: .month, value: index, to: startMonth) ?? startMonth
                let monthEnd = cal.date(byAdding: .month, value: 1, to: monthStart) ?? monthStart
                let count = dates.filter { $0 >= monthStart && $0 < monthEnd }.count
                return InsightsClientSeriesPoint(id: index + 1, date: monthStart, count: count)
            }
        }

        let startDay = cal.startOfDay(for: periodStart)
        let endDay = cal.startOfDay(for: periodEnd)
        let dayCount = max(1, (cal.dateComponents([.day], from: startDay, to: endDay).day ?? 0) + 1)
        return (0..<dayCount).map { offset in
            let dayStart = cal.date(byAdding: .day, value: offset, to: startDay) ?? startDay
            let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart
            let count = dates.filter { $0 >= dayStart && $0 < dayEnd }.count
            return InsightsClientSeriesPoint(id: offset + 1, date: dayStart, count: count)
        }
    }

    private func filterCharges(start: Date?, end: Date) -> [(date: Date, amount: Double)] {
        cachedStripeCharges.filter { c in
            if let start { return c.date >= start && c.date <= end }
            return c.date <= end
        }
    }

    private func filterLegacyRevenue(start: Date?, end: Date) -> [(date: Date, amount: Double)] {
        cachedLegacyRevenueEntries.filter { e in
            if let start { return e.date >= start && e.date <= end }
            return e.date <= end
        }
    }

    private func breakdownTenant(_ reqs: [BookingRequest]) -> InsightsBookingBreakdown {
        var b = InsightsBookingBreakdown()
        for r in reqs {
            let st = r.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch st {
            case "new": b.newCount += 1
            case "pending", "pending_deposit", "pending_consultation": b.other += 1
            case "confirmed": b.confirmed += 1
            case "cancelled", "declined": b.cancelledOrDeclined += 1
            default: b.other += 1
            }
        }
        return b
    }

    private func breakdownLegacy(_ reqs: [Request]) -> InsightsBookingBreakdown {
        var b = InsightsBookingBreakdown()
        for r in reqs {
            switch r.status {
            case .pending, .discussed: b.newCount += 1
            case .confirmed: b.confirmed += 1
            case .cancelled, .declined: b.cancelledOrDeclined += 1
            default: b.other += 1
            }
        }
        return b
    }

    private func trendText(current: Int, prior: Int, sameLabel: String = "same as prior") -> String {
        let delta = current - prior
        if delta > 0 { return "↗ +\(delta) vs last period" }
        if delta < 0 { return "↘ \(delta) vs last period" }
        return "↗ \(sameLabel)"
    }

    private func trendTextDouble(current: Double, prior: Double) -> String {
        if prior <= 0 {
            return current > 0 ? "↗ new activity" : "↗ same as prior"
        }
        let pct = ((current - prior) / prior) * 100
        if abs(pct) < 0.5 { return "↗ same as prior" }
        let sign = pct >= 0 ? "+" : ""
        return "↗ \(sign)\(Int(pct.rounded()))% vs last period"
    }

    /// Card payments for the last two years (so 12 months can compare with last year), 100 at a time.
    private func loadStripeCharges() async -> [(Date, Double)] {
        let start = Int((Calendar.current.date(byAdding: .day, value: -731, to: Date()) ?? Date()).timeIntervalSince1970)
        var charges: [(Date, Double)] = []
        var seen = Set<String>()
        var endTs: Int?
        for _ in 0..<15 {
            var payload: [String: Any] = ["startTimestampSeconds": start, "limit": 100]
            if let endTs { payload["endTimestampSeconds"] = endTs }
            guard let tx = try? await functions.httpsCallable("getConnectBalanceTransactions").call(payload) else { break }
            let list = (tx.data as? [String: Any])?["transactions"] as? [[String: Any]] ?? []
            // Page through Stripe's own rows (txn_…); studio-share rows from the ledger ride along.
            var oldest: Int?
            var stripeRows = 0
            for t in list {
                let created = (t["created"] as? NSNumber)?.intValue ?? 0
                guard created > 0 else { continue }
                let id = t["id"] as? String ?? ""
                if id.hasPrefix("txn_") {
                    stripeRows += 1
                    oldest = min(oldest ?? created, created)
                }
                let key = id.isEmpty ? "\(created):\((t["amount"] as? NSNumber)?.intValue ?? 0)" : id
                guard !seen.contains(key) else { continue }
                seen.insert(key)
                guard (t["type"] as? String ?? "").lowercased() == "charge" else { continue }
                let amountCents = (t["net"] as? NSNumber)?.intValue ?? (t["amount"] as? NSNumber)?.intValue ?? 0
                charges.append((Date(timeIntervalSince1970: TimeInterval(created)), Double(abs(amountCents)) / 100))
            }
            guard stripeRows >= 100, let oldest, oldest > start else { break }
            endTs = oldest - 1
        }
        return charges
    }

    private static func startOfRollingDays(_ days: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date()
    }

    private static func topServices(from reqs: [BookingRequest], limit: Int) -> [(label: String, count: Int)] {
        var counts: [String: Int] = [:]
        for r in reqs {
            let name = r.serviceName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let slug = r.serviceSlug?.trimmingCharacters(in: .whitespacesAndNewlines)
            let label: String
            if let n = name, !n.isEmpty { label = n }
            else if let sl = slug, !sl.isEmpty { label = sl }
            else { label = "Unspecified" }
            counts[label, default: 0] += 1
        }
        return counts.sorted { $0.value > $1.value }.prefix(limit).map { ($0.key, $0.value) }
    }

    private static func topLegacyServices(from reqs: [Request], limit: Int) -> [(label: String, count: Int)] {
        var counts: [String: Int] = [:]
        for r in reqs {
            let label = r.service.rawValue.replacingOccurrences(of: "_", with: " ")
            counts[label, default: 0] += 1
        }
        return counts.sorted { $0.value > $1.value }.prefix(limit).map { ($0.key, $0.value) }
    }
}
