//
//  PaymentsView.swift
//
//  Accept payments and manage earnings. Stripe Connect integration.
//

import SwiftUI

struct PaymentsView: View {
    @EnvironmentObject var authViewModel: AuthViewModel
    @EnvironmentObject var sessionStore: TenantSessionStore
    @EnvironmentObject var appTour: AppTourCoordinator
    @EnvironmentObject var stripeConnectLaunch: StripeConnectLaunchCoordinator
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var viewModel = PaymentsViewModel()
    @State private var showDepositLinkSheet = false
    @State private var showManualPaymentSheet = false
    #if TAP_TO_PAY_ENABLED
    @State private var showTapToPaySheet = false
    @State private var showTapToPayEducation = false
    @State private var tapToPayAlertMessage: String?
    @State private var launchTapToPayAfterHeroDismissal = false
    #endif
    @State private var showWithdrawSheet = false
    @State private var showAllTransactions = false
    @State private var namingTransaction: PaymentTransaction?
    @State private var transactionFilter: PaymentsTransactionFilter = .all
    @State private var balanceDetailsExpanded = false
    var drawerState: DrawerState
    let sectionTitle: String

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if viewModel.hasLoadedStripeStatus && viewModel.needsStripeConnect {
                        StripeConnectBanner(
                            viewModel: viewModel,
                            isDemoMode: authViewModel.isDemoMode,
                            stripeConnectLaunch: stripeConnectLaunch
                        )
                    } else if let err = viewModel.errorMessage {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(.red)
                            .padding(.horizontal)
                    }

                    if viewModel.hasLoadedStripeStatus && viewModel.stripeConnected && viewModel.canTakePayments {
                        paymentsBalanceHero
                    }

                    if viewModel.canTakePayments {
                        acceptPaymentsSection
                    }

