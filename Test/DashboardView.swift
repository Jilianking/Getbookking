import SwiftUI
import FirebaseAuth

struct DashboardView: View {
    @EnvironmentObject var authViewModel: AuthViewModel
    @EnvironmentObject var sessionStore: TenantSessionStore
    @EnvironmentObject var appTour: AppTourCoordinator
    @ObservedObject var viewModel: DashboardViewModel
    @StateObject private var paymentsViewModel = PaymentsViewModel()
    /// Bookings in the Balances due date window (fetched by appointment date).
    @State private var balanceWindowBookings: [BookingRequest] = []
    @StateObject private var requestsViewModel = RequestsViewModel()
    @StateObject private var clientsViewModel = ClientsViewModel()
    @State private var selectedBookingRequest: BookingRequest?
    @State private var selectedRequest: Request?
    @State private var profileClient: Client?
    @State private var showPaidFeatureUpgrade = false
    @State private var showPlanPicker = false
    var drawerState: DrawerState
    /// The insight cards this person chose, in their order.
    @State private var homeCards: [HomeCard] = HomeCard.defaults
    @State private var showCustomizeHome = false
    @StateObject private var insightsViewModel = InsightsViewModel()
    #if TAP_TO_PAY_ENABLED
    @State private var showTapToPaySheet = false
    @State private var showTapToPayEducation = false
    @State private var tapToPayAlertMessage: String?
    @State private var launchTapToPayAfterHeroDismissal = false
    #endif

    private var dashboardHeadline: String {
        DashboardGreeting.headline(
            displayName: authViewModel.currentUserDisplayName,
            email: authViewModel.currentUserEmail
        )
    }

    private let quickActionColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    /// The owner's plan was cancelled and ran out, or went unpaid.
    private var showsPlanEndedBanner: Bool {
        !authViewModel.isDemoMode
            && paymentsViewModel.isTenantOwner
            && !paymentsViewModel.subscriptionPaid
            && PlanStatus.hasEnded(paymentsViewModel.subscriptionStatus)
    }

