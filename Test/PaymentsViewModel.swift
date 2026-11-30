//
//  PaymentsViewModel.swift
//
//  Manages payments, balance, and Stripe Connect for the business and team members.
//

import Foundation
import Combine
import UIKit
import FirebaseAuth
import FirebaseFunctions
import UserNotifications

struct PaymentTransaction: Identifiable, Hashable {
    let id: String
    let type: String // charge, payment, payout, refund, adjustment, studio_share, etc.
    let amount: Double
    let grossAmount: Double
    let feeAmount: Double
    let isCredit: Bool
    let customerName: String?
    let createdAt: Date?
    let status: String
    let reportingCategory: String?
    /// Stripe charge ID when available; used for receipt and refund.
    let chargeId: String?
    /// Stripe PaymentIntent ID when available; used to match cancel-booking refunds.
    let paymentIntentId: String?
    /// True when a cancel-booking refund is already queued or completed for this charge.
    let refundBlocked: Bool
    let refundBlockedReason: String?
    /// Team member who originated a studio-share split (owner credit / member debit).
    let attributedMemberName: String?
    let attributedMemberUid: String?
    /// Full customer charge for the underlying payment (studio-share rows).
    let sourcePaymentTotal: Double?
    /// Service amount before pass-through fees (studio-share rows).
    let sourcePaymentService: Double?
    /// Pass-through fee cents on the underlying payment (studio-share rows).
    let sourcePassThroughFee: Double?
    /// The client's name, when the payment recorded it (web checkouts).
    var clientName: String? = nil
    /// The Clients record the payment is tied to (set from a deposit link or Payments → Add name).
    var clientId: String? = nil
    /// What the payment was for, e.g. "Full-day charter deposit".
    var serviceLabel: String? = nil
    /// The service part of the payment, before add-ons and fees.
    var serviceAmount: Double? = nil
    /// Add-ons paid with it, e.g. "Bait, Gear", and their total.
    var addonsLabel: String? = nil
    var addonsAmount: Double? = nil

    /// Platform fee credits from partial/full refunds — not customer-facing activity.
    var isApplicationFeeRefundLine: Bool {
        let desc = (customerName ?? "").lowercased()
        if desc.contains("application fee refund") { return true }
        let category = (reportingCategory ?? "").lowercased()
        return type == "adjustment" && isCredit && category == "fee"
    }

    var showsInActivityFeed: Bool { !isApplicationFeeRefundLine }

    /// Notification center: client money that arrived without you standing there.
    /// Deposit + remote/card payment. Excludes Tap to Pay, payouts, studio share, refunds.
    var showsInNotificationActivity: Bool {
        guard showsInActivityFeed, isCredit else { return false }
        if isPayoutLine || isStudioShareLine { return false }
        switch channelLabel {
        case "Deposit", "Payment":
            return true
        default:
            return false
        }
    }

    var isStudioShareLine: Bool {
        if type == "studio_share" { return true }
        let desc = (customerName ?? "").lowercased()
        return desc.contains("studio share")
    }

    /// Bank / Instant withdraw from Stripe balance (not a customer charge).
    var isPayoutLine: Bool {
        type == "payout" || (reportingCategory ?? "").lowercased() == "payout"
    }

    /// Fee to show on payment detail — Stripe BT fee, else estimated pass-through on received amount.
    /// Payouts never invent card fees: Standard withdraw is free; Instant only shows Stripe-reported fees.
    var displayedProcessingFee: Double {
        if isPayoutLine {
            return feeAmount > 0 ? feeAmount : 0
        }
        if feeAmount > 0 { return feeAmount }
        if let sourcePassThroughFee, sourcePassThroughFee > 0 { return sourcePassThroughFee }
        let serviceCents: Int = {
            if let sourcePaymentService, sourcePaymentService > 0 {
                return Int(round(sourcePaymentService * 100))
            }
            return Int(round(amount * 100))
        }()
        guard serviceCents > 0 else { return 0 }
        return Double(CardCheckoutPricing.breakdown(serviceCents: serviceCents, channel: .online).passThroughFeeCents) / 100.0
    }

    /// True when fees were passed through to the customer (merchant BT fee is usually $0).
    /// Never for payouts — there is no client on a withdraw.
    var processingFeePaidByClient: Bool {
        if isPayoutLine { return false }
        return feeAmount <= 0 && displayedProcessingFee > 0
    }