                    paymentsRecentTransactions
                }
                .padding(.vertical, 16)
            }
            .appScreenBackground()
            .appNavigationChrome()
            .navigationTitle(sectionTitle)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: { drawerState.isOpen = true }) {
                        Image(systemName: "line.3.horizontal")
                            .foregroundStyle(AppDesign.textPrimary)
                    }
                }
                #if TAP_TO_PAY_ENABLED
                if viewModel.canTakePayments {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        NavigationLink {
                            PaymentsSettingsView(viewModel: viewModel)
                        } label: {
                            Image(systemName: "gearshape")
                                .foregroundStyle(AppDesign.textPrimary)
                        }
                    }
                }
                #endif
            }
            .refreshable {
                async let refresh: () = viewModel.refresh(isDemoMode: authViewModel.isDemoMode)
                async let connect: () = viewModel.prewarmConnectLinkIfNeeded(isDemoMode: authViewModel.isDemoMode)
                _ = await (refresh, connect)
            }
            .task {
                await viewModel.loadData(
                    isDemoMode: authViewModel.isDemoMode,
                    sessionStore: sessionStore
                )
                #if TAP_TO_PAY_ENABLED
                async let tapToPay: () = viewModel.prewarmTapToPayOnLaunch(isDemoMode: authViewModel.isDemoMode)
                async let connect: () = viewModel.prewarmConnectLinkIfNeeded(isDemoMode: authViewModel.isDemoMode)
                _ = await (tapToPay, connect)
                #else
                await viewModel.prewarmConnectLinkIfNeeded(isDemoMode: authViewModel.isDemoMode)
                #endif
            }
            .onReceive(NotificationCenter.default.publisher(for: .stripeConnectShouldRefresh)) { _ in
                Task { await viewModel.refreshStripeConnectStatus(isDemoMode: authViewModel.isDemoMode) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .inAppSafariBillingDismissed)) { _ in
                Task { await viewModel.refresh(isDemoMode: authViewModel.isDemoMode) }
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                Task { await viewModel.refresh(isDemoMode: authViewModel.isDemoMode) }
            }
            .sheet(isPresented: $showDepositLinkSheet, onDismiss: { viewModel.depositLinkUrl = nil }) {
                DepositLinkSheet(viewModel: viewModel, drawerState: drawerState) {
                    showDepositLinkSheet = false
                }
            }
            .sheet(isPresented: $showManualPaymentSheet) {
                ManualPaymentSheet(viewModel: viewModel, drawerState: drawerState) {
                    showManualPaymentSheet = false
                }
            }
            #if TAP_TO_PAY_ENABLED
            .sheet(isPresented: $showTapToPaySheet) {
                TapToPaySheet(viewModel: viewModel, drawerState: drawerState) {
                    showTapToPaySheet = false
                }
            }
            .sheet(isPresented: $showTapToPayEducation) {
                TapToPayMerchantEducationView {
                    viewModel.finishMerchantEducation()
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
            #endif
            .sheet(isPresented: $showWithdrawSheet) {
                WithdrawSheet(viewModel: viewModel) {
                    showWithdrawSheet = false
                }
            }
            .sheet(item: $viewModel.selectedTransaction) { transaction in
                PaymentTransactionDetailSheet(
                    transaction: transaction,
                    viewModel: viewModel,
                    drawerState: drawerState
                )
            }
            .sheet(isPresented: $showAllTransactions) {
                PaymentsAllTransactionsSheet(viewModel: viewModel)
            }
            .sheet(item: $namingTransaction) { txn in
                PaymentNameSheet(transaction: txn, viewModel: viewModel)
            }
            #if TAP_TO_PAY_ENABLED
            .overlay {
                if viewModel.isLaunchingTapToPay {
                    TapToPayLaunchOverlay(message: viewModel.tapToPayLaunchOverlayMessage)
                }
            }
            .sheet(
                isPresented: Binding(
                    get: { viewModel.showTapToPayHeroBanner },
                    set: { if !$0 { viewModel.dismissHeroBanner() } }
                ),
                onDismiss: {
                    guard launchTapToPayAfterHeroDismissal else { return }
                    launchTapToPayAfterHeroDismissal = false
                    handleTapToPayTapped()
                }
            ) {
                TapToPayHeroBannerView(
                    onGetStarted: {
                        launchTapToPayAfterHeroDismissal = true
                        viewModel.dismissHeroBanner()
                    },
                    onDismiss: {
                        viewModel.dismissHeroBanner()
                    }
                )
            }
            #endif
        }
    }

    #if TAP_TO_PAY_ENABLED
    private var tapToPayCardSubtitle: String {
        if !viewModel.stripeConnected {
            return viewModel.usesOwnPayments
                ? "Connect your Stripe account to enable in-person payments"
                : "Set up Stripe to enable in-person payments"
        }
        return TapToPayBranding.featureSubtitle

    }

    private func handleTapToPayTapped() {
        Task {
            let result = await viewModel.launchTapToPayFlow(isDemoMode: authViewModel.isDemoMode)
            switch result {
            case .showMerchantEducation:
                await presentTapToPayMerchantEducationAndContinue()
            default:
                viewModel.applyTapToPayLaunchResult(
                    result,
                    isDemoMode: authViewModel.isDemoMode,
                    showCheckout: { showTapToPaySheet = true },
                    showAlert: { message in
                        tapToPayAlertMessage = message
                    },
                    showEducation: { showTapToPayEducation = true }
                )
            }
        }
    }

    private func presentTapToPayMerchantEducationAndContinue() async {
        await TapToPayMerchantEducationFlow.run(
            showFallbackSheet: { showTapToPayEducation = true },
            onFinished: {
                viewModel.finishMerchantEducation()
            }
        )
    }
    #endif

    private var paymentsBalanceHero: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Total balance")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.white.opacity(0.65))
                    Text(PaymentsViewModel.formatUSD(viewModel.totalBalance))
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    if authViewModel.isDemoMode {
                        Text("Demo — not real money")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppDesign.statusPending.opacity(0.9))
                    }
                    Text("Available to pay out \(PaymentsViewModel.formatUSD(viewModel.readyToWithdrawDisplay)) · Available soon \(PaymentsViewModel.formatUSD(viewModel.settlingDisplay))")
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        balanceDetailsExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("View details")
                            .font(.subheadline.weight(.medium))
                        Image(systemName: balanceDetailsExpanded ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(Color.white.opacity(0.85))
                }
                .buttonStyle(.plain)
            }

            if balanceDetailsExpanded {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 0) {
                        balanceStatItem(
                            title: "Available to pay out",
                            value: PaymentsViewModel.formatUSD(viewModel.readyToWithdrawDisplay),
                            valueColor: .white
                        )
                        balanceStatItem(
                            title: "Available soon",
                            value: PaymentsViewModel.formatUSD(viewModel.settlingDisplay),
                            valueColor: .white
                        )
                        balanceStatItem(
                            title: "Total balance",
                            value: PaymentsViewModel.formatUSD(viewModel.totalBalance),
                            valueColor: .white
                        )
                        balanceStatItem(
                            title: "This month",
                            value: "+\(PaymentsViewModel.formatUSD(viewModel.monthEarnings))",
                            valueColor: AppDesign.accentGreen
                        )
                    }

                    Button {
                        showWithdrawSheet = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "building.columns.fill")
                            Text("Withdraw to bank")
                                .font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(AppDesign.brandCream)
                        .foregroundStyle(AppDesign.brandDark)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(!viewModel.canWithdrawToBank)
                    .opacity(viewModel.canWithdrawToBank ? 1 : 0.55)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(AppDesign.brandDark)
        )
        .padding(.horizontal)
    }

    private func balanceStatItem(title: String, value: String, valueColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(Color.white.opacity(0.55))
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var acceptPaymentsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Accept payments")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppDesign.textSecondary)
                .padding(.horizontal)

            #if TAP_TO_PAY_ENABLED
            TapToPayOniPhoneButton(
                subtitle: tapToPayCardSubtitle,
                showsActivity: viewModel.isLaunchingTapToPay
                    || viewModel.isEnsuringTapToPayLocation
                    || viewModel.isEnsuringTapToPayTerms,
                action: { handleTapToPayTapped() }
            )
            .padding(.horizontal)
            #endif

            HStack(alignment: .top, spacing: 12) {
                PaymentAcceptOptionCard(
                    icon: "creditcard.fill",
                    iconFill: AppDesign.brandWarm,
                    title: "Manual payment",
                    subtitle: viewModel.stripeConnected
                        ? "Enter card details"
                        : "Set up Stripe to accept card payments"
                ) {
                    handleManualOrDepositTapped(open: { showManualPaymentSheet = true })
                }

                PaymentAcceptOptionCard(
                    icon: "link",
                    iconFill: AppDesign.accentGreen,
                    title: "Deposit link",
                    subtitle: viewModel.stripeConnected
                        ? "Request a deposit via text"
                        : "Set up Stripe to send deposit links"
                ) {
                    handleManualOrDepositTapped(open: { showDepositLinkSheet = true })
                }
            }
            .padding(.horizontal)
        }
    }

    /// Opens Manual/Deposit when Connect is ready; otherwise starts Stripe setup (same path as Activity checklist).
    private func handleManualOrDepositTapped(open: @escaping () -> Void) {
        if viewModel.stripeConnected {
            open()
            return
        }
        if viewModel.stripeHasAccount && viewModel.stripeDetailsSubmitted && !viewModel.stripeConnected {
            #if TAP_TO_PAY_ENABLED
            tapToPayAlertMessage = viewModel.stripePaymentsBlockedMessage
            #else
            viewModel.errorMessage = viewModel.stripePaymentsBlockedMessage
            #endif
            return
        }
        Task {
            stripeConnectLaunch.prepareOpening()
            let outcome = await stripeConnectLaunch.openConnect(
                from: viewModel,
                isDemoMode: authViewModel.isDemoMode
            )
            switch outcome {
            case .alreadyConnected:
                open()
            case .pendingReview:
                #if TAP_TO_PAY_ENABLED
                tapToPayAlertMessage = viewModel.stripePaymentsBlockedMessage
                #else
                viewModel.errorMessage = viewModel.stripePaymentsBlockedMessage
                #endif
            case .openedInSafari, .noAction:
                break
            }
        }
    }

    private var paymentsRecentTransactions: some View {
        let filtered = viewModel.filteredDisplayTransactions(for: transactionFilter)
        let recent = viewModel.recentDisplayTransactions(for: transactionFilter)

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Recent transactions")
                    .font(.title3.weight(.bold))
                Spacer()
                if viewModel.displayTransactions.count > 5 {
                    Button("See all") { showAllTransactions = true }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AppDesign.brandWarm)
                }
            }
            .padding(.horizontal)

            AppFilterChipBar(
                filters: PaymentsTransactionFilter.allCases.map { ($0, $0.title) },
                selection: $transactionFilter
            )

            if viewModel.isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(24)
                    .appCard()
                    .padding(.horizontal)
            } else if filtered.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: transactionFilter == .payouts ? "building.columns" : "clock.arrow.circlepath")
                        .font(.largeTitle)
                        .foregroundColor(.secondary)
                    Text(recentEmptyTitle)
                        .font(.subheadline.weight(.medium))
                    Text(recentEmptySubtitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(32)
                .appCard()
                .padding(.horizontal)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(recent.enumerated()), id: \.element.id) { index, txn in
                        PaymentTransactionRow(transaction: txn, onTap: {
                            viewModel.selectedTransaction = txn
                        }, onAddName: {
                            namingTransaction = txn
                        })
                        if index < recent.count - 1 {
                            Divider().padding(.leading, 68)
                        }
                    }
                }
                .appCard()
                .padding(.horizontal)
            }
        }
        .appTourAnchor(.paymentsHistory, isActive: appTour.isStepActive(.paymentsHistory))
    }

    private var recentEmptyTitle: String {
        switch transactionFilter {
        case .all: return "No transactions yet"
        case .payments: return "No payments yet"
        case .payouts: return "No payouts yet"
        }
    }

    private var recentEmptySubtitle: String {
        switch transactionFilter {
        case .all, .payments:
            return "When customers pay deposits or for services, they'll appear here"
        case .payouts:
            return "Withdrawals to your bank will appear here"
        }
    }
}