    private var planEndedBanner: some View {
        Button { showPlanPicker = true } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.circle")
                    .font(.title3)
                    .foregroundStyle(AppDesign.brandWarm)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your plan has ended")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppDesign.textPrimary)
                    Text("Choose a plan to turn client texting and payments back on.")
                        .font(.caption)
                        .foregroundStyle(AppDesign.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Choose a plan")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppDesign.brandDark)
                        .padding(.top, 2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppDesign.textSecondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppDesign.brandWarm.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the plan picker")
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    AppBrandScreenTitle(title: dashboardHeadline)
                    if showsPlanEndedBanner {
                        planEndedBanner
                    }
                    LazyVGrid(columns: quickActionColumns, spacing: 10) {
                        DashboardQuickTile(
                            icon: "calendar.badge.checkmark",
                            title: "Schedule"
                        ) {
                            drawerState.calendarShouldOpenNewBooking = true
                            drawerState.selectedSection = .calendar
                            drawerState.isOpen = false
                        }
                        DashboardQuickTile(
                            icon: "wave.3.right.circle.fill",
                            title: "Tap to Pay on iPhone"
                        ) {
                            handleTakePaymentTapped()
                        }
                        .appTourAnchor(
                            .dashboardTakePayment,
                            isActive: appTour.isStepActive(.dashboardTakePayment)
                        )
                        DashboardQuickTile(
                            icon: "message.fill",
                            title: "Message"
                        ) {
                            drawerState.selectedSection = .messages
                            drawerState.isOpen = false
                        }
                    }
                    .padding(.horizontal)

                    HStack {
                        Text("Insights").font(.headline).foregroundStyle(AppDesign.textPrimary)
                        Spacer()
                        Button("Customize") { showCustomizeHome = true }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(AppDesign.linkAccent)
                    }
                    .padding(.horizontal)

                    ForEach(homeCards.filter { availableHomeCards.contains($0) }) { card in
                        homeCard(card)
                    }
                }
                .padding(.vertical, 16)
            }
            .scrollDisabled(appTour.isStepActive(.dashboardTakePayment))
            .appScreenBackground()
            .appNavigationChrome()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: { drawerState.isOpen = true }) {
                        Image(systemName: "line.3.horizontal")
                            .foregroundStyle(AppDesign.textPrimary)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    NotificationCenterBell(drawerState: drawerState)
                        .padding(.trailing, 2)
                }
            }
            .refreshable {
                await viewModel.refresh(
                    sessionStore: sessionStore,
                    isDemoMode: authViewModel.isDemoMode,
                    teamAccess: authViewModel.teamAccess,
                    currentUserUid: authViewModel.currentUserUid
                )
                await paymentsViewModel.loadData(
                    isDemoMode: authViewModel.isDemoMode,
                    sessionStore: sessionStore
                )
                #if TAP_TO_PAY_ENABLED
                async let tapToPay: () = paymentsViewModel.prewarmTapToPayOnLaunch(isDemoMode: authViewModel.isDemoMode)
                async let connect: () = paymentsViewModel.prewarmConnectLinkIfNeeded(isDemoMode: authViewModel.isDemoMode)
                _ = await (tapToPay, connect)
                #else
                await paymentsViewModel.prewarmConnectLinkIfNeeded(isDemoMode: authViewModel.isDemoMode)
                #endif
                await requestsViewModel.refreshRequests(
                    isDemoMode: authViewModel.isDemoMode,
                    sessionStore: sessionStore
                )
                await loadBalanceWindow()
                await loadHomeInsights()
            }
            #if TAP_TO_PAY_ENABLED
            .overlay {
                if paymentsViewModel.isLaunchingTapToPay {
                    TapToPayLaunchOverlay(message: paymentsViewModel.tapToPayLaunchOverlayMessage)
                }
            }
            #endif
        }
        .navigationViewStyle(.stack)
        .onAppear { homeCards = HomeCard.load(uid: Auth.auth().currentUser?.uid) }
        .onChange(of: homeCards) { _, cards in HomeCard.save(cards, uid: Auth.auth().currentUser?.uid) }
        // Bookings behind Balances due, Today's schedule and Deposits waiting.
        .task(id: "\(sessionStore.tenantId ?? "")-\(sessionStore.bookingRequests.count)") {
            guard sessionStore.tenantId != nil else { return }
            if let tid = sessionStore.tenantId {
                await BookingBalance.loadServicePrices(tenantId: tid)
            }
            await loadBalanceWindow()
        }
        .task(id: "\(sessionStore.tenantId ?? "")-\(needsInsights)") { await loadHomeInsights() }
        .sheet(isPresented: $showCustomizeHome) {
            HomeCustomizeSheet(cards: $homeCards, available: availableHomeCards)
        }
        .alert(Constants.App.paidFeatureUpgradeTitle, isPresented: $showPaidFeatureUpgrade) {
            if paymentsViewModel.isTenantOwner {
                Button("Start paid plan") {
                        Task { _ = await paymentsViewModel.startSubscriptionToday(plan: authViewModel.tenantSubscriptionPlan) }
                }
            }
            Button("Not now", role: .cancel) {}
        } message: {
            Text(Constants.App.paidFeatureUpgradeMessage)
        }
        .task {
            requestsViewModel.sessionStore = sessionStore
            await viewModel.loadData(
                sessionStore: sessionStore,
                isDemoMode: authViewModel.isDemoMode,
                teamAccess: authViewModel.teamAccess,
                currentUserUid: authViewModel.currentUserUid
            )
            await paymentsViewModel.loadData(
                isDemoMode: authViewModel.isDemoMode,
                sessionStore: sessionStore
            )
            #if TAP_TO_PAY_ENABLED
            async let tapToPay: () = paymentsViewModel.prewarmTapToPayOnLaunch(isDemoMode: authViewModel.isDemoMode)
            async let connect: () = paymentsViewModel.prewarmConnectLinkIfNeeded(isDemoMode: authViewModel.isDemoMode)
            _ = await (tapToPay, connect)
            #else
            await paymentsViewModel.prewarmConnectLinkIfNeeded(isDemoMode: authViewModel.isDemoMode)
            #endif
            await requestsViewModel.loadRequests(
                isDemoMode: authViewModel.isDemoMode,
                sessionStore: sessionStore
            )
        }
        .sheet(isPresented: $showPlanPicker) {
            PlanPickerSheet(currentPlan: authViewModel.tenantSubscriptionPlan, planEnded: true)
                .environmentObject(authViewModel)
        }
        .onReceive(NotificationCenter.default.publisher(for: .subscriptionDidChange)) { _ in
            Task {
                await paymentsViewModel.loadData(
                    isDemoMode: authViewModel.isDemoMode,
                    sessionStore: sessionStore
                )
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .stripeConnectShouldRefresh)) { _ in
            Task {
                paymentsViewModel.invalidateConnectLinkPrefetch()
                await paymentsViewModel.refreshStripeConnectStatus(isDemoMode: authViewModel.isDemoMode)
                #if TAP_TO_PAY_ENABLED
                async let tapToPay: () = paymentsViewModel.prewarmTapToPayOnLaunch(isDemoMode: authViewModel.isDemoMode)
                async let connect: () = paymentsViewModel.prewarmConnectLinkIfNeeded(isDemoMode: authViewModel.isDemoMode)
                _ = await (tapToPay, connect)
                #else
                await paymentsViewModel.prewarmConnectLinkIfNeeded(isDemoMode: authViewModel.isDemoMode)
                #endif
            }
        }
        #if TAP_TO_PAY_ENABLED
        .sheet(isPresented: $showTapToPaySheet) {
            TapToPaySheet(viewModel: paymentsViewModel, drawerState: drawerState) {
                showTapToPaySheet = false
            }
        }
        .sheet(isPresented: $showTapToPayEducation) {
            TapToPayMerchantEducationView {
                paymentsViewModel.finishMerchantEducation()
                showTapToPayEducation = false
            }
        }
        .alert("Tap to Pay on iPhone", isPresented: Binding(
            get: { tapToPayAlertMessage != nil },
            set: { if !$0 { tapToPayAlertMessage = nil } }
        )) {
            Button("OK", role: .cancel) { tapToPayAlertMessage = nil }
        } message: {
            Text(tapToPayAlertMessage ?? "")
        }
        .sheet(
            isPresented: Binding(
                get: { paymentsViewModel.showTapToPayHeroBanner },
                set: { if !$0 { paymentsViewModel.dismissHeroBanner() } }
            ),
            onDismiss: {
                guard launchTapToPayAfterHeroDismissal else { return }
                launchTapToPayAfterHeroDismissal = false
                handleTakePaymentTapped()
            }
        ) {
            TapToPayHeroBannerView(
                onGetStarted: {
                    launchTapToPayAfterHeroDismissal = true
                    paymentsViewModel.dismissHeroBanner()
                },
                onDismiss: {
                    paymentsViewModel.dismissHeroBanner()
                }
            )
        }
        #endif
        .sheet(item: $selectedBookingRequest, onDismiss: {
            Task { await reloadAfterRequestDetail() }
        }) { booking in
            BookingRequestDetailView(
                request: booking,
                viewModel: requestsViewModel,
                drawerState: drawerState,
                teamAccess: authViewModel.teamAccess
            )
            .environmentObject(sessionStore)
        }
        .sheet(item: $selectedRequest) { request in
            RequestDetailView(request: request, viewModel: requestsViewModel, drawerState: drawerState)
        }
        .sheet(item: $profileClient) { client in
            NavigationStack {
                ClientProfileView(
                    client: client,
                    clientsViewModel: clientsViewModel,
                    drawerState: drawerState
                )
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { profileClient = nil }
                    }
                }
            }
            .environmentObject(authViewModel)
            .environmentObject(sessionStore)
        }
        .onAppear {
            requestsViewModel.sessionStore = sessionStore
        }
        .task {
            await clientsViewModel.loadClients(
                isDemoMode: authViewModel.isDemoMode,
                sessionStore: sessionStore
            )
        }
    }

    private func reloadAfterRequestDetail() async {
        sessionStore.invalidateBookings()
        await sessionStore.loadNewBookingsIfNeeded(force: true, isDemoMode: authViewModel.isDemoMode)
        await viewModel.refresh(
            sessionStore: sessionStore,
            isDemoMode: authViewModel.isDemoMode,
            teamAccess: authViewModel.teamAccess,
            currentUserUid: authViewModel.currentUserUid
        )
        await requestsViewModel.refreshRequests(
            isDemoMode: authViewModel.isDemoMode,
            sessionStore: sessionStore
        )
    }

    private func handleTakePaymentTapped() {
        #if TAP_TO_PAY_ENABLED
        Task {
            let result = await paymentsViewModel.launchTapToPayFlow(isDemoMode: authViewModel.isDemoMode)
            switch result {
            case .showMerchantEducation:
                await presentTapToPayMerchantEducationAndContinue()
            default:
                paymentsViewModel.applyTapToPayLaunchResult(
                    result,
                    isDemoMode: authViewModel.isDemoMode,
                    showCheckout: { showTapToPaySheet = true },
                    showAlert: { message in
                        if message == Constants.App.paidFeatureUpgradeMessage {
                            showPaidFeatureUpgrade = true
                        } else {
                            tapToPayAlertMessage = message
                        }
                    },
                    showEducation: { showTapToPayEducation = true }
                )
            }
        }
        #else
        drawerState.selectedSection = .payments
        drawerState.isOpen = false
        #endif
    }

    #if TAP_TO_PAY_ENABLED
    private func presentTapToPayMerchantEducationAndContinue() async {
        await TapToPayMerchantEducationFlow.run(
            showFallbackSheet: { showTapToPayEducation = true },
            onFinished: {
                paymentsViewModel.finishMerchantEducation()
            }
        )
    }
    #endif

    /// Bookings this person can see, for the Balances due card: recent bookings plus every booking in the
    /// card's date window (30 days back to 120 ahead), so ones created long ago aren't missed.
    private var balanceBookings: [BookingRequest] {
        let uid: String? = Auth.auth().currentUser?.uid
        var seen = Set<String>()
        var merged: [BookingRequest] = []
        for b in balanceWindowBookings + sessionStore.bookingRequests {
            let key = b.documentId ?? b.id
            if seen.insert(key).inserted { merged.append(b) }
        }
        return merged.scopedForTeamAccess(
            authViewModel.teamAccess,
            currentUserUid: uid,
            roster: sessionStore.teamMembers
        )
    }

    private func loadBalanceWindow() async {
        guard let tid = sessionStore.tenantId else { return }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let from = cal.date(byAdding: .day, value: -30, to: today) ?? today
        let until = cal.date(byAdding: .day, value: 120, to: today) ?? today
        if let list = try? await FirebaseService().fetchTenantBookingRequests(tenantId: tid, startsFrom: from, startsBefore: until) {
            balanceWindowBookings = list
        }
    }

    private var isCharterShop: Bool {
        let plan = (sessionStore.tenant?["subscriptionPlan"] as? String) ?? ""
        return plan.lowercased() == "charter"
    }

    private var seesWholeShop: Bool {
        authViewModel.teamAccess.isOwner || authViewModel.teamAccess.canViewAllBookings
    }

    private var canSeeMoney: Bool {
        let access = authViewModel.teamAccess
        return access.isOwner || (access.accessRole == .manager && access.permissions.viewEarningsReports)
    }

    /// Whole-shop history cards are only for people who can see every booking.
    private var availableHomeCards: [HomeCard] {
        HomeCard.allCases.filter { card in
            if card.usesInsights { return seesWholeShop && viewModel.useTenantData }
            if card == .balances { return viewModel.useTenantData }
            return true
        }
    }

    private var needsInsights: Bool {
        homeCards.contains { $0.usesInsights && availableHomeCards.contains($0) }
    }

    private func loadHomeInsights() async {
        guard needsInsights else { return }
        await insightsViewModel.loadData(isDemoMode: authViewModel.isDemoMode, sessionStore: sessionStore)
        var names: [String: String] = [:]
        for m in sessionStore.teamMembers { names[m.uid] = m.displayName }
        let team = sessionStore.teamMembers.count > 1
        insightsViewModel.recomputeSnapshot(
            tenant: sessionStore.tenant,
            staffCount: team ? sessionStore.teamMembers.count : 1,
            memberNames: names,
            teamMode: team,
            canSeeMoney: canSeeMoney
        )
    }

    @ViewBuilder
    private func homeCard(_ card: HomeCard) -> some View {
        switch card {
        case .revenue:
            DashboardRevenueChartCard(
                points: viewModel.weeklyRevenue,
                thisWeek: viewModel.revenueThisWeek,
                weekOverWeekPct: viewModel.revenueWeekOverWeekPct,
                thisMonth: viewModel.revenueThisMonth,
                monthOverMonthPct: viewModel.revenueMonthOverMonthPct,
                avgPerWeek: viewModel.revenueAvgPerWeek,
                showsConnectPrompt: viewModel.useTenantData && !paymentsViewModel.stripeConnected && !viewModel.hasRecordedPayments
            )
            .padding(.horizontal)
        case .balances:
            BalancesDueCard(
                bookings: balanceBookings,
                isCharter: isCharterShop,
                onOpen: { openBookingRequest($0) }
            )
            .padding(.horizontal)
        case .recent:
            recentRequestsCard
        case .today:
            HomeBookingListCard(kind: .today, bookings: balanceBookings, onOpen: { openBookingRequest($0) })
                .padding(.horizontal)
        case .depositsWaiting:
            HomeBookingListCard(kind: .depositsWaiting, bookings: balanceBookings, onOpen: { openBookingRequest($0) })
                .padding(.horizontal)
        case .ahead, .busiest, .winBack:
            HomeInsightsCard(
                card: card,
                snapshot: insightsViewModel.snapshot,
                isLoading: insightsViewModel.isLoading,
                showMoney: canSeeMoney,
                isCharter: isCharterShop,
                onText: { w in
                    drawerState.openExistingMessagesThread(phone: w.phone, clientName: w.name, bookingRequestId: nil)
                }
            )
            .padding(.horizontal)
        }
    }

    private var recentRequestsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Recent requests")
                    .font(.headline)
                    .foregroundStyle(AppDesign.textPrimary)
                Spacer()
                Button("View all") {
                    drawerState.selectedSection = .requests
                    drawerState.isOpen = false
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(AppDesign.linkAccent)
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)

            if viewModel.isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            } else if viewModel.useTenantData {
                if viewModel.recentBookingRequests.isEmpty {
                    Text("No requests yet")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                } else {
                    VStack(spacing: 0) {
                        ForEach(viewModel.recentBookingRequests.prefix(5)) { br in
                            DashboardBookingRequestRow(
                                request: br,
                                onOpenProfile: { openClientProfile(for: br) },
                                onOpenRequest: { openBookingRequest(br) }
                            )
                        }
                    }
                    .padding(.horizontal, 12)
                }
            } else {
                ForEach(viewModel.recentRequests.prefix(5)) { request in
                    Button {
                        selectedRequest = request
                    } label: {
                        DashboardRequestRow(request: request)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
            }
        }
        .padding(.bottom, 16)
        .appCard()
        .padding(.horizontal)
    }

    private func openBookingRequest(_ booking: BookingRequest) {
        markBookingRequestReadLocally(booking)
        selectedBookingRequest = booking
        Task {
            await requestsViewModel.markBookingRequestAsReadIfNeeded(booking)
        }
    }

    private func openClientProfile(for booking: BookingRequest) {
        profileClient = clientsViewModel.resolveClient(
            name: booking.customerName ?? "Unknown",
            phone: booking.customerPhone ?? ""
        )
    }

    private func markBookingRequestReadLocally(_ booking: BookingRequest) {
        guard booking.readAt == nil,
              let requestId = booking.documentId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !requestId.isEmpty else { return }
        let readAt = Date()
        sessionStore.markBookingRequestReadLocally(requestId: requestId, readAt: readAt)
        if let index = requestsViewModel.bookingRequests.firstIndex(where: { $0.documentId == requestId }) {
            requestsViewModel.bookingRequests[index].readAt = readAt
        }
    }
}