    var displayTitle: String {
        if isStudioShareLine {
            return "Studio share"
        }
        if type == "refund" || isCustomerRefundLine {
            return "Refund"
        }
        var trimmed = (customerName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // The client's name is a label next to the title, so take it out of descriptions like "Sam Rivera · Half-day charter".
        if let name = nameLabel {
            if trimmed.caseInsensitiveCompare(name) == .orderedSame { trimmed = "" }
            let prefix = name + " · "
            if trimmed.lowercased().hasPrefix(prefix.lowercased()) { trimmed = String(trimmed.dropFirst(prefix.count)) }
        }
        if !trimmed.isEmpty, trimmed.lowercased() != "payment" { return trimmed }
        return channelLabel
    }

    /// The client's name, shown as a label next to the title (refunds carry the refunded payment's name).
    var nameLabel: String? {
        let name = (clientName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    private var isCustomerRefundLine: Bool {
        !isCredit && (type == "refund" || (customerName ?? "").lowercased().contains("refund"))
    }

    /// Pricing row for this charge. Tap to Pay uses the in-person rate; other charges use the card rate.
    var checkoutChannel: CardCheckoutChannel {
        channelLabel == "Tap to Pay on iPhone" ? .tapToPay : .online
    }

    var channelLabel: String {
        if isStudioShareLine { return "Studio share" }
        if type == "refund" || isCustomerRefundLine {
            return status == "pending" ? "Refund pending" : "Refund"
        }
        let desc = (customerName ?? "").lowercased()
        if desc.contains("deposit") { return "Deposit" }
        if desc.contains("tap to pay") || desc.contains("terminal") { return "Tap to Pay on iPhone" }
        switch type {
        case "charge", "payment": return "Payment"
        case "payout": return "Payout"
        case "studio_share": return "Studio share"
        default:
            if type == "adjustment" { return "Adjustment" }
            return type.capitalized
        }
    }

    /// e.g. "From Maya" on owner credits, "To studio" on member debits.
    var studioSharePartyLabel: String? {
        guard isStudioShareLine else { return nil }
        let name = (attributedMemberName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if isCredit {
            return name.isEmpty ? nil : "From \(name)"
        }
        return "To studio"
    }

    var subtitleText: String {
        let datePart: String = {
            guard let createdAt else { return "" }
            return Self.relativeDateString(for: createdAt)
        }()
        if let party = studioSharePartyLabel {
            if datePart.isEmpty { return party }
            return "\(party) · \(datePart)"
        }
        guard !datePart.isEmpty else { return channelLabel }
        return "\(channelLabel) · \(datePart)"
    }

    var initials: String {
        if isStudioShareLine, let name = attributedMemberName?
            .trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return Self.initials(from: name)
        }
        return Self.initials(from: nameLabel ?? displayTitle)
    }

    var isPaid: Bool { isCredit && status != "pending" }

    /// Client payments (not payouts, refunds, studio shares) can have a name added or changed.
    var canAddName: Bool {
        guard isCredit, !isPayoutLine, !isStudioShareLine, !isApplicationFeeRefundLine else { return false }
        if type == "refund" || isCustomerRefundLine { return false }
        if let chargeId, chargeId.hasPrefix("ch_") { return true }
        if let paymentIntentId, paymentIntentId.hasPrefix("pi_") { return true }
        return id.hasPrefix("txn_") || id.hasPrefix("demo_tx_")
    }

    /// No name to show: the title fell back to "Payment", "Deposit", "Tap to Pay on iPhone"…
    var needsName: Bool {
        guard canAddName, (clientName ?? "").isEmpty else { return false }
        if displayTitle == channelLabel { return true }
        let generic = ["tap to pay", "terminal", "deposit", "payment", "charge", "balance", "checkout", "pay link", "invoice"]
        let title = displayTitle.lowercased()
        return generic.contains { title.contains($0) }
    }

    var allowsManualRefund: Bool {
        if refundBlocked { return false }
        if type == "refund" || isCustomerRefundLine { return false }
        if status == "pending" { return false }
        if isStudioShareLine || isPayoutLine { return false }
        guard let chargeId, chargeId.hasPrefix("ch_") else { return false }
        return true
    }

    static func fromFirestoreDict(_ t: [String: Any]) -> PaymentTransaction? {
        guard let id = t["id"] as? String else { return nil }
        let typeStr = t["type"] as? String ?? "unknown"
        let netCents = (t["net"] as? NSNumber)?.intValue
            ?? (t["netCents"] as? NSNumber)?.intValue
        let grossCents = (t["amount"] as? NSNumber)?.intValue
            ?? (t["amountCents"] as? NSNumber)?.intValue
        let feeCents = (t["fee"] as? NSNumber)?.intValue
            ?? (t["feeCents"] as? NSNumber)?.intValue
            ?? 0
        let resolvedNet = netCents ?? grossCents ?? 0
        let isCredit = (t["isCredit"] as? Bool) ?? (resolvedNet > 0)
        let displayCents = abs(netCents ?? grossCents ?? 0)
        let amount = Double(displayCents) / 100
        let grossAmount = Double(abs(grossCents ?? displayCents)) / 100
        let feeAmount = Double(abs(feeCents)) / 100
        let description = t["description"] as? String
        let reportingCategory = (t["reportingCategory"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let created = (t["created"] as? NSNumber)?.intValue ?? 0
        let createdAt = created > 0 ? Date(timeIntervalSince1970: TimeInterval(created)) : nil
        let statusRaw = (t["status"] as? String)?.lowercased() ?? "completed"
        let chargeIdRaw = (t["chargeId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let sourceId = (t["sourceId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let chargeId: String? = {
            if let chargeIdRaw, chargeIdRaw.hasPrefix("ch_") { return chargeIdRaw }
            if let sourceId, sourceId.hasPrefix("ch_") { return sourceId }
            if typeStr == "charge", let sourceId, !sourceId.isEmpty { return sourceId }
            return nil
        }()
        let paymentIntentRaw = (t["paymentIntentId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let paymentIntentId: String? = {
            if let paymentIntentRaw, paymentIntentRaw.hasPrefix("pi_") { return paymentIntentRaw }
            if let sourceId, sourceId.hasPrefix("pi_") { return sourceId }
            return nil
        }()
        let refundBlocked = t["refundBlocked"] as? Bool ?? false
        let refundBlockedReason = (t["refundBlockedReason"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let attributedMemberName = (t["attributedMemberName"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let attributedMemberUid = (t["attributedMemberUid"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let sourceGross = (t["sourceGrossCents"] as? NSNumber)?.intValue
        let sourceService = (t["sourceServiceCents"] as? NSNumber)?.intValue
        let sourceSurcharge = (t["sourceSurchargeCents"] as? NSNumber)?.intValue
        return PaymentTransaction(
            id: id,
            type: typeStr,
            amount: amount,
            grossAmount: grossAmount,
            feeAmount: feeAmount,
            isCredit: isCredit,
            customerName: description,
            createdAt: createdAt,
            status: statusRaw,
            reportingCategory: reportingCategory?.isEmpty == false ? reportingCategory : nil,
            chargeId: chargeId,
            paymentIntentId: paymentIntentId,
            refundBlocked: refundBlocked,
            refundBlockedReason: refundBlockedReason?.isEmpty == false ? refundBlockedReason : nil,
            attributedMemberName: attributedMemberName?.isEmpty == false ? attributedMemberName : nil,
            attributedMemberUid: attributedMemberUid?.isEmpty == false ? attributedMemberUid : nil,
            sourcePaymentTotal: sourceGross.flatMap { $0 > 0 ? Double($0) / 100.0 : nil },
            sourcePaymentService: sourceService.flatMap { $0 > 0 ? Double($0) / 100.0 : nil },
            sourcePassThroughFee: sourceSurcharge.flatMap { $0 > 0 ? Double($0) / 100.0 : nil },
            clientName: Self.trimmedNonEmpty(t["clientName"]),
            clientId: Self.trimmedNonEmpty(t["clientId"]),
            serviceLabel: Self.trimmedNonEmpty(t["serviceLabel"]),
            serviceAmount: (t["serviceCents"] as? NSNumber).flatMap { $0.intValue > 0 ? Double($0.intValue) / 100 : nil },
            addonsLabel: Self.trimmedNonEmpty(t["addonsLabel"]),
            addonsAmount: (t["addonCents"] as? NSNumber).flatMap { $0.intValue > 0 ? Double($0.intValue) / 100 : nil }
        )
    }

    private static func trimmedNonEmpty(_ raw: Any?) -> String? {
        let text = (raw as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private static func relativeDateString(for date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return "Today, \(date.formatted(date: .omitted, time: .shortened))"
        }
        if calendar.isDateInYesterday(date) {
            return "Yesterday, \(date.formatted(date: .omitted, time: .shortened))"
        }
        return date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    private static func initials(from name: String) -> String {
        let parts = name.split(whereSeparator: { $0.isWhitespace || $0 == "·" || $0 == "-" })
            .map(String.init)
            .filter { !$0.isEmpty }
        if parts.isEmpty { return "?" }
        if parts.count == 1 {
            let word = parts[0]
            return String(word.prefix(2)).uppercased()
        }
        return parts.prefix(2).compactMap { $0.first.map(String.init) }.joined().uppercased()
    }
}

#if TAP_TO_PAY_ENABLED
struct TapToPayPaymentIntent {
    let clientSecret: String
    let paymentIntentId: String
    let checkout: CardCheckoutBreakdown
}
#endif

/// Shared Stripe Connect onboarding URL cache (Dashboard + setup checklist share one prewarm).
@MainActor
enum StripeConnectLinkCache {
    private static var prefetchedURL: URL?
    private static var prefetchedAt: Date?
    private static var inFlightPrefetch: Task<URL?, Never>?
    static let ttl: TimeInterval = 120

    static func cachedURL() -> URL? {
        guard let url = prefetchedURL,
              let fetchedAt = prefetchedAt,
              Date().timeIntervalSince(fetchedAt) < ttl else {
            return nil
        }
        return url
    }

    static func store(_ url: URL) {
        prefetchedURL = url
        prefetchedAt = Date()
    }

    static func invalidate() {
        prefetchedURL = nil
        prefetchedAt = nil
        inFlightPrefetch?.cancel()
        inFlightPrefetch = nil
    }

    static func prefetchIfNeeded(fetch: @escaping () async -> URL?) async -> URL? {
        if let cached = cachedURL() { return cached }
        if let inFlightPrefetch {
            return await inFlightPrefetch.value
        }
        let task = Task { await fetch() }
        inFlightPrefetch = task
        let url = await task.value
        inFlightPrefetch = nil
        return url
    }

    /// Returns a cached URL or waits for an in-flight prewarm (tap must not start a duplicate fetch).
    static func awaitReadyURL() async -> URL? {
        if let cached = cachedURL() { return cached }
        if let inFlightPrefetch {
            _ = await inFlightPrefetch.value
            return cachedURL()
        }
        return nil
    }
}

enum PaymentsTransactionFilter: String, CaseIterable, Hashable {
    case all
    case payments
    case payouts

    var title: String {
        switch self {
        case .all: return "All"
        case .payments: return "Payments"
        case .payouts: return "Payouts"
        }
    }
}

@MainActor
class PaymentsViewModel: ObservableObject {
    @Published var availableBalance: Double = 0
    @Published var pendingBalance: Double = 0
    /// Stripe Instant-eligible (USD), net of platform Instant pricing when returned by `getConnectBalance`.
    @Published var instantAvailableBalance: Double = 0
    /// True when Stripe reports Instant-eligible destination + enough instant_available.
    @Published var instantPayoutEligible: Bool = false
    /// PCI-safe default payout destination, e.g. "Chase ····1234".
    @Published var standardPayoutDestinationLabel: String?
    /// Instant-capable destination label when different / present.
    @Published var instantPayoutDestinationLabel: String?

    /// Stripe available + pending (matches Connect “Total balance”).
    var totalBalance: Double { availableBalance + pendingBalance }

    /// Amount shown as available to pay out — never negative (negative Stripe available is a ledger quirk).
    var readyToWithdrawDisplay: Double { max(0, availableBalance) }

    /// Available soon (Stripe pending). When available is negative, fold that adjustment in so Available + Soon ≈ Total.
    var settlingDisplay: Double {
        if availableBalance < 0 {
            return pendingBalance + availableBalance
        }
        return pendingBalance
    }

    /// True when enough available funds for a standard payout (Stripe min $0.50).
    var canWithdrawToBank: Bool { availableBalance >= 0.50 }

    /// True when Instant Payout can be offered in the withdraw sheet.
    var canOfferInstantPayout: Bool {
        instantPayoutEligible && instantAvailableBalance >= 0.50
    }
    /// True when Stripe Connect can accept charges (not just when an account id exists).
    @Published var stripeConnected: Bool = false
    /// Tenant has a saved Connect account id (setup was started or completed).
    @Published var stripeHasAccount: Bool = false
    @Published var stripeDetailsSubmitted: Bool = false
    /// Show Connect / complete-setup banner when onboarding isn't finished.
    @Published var needsStripeConnect: Bool = false
    /// False until the first Stripe Connect status fetch completes (avoids connect banner flash while loading).
    @Published var hasLoadedStripeStatus: Bool = false
    @Published var stripeStatusHint: String?
    @Published var tenantId: String?
    @Published var isTenantOwner = false
    @Published var canTakePayments = true
    @Published var usesOwnPayments = false
    @Published var isStudioPayroll = false
    @Published var paymentStripeScope = "tenant"
    @Published var subscriptionStatus = ""
    @Published var subscriptionPaid = false
    @Published var subscriptionTrialing = false
    @Published var isOpeningBillingWebsite = false
    @Published var isStartingSubscription = false
    @Published var isEnsuringTapToPayLocation = false
    @Published var isEnsuringTapToPayTerms = false
    @Published var tapToPayDisplayNameDraft: String = ""
    @Published var tapToPayDisplayNamePlaceholder: String = "Studio"
    @Published var canEditTapToPayDisplayName = false
    @Published var isSavingTapToPayDisplayName = false
    @Published var tapToPayDisplayNameSaveSuccess = false
    /// Bank/card statement text from Stripe Connect (`settings.payments.statement_descriptor`).
    @Published var statementDescriptorDraft: String = ""
    @Published var statementDescriptorPrefixDraft: String = ""
    @Published var canEditStatementDescriptor = false
    @Published var isSavingStatementDescriptor = false
    @Published var statementDescriptorSaveSuccess = false
    @Published var isLoading = false
    @Published var isConnectingStripe = false
    /// True from tap until Tap to Pay checkout, Safari, or alert finishes launching.
    @Published var isLaunchingTapToPay = false
    /// Apple req 3.2 / 6.2: full-screen Hero banner shown once to all eligible users.
    @Published var showTapToPayHeroBanner = false

    #if TAP_TO_PAY_ENABLED
    private static let tapToPayHeroBannerSeenKey = "tapToPayHeroBannerSeen"
    private static let tapToPayValuePropPushSentKey = "tapToPayValuePropPushSent"
    #endif
    @Published var errorMessage: String?
    @Published var transactions: [PaymentTransaction] = []
    @Published var depositLinkUrl: String?
    @Published var isCreatingDepositLink = false
    @Published var isCreatingManualCheckoutLink = false
    @Published var isCreatingPayout = false
    @Published var isRefunding = false
    @Published var shopTaxEnabled = false
    @Published var inPersonTaxEnabled = false
    @Published var isSavingShopTax = false
    @Published var isSavingInPersonTax = false
    /// Latest Stripe Tax preview for in-person / manual amount entry (cents).
    @Published var previewedInPersonTaxCents = 0
    @Published var isPreviewingInPersonTax = false
    @Published var isOpeningStripeDashboard = false
    @Published var selectedTransaction: PaymentTransaction?

    var monthEarnings: Double {
        let calendar = Calendar.current
        let now = Date()
        guard let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) else {
            return 0
        }
        return transactions
            .filter {
                $0.isCredit
                    && $0.showsInActivityFeed
                    && ($0.createdAt ?? .distantPast) >= monthStart
            }
            .reduce(0) { $0 + $1.amount }
    }

    var averageWeeklyEarnings: Double {
        let calendar = Calendar.current
        let now = Date()
        guard let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) else {
            return 0
        }
        let days = max(1, calendar.dateComponents([.day], from: monthStart, to: now).day ?? 1)
        let weeks = max(1.0, Double(days) / 7.0)
        return monthEarnings / weeks
    }

    var displayTransactions: [PaymentTransaction] {
        transactions.filter { $0.showsInActivityFeed }
    }

    var recentDisplayTransactions: [PaymentTransaction] {
        Array(displayTransactions.prefix(5))
    }

    func filteredDisplayTransactions(for filter: PaymentsTransactionFilter) -> [PaymentTransaction] {
        switch filter {
        case .all:
            return displayTransactions
        case .payments:
            return displayTransactions.filter { !$0.isPayoutLine }
        case .payouts:
            return displayTransactions.filter(\.isPayoutLine)
        }
    }

    func recentDisplayTransactions(for filter: PaymentsTransactionFilter) -> [PaymentTransaction] {
        Array(filteredDisplayTransactions(for: filter).prefix(5))
    }

    /// Kept for callers that only want inbound payments.
    var recentCreditTransactions: [PaymentTransaction] {
        Array(transactions.filter { $0.isCredit && $0.showsInActivityFeed }.prefix(5))
    }

    func canRefund(_ transaction: PaymentTransaction) -> Bool {
        guard transaction.allowsManualRefund else { return false }
        if hasPendingCancelRefund(matching: transaction) { return false }
        if hasIssuedRefund(matching: transaction) { return false }
        return true
    }

    func refundBlockReason(for transaction: PaymentTransaction) -> String? {
        if let reason = transaction.refundBlockedReason?.trimmingCharacters(in: .whitespacesAndNewlines),
           !reason.isEmpty {
            return reason
        }
        if hasPendingCancelRefund(matching: transaction) {
            return "A refund is already pending for this cancelled booking."
        }
        if hasIssuedRefund(matching: transaction) {
            return "A refund has been issued for this payment."
        }
        return nil
    }

    private func hasPendingCancelRefund(matching transaction: PaymentTransaction) -> Bool {
        matchingRefund(in: transactions, matching: transaction, pendingOnly: true)
    }

    private func hasIssuedRefund(matching transaction: PaymentTransaction) -> Bool {
        matchingRefund(in: transactions, matching: transaction, pendingOnly: false)
    }

    /// The client payment a refund line gives back (same charge or PaymentIntent).
    func originalPayment(for refund: PaymentTransaction) -> PaymentTransaction? {
        transactions.first { other in
            guard other.id != refund.id, other.isCredit, !other.isStudioShareLine, !other.isPayoutLine else { return false }
            if let c = refund.chargeId, other.chargeId == c { return true }
            if let p = refund.paymentIntentId, other.paymentIntentId == p { return true }
            return false
        }
    }

    private func matchingRefund(
        in list: [PaymentTransaction],
        matching transaction: PaymentTransaction,
        pendingOnly: Bool
    ) -> Bool {
        let chargeId = transaction.chargeId
        let paymentIntentId = transaction.paymentIntentId
        return list.contains { other in
            guard other.id != transaction.id else { return false }
            if pendingOnly {
                guard other.status == "pending" else { return false }
            } else {
                guard other.status != "pending" else { return false }
            }
            let isRefund = other.type == "refund" || (!other.isCredit && other.channelLabel.lowercased().contains("refund"))
            guard isRefund else { return false }
            if let chargeId, other.chargeId == chargeId { return true }
            if let paymentIntentId, other.paymentIntentId == paymentIntentId { return true }
            return false
        }
    }

    static func formatUSD(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        formatter.maximumFractionDigits = value.truncatingRemainder(dividingBy: 1) == 0 ? 0 : 2
        return formatter.string(from: NSNumber(value: value)) ?? "$0"
    }

    private let firebaseService = FirebaseService()
    private let functions = Functions.functions(region: Constants.Firebase.cloudFunctionsRegion)

    /// Settings row / banner title for current Connect state.
    var stripeConnectStatusLabel: String {
        if stripeConnected { return "Connected" }
        if stripeHasAccount && stripeDetailsSubmitted { return "In review" }
        if stripeHasAccount { return "Finish setup" }
        return "Setup"
    }

    /// Alert when payments are blocked from Messages or similar.
    var stripePaymentsBlockedMessage: String {
        if stripeConnected { return "" }
        if stripeHasAccount && stripeDetailsSubmitted {
            return "Stripe is reviewing your payout account. Pull to refresh on Payments, or check back soon."
        }
        if stripeHasAccount {
            return "Finish Stripe setup in Payments to accept deposits and payment links."
        }
        return "Connect Stripe in Payments to accept deposits and payment links."
    }

    var stripeConnectBannerTitle: String {
        if stripeHasAccount && stripeDetailsSubmitted {
            return "Stripe account in review"
        }
        if stripeHasAccount {
            return "Finish Stripe setup"
        }
        return "Connect Stripe to accept payments"
    }

    var paidFeatureUpgradeMessage: String {
        Constants.App.paidFeatureUpgradeMessage
    }

    /// Opens the App Store payment sheet for the current plan.
    @discardableResult
    func startSubscriptionToday(plan: SubscriptionPlan) async -> Bool {
        guard isTenantOwner else {
            errorMessage = "Ask your business owner to start the paid Get Bookking plan."
            return false
        }
        do {
            _ = try await BookkingSubscriptionStore.shared.purchaseAndSync(plan: plan)
            return true
        } catch let error as BookkingPurchaseError {
            if case .cancelled = error { return false }
            errorMessage = error.localizedDescription
            return false
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Stripe account that accepts client payments. Does not start the Get Bookking plan.
    func openClientPaymentsStripeAccount(isDemoMode: Bool = false) async {
        isOpeningStripeDashboard = true
        errorMessage = nil
        defer { isOpeningStripeDashboard = false }
        do {
            let result = try await functions.httpsCallable("createExpressDashboardLink").call([:])
            let data = result.data as? [String: Any]
            if let urlString = data?["url"] as? String, let url = URL(string: urlString) {
                _ = await InAppSafari.open(url, context: .stripeConnect)
                return
            }
        } catch {
            // No connected account yet — fall through to Connect setup.
        }
        _ = await createConnectAccountLink(isDemoMode: isDemoMode)
    }

    /// Opens getbookking.com billing (web fallback / signup).
    func openBillingToStartSubscription() async {
        guard isTenantOwner else {
            errorMessage = "Ask your business owner to start the paid Get Bookking plan."
            return
        }
        guard let url = URL(string: Constants.Hosting.marketingBillingStartURL) else { return }
        isOpeningBillingWebsite = true
        defer { isOpeningBillingWebsite = false }
        await InAppSafari.openInSystemBrowser(url)
    }

    func refresh(isDemoMode: Bool = false) async {
        await loadData(isDemoMode: isDemoMode)
    }

    /// Lightweight refresh after returning from Safari (skips full profile load when tenant is known).
    func refreshStripeConnectStatus(isDemoMode: Bool = false) async {
        if isDemoMode { return }
        guard Auth.auth().currentUser != nil else { return }
        if tenantId == nil {
            await loadData(isDemoMode: false)
            return
        }
        await refreshStripeStatus()
        if stripeConnected {
            await loadBalance()
            await loadTransactions()
        }
    }

    /// Stripe Connect + subscription flags for setup checklist (no balance, transactions, or Tap to Pay prep).
    func refreshSetupStripeSnapshot(
        sessionStore: TenantSessionStore?,
        teamAccess: EffectiveTeamAccess
    ) async {
        guard Auth.auth().currentUser != nil else {
            hasLoadedStripeStatus = true
            return
        }
        canTakePayments = teamAccess.canTakePayments
        usesOwnPayments = teamAccess.usesOwnPayments
        isTenantOwner = teamAccess.isOwner
        if let tid = sessionStore?.tenantId {
            tenantId = tid
        } else if tenantId == nil,
                  let uid = Auth.auth().currentUser?.uid,
                  let profile = try? await firebaseService.fetchProviderProfile(uid: uid) {
            tenantId = profile.tenantId
        }
        await refreshStripeStatus()
    }

    enum ConnectAccountLinkOutcome {
        case alreadyConnected
        case pendingReview
        case openedInSafari
        case noAction
    }

    /// Fetches a Stripe Connect onboarding URL in the background so Take payment opens Safari faster.
    func prewarmConnectLinkIfNeeded(isDemoMode: Bool = false) async {
        if isDemoMode { return }
        guard Auth.auth().currentUser != nil else { return }
        guard canTakePayments, !stripeConnected, needsStripeConnect else { return }
        guard !(stripeHasAccount && stripeDetailsSubmitted) else { return }
        if StripeConnectLinkCache.cachedURL() != nil { return }
        _ = await StripeConnectLinkCache.prefetchIfNeeded { [weak self] in
            guard let self else { return nil }
            _ = await self.fetchConnectAccountLink(openInSafari: false, isDemoMode: isDemoMode)
            return StripeConnectLinkCache.cachedURL()
        }
    }

    func invalidateConnectLinkPrefetch() {
        StripeConnectLinkCache.invalidate()
    }

    #if TAP_TO_PAY_ENABLED
    enum TapToPayLaunchResult {
        case showCheckout
        case showAlert(String)
        case openedConnectInSafari
        case showMerchantEducation
    }

    var tapToPayLaunchOverlayMessage: String {
        if isEnsuringTapToPayTerms { return "Preparing Apple Tap to Pay on iPhone terms…" }
        if isEnsuringTapToPayLocation { return "Configuring Tap to Pay on iPhone…" }
        return "Loading…"
    }

    /// Prepares Terminal location on launch; connects reader only after Apple T&C is accepted.
    ///
    /// Ordered enablement (Apple → then Stripe):
    /// 1. Hero / entry
    /// 2. Apple T&C via Stripe Terminal connect (`tosAcceptancePermitted`)
    /// 3. Reader configuration progress
    /// 4. Merchant education
    /// 5. Stripe Connect onboarding (if not finished)
    /// 6. Checkout when `charges_enabled`
    func prewarmTapToPayOnLaunch(isDemoMode: Bool = false) async {
        guard !isDemoMode, canTakePayments else { return }
        if TapToPayEligibility.blockingMessage() != nil { return }

        // Apple req 3.2 / 6.2: show the launch Hero promptly. Network and reader
        // preparation must not postpone this awareness screen.
        if !UserDefaults.standard.bool(forKey: Self.tapToPayHeroBannerSeenKey) {
            showTapToPayHeroBanner = true
        }

        if let prepareData = await TapToPayAppLifecycle.prewarm() {
            applyPrepareTapToPayResponse(prepareData)
        } else if stripeConnected, resolvedTapToPayLocationId.isEmpty {
            _ = try? await ensureTapToPayLocation()
        }

        // Apple req 3.3 / 6.3: send Value Proposition push once per eligible user.
        scheduleTapToPayValuePropPushIfNeeded()
    }

    func dismissHeroBanner() {
        showTapToPayHeroBanner = false
        UserDefaults.standard.set(true, forKey: Self.tapToPayHeroBannerSeenKey)
    }

    private func scheduleTapToPayValuePropPushIfNeeded() {
        let sentKey = Self.tapToPayValuePropPushSentKey
        guard !UserDefaults.standard.bool(forKey: sentKey) else { return }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }
            let content = UNMutableNotificationContent()
            content.title = TapToPayBranding.pushTitle
            content.body = TapToPayBranding.pushBody
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)
            let request = UNNotificationRequest(
                identifier: "tapToPayValueProp",
                content: content,
                trigger: trigger
            )
            UNUserNotificationCenter.current().add(request) { _ in }
            UserDefaults.standard.set(true, forKey: sentKey)
        }
    }

    private func applyPrepareTapToPayResponse(_ data: [String: Any]) {
        stripeHasAccount = data["hasAccount"] as? Bool ?? stripeHasAccount
        if let detailsSubmitted = data["detailsSubmitted"] as? Bool {
            stripeDetailsSubmitted = detailsSubmitted
        }
        if let chargesEnabled = data["chargesEnabled"] as? Bool {
            stripeConnected = chargesEnabled
            needsStripeConnect = canTakePayments && !chargesEnabled
        }
        hasLoadedStripeStatus = true
        if let scope = data["paymentScope"] as? String, !scope.isEmpty {
            paymentStripeScope = scope
        }

        let locationId = (data["locationId"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = (data["displayName"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !locationId.isEmpty else { return }

        TapToPayLocationStore.shared.applyConnectStatus(
            terminalLocationId: locationId,
            paymentScope: data["paymentScope"] as? String
        )
        if !displayName.isEmpty {
            TapToPayLocationStore.shared.updateMerchantDisplayName(displayName)
        }
    }

    /// Connects the Tap to Pay reader so Apple Terms & Conditions appear before Stripe onboarding.
    private func ensureTapToPayAppleTermsAccepted(isDemoMode: Bool) async throws {
        if isDemoMode { return }
        if TapToPayReaderSession.shared.termsAcceptedOnDevice { return }

        TapToPayTerminalManager.shared.prepareTerminalSDK()

        let locationId: String
        let displayName: String

        isEnsuringTapToPayTerms = true
        defer { isEnsuringTapToPayTerms = false }

        let result = try await functions.httpsCallable("prepareTapToPayTermsAcceptance").call([:])
        guard let data = result.data as? [String: Any] else {
            throw NSError(
                domain: "TapToPay",
                code: 11,
                userInfo: [NSLocalizedDescriptionKey: "Tap to Pay on iPhone could not be set up. Try again."]
            )
        }
        applyPrepareTapToPayResponse(data)
        locationId = resolvedTapToPayLocationId
        displayName = (data["displayName"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !locationId.isEmpty else {
            throw NSError(
                domain: "TapToPay",
                code: 11,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Tap to Pay on iPhone could not be set up. Add your business address under Website Design, then try again.",
                ]
            )
        }

        isEnsuringTapToPayLocation = true
        defer { isEnsuringTapToPayLocation = false }

        do {
            try await TapToPayTerminalManager.shared.connectReaderForTermsAcceptance(
                locationId: locationId,
                merchantDisplayName: displayName.isEmpty ? nil : displayName
            )
            guard TapToPayReaderSession.shared.termsAcceptedOnDevice else {
                throw NSError(
                    domain: "TapToPay",
                    code: 12,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Accept Tap to Pay on iPhone terms to continue.",
                    ]
                )
            }
        } catch {
            await TapToPayTerminalManager.shared.releaseReaderConnection()
            throw error
        }
    }

    /// Opens checkout, Safari Connect, merchant education, or an in-review alert.
    /// Never starts Stripe Connect onboarding until Apple T&C (and first education) are done.
    func launchTapToPayFlow(isDemoMode: Bool) async -> TapToPayLaunchResult {
        if isDemoMode {
            return .showAlert("Tap to Pay on iPhone isn't available in demo mode.")
        }
        if !canTakePayments {
            return .showAlert("Connect your Stripe account in Payments to take payments.")
        }
        if let block = TapToPayEligibility.blockingMessage() {
            return .showAlert(block)
        }

        TapToPayTerminalManager.shared.prepareTerminalSDK()

        // Each payer with their own Connect account (owner or shop/independent member)
        // accepts Apple Tap to Pay T&C for that merchant account on this device.
        let termsWereAcceptedBefore = TapToPayReaderSession.shared.termsAcceptedOnDevice
        isLaunchingTapToPay = true

        // Step 2: Apple T&C — does not require Stripe charges_enabled.
        if !TapToPayReaderSession.shared.termsAcceptedOnDevice {
            do {
                try await ensureTapToPayAppleTermsAccepted(isDemoMode: isDemoMode)
            } catch {
                isLaunchingTapToPay = false
                return .showAlert(FirebaseFunctionsErrorHelper.message(from: error))
            }
        }

        isLaunchingTapToPay = false

        guard TapToPayReaderSession.shared.termsAcceptedOnDevice else {
            return .showAlert("Accept Tap to Pay on iPhone terms to continue.")
        }

        // Step 4: merchant education before Stripe / checkout on first acceptance.
        let termsJustAccepted = !termsWereAcceptedBefore
        if termsJustAccepted, TapToPayMerchantEducationStore.shouldShowAfterTermsAcceptance {
            return .showMerchantEducation
        }

        // Step 5–6: Stripe Connect (if needed), then checkout.
        return await continueTapToPayLaunchAfterEducation(isDemoMode: isDemoMode)
    }

    /// Stripe Connect + checkout only after Apple T&C and merchant education.
    func continueTapToPayLaunchAfterEducation(isDemoMode: Bool) async -> TapToPayLaunchResult {
        // Subscription billing is bypassed for testing — Connect only gates payment capture.
        if !stripeConnected,
           hasLoadedStripeStatus,
           stripeHasAccount,
           stripeDetailsSubmitted {
            return .showAlert(stripePaymentsBlockedMessage)
        }

        if stripeConnected {
            do {
                try await ensureTapToPayLocation()
            } catch {
                return .showAlert(FirebaseFunctionsErrorHelper.message(from: error))
            }
            if !resolvedTapToPayLocationId.isEmpty {
                return .showCheckout
            }
        }

        if !stripeConnected {
            if !hasLoadedStripeStatus {
                await refreshStripeConnectStatus(isDemoMode: isDemoMode)
                if stripeHasAccount && stripeDetailsSubmitted && !stripeConnected {
                    return .showAlert(stripePaymentsBlockedMessage)
                }
            }
        }

        if !stripeConnected {
            let connectOutcome = await createConnectAccountLink(isDemoMode: isDemoMode)
            switch connectOutcome {
            case .alreadyConnected:
                break
            case .pendingReview:
                return .showAlert(stripePaymentsBlockedMessage)
            case .openedInSafari:
                return .openedConnectInSafari
            case .noAction:
                if let err = errorMessage, !err.isEmpty {
                    return .showAlert(err)
                }
                if stripeHasAccount && stripeDetailsSubmitted {
                    return .showAlert(stripePaymentsBlockedMessage)
                }
                return .openedConnectInSafari
            }
        }

        guard stripeConnected else {
            if stripeHasAccount && stripeDetailsSubmitted {
                return .showAlert(stripePaymentsBlockedMessage)
            }
            return .openedConnectInSafari
        }

        if resolvedTapToPayLocationId.isEmpty {
            do {
                try await ensureTapToPayLocation()
            } catch {
                return .showAlert(FirebaseFunctionsErrorHelper.message(from: error))
            }
        }
        if resolvedTapToPayLocationId.isEmpty {
            return .showAlert("Tap to Pay on iPhone could not be set up. Add your business address under Website Design, then try again.")
        }
        return .showCheckout
    }

    @MainActor
    func applyTapToPayLaunchResult(
        _ result: TapToPayLaunchResult,
        isDemoMode: Bool,
        showCheckout: () -> Void,
        showAlert: (String) -> Void,
        showEducation: () -> Void
    ) {
        switch result {
        case .showCheckout:
            showCheckout()
        case .showAlert(let message):
            showAlert(message)
        case .openedConnectInSafari:
            break
        case .showMerchantEducation:
            showEducation()
        }
    }

    /// Marks merchant education complete. Does **not** auto-open Stripe Connect —
    /// the merchant taps Tap to Pay again to continue (Stripe / checkout).
    @MainActor
    func finishMerchantEducation() {
        TapToPayMerchantEducationStore.markEducationSeen()
    }
    #endif

    private func applyConnectStatusFromResponse(_ data: [String: Any]?) {
        guard let data else { return }
        if let hasAccount = data["hasAccount"] as? Bool {
            stripeHasAccount = hasAccount
        }
        if let detailsSubmitted = data["detailsSubmitted"] as? Bool {
            stripeDetailsSubmitted = detailsSubmitted
        }
        if let chargesEnabled = data["chargesEnabled"] as? Bool {
            stripeConnected = chargesEnabled
            needsStripeConnect = canTakePayments && !chargesEnabled
            if chargesEnabled {
                stripeStatusHint = nil
                invalidateConnectLinkPrefetch()
            } else if stripeHasAccount && stripeDetailsSubmitted {
                stripeStatusHint = "Stripe is reviewing your account. Return to the app after setup — status updates automatically."
            }
        }
        hasLoadedStripeStatus = true
    }

    func loadData(isDemoMode: Bool = false, sessionStore: TenantSessionStore? = nil) async {
        isLoading = true
        errorMessage = nil
        if isDemoMode {
            if let payments = sessionStore?.demoPayments {
                stripeConnected = true
                stripeHasAccount = true
                stripeDetailsSubmitted = true
                needsStripeConnect = false
                stripeStatusHint = nil
                tenantId = sessionStore?.tenantId
                isTenantOwner = true
                canTakePayments = true
                usesOwnPayments = true
                subscriptionStatus = "active"
                subscriptionPaid = true
                subscriptionTrialing = false
                canEditStatementDescriptor = true
                statementDescriptorDraft = "DEMO STUDIO"
                statementDescriptorPrefixDraft = "DEMO"
                availableBalance = Double(payments.availableBalanceCents) / 100
                pendingBalance = Double(payments.pendingBalanceCents) / 100
                transactions = payments.transactions.compactMap { PaymentTransaction.fromFirestoreDict($0) }
                hasLoadedStripeStatus = true
                stripeStatusHint = "Demo — not real money"
                isLoading = false
                return
            }
            stripeConnected = false
            stripeHasAccount = false
            stripeDetailsSubmitted = false
            needsStripeConnect = true
            stripeStatusHint = "Sign in with a real account to connect Stripe."
            hasLoadedStripeStatus = true
            isLoading = false
            return
        }
        guard let uid = Auth.auth().currentUser?.uid else {
            stripeConnected = false
            stripeHasAccount = false
            stripeDetailsSubmitted = false
            needsStripeConnect = true
            subscriptionStatus = ""
            subscriptionPaid = false
            subscriptionTrialing = false
            hasLoadedStripeStatus = true
            isLoading = false
            return
        }
        do {
            let profile = try await firebaseService.fetchProviderProfile(uid: uid)
            guard let tid = profile?.tenantId else {
                tenantId = nil
                stripeConnected = false
                stripeHasAccount = false
                stripeDetailsSubmitted = false
                needsStripeConnect = true
                stripeStatusHint = "Complete business setup before connecting payments."
                subscriptionStatus = ""
                subscriptionPaid = false
                subscriptionTrialing = false
                hasLoadedStripeStatus = true
                isLoading = false
                return
            }
            tenantId = tid
            let teamAccess = await TenantTeamAccessService.fetchCurrentAccess(isDemoMode: false)
            canTakePayments = teamAccess.canTakePayments
            usesOwnPayments = teamAccess.usesOwnPayments
            isStudioPayroll = false
            if let tenant = try? await firebaseService.fetchTenant(tenantId: tid) {
                if let ownerUid = tenant["ownerUid"] as? String, !ownerUid.isEmpty {
                    isTenantOwner = (ownerUid == uid)
                } else {
                    isTenantOwner = false
                }
                shopTaxEnabled = tenant["shopTaxEnabled"] as? Bool ?? false
                inPersonTaxEnabled = tenant["inPersonTaxEnabled"] as? Bool ?? false
                let status = (tenant["subscriptionStatus"] as? String ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                subscriptionStatus = status
                subscriptionPaid = status == "active"
                subscriptionTrialing = status == "trialing"
            } else {
                isTenantOwner = false
                shopTaxEnabled = false
                inPersonTaxEnabled = false
                subscriptionStatus = ""
                subscriptionPaid = false
                subscriptionTrialing = false
            }
            await refreshStripeStatus()
            async let locationReload: () = reloadTapToPayLocationFromTenant()
            async let tapToPaySettingsLoad: () = loadTapToPaySettings(uid: uid)
            async let connectPrewarm: () = prewarmConnectLinkIfNeeded(isDemoMode: isDemoMode)
            _ = await (locationReload, tapToPaySettingsLoad, connectPrewarm)
            if stripeConnected {
                await loadBalance()
                await loadTransactions()
            } else {
                availableBalance = 0
                pendingBalance = 0
                instantAvailableBalance = 0
                instantPayoutEligible = false
                standardPayoutDestinationLabel = nil
                instantPayoutDestinationLabel = nil
                transactions = []
            }
            isLoading = false
        } catch {
            isLoading = false
            errorMessage = FirebaseFunctionsErrorHelper.message(from: error)
        }
    }

    private func refreshStripeStatus() async {
        do {
            let result = try await functions.httpsCallable("getConnectAccountStatus").call()
            let data = result.data as? [String: Any]
            let hasAccount = data?["hasAccount"] as? Bool ?? false
            let chargesEnabled = data?["chargesEnabled"] as? Bool ?? false
            let detailsSubmitted = data?["detailsSubmitted"] as? Bool ?? false
            let payoutsEnabled = data?["payoutsEnabled"] as? Bool ?? false
            if let status = data?["subscriptionStatus"] as? String {
                subscriptionStatus = status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }
            if let paid = data?["subscriptionPaid"] as? Bool {
                subscriptionPaid = paid
            }
            if let trialing = data?["subscriptionTrialing"] as? Bool {
                subscriptionTrialing = trialing
            }

            stripeHasAccount = hasAccount
            stripeDetailsSubmitted = detailsSubmitted
            stripeConnected = chargesEnabled
            needsStripeConnect = canTakePayments && !chargesEnabled
            if chargesEnabled {
                invalidateConnectLinkPrefetch()
            }
            if let loc = data?["terminalLocationId"] as? String {
                TapToPayLocationStore.shared.applyConnectStatus(
                    terminalLocationId: loc,
                    paymentScope: data?["paymentScope"] as? String
                )
            }
            if let scope = data?["paymentScope"] as? String, !scope.isEmpty {
                paymentStripeScope = scope
            }
            if let tapName = data?["tapToPayDisplayName"] as? String, !tapName.isEmpty {
                TapToPayLocationStore.shared.updateMerchantDisplayName(tapName)
            } else {
                applyTapToPayMerchantDisplayNameToStore()
            }
            if data?["studioPayroll"] as? Bool == true {
                // Legacy flag — all payment-taking members now use their own Connect.
                isStudioPayroll = false
            }
            if let canTake = data?["canTakePayments"] as? Bool {
                canTakePayments = canTake
            }
            if let own = data?["usesOwnPayments"] as? Bool {
                usesOwnPayments = own
            }
            applyStatementDescriptor(from: data)
            refreshStatementDescriptorEditAccess(chargesEnabled: chargesEnabled)
            if chargesEnabled {
                stripeStatusHint = nil
            } else if hasAccount && detailsSubmitted {
                stripeStatusHint = "Stripe is reviewing your account. Return to the app after setup — status updates automatically."
            } else if hasAccount {
                stripeStatusHint = "Tap to continue where you left off."
            } else {
                stripeStatusHint = "Deposits, tips, and service payments"
            }
            _ = payoutsEnabled
        } catch {
            let stripeAccountId = try? await firebaseService.fetchTenantStripeAccountId(tenantId: tenantId ?? "")
            let hasId = !(stripeAccountId ?? "").isEmpty
            stripeHasAccount = hasId
            stripeDetailsSubmitted = false
            stripeConnected = false
            needsStripeConnect = true
            stripeStatusHint = hasId ? "Finish Stripe setup to accept payments." : nil
            canEditStatementDescriptor = false
        }
        hasLoadedStripeStatus = true
    }

    private func applyStatementDescriptor(from data: [String: Any]?) {
        if let desc = data?["statementDescriptor"] as? String {
            statementDescriptorDraft = desc.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let prefix = data?["statementDescriptorPrefix"] as? String {
            statementDescriptorPrefixDraft = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func refreshStatementDescriptorEditAccess(chargesEnabled: Bool) {
        guard canTakePayments, chargesEnabled else {
            canEditStatementDescriptor = false
            return
        }
        if paymentStripeScope == "user" {
            canEditStatementDescriptor = usesOwnPayments
        } else {
            canEditStatementDescriptor = isTenantOwner
        }
    }

    func saveStatementDescriptor(isDemoMode: Bool = false) async {
        if isDemoMode {
            errorMessage = "Payment settings aren't saved in demo mode."
            return
        }
        guard canEditStatementDescriptor else {
            errorMessage = "You don’t have permission to edit the statement descriptor."
            return
        }
        let descriptor = statementDescriptorDraft
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        statementDescriptorDraft = descriptor

        if descriptor.count < 5 || descriptor.count > 22 {
            errorMessage = "Statement descriptor must be 5–22 characters."
            return
        }
        let allowed = CharacterSet.alphanumerics.union(.whitespaces)
        if descriptor.unicodeScalars.contains(where: { !allowed.contains($0) }) {
            errorMessage = "Use letters, numbers, and spaces only."
            return
        }

        // Stripe card prefix is derived from the descriptor (2–10 chars).
        let prefix = String(descriptor.prefix(10)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard prefix.count >= 2 else {
            errorMessage = "Statement descriptor must be at least 5 characters."
            return
        }

        isSavingStatementDescriptor = true
        statementDescriptorSaveSuccess = false
        errorMessage = nil
        defer { isSavingStatementDescriptor = false }
        do {
            let result = try await functions.httpsCallable("updateStatementDescriptor").call([
                "statementDescriptor": descriptor,
                "statementDescriptorPrefix": prefix,
            ] as [String: Any])
            let data = result.data as? [String: Any]
            applyStatementDescriptor(from: data)
            statementDescriptorSaveSuccess = true
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                statementDescriptorSaveSuccess = false
            }
        } catch {
            errorMessage = FirebaseFunctionsErrorHelper.message(from: error)
        }
    }

    /// Refreshes just the Stripe balance (used by the refund sheet to pre-check available funds).
    func refreshAvailableBalance() async {
        await loadBalance()
    }

    private func loadBalance() async {
        do {
            let result = try await functions.httpsCallable("getConnectBalance").call()
            let data = result.data as? [String: Any]
            let availableCents = (data?["availableCents"] as? NSNumber)?.intValue ?? 0
            let pendingCents = (data?["pendingCents"] as? NSNumber)?.intValue ?? 0
            let instantCents = (data?["instantAvailableCents"] as? NSNumber)?.intValue ?? 0
            availableBalance = Double(availableCents) / 100
            pendingBalance = Double(pendingCents) / 100
            instantAvailableBalance = Double(max(0, instantCents)) / 100
            instantPayoutEligible = (data?["instantPayoutEligible"] as? Bool) ?? false
            let stdLabel = (data?["standardPayoutDestinationLabel"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let instLabel = (data?["instantPayoutDestinationLabel"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            standardPayoutDestinationLabel = stdLabel.isEmpty ? nil : stdLabel
            instantPayoutDestinationLabel = instLabel.isEmpty ? nil : instLabel
        } catch {
            availableBalance = 0
            pendingBalance = 0
            instantAvailableBalance = 0
            instantPayoutEligible = false
            standardPayoutDestinationLabel = nil
            instantPayoutDestinationLabel = nil
        }
    }

    private func loadTransactions() async {
        do {
            let result = try await functions.httpsCallable("getConnectBalanceTransactions").call()
            let data = result.data as? [String: Any]
            let list = data?["transactions"] as? [[String: Any]] ?? []
            transactions = list.compactMap { PaymentTransaction.fromFirestoreDict($0) }
        } catch {
            transactions = []
        }
    }

    @discardableResult
    func createConnectAccountLink(isDemoMode: Bool = false) async -> ConnectAccountLinkOutcome {
        if isDemoMode {
            errorMessage = "Stripe Connect isn't available in demo mode. Sign in with a real account."
            return .noAction
        }
        guard Auth.auth().currentUser != nil else {
            errorMessage = "You must be signed in to connect Stripe."
            return .noAction
        }
        if stripeConnected {
            stripeStatusHint = nil
            invalidateConnectLinkPrefetch()
            return .alreadyConnected
        }

        if let cached = StripeConnectLinkCache.cachedURL() {
            StripeConnectLinkCache.invalidate()
            isConnectingStripe = true
            defer { isConnectingStripe = false }
            let opened = await InAppSafari.open(cached, context: .stripeConnect)
            if !opened {
                errorMessage = "Could not open Stripe."
                return .noAction
            }
            return .openedInSafari
        }

        if let ready = await StripeConnectLinkCache.awaitReadyURL() {
            StripeConnectLinkCache.invalidate()
            isConnectingStripe = true
            defer { isConnectingStripe = false }
            let opened = await InAppSafari.open(ready, context: .stripeConnect)
            if !opened {
                errorMessage = "Could not open Stripe."
                return .noAction
            }
            return .openedInSafari
        }

        return await fetchConnectAccountLink(openInSafari: true, isDemoMode: isDemoMode)
    }

    @discardableResult
    private func fetchConnectAccountLink(openInSafari: Bool, isDemoMode: Bool) async -> ConnectAccountLinkOutcome {
        if isDemoMode {
            errorMessage = "Stripe Connect isn't available in demo mode. Sign in with a real account."
            return .noAction
        }
        guard Auth.auth().currentUser != nil else {
            errorMessage = "You must be signed in to connect Stripe."
            return .noAction
        }
        if stripeConnected {
            stripeStatusHint = nil
            invalidateConnectLinkPrefetch()
            return .alreadyConnected
        }
        isConnectingStripe = true
        errorMessage = nil
        defer { isConnectingStripe = false }
        do {
            let base = Constants.Hosting.marketingWebOrigin
            let result = try await functions.httpsCallable("createConnectAccountLink").call([
                "returnBaseUrl": base,
                "returnUrl": "\(base)/account.html?stripe=success",
                "refreshUrl": "\(base)/account.html?stripe=refresh",
            ])
            let data = result.data as? [String: Any]

            if data?["alreadyConnected"] as? Bool == true {
                applyConnectStatusFromResponse([
                    "hasAccount": true,
                    "detailsSubmitted": data?["detailsSubmitted"] as? Bool ?? true,
                    "chargesEnabled": true,
                ] as [String: Any])
                invalidateConnectLinkPrefetch()
                return .alreadyConnected
            }

            if data?["pendingReview"] as? Bool == true {
                applyConnectStatusFromResponse([
                    "hasAccount": true,
                    "detailsSubmitted": true,
                    "chargesEnabled": false,
                ] as [String: Any])
                stripeStatusHint = "Stripe is reviewing your account. You'll be notified when charges are enabled."
                invalidateConnectLinkPrefetch()
                // Prefer opening Stripe so "Check status" actually opens a page.
                if openInSafari,
                   let urlString = data?["url"] as? String,
                   let url = URL(string: urlString) {
                    let opened = await InAppSafari.open(url, context: .stripeConnect)
                    if opened { return .openedInSafari }
                }
                if openInSafari {
                    let openedDashboard = await openStripeDashboardLink(isDemoMode: isDemoMode)
                    return openedDashboard ? .openedInSafari : .pendingReview
                }
                return .pendingReview
            }

            guard let urlString = data?["url"] as? String,
                  let url = URL(string: urlString) else {
                throw NSError(
                    domain: "Payments",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "Invalid response from server"]
                )
            }

            if openInSafari {
                invalidateConnectLinkPrefetch()
                let opened = await InAppSafari.open(url, context: .stripeConnect)
                if !opened {
                    errorMessage = "Could not open Stripe."
                    return .noAction
                }
                return .openedInSafari
            }

            StripeConnectLinkCache.store(url)
            stripeHasAccount = true
            hasLoadedStripeStatus = true
            return .noAction
        } catch {
            errorMessage = FirebaseFunctionsErrorHelper.message(from: error)
            invalidateConnectLinkPrefetch()
            return .noAction
        }
    }

    func reloadShopTaxSetting(isDemoMode: Bool = false) async {
        guard !isDemoMode, let tid = tenantId else { return }
        if let tenant = try? await firebaseService.fetchTenant(tenantId: tid) {
            shopTaxEnabled = tenant["shopTaxEnabled"] as? Bool ?? false
            inPersonTaxEnabled = tenant["inPersonTaxEnabled"] as? Bool ?? false
        }
    }

    func saveShopTaxEnabled(isDemoMode: Bool = false) async {
        if isDemoMode {
            errorMessage = "Payment settings aren't saved in demo mode."
            return
        }
        guard isTenantOwner else {
            errorMessage = "Only the account owner can change tax settings."
            return
        }
        guard let tid = tenantId else { return }
        isSavingShopTax = true
        errorMessage = nil
        defer { isSavingShopTax = false }
        do {
            try await firebaseService.updateTenant(tenantId: tid, updates: [
                "shopTaxEnabled": shopTaxEnabled,
            ])
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveInPersonTaxEnabled(isDemoMode: Bool = false) async {
        if isDemoMode {
            errorMessage = "Payment settings aren't saved in demo mode."
            return
        }
        guard isTenantOwner else {
            errorMessage = "Only the account owner can change tax settings."
            return
        }
        guard let tid = tenantId else { return }
        isSavingInPersonTax = true
        errorMessage = nil
        defer { isSavingInPersonTax = false }
        do {
            try await firebaseService.updateTenant(tenantId: tid, updates: [
                "inPersonTaxEnabled": inPersonTaxEnabled,
            ])
            if !inPersonTaxEnabled {
                previewedInPersonTaxCents = 0
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Refresh Stripe Tax preview for manual / Tap to Pay amount entry.
    func refreshInPersonTaxPreview(serviceCents: Int) async {
        guard inPersonTaxEnabled, serviceCents >= 50 else {
            previewedInPersonTaxCents = 0
            return
        }
        isPreviewingInPersonTax = true
        defer { isPreviewingInPersonTax = false }
        do {
            let result = try await functions.httpsCallable("previewInPersonSalesTax").call([
                "serviceAmountCents": serviceCents,
            ])
            let data = result.data as? [String: Any]
            let enabled = data?["enabled"] as? Bool ?? false
            previewedInPersonTaxCents = enabled
                ? max(0, data?["taxCents"] as? Int ?? 0)
                : 0
        } catch {
            // Keep last preview; charge path still calculates authoritative tax.
            previewedInPersonTaxCents = 0
        }
    }

    /// Opens Stripe Dashboard for the connected account (Standard login or legacy Express link).
    func openExpressDashboard(isDemoMode: Bool = false) async {
        _ = await openStripeDashboardLink(isDemoMode: isDemoMode)
    }

    @discardableResult
    private func openStripeDashboardLink(isDemoMode: Bool) async -> Bool {
        if isDemoMode {
            errorMessage = "Stripe dashboard isn't available in demo mode."
            return false
        }
        guard Auth.auth().currentUser != nil else {
            errorMessage = "You must be signed in."
            return false
        }
        isOpeningStripeDashboard = true
        errorMessage = nil
        defer { isOpeningStripeDashboard = false }
        do {
            // Callable name kept for compatibility; serves Standard + legacy Express.
            let result = try await functions.httpsCallable("createExpressDashboardLink").call([:])
            let data = result.data as? [String: Any]
            guard let urlString = data?["url"] as? String,
                  let url = URL(string: urlString) else {
                throw NSError(
                    domain: "Payments",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "Invalid response from server"]
                )
            }
            let opened = await InAppSafari.open(url, context: .stripeConnect)
            if !opened {
                errorMessage = "Could not open Stripe."
                return false
            }
            return true
        } catch {
            errorMessage = FirebaseFunctionsErrorHelper.message(from: error)
            return false
        }
    }

    func checkoutBreakdown(serviceCents: Int, channel: CardCheckoutChannel = .online) -> CardCheckoutBreakdown {
        let tax = inPersonTaxEnabled ? previewedInPersonTaxCents : 0
        return CardCheckoutPricing.breakdown(
            serviceCents: serviceCents,
            channel: channel,
            taxCents: tax
        )
    }

    /// Creates a Stripe Payment Link for the service/deposit amount (fees grossed up server-side).
    /// "Visa ending 4242" / "Apple Pay · Visa 4242" for a charge, or nil when it isn't a card payment.
    func paymentCardLabel(chargeId: String) async -> String? {
        guard chargeId.hasPrefix("ch_") else { return nil }
        guard let result = try? await functions.httpsCallable("getPaymentReceiptDetail").call(["chargeId": chargeId]),
              let data = result.data as? [String: Any] else { return nil }
        let last4 = (data["cardLast4"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        guard !last4.isEmpty else { return nil }
        let brandRaw = (data["cardBrand"] as? String ?? "").lowercased()
        let brands = ["visa": "Visa", "mastercard": "Mastercard", "amex": "Amex", "discover": "Discover",
                      "jcb": "JCB", "diners": "Diners", "unionpay": "UnionPay"]
        let brand = brands[brandRaw] ?? (brandRaw.isEmpty ? "Card" : brandRaw.capitalized)
        let wallets = ["apple_pay": "Apple Pay", "google_pay": "Google Pay", "link": "Link"]
        if let wallet = wallets[(data["cardWallet"] as? String ?? "").lowercased()] {
            return "\(wallet) · \(brand) \(last4)"
        }
        return "\(brand) ending \(last4)"
    }

    /// Payments → Add name / Change. Returns the saved name and updates the list.
    func setPaymentCustomer(_ transaction: PaymentTransaction, customer: [String: Any]) async throws -> String {
        var payload: [String: Any] = ["transactionId": transaction.id, "customer": customer]
        if let chargeId = transaction.chargeId { payload["chargeId"] = chargeId }
        if let paymentIntentId = transaction.paymentIntentId { payload["paymentIntentId"] = paymentIntentId }
        let result = try await functions.httpsCallable("setPaymentCustomer").call(payload)
        let data = result.data as? [String: Any] ?? [:]
        let name = (data["customerName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let clientId = (data["customerId"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        for index in transactions.indices {
            let sameRow = transactions[index].id == transaction.id
            let refundOfIt = !transactions[index].isCredit && transaction.chargeId != nil && transactions[index].chargeId == transaction.chargeId
            guard sameRow || refundOfIt else { continue }
            transactions[index].clientName = name.isEmpty ? nil : name
            transactions[index].clientId = clientId.isEmpty ? nil : clientId
        }
        if selectedTransaction?.id == transaction.id {
            selectedTransaction?.clientName = name.isEmpty ? nil : name
            selectedTransaction?.clientId = clientId.isEmpty ? nil : clientId
        }
        return name
    }

    func createDepositLink(serviceAmountCents: Int, bookingRequestId: String? = nil, customer: [String: Any]? = nil, source: String) async {
        guard serviceAmountCents >= 50 else { return }
        isCreatingDepositLink = true
        errorMessage = nil
        depositLinkUrl = nil
        do {
            var payload: [String: Any] = [
                "serviceAmountCents": serviceAmountCents,
                "source": source,
                "appVersion": AppVersionInfo.label,
            ]
            if let bookingRequestId, !bookingRequestId.isEmpty {
                payload["bookingRequestId"] = bookingRequestId
            }
            // Who it's for (existing, new, or guest); the name shows on the payment.
            if let customer { payload["customer"] = customer }
            let result = try await functions.httpsCallable("createDepositLink").call(payload)
            let data = result.data as? [String: Any]
            let urlString = data?["url"] as? String
            isCreatingDepositLink = false
            depositLinkUrl = urlString
            if urlString == nil { errorMessage = "Invalid response from server" }
        } catch {
            isCreatingDepositLink = false
            errorMessage = FirebaseFunctionsErrorHelper.message(from: error)
        }
    }

    /// Stripe Payment Sheet for in-app card entry when Tap to Pay fails or manual payment is chosen.
    func createManualCheckoutPaymentIntent(
        serviceAmountCents: Int,
        bookingRequestId: String? = nil,
        tipCents: Int = 0
    ) async throws -> ManualCheckoutPaymentIntent {
        guard serviceAmountCents >= 50 else {
            throw NSError(
                domain: "Payments",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Amount must be at least $0.50"]
            )
        }
        isCreatingManualCheckoutLink = true
        defer { isCreatingManualCheckoutLink = false }
        var payload: [String: Any] = [
            "serviceAmountCents": serviceAmountCents,
            "paymentKind": "service",
        ]
        if tipCents > 0 { payload["tipCents"] = tipCents }
        if let bookingRequestId, !bookingRequestId.isEmpty {
            payload["bookingRequestId"] = bookingRequestId
        }
        let result = try await functions.httpsCallable("createPaymentIntentForManualCheckout").call(payload)
        let data = result.data as? [String: Any]
        guard let clientSecret = data?["clientSecret"] as? String, !clientSecret.isEmpty else {
            throw NSError(
                domain: "Payments",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Invalid response from server"]
            )
        }
        let paymentIntentId = (data?["paymentIntentId"] as? String) ?? ""
        let stripeAccountId = (data?["stripeAccountId"] as? String) ?? ""
        guard !stripeAccountId.isEmpty else {
            throw NSError(
                domain: "Payments",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "Stripe account is not configured for payments."]
            )
        }
        let service = (data?["serviceCents"] as? Int) ?? serviceAmountCents
        let tax = max(0, data?["taxCents"] as? Int ?? 0)
        let passThrough = (data?["surchargeCents"] as? Int) ?? 0
        let total = (data?["totalCents"] as? Int) ?? (service + tax + passThrough)
        let platformFee = (data?["platformFeeCents"] as? Int)
            ?? CardCheckoutPricing.platformFeeCents(totalCents: total)
        previewedInPersonTaxCents = tax
        let checkout = CardCheckoutBreakdown(
            serviceCents: service,
            taxCents: tax,
            passThroughFeeCents: passThrough,
            platformFeeCents: platformFee,
            totalCents: total,
            channel: .online,
            tipCents: max(0, data?["tipCents"] as? Int ?? 0)
        )
        return ManualCheckoutPaymentIntent(
            clientSecret: clientSecret,
            paymentIntentId: paymentIntentId,
            stripeAccountId: stripeAccountId,
            publishableKey: data?["publishableKey"] as? String,
            checkout: checkout
        )
    }

    /// Sets the open in-app PaymentIntent to the card or Link bank total before confirm.
    func repriceInAppCheckout(
        paymentIntentId: String,
        paymentMethodId: String,
        bookingRequestId: String? = nil
    ) async throws -> InAppCheckoutPrice {
        var payload: [String: Any] = [
            "paymentIntentId": paymentIntentId,
            "paymentMethodId": paymentMethodId,
        ]
        if let bookingRequestId, !bookingRequestId.isEmpty {
            payload["bookingRequestId"] = bookingRequestId
        }
        let result = try await functions.httpsCallable("repriceInAppCheckout").call(payload)
        let data = result.data as? [String: Any]
        let service = checkoutCents(data?["serviceCents"])
        let tax = checkoutCents(data?["taxCents"])
        let passThrough = checkoutCents(data?["surchargeCents"])
        let total = checkoutCents(data?["totalCents"])
        guard service > 0, total > 0 else {
            throw NSError(
                domain: "Payments",
                code: 4,
                userInfo: [NSLocalizedDescriptionKey: "Could not price this payment method."]
            )
        }
        let platformFee = checkoutCents(data?["platformFeeCents"])
        let method = (data?["method"] as? String) ?? "card"
        let checkout = CardCheckoutBreakdown(
            serviceCents: service,
            taxCents: tax,
            passThroughFeeCents: passThrough,
            platformFeeCents: platformFee > 0 ? platformFee : CardCheckoutPricing.platformFeeCents(totalCents: total),
            totalCents: total,
            channel: .online,
            tipCents: checkoutCents(data?["tipCents"])
        )
        return InAppCheckoutPrice(method: method, checkout: checkout)
    }

    private func checkoutCents(_ value: Any?) -> Int {
        if let number = value as? NSNumber { return number.intValue }
        if let number = value as? Int { return number }
        if let number = value as? Double { return Int(number) }
        return 0
    }

    /// Creates PaymentIntent and presents Stripe Payment Sheet in-app.
    @MainActor
    func chargeManualCheckoutInApp(
        serviceAmountCents: Int,
        bookingRequestId: String? = nil,
        tipCents: Int = 0
    ) async -> ManualCheckoutChargeOutcome {
        do {
            let intent = try await createManualCheckoutPaymentIntent(
                serviceAmountCents: serviceAmountCents,
                bookingRequestId: bookingRequestId,
                tipCents: tipCents
            )
            let sheetResult = await ManualPaymentSheetPresenter.present(
                clientSecret: intent.clientSecret,
                stripeAccountId: intent.stripeAccountId,
                publishableKey: intent.publishableKey,
                merchantDisplayName: effectiveTapToPayDisplayName,
                amountCents: intent.checkout.totalCents,
                reprice: { paymentMethodId in
                    try await self.repriceInAppCheckout(
                        paymentIntentId: intent.paymentIntentId,
                        paymentMethodId: paymentMethodId,
                        bookingRequestId: bookingRequestId
                    )
                }
            )
            switch sheetResult {
            case .completed(let price):
                var settled = intent
                if let price {
                    settled.checkout = price.checkout
                    settled.paymentMethodLabel = price.paymentMethodLabel
                }
                // Return immediately so UI can show the receipt; settle ledger in background.
                if !settled.paymentIntentId.isEmpty {
                    Task {
                        await recordTenantPayment(
                            paymentIntentId: settled.paymentIntentId,
                            bookingRequestId: bookingRequestId
                        )
                        await loadData(isDemoMode: false)
                    }
                } else {
                    Task { await loadData(isDemoMode: false) }
                }
                return .success(settled)
            case .canceled:
                return .canceled
            case .failed(let message):
                return .failed(message)
            }
        } catch {
            return .failed(FirebaseFunctionsErrorHelper.message(from: error))
        }
    }

    /// Legacy Payment Link URL (external Safari). Prefer `chargeManualCheckoutInApp`.
    func createManualCheckoutLink(
        serviceAmountCents: Int,
        bookingRequestId: String? = nil
    ) async throws -> URL {
        guard serviceAmountCents >= 50 else {
            throw NSError(
                domain: "Payments",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Amount must be at least $0.50"]
            )
        }
        isCreatingManualCheckoutLink = true
        defer { isCreatingManualCheckoutLink = false }
        var payload: [String: Any] = [
            "serviceAmountCents": serviceAmountCents,
            "productName": "Payment",
            "productDescription": "Secure online card entry",
            "paymentKind": "service",
            "source": "ios-manual-link",
            "appVersion": AppVersionInfo.label,
        ]
        if let bookingRequestId, !bookingRequestId.isEmpty {
            payload["bookingRequestId"] = bookingRequestId
        }
        let result = try await functions.httpsCallable("createDepositLink").call(payload)
        let data = result.data as? [String: Any]
        guard let urlString = data?["url"] as? String, let url = URL(string: urlString) else {
            throw NSError(
                domain: "Payments",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Invalid response from server"]
            )
        }
        return url
    }

    func recordTenantPayment(paymentIntentId: String, bookingRequestId: String? = nil) async {
        guard !paymentIntentId.isEmpty else { return }
        do {
            var payload: [String: Any] = ["paymentIntentId": paymentIntentId]
            if let bookingRequestId, !bookingRequestId.isEmpty {
                payload["bookingRequestId"] = bookingRequestId
            }
            _ = try await functions.httpsCallable("recordTenantPayment").call(payload)
        } catch {
            errorMessage = FirebaseFunctionsErrorHelper.message(from: error)
        }
    }

    /// Withdraw to bank. amountCents in USD cents. method: "standard" | "instant".
    func createPayout(amountCents: Int, method: String = "standard") async {
        guard amountCents >= 50 else { return }
        let payoutMethod = method == "instant" ? "instant" : "standard"
        isCreatingPayout = true
        errorMessage = nil
        do {
            _ = try await functions.httpsCallable("createPayout").call([
                "amountCents": amountCents,
                "method": payoutMethod,
            ])
            isCreatingPayout = false
            await loadBalance()
            await loadTransactions()
        } catch {
            isCreatingPayout = false
            errorMessage = FirebaseFunctionsErrorHelper.message(from: error)
        }
    }

    var resolvedTapToPayLocationId: String {
        TapToPayLocationStore.shared.resolvedLocationId
    }

    func reloadTapToPayLocationFromTenant() async {
        guard let tid = tenantId else {
            TapToPayLocationStore.shared.updateTenantLocationId("")
            return
        }
        guard let tenant = try? await firebaseService.fetchTenant(tenantId: tid) else { return }
        let loc = (tenant["stripeTerminalLocationId"] as? String) ?? ""
        TapToPayLocationStore.shared.updateTenantLocationId(loc)
    }

    /// Resolved customer-facing Tap to Pay label (draft or business-name fallback).
    var effectiveTapToPayDisplayName: String {
        let trimmed = tapToPayDisplayNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let fallback = tapToPayDisplayNamePlaceholder.trimmingCharacters(in: .whitespacesAndNewlines)
        return fallback.isEmpty ? "Studio" : fallback
    }

    private func loadTapToPaySettings(uid: String) async {
        guard canTakePayments else {
            canEditTapToPayDisplayName = false
            tapToPayDisplayNameDraft = ""
            return
        }
        guard let tid = tenantId else {
            canEditTapToPayDisplayName = false
            return
        }
        let tenant = try? await firebaseService.fetchTenant(tenantId: tid)
        let businessName = (tenant?["businessName"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        tapToPayDisplayNamePlaceholder = businessName.isEmpty ? "Studio" : businessName

        if paymentStripeScope == "user" {
            canEditTapToPayDisplayName = usesOwnPayments
            guard usesOwnPayments else {
                tapToPayDisplayNameDraft = ""
                return
            }
            let userData = try? await firebaseService.fetchUserDocument(uid: uid)
            tapToPayDisplayNameDraft = (userData?["tapToPayDisplayName"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            canEditTapToPayDisplayName = isTenantOwner
            guard isTenantOwner else {
                tapToPayDisplayNameDraft = ""
                return
            }
            tapToPayDisplayNameDraft = (tenant?["tapToPayDisplayName"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        applyTapToPayMerchantDisplayNameToStore()
    }

    private func applyTapToPayMerchantDisplayNameToStore(forceReconnect: Bool = false) {
        TapToPayLocationStore.shared.updateMerchantDisplayName(
            effectiveTapToPayDisplayName,
            forceReconnect: forceReconnect
        )
    }

    func saveTapToPayDisplayName() async {
        guard canEditTapToPayDisplayName else { return }
        let trimmed = tapToPayDisplayNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        isSavingTapToPayDisplayName = true
        tapToPayDisplayNameSaveSuccess = false
        errorMessage = nil
        defer { isSavingTapToPayDisplayName = false }
        do {
            let result = try await functions.httpsCallable("updateTapToPayDisplayName").call([
                "displayName": trimmed
            ])
            let data = result.data as? [String: Any]
            if let loc = data?["locationId"] as? String, !loc.isEmpty {
                TapToPayLocationStore.shared.applyConnectStatus(
                    terminalLocationId: loc,
                    paymentScope: data?["paymentScope"] as? String ?? paymentStripeScope
                )
            }
            if let resolved = data?["displayName"] as? String, !resolved.isEmpty {
                TapToPayLocationStore.shared.updateMerchantDisplayName(resolved, forceReconnect: true)
            } else {
                applyTapToPayMerchantDisplayNameToStore(forceReconnect: true)
            }
            tapToPayDisplayNameSaveSuccess = true
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                tapToPayDisplayNameSaveSuccess = false
            }
        } catch {
            errorMessage = FirebaseFunctionsErrorHelper.message(from: error)
        }
    }

    #if TAP_TO_PAY_ENABLED
    /// Creates Stripe Terminal Location on the connected account if missing; returns `tml_…` id.
    /// Always asks the backend so stale ids (e.g. after test→live) can be recreated.
    @discardableResult
    func ensureTapToPayLocation() async throws -> String {
        isEnsuringTapToPayLocation = true
        defer { isEnsuringTapToPayLocation = false }
        let result = try await functions.httpsCallable("ensureTapToPayTerminalLocation").call([:])
        let data = result.data as? [String: Any]
        let locationId = (data?["locationId"] as? String) ?? ""
        if !locationId.isEmpty {
            TapToPayLocationStore.shared.applyConnectStatus(
                terminalLocationId: locationId,
                paymentScope: data?["paymentScope"] as? String ?? paymentStripeScope
            )
        }
        if let resolved = data?["displayName"] as? String, !resolved.isEmpty {
            TapToPayLocationStore.shared.updateMerchantDisplayName(resolved)
        }
        guard !resolvedTapToPayLocationId.isEmpty else {
            throw NSError(
                domain: "TapToPay",
                code: 10,
                userInfo: [NSLocalizedDescriptionKey: "Could not set up Tap to Pay on iPhone. Add your business address in Website Design, then try again."]
            )
        }
        return resolvedTapToPayLocationId
    }

    /// Creates a Stripe PaymentIntent for Tap to Pay (fees grossed up server-side).
    func createPaymentIntentForTapToPay(
        serviceAmountCents: Int,
        bookingRequestId: String? = nil,
        tipCents: Int = 0
    ) async throws -> TapToPayPaymentIntent {
        guard serviceAmountCents >= 50 else {
            throw NSError(
                domain: "TapToPay",
                code: 0,
                userInfo: [NSLocalizedDescriptionKey: "Amount must be at least $0.50"]
            )
        }
        var payload: [String: Any] = ["serviceAmountCents": serviceAmountCents]
        if tipCents > 0 { payload["tipCents"] = tipCents }
        if let bookingRequestId, !bookingRequestId.isEmpty {
            payload["bookingRequestId"] = bookingRequestId
        }
        let result = try await functions.httpsCallable("createPaymentIntentForTapToPay").call(payload)
        let data = result.data as? [String: Any]
        guard let clientSecret = data?["clientSecret"] as? String, !clientSecret.isEmpty else {
            throw NSError(
                domain: "TapToPay",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Invalid response from server (missing clientSecret)"]
            )
        }
        let paymentIntentId = (data?["paymentIntentId"] as? String) ?? ""
        let service = (data?["serviceCents"] as? Int) ?? serviceAmountCents
        let tax = max(0, data?["taxCents"] as? Int ?? 0)
        let passThrough = (data?["surchargeCents"] as? Int) ?? 0
        let total = (data?["totalCents"] as? Int) ?? (service + tax + passThrough)
        let platformFee = (data?["platformFeeCents"] as? Int)
            ?? CardCheckoutPricing.platformFeeCents(totalCents: total)
        previewedInPersonTaxCents = tax
        let checkout = CardCheckoutBreakdown(
            serviceCents: service,
            taxCents: tax,
            passThroughFeeCents: passThrough,
            platformFeeCents: platformFee,
            totalCents: total,
            channel: .tapToPay,
            tipCents: max(0, data?["tipCents"] as? Int ?? 0)
        )
        return TapToPayPaymentIntent(
            clientSecret: clientSecret,
            paymentIntentId: paymentIntentId,
            checkout: checkout
        )
    }
    #endif

    /// Opens Stripe receipt for a charge in the in-app browser.
    func openReceipt(chargeId: String) async {
        guard let url = await fetchReceiptUrl(chargeId: chargeId) else { return }
        await InAppSafari.open(url, context: .general)
    }

    func fetchReceiptDetail(
        chargeId: String,
        fallbackTransaction: PaymentTransaction? = nil,
        businessName: String = "Receipt"
    ) async -> PaymentReceiptDetail? {
        errorMessage = nil
        do {
            let result = try await functions.httpsCallable("getPaymentReceiptDetail").call(["chargeId": chargeId])
            guard let data = result.data as? [String: Any],
                  let detail = PaymentReceiptDetail.fromFirestoreDict(data) else {
                if let txn = fallbackTransaction {
                    return PaymentReceiptDetail.fallback(from: txn, businessName: businessName)
                }
                return nil
            }
            return detail
        } catch {
            if let txn = fallbackTransaction {
                return PaymentReceiptDetail.fallback(from: txn, businessName: businessName)
            }
            errorMessage = FirebaseFunctionsErrorHelper.message(from: error)
            return nil
        }
    }

    @MainActor
    func receiptPDFURL(for detail: PaymentReceiptDetail) -> URL? {
        PaymentReceiptPDFExporter.writePDF(detail: detail)
    }

    func fetchReceiptUrl(chargeId: String) async -> URL? {
        errorMessage = nil
        do {
            let result = try await functions.httpsCallable("getReceiptUrl").call(["chargeId": chargeId])
            let data = result.data as? [String: Any]
            guard let urlString = data?["url"] as? String, let url = URL(string: urlString) else { return nil }
            return url
        } catch {
            errorMessage = FirebaseFunctionsErrorHelper.message(from: error)
            return nil
        }
    }

    /// Remaining refundable cents for a charge (reflects app + Stripe Dashboard/API refunds).
    func fetchRemainingRefundableCents(chargeId: String) async -> Int? {
        let status = await fetchChargeRefundStatus(chargeId: chargeId)
        return status.remainingRefundableCents
    }

    func fetchChargeRefundStatus(chargeId: String) async -> (
        remainingRefundableCents: Int?,
        refundBlocked: Bool,
        refundBlockedReason: String?
    ) {
        do {
            let result = try await functions.httpsCallable("getChargeRefundStatus").call([
                "chargeId": chargeId,
            ])
            let data = result.data as? [String: Any]
            let remaining: Int? = {
                if let n = data?["remainingRefundableCents"] as? NSNumber {
                    return max(0, n.intValue)
                }
                if let n = data?["remainingRefundableCents"] as? Int {
                    return max(0, n)
                }
                return nil
            }()
            let reason = (data?["refundBlockedReason"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (
                remainingRefundableCents: remaining,
                refundBlocked: data?["refundBlocked"] as? Bool ?? false,
                refundBlockedReason: (reason?.isEmpty == false) ? reason : nil
            )
        } catch {
            return (remainingRefundableCents: nil, refundBlocked: false, refundBlockedReason: nil)
        }
    }

    /// Refund a charge. Pass nil amountCents for full refund. Returns true on success.
    /// Pass a stable `idempotencyKey` per user attempt so network retries do not double-refund.
    @discardableResult
    func createRefund(
        chargeId: String,
        amountCents: Int? = nil,
        reason: String = "requested_by_customer",
        idempotencyKey: String
    ) async -> Bool {
        isRefunding = true
        errorMessage = nil
        defer { isRefunding = false }
        do {
            var params: [String: Any] = [
                "chargeId": chargeId,
                "reason": reason,
                "idempotencyKey": idempotencyKey,
            ]
            if let amount = amountCents, amount > 0 { params["amountCents"] = amount }
            _ = try await functions.httpsCallable("createRefund").call(params)
            await loadBalance()
            await loadTransactions()
            return true
        } catch {
            errorMessage = FirebaseFunctionsErrorHelper.message(from: error)
            return false
        }
    }
}

/// App version for server logs, e.g. "1.1 (22)".
enum AppVersionInfo {
    static var label: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