private struct StripeConnectBanner: View {
    @ObservedObject var viewModel: PaymentsViewModel
    let isDemoMode: Bool
    @ObservedObject var stripeConnectLaunch: StripeConnectLaunchCoordinator

    private var isPendingReview: Bool {
        viewModel.stripeHasAccount && viewModel.stripeDetailsSubmitted && !viewModel.stripeConnected
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: {
                Task {
                    if isPendingReview {
                        await viewModel.refreshStripeConnectStatus(isDemoMode: isDemoMode)
                    } else {
                        guard !viewModel.stripeConnected else { return }
                        if viewModel.stripeHasAccount && viewModel.stripeDetailsSubmitted {
                            return
                        }
                        stripeConnectLaunch.prepareOpening()
                        _ = await stripeConnectLaunch.openConnect(
                            from: viewModel,
                            isDemoMode: isDemoMode
                        )
                    }
                }
            }) {
                HStack(spacing: 12) {
                    Image(systemName: isPendingReview ? "clock.fill" : "link.circle.fill")
                        .font(.title2)
                        .foregroundColor(isPendingReview ? AppDesign.statusPending : AppDesign.brandWarm)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(viewModel.stripeConnectBannerTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.primary)
                        Text(viewModel.stripeStatusHint ?? "Deposits, tips, and service payments")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    if viewModel.isConnectingStripe {
                        ProgressView()
                            .scaleEffect(0.9)
                    } else {
                        Image(systemName: isPendingReview ? "arrow.clockwise" : "chevron.right")
                            .foregroundColor(.secondary)
                    }
                }
                .padding()
                .background((isPendingReview ? AppDesign.statusPending : AppDesign.brandWarm).opacity(0.08))
                .cornerRadius(12)
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke((isPendingReview ? AppDesign.statusPending : AppDesign.brandWarm).opacity(0.3), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isConnectingStripe || stripeConnectLaunch.isOpening)

            if let err = viewModel.errorMessage {
                Text(err)
                    .font(.caption)
                    .foregroundColor(.red)
            }
        }
        .padding(.horizontal)
        .onAppear {
            Task {
                await viewModel.prewarmConnectLinkIfNeeded(isDemoMode: isDemoMode)
            }
        }
    }
}