struct DashboardBookingRequestRow: View {
    let request: BookingRequest
    var onOpenProfile: (() -> Void)? = nil
    var onOpenRequest: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 12) {
            Button {
                onOpenProfile?()
            } label: {
                HStack(spacing: 12) {
                    Circle()
                        .fill(AppDesign.brandDark.opacity(0.85))
                        .frame(width: 40, height: 40)
                        .overlay(
                            Text((request.customerName ?? "?").prefix(2).uppercased())
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.white)
                        )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(request.customerName ?? "Unknown")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppDesign.textPrimary)
                        Text("\(request.serviceName ?? request.serviceSlug ?? "-") · \(request.createdAt?.formatted(.dateTime.month(.abbreviated).day()) ?? "-")")
                            .font(.caption)
                            .foregroundStyle(AppDesign.textSecondary)
                    }
                }
            }
            .buttonStyle(.plain)

            Spacer(minLength: 8)

            Button {
                onOpenRequest?()
            } label: {
                AppStatusPill(text: statusLabel, soft: true)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            onOpenRequest?()
        }
    }

    private var statusLabel: String {
        BookingRequestStatus.displayLabel(request.status)
    }
}

struct DashboardRequestRow: View {
    let request: Request

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(AppDesign.brandDark.opacity(0.85))
                .frame(width: 40, height: 40)
                .overlay(
                    Text(request.customerName.prefix(2).uppercased())
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.white)
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(request.customerName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppDesign.textPrimary)
                Text("\(request.service.rawValue) · \(request.submittedAt, style: .date)")
                    .font(.caption)
                    .foregroundStyle(AppDesign.textSecondary)
            }
            Spacer()
            AppStatusPill(text: request.status.rawValue.capitalized, soft: true)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
    }
}