struct PaymentActionCard: View {
    let icon: String
    let iconColor: Color
    let title: String
    let subtitle: String
    let action: () -> Void
    var disabled: Bool = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(iconColor.opacity(0.2))
                    .frame(width: 48, height: 48)
                    .overlay(Image(systemName: icon).foregroundColor(iconColor))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    Text(subtitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .foregroundColor(.secondary)
            }
            .padding(16)
            .appCard()
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.6 : 1)
        .padding(.horizontal)
    }
}

private struct PaymentAcceptOptionCard: View {
    let icon: String
    let iconFill: Color
    let title: String
    let subtitle: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(iconFill)
                    .frame(width: 36, height: 36)
                    .overlay(
                        Image(systemName: icon)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppDesign.brandCream)
                    )
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppDesign.textPrimary)
                        .multilineTextAlignment(.leading)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(AppDesign.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 108, alignment: .topLeading)
            .padding(16)
            .background(AppDesign.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(AppDesign.chipBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

struct PaymentTransactionRow: View {
    let transaction: PaymentTransaction
    var onTap: () -> Void
    /// Shown as a dashed "+ Add name" tag when the payment has no name.
    var onAddName: (() -> Void)? = nil

    private var amountColor: Color {
        if transaction.isCredit { return AppDesign.accentGreen }
        return AppDesign.brandWarm
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 14) {
                Circle()
                    .fill(AppDesign.brandCream)
                    .frame(width: 44, height: 44)
                    .overlay {
                        if transaction.type == "refund" || (!transaction.isCredit && transaction.channelLabel == "Refund") {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(AppDesign.brandWarm)
                        } else {
                            Text(transaction.initials)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(AppDesign.brandWarm)
                        }
                    }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(transaction.displayTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppDesign.textPrimary)
                            .lineLimit(1)
                        if let name = transaction.nameLabel {
                            PaymentNameLabel(name: name)
                        } else if let onAddName, transaction.needsName {
                            PaymentAddNameTag(title: "+ Add name", action: onAddName)
                        }
                    }
                    Text(transaction.subtitleText)
                        .font(.caption)
                        .foregroundStyle(AppDesign.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text("\(transaction.isCredit ? "+" : "-")\(PaymentsViewModel.formatUSD(transaction.amount))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(amountColor)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .buttonStyle(.plain)
    }
}

/// The client's name as a filled label next to a payment's title.
struct PaymentNameLabel: View {
    let name: String
    var large = false

    var body: some View {
        Text(name)
            .font(large ? .subheadline.weight(.semibold) : .caption.weight(.medium))
            .foregroundStyle(AppDesign.brandWarm)
            .lineLimit(1)
            .padding(.horizontal, large ? 10 : 8)
            .padding(.vertical, large ? 4 : 2)
            .background(Capsule().fill(AppDesign.brandCream))
    }
}

/// Dashed capsule used for "+ Add name" on payment rows and "Change" on the payment details.
struct PaymentAddNameTag: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(AppDesign.brandWarm)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .overlay(
                    Capsule().strokeBorder(AppDesign.brandWarm.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.borderless)
        .fixedSize()
    }
}

struct PaymentsAllTransactionsSheet: View {
    @ObservedObject var viewModel: PaymentsViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var namingTransaction: PaymentTransaction?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(viewModel.displayTransactions.enumerated()), id: \.element.id) { index, txn in
                        PaymentTransactionRow(transaction: txn, onTap: {
                            viewModel.selectedTransaction = txn
                        }, onAddName: {
                            namingTransaction = txn
                        })
                        if index < viewModel.displayTransactions.count - 1 {
                            Divider().padding(.leading, 68)
                        }
                    }
                }
                .appCard()
                .padding(16)
            }
            .appScreenBackground()
            .navigationTitle("All transactions")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $namingTransaction) { txn in
                PaymentNameSheet(transaction: txn, viewModel: viewModel)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Manual Payment Sheet
/// One-tap amounts shown under the main button on the manual payment and deposit link sheets.
struct PaymentQuickAmountRow: View {
    @Binding var amountText: String

    private static let amounts: [(label: String, cents: Int)] = [
        ("$25", 2500),
        ("$50", 5000),
        ("$100", 10_000),
        ("$200", 20_000),
    ]

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Self.amounts, id: \.cents) { item in
                Button {
                    amountText = String(format: "%.2f", Double(item.cents) / 100)
                } label: {
                    Text(item.label)
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 22)
                }
                .buttonStyle(.bordered)
                .tint(AppDesign.brandWarm)
            }
        }
    }
}

struct ManualPaymentSheet: View {
    private enum Phase: Equatable {
        case amount
        case checkoutBranding
        case receipt
    }

    @ObservedObject var viewModel: PaymentsViewModel
    var drawerState: DrawerState
    var onDismiss: () -> Void
    @State private var amountText = ""
    @State private var localError: String?
    @State private var phase: Phase = .amount
    @State private var receiptDetail: PaymentReceiptDetail?
    @FocusState private var isAmountFocused: Bool
    @EnvironmentObject private var sessionStore: TenantSessionStore
    /// Tip screen first (when the shop asks for tips), then Stripe's card checkout.
    @State private var showTipPicker = false
    @State private var chosenTipCents = 0

    private var tipsOn: Bool { ShopTipSettings.enabled(sessionStore.tenant) }

    private var serviceAmountCents: Int {
        let value = Double(amountText.replacingOccurrences(of: ",", with: "")) ?? 0
        return Int(round(value * 100))
    }

    private var checkout: CardCheckoutBreakdown {
        viewModel.checkoutBreakdown(serviceCents: serviceAmountCents, channel: .online)
    }

    private var canOpen: Bool { serviceAmountCents >= 50 }

    private var primaryButtonTitle: String {
        tipsOn
            ? "Continue · \(CardCheckoutPricing.formatUSD(cents: checkout.totalCents))"
            : "Open checkout · \(CardCheckoutPricing.formatUSD(cents: checkout.totalCents))"
    }

    var body: some View {
        ZStack {
            if phase == .amount || phase == .checkoutBranding {
                amountEntryContent
            }

            if phase == .checkoutBranding {
                checkoutBrandingBackdrop
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(1)
            }

            if phase == .receipt, let receiptDetail {
                PaymentReceiptSheet(
                    detail: receiptDetail,
                    drawerState: drawerState,
                    onDismissAll: onDismiss,
                    onDone: {
                        if receiptDetail.isUnpaidAttempt {
                            self.receiptDetail = nil
                            withAnimation(.easeInOut(duration: 0.28)) {
                                phase = .amount
                            }
                        } else {
                            onDismiss()
                        }
                    },
                    onTryAgain: {
                        self.receiptDetail = nil
                        withAnimation(.easeInOut(duration: 0.28)) {
                            phase = .amount
                        }
                    }
                )
                .transition(.opacity)
                .zIndex(2)
            }
        }
        .animation(.easeOut(duration: 0.38), value: phase)
    }

    private var amountEntryContent: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Text("Enter amount")
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.textSecondary)

                TextField("0.00", text: $amountText)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)
                    .font(.title2.monospacedDigit())
                    .multilineTextAlignment(.center)
                    .focused($isAmountFocused)
                    .padding(.horizontal, 24)

                CardCheckoutBreakdownView(breakdown: checkout, alwaysShowFeeLines: true)
                    .padding(.horizontal, 24)

                if viewModel.isPreviewingInPersonTax {
                    HStack(spacing: 6) {
                        ProgressView().scaleEffect(0.8)
                        Text("Updating sales tax…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let localError, !localError.isEmpty {
                    Text(localError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }

                Button {
                    localError = nil
                    isAmountFocused = false
                    if tipsOn {
                        showTipPicker = true
                    } else {
                        Task { await openCheckout(tipCents: 0) }
                    }
                } label: {
                    Text(primaryButtonTitle)
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(canOpen ? AppDesign.brandDark : Color.gray)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .disabled(!canOpen || viewModel.isCreatingManualCheckoutLink || phase == .checkoutBranding)
                .padding(.horizontal, 24)

                PaymentQuickAmountRow(amountText: $amountText)
                    .padding(.horizontal, 24)

                Spacer(minLength: 0)
            }
            .padding(.top, 24)
            .navigationTitle("Manual payment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { onDismiss() }
                }
            }
            .fullScreenCover(isPresented: $showTipPicker) {
                TipPickerSheet(
                    serviceCents: serviceAmountCents,
                    baseTotalCents: checkout.totalCents,
                    feeCents: checkout.passThroughFeeCents,
                    taxCents: checkout.taxCents,
                    channel: .online,
                    percents: ShopTipSettings.percents(sessionStore.tenant),
                    onChoose: { tip in
                        showTipPicker = false
                        Task {
                            // Let the tip screen close before Stripe's card sheet opens.
                            try? await Task.sleep(nanoseconds: 350_000_000)
                            await openCheckout(tipCents: tip)
                        }
                    },
                    onCancel: { showTipPicker = false }
                )
            }
            .onAppear {
                localError = nil
                viewModel.errorMessage = nil
                Task { await viewModel.refreshInPersonTaxPreview(serviceCents: serviceAmountCents) }
            }
            .onChange(of: amountText) { _, _ in
                Task { await viewModel.refreshInPersonTaxPreview(serviceCents: serviceAmountCents) }
            }
        }
    }

    /// Clean white + crown behind Stripe PaymentSheet (manual only), with the breakdown (tip included)
    /// in the space above Stripe's sheet.
    private var checkoutBrandingBackdrop: some View {
        let shown = CardCheckoutPricing.withTip(checkout, tipCents: chosenTipCents)
        return ZStack(alignment: .top) {
            Color.white.ignoresSafeArea()
            VStack(spacing: 16) {
                Image("BookkingCrownMark")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 130, height: 130)
                    .accessibilityHidden(true)
                ManualCheckoutBreakdownCard(breakdown: shown)
                    .padding(.horizontal, 32)
            }
            .padding(.top, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .interactiveDismissDisabled(true)
    }

    private func openCheckout(tipCents: Int = 0) async {
        chosenTipCents = tipCents
        localError = nil
        isAmountFocused = false
        withAnimation(.easeOut(duration: 0.38)) {
            phase = .checkoutBranding
        }
        // Kick off Stripe as the white crown screen slides in from the top.
        await Task.yield()

        let result = await viewModel.chargeManualCheckoutInApp(serviceAmountCents: serviceAmountCents, tipCents: tipCents)
        switch result {
        case .success(let intent):
            presentReceipt(intent: intent)
        case .canceled:
            withAnimation(.easeInOut(duration: 0.28)) {
                phase = .amount
            }
        case .failed(let message):
            presentUnsuccessfulReceipt(message: message)
        }
    }

    private func presentReceipt(intent: ManualCheckoutPaymentIntent) {
        receiptDetail = PaymentReceiptDetail.fromTapToPay(
            checkout: intent.checkout,
            businessName: viewModel.effectiveTapToPayDisplayName,
            customerName: nil,
            note: nil,
            paymentIntentId: intent.paymentIntentId,
            includesSignature: false,
            paymentMethodLabel: intent.paymentMethodLabel
        )
        withAnimation(.easeOut(duration: 0.25)) {
            phase = .receipt
        }
    }

    private func presentUnsuccessfulReceipt(message: String) {
        let reason: PaymentReceiptDocumentKind.UnpaidAttemptReason = {
            if message.localizedCaseInsensitiveContains("declin") {
                return .declined
            }
            if message.localizedCaseInsensitiveContains("timed out")
                || message.localizedCaseInsensitiveContains("time out") {
                return .timedOut
            }
            return .notCompleted
        }()
        receiptDetail = PaymentReceiptDetail.fromTapToPayUnsuccessful(
            // Show the tip that was attempted, too.
            checkout: CardCheckoutPricing.withTip(checkout, tipCents: chosenTipCents),
            businessName: viewModel.effectiveTapToPayDisplayName,
            customerName: nil,
            note: nil,
            reason: reason,
            detailMessage: message,
            paymentMethodLabel: "Manual payment"
        )
        withAnimation(.easeOut(duration: 0.25)) {
            phase = .receipt
        }
    }
}

/// Service · Fees · Tip · Total, shown above Stripe's card sheet on manual payments.
private struct ManualCheckoutBreakdownCard: View {
    let breakdown: CardCheckoutBreakdown
    @State private var shown = false

    private func row(_ label: String, _ cents: Int, bold: Bool = false) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(CardCheckoutPricing.formatUSD(cents: cents))
        }
        .font(bold ? .subheadline.weight(.bold) : .subheadline)
        .foregroundStyle(bold ? AppDesign.textPrimary : AppDesign.textSecondary)
    }

    var body: some View {
        VStack(spacing: 8) {
            row("Service", breakdown.serviceCents)
            if breakdown.taxCents > 0 { row("Sales tax", breakdown.taxCents) }
            if breakdown.passThroughFeeCents > 0 { row("Fees", breakdown.passThroughFeeCents) }
            if breakdown.tipCents > 0 { row("Tip", breakdown.tipCents) }
            Divider()
            row("Total", breakdown.totalCents, bold: true)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(AppDesign.chipBorder, lineWidth: 1))
        .opacity(shown ? 1 : 0)
        .offset(y: shown ? 0 : 24)
        .onAppear { withAnimation(.spring(response: 0.5, dampingFraction: 0.85).delay(0.1)) { shown = true } }
    }
}

// MARK: - Deposit Link Sheet
struct DepositLinkSheet: View {
    @ObservedObject var viewModel: PaymentsViewModel
    var drawerState: DrawerState
    var onDismiss: () -> Void
    @EnvironmentObject private var sessionStore: TenantSessionStore
    @State private var amountText = ""
    @State private var clientChoice: DepositLinkClientChoice?
    @FocusState private var isAmountFocused: Bool
    @State private var depositLinkCopied = false

    private var serviceAmountCents: Int {
        let value = Double(amountText.replacingOccurrences(of: ",", with: "")) ?? 0
        return Int(round(value * 100))
    }

    private var checkout: CardCheckoutBreakdown {
        viewModel.checkoutBreakdown(serviceCents: serviceAmountCents, channel: .online)
    }

    private var canCreate: Bool { serviceAmountCents >= 50 }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 24) {
                    DepositLinkClientField(clients: sessionStore.customers, choice: $clientChoice)
                        .padding(.horizontal, 24)
                        .disabled(viewModel.depositLinkUrl != nil)
                        .task { await sessionStore.loadCustomersIfNeeded() }

                    Text("Enter deposit amount")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Text("Customers pay the deposit plus a processing fee at checkout. You receive the full deposit amount.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)

                    TextField("0.00", text: $amountText)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                        .font(.title2.monospacedDigit())
                        .multilineTextAlignment(.center)
                        .focused($isAmountFocused)
                        .padding(.horizontal, 24)

                    if canCreate {
                        CardCheckoutBreakdownView(breakdown: checkout)
                            .padding(.horizontal, 24)
                    }

                    if let err = viewModel.errorMessage {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(.red)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }

                    if let urlString = viewModel.depositLinkUrl, URL(string: urlString) != nil {
                        VStack(spacing: 16) {
                            Text("Link ready")
                                .font(.subheadline.weight(.semibold))
                            Text(urlString)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                                .padding(.horizontal)
                            HStack(spacing: 12) {
                                Button {
                                    sendInMessages(urlString: urlString)
                                } label: {
                                    Label("Send in Messages", systemImage: "message")
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                        .frame(maxWidth: .infinity, minHeight: 22)
                                }
                                .buttonStyle(.bordered)
                                .tint(AppDesign.brandWarm)
                                .frame(maxWidth: .infinity)
                                // Just the link, as plain text: a URL plus a message makes Messages send unreadable
                                // data, and text plus a link leaves an empty bubble. The preview says "Pay your deposit".
                                ShareLink(item: urlString) {
                                    Label("Share", systemImage: "square.and.arrow.up")
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, minHeight: 22)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(AppDesign.brandDark)
                                .frame(maxWidth: .infinity)
                            }
                            .padding(.horizontal, 24)
                            // One tap copies just the link as plain text (the share sheet's Copy and
                            // press-and-hold selection needed a second try).
                            Button {
                                copyDepositLink(urlString)
                            } label: {
                                Label(depositLinkCopied ? "Copied" : "Copy link",
                                      systemImage: depositLinkCopied ? "checkmark" : "doc.on.doc")
                                    .font(.subheadline.weight(.medium))
                                    .frame(maxWidth: .infinity, minHeight: 22)
                            }
                            .buttonStyle(.bordered)
                            .tint(AppDesign.brandWarm)
                            .padding(.horizontal, 24)
                        }
                        .padding(.vertical, 8)
                    } else {
                        Button(action: {
                            isAmountFocused = false
                            Task {
                                await viewModel.createDepositLink(
                                    serviceAmountCents: serviceAmountCents,
                                    customer: clientChoice?.payload,
                                    source: "ios-payments"
                                )
                                // A new client was just saved: show them in Clients and in the next search.
                                if case .newClient = clientChoice, viewModel.depositLinkUrl != nil {
                                    await sessionStore.loadCustomersIfNeeded(force: true)
                                }
                            }
                        }) {
                            HStack {
                                if viewModel.isCreatingDepositLink {
                                    ProgressView()
                                        .tint(.white)
                                } else {
                                    Text(checkout.hasPassThroughFees
                                        ? "Create link · \(CardCheckoutPricing.formatUSD(cents: checkout.totalCents))"
                                        : "Create link")
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(canCreate ? AppDesign.messageSentBackground : Color.gray)
                            .foregroundColor(.white)
                            .cornerRadius(12)
                        }
                        .disabled(!canCreate || viewModel.isCreatingDepositLink)
                        .padding(.horizontal, 24)

                        PaymentQuickAmountRow(amountText: $amountText)
                            .padding(.horizontal, 24)
                    }
                }
                .padding(.top, 20)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Deposit Link")
            .navigationBarTitleDisplayMode(.inline)
            .tint(AppDesign.brandWarm)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { onDismiss() }
                }
            }
            .onChange(of: viewModel.depositLinkUrl) { _, newValue in
                if newValue != nil {
                    isAmountFocused = false
                }
            }
        }
    }

    /// Same text for Share and Send in Messages, e.g. "Pay your $100.00 deposit: https://…".
    private func depositShareText(urlString: String) -> String {
        let amountLabel = CardCheckoutPricing.formatUSD(cents: serviceAmountCents)
        return "Pay your \(amountLabel) deposit: \(urlString)"
    }

    /// Plain URL only, so it pastes as a working link in Messages.
    private func copyDepositLink(_ urlString: String) {
        let pb = UIPasteboard.general
        pb.items = []
        pb.string = urlString
        depositLinkCopied = true
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await MainActor.run { depositLinkCopied = false }
        }
    }

    private func sendInMessages(urlString: String) {
        // With a client picked, open their thread; otherwise choose who to send it to.
        drawerState.openExistingMessagesThread(
            phone: clientChoice?.phone,
            body: depositShareText(urlString: urlString)
        )
        onDismiss()
    }
}

// MARK: - Withdraw Sheet
struct WithdrawSheet: View {
    @ObservedObject var viewModel: PaymentsViewModel
    var onDismiss: () -> Void
    @State private var amountText = ""
    @State private var payoutMethod: PayoutMethod = .standard

    private enum PayoutMethod: String, CaseIterable, Identifiable {
        case standard
        case instant
        var id: String { rawValue }
    }

    private var amountCents: Int {
        let value = Double(amountText.replacingOccurrences(of: ",", with: "")) ?? 0
        return Int(round(value * 100))
    }

    private var maxStandardCents: Int { Int(viewModel.readyToWithdrawDisplay * 100) }
    private var maxInstantCents: Int {
        Int(min(viewModel.instantAvailableBalance, viewModel.readyToWithdrawDisplay) * 100)
    }
    private var maxCents: Int {
        payoutMethod == .instant ? maxInstantCents : maxStandardCents
    }
    private var canWithdraw: Bool { amountCents >= 50 && amountCents <= maxCents }

    private var estimatedInstantFeeCents: Int {
        // ~1.5% Stripe + 0.3% platform ≈ 1.8%
        max(0, Int((Double(amountCents) * 0.018).rounded()))
    }

    private var activePaysToLabel: String? {
        if payoutMethod == .instant {
            return viewModel.instantPayoutDestinationLabel
                ?? viewModel.standardPayoutDestinationLabel
        }
        return viewModel.standardPayoutDestinationLabel
            ?? viewModel.instantPayoutDestinationLabel
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 20) {
                    Text("Available to pay out: \(formatCurrency(viewModel.readyToWithdrawDisplay))")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    if viewModel.settlingDisplay > 0 {
                        Text("Available soon \(formatCurrency(viewModel.settlingDisplay)) — not ready for payout yet.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 8)
                    }

                    if let paysTo = activePaysToLabel {
                        VStack(spacing: 4) {
                            Text("Pays to")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppDesign.textSecondary)
                            Text(paysTo)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppDesign.textPrimary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .padding(.horizontal, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(AppDesign.brandCream)
                        )
                    } else {
                        Text("Destination is your Stripe payout account. Manage bank details in Stripe.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    TextField("0", text: $amountText)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                        .font(.title2.monospacedDigit())
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)

                    Button(action: {
                        let dollars = Double(maxCents) / 100.0
                        amountText = String(format: "%.2f", dollars)
                    }) {
                        Text("Withdraw full balance")
                            .font(.subheadline)
                            .foregroundStyle(AppDesign.brandWarm)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Payout speed")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppDesign.textSecondary)

                        payoutMethodRow(
                            method: .standard,
                            title: "Standard",
                            subtitle: standardSubtitle,
                            enabled: maxStandardCents >= 50
                        )

                        payoutMethodRow(
                            method: .instant,
                            title: "Instant",
                            subtitle: instantSubtitle,
                            enabled: viewModel.canOfferInstantPayout && maxInstantCents >= 50
                        )
                    }
                    .padding(.horizontal, 4)

                    if payoutMethod == .instant, amountCents >= 50 {
                        Text("Est. fees ~\(formatCurrency(Double(estimatedInstantFeeCents) / 100)) (~1.5% Stripe + 0.3% platform). Funds typically arrive within ~30 minutes.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    if let err = viewModel.errorMessage {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(.red)
                            .multilineTextAlignment(.center)
                    }

                    Button(action: {
                        Task {
                            await viewModel.createPayout(
                                amountCents: amountCents,
                                method: payoutMethod.rawValue
                            )
                            if !viewModel.isCreatingPayout && viewModel.errorMessage == nil {
                                onDismiss()
                            }
                        }
                    }) {
                        HStack {
                            if viewModel.isCreatingPayout {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Text(payoutMethod == .instant ? "Withdraw instantly" : "Withdraw")
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(canWithdraw ? AppDesign.messageSentBackground : Color.gray)
                        .foregroundColor(.white)
                        .cornerRadius(12)
                    }
                    .disabled(!canWithdraw || viewModel.isCreatingPayout)
                }
                .padding(.horizontal, 24)
                .padding(.top, 24)
                .padding(.bottom, 32)
            }
            .navigationTitle("Withdraw")
            .navigationBarTitleDisplayMode(.inline)
            .tint(AppDesign.brandWarm)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { onDismiss() }
                }
            }
            .onAppear {
                Task {
                    await viewModel.refreshAvailableBalance()
                    if !viewModel.canOfferInstantPayout {
                        payoutMethod = .standard
                    }
                }
            }
            .onChange(of: payoutMethod) { _, _ in
                if amountCents > maxCents, maxCents >= 50 {
                    amountText = String(format: "%.2f", Double(maxCents) / 100.0)
                }
            }
        }
    }

    private var standardSubtitle: String {
        if let label = viewModel.standardPayoutDestinationLabel {
            return "Free · 1–2 business days · \(label)"
        }
        return "Free · usually 1–2 business days"
    }

    private var instantSubtitle: String {
        if viewModel.canOfferInstantPayout {
            let dest = viewModel.instantPayoutDestinationLabel
                ?? viewModel.standardPayoutDestinationLabel
            if let dest {
                return "Fees: ~1.5% Stripe + 0.3% · ~30 min · \(dest) · up to \(formatCurrency(viewModel.instantAvailableBalance))"
            }
            return "Fees: ~1.5% Stripe + 0.3% platform · usually ~30 minutes · up to \(formatCurrency(viewModel.instantAvailableBalance)) after fees"
        }
        if viewModel.instantAvailableBalance < 0.50 {
            return "Not available yet — funds must be Instant-eligible"
        }
        return "Not available — add an Instant-eligible debit or bank in Stripe"
    }

    private func payoutMethodRow(
        method: PayoutMethod,
        title: String,
        subtitle: String,
        enabled: Bool
    ) -> some View {
        Button {
            guard enabled else { return }
            payoutMethod = method
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: payoutMethod == method ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(enabled ? (payoutMethod == method ? AppDesign.brandWarm : AppDesign.textSecondary) : Color.gray.opacity(0.4))
                    .font(.title3)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(enabled ? AppDesign.textPrimary : AppDesign.textSecondary.opacity(0.6))
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(AppDesign.textSecondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AppDesign.brandCream)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        payoutMethod == method && enabled ? AppDesign.brandWarm.opacity(0.55) : Color.clear,
                        lineWidth: 1.5
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.65)
    }

    private func formatCurrency(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        return formatter.string(from: NSNumber(value: value)) ?? "$0.00"
    }
}

#if TAP_TO_PAY_ENABLED
struct TapToPayLaunchOverlay: View {
    let message: String
    @ObservedObject private var readerSession = TapToPayReaderSession.shared

    private var statusMessage: String {
        readerSession.statusMessage?.isEmpty == false
            ? readerSession.statusMessage!
            : message
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
            VStack(spacing: 14) {
                if let progress = readerSession.preparationProgress, progress < 1 {
                    ProgressView(value: progress)
                        .tint(.white)
                        .frame(width: 160)
                } else {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(1.05)
                }
                Text(statusMessage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .transition(.opacity)
    }
}
#endif
