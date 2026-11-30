//
//  PaymentTransactionDetailSheet.swift
//

import SwiftUI
import UIKit

struct PaymentTransactionDetailSheet: View {
    let transaction: PaymentTransaction
    @ObservedObject var viewModel: PaymentsViewModel
    var drawerState: DrawerState
    @EnvironmentObject private var sessionStore: TenantSessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var showRefundSheet = false
    @State private var receiptDetail: PaymentReceiptDetail?
    @State private var showReceiptSheet = false
    @State private var showReceiptShare = false
    @State private var receiptPDFURL: URL?
    @State private var isLoadingReceipt = false
    @State private var isPreparingShare = false
    @State private var showFeeDetails = false
    @State private var showNameSheet = false

    private var businessName: String {
        let fromTenant = (sessionStore.tenant?["businessName"] as? String
            ?? sessionStore.tenant?["displayName"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return fromTenant.isEmpty ? "Receipt" : fromTenant
    }

    private var serviceLabel: String {
        if let label = transaction.serviceLabel, !label.isEmpty { return label }
        let trimmed = (transaction.customerName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed.lowercased() != "payment" { return trimmed }
        return transaction.channelLabel
    }

    private var teamMemberLabel: String {
        let n = (transaction.attributedMemberName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? "Team member" : n
    }

    private var feeBreakdownForPopover: CardCheckoutBreakdown {
        let serviceCents: Int = {
            if let s = transaction.sourcePaymentService, s > 0 {
                return Int(round(s * 100))
            }
            if let total = transaction.sourcePaymentTotal, total > 0,
               let fee = transaction.sourcePassThroughFee, fee > 0 {
                return max(0, Int(round((total - fee) * 100)))
            }
            return Int(round(transaction.amount * 100))
        }()
        return CardCheckoutPricing.breakdown(serviceCents: max(serviceCents, 0), channel: transaction.checkoutChannel)
    }

    private var creditColor: Color { AppDesign.accentGreen }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 12) {
                        Text("\(transaction.isCredit ? "+" : "-")\(PaymentsViewModel.formatUSD(transaction.amount))")
                            .font(.system(size: 40, weight: .bold, design: .rounded))
                            .foregroundStyle(transaction.isCredit ? creditColor : AppDesign.textPrimary)
                        if transaction.isPaid {
                            Label("Paid", systemImage: "checkmark.circle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(creditColor)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(AppDesign.brandCream)
                                .clipShape(Capsule())
                        } else if transaction.status == "pending" {
                            Text(transaction.type == "refund" ? "Refund pending" : "Pending")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppDesign.statusPending)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(AppDesign.pendingBackground)
                                .clipShape(Capsule())
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)

                    detailCard(title: transaction.isStudioShareLine ? "Team member" : "Payment") {
                        HStack(spacing: 14) {
                            Circle()
                                .fill(AppDesign.brandCream)
                                .frame(width: 48, height: 48)
                                .overlay(
                                    Text(transaction.initials)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(AppDesign.brandWarm)
                                )
                            VStack(alignment: .leading, spacing: 4) {
                                if transaction.isStudioShareLine {
                                    Text(teamMemberLabel)
                                        .font(.headline)
                                    Text(transaction.studioSharePartyLabel ?? "Studio share")
                                        .font(.caption)
                                        .foregroundStyle(AppDesign.textSecondary)
                                } else {
                                    Text(transaction.displayTitle)
                                        .font(.headline)
                                    Text(transaction.subtitleText)
                                        .font(.caption)
                                        .foregroundStyle(AppDesign.textSecondary)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }

                    if !transaction.isStudioShareLine, transaction.nameLabel != nil || transaction.canAddName {
                        detailCard(title: "Client") {
                            HStack(spacing: 12) {
                                if let name = transaction.nameLabel {
                                    PaymentNameLabel(name: name, large: true)
                                } else {
                                    Text("No name yet")
                                        .font(.subheadline)
                                        .foregroundStyle(AppDesign.textSecondary)
                                }
                                Spacer(minLength: 0)
                                if transaction.canAddName {
                                    Button(transaction.nameLabel == nil ? "+ Add name" : "Change") {
                                        showNameSheet = true
                                    }
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(AppDesign.brandWarm)
                                }
                            }
                        }
                    }

                    detailCard(title: "Breakdown") {
                        if transaction.isStudioShareLine {
                            studioShareBreakdown
                        } else {
                            paymentBreakdown
                        }
                    }

                    if !transaction.isStudioShareLine, transaction.chargeId != nil {
                        HStack(spacing: 12) {
                            Button {
                                Task { await openReceipt() }
                            } label: {
                                Label("View receipt", systemImage: "doc.text")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(AppDesign.brandWarm)
                            .disabled(isLoadingReceipt)

                            Menu {
                                Button {
                                    Task { await shareReceiptPDF() }
                                } label: {
                                    Label("Share PDF", systemImage: "doc.fill")
                                }
                                Button {
                                    Task { await sendReceiptInMessages() }
                                } label: {
                                    Label("Send in Messages", systemImage: "message")
                                }
                            } label: {
                                Label("Share receipt", systemImage: "square.and.arrow.up")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(AppDesign.brandWarm)
                            .disabled(isPreparingShare || isLoadingReceipt)
                        }

                        if viewModel.canRefund(transaction) {
                            Button("Refund payment") {
                                showRefundSheet = true
                            }
                            .font(.subheadline)
                            .foregroundStyle(AppDesign.brandWarm)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .disabled(viewModel.isRefunding)
                        } else if transaction.isCredit, let reason = viewModel.refundBlockReason(for: transaction) {
                            Text(reason)
                                .font(.caption)
                                .foregroundStyle(AppDesign.textSecondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
                .padding(16)
            }
            .appScreenBackground()
            .navigationTitle("Transaction")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showNameSheet) {
                PaymentNameSheet(transaction: transaction, viewModel: viewModel)
            }
            .sheet(isPresented: $showRefundSheet) {
                PaymentRefundSheet(
                    transaction: transaction,
                    viewModel: viewModel,
                    onRefunded: { dismiss() }
                )
            }
            .overlay {
                if isLoadingReceipt {
                    ProgressView("Loading receipt…")
                        .padding(20)
                        .background(.ultraThinMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .sheet(isPresented: $showReceiptSheet) {
                if let receiptDetail {
                    PaymentReceiptSheet(
                        detail: receiptDetail,
                        drawerState: drawerState,
                        onDismissAll: {
                            showReceiptSheet = false
                            dismiss()
                        }
                    )
                }
            }
            .sheet(isPresented: $showReceiptShare, onDismiss: { receiptPDFURL = nil }) {
                if let receiptPDFURL {
                    ReceiptShareSheet(items: [receiptPDFURL])
                }
            }
        }
    }

    @ViewBuilder
    private var studioShareBreakdown: some View {
        breakdownRow(
            label: transaction.isCredit ? "From" : "Sent to",
            value: transaction.isCredit ? teamMemberLabel : "Studio",
            valueIsText: true
        )
        if let total = transaction.sourcePaymentTotal, total > 0 {
            Divider()
            breakdownRow(label: "Total charged", value: PaymentsViewModel.formatUSD(total))
        } else if let service = transaction.sourcePaymentService, service > 0 {
            Divider()
            breakdownRow(label: "Total charged", value: PaymentsViewModel.formatUSD(service))
        }
        Divider()
        processingFeeRow
        Divider()
        HStack {
            Text(transaction.isCredit ? "Your split" : "Studio split")
                .font(.subheadline.weight(.semibold))
            Spacer()
            Text(PaymentsViewModel.formatUSD(transaction.amount))
                .font(.subheadline.weight(.bold))
                .foregroundStyle(transaction.isCredit ? creditColor : AppDesign.textPrimary)
        }
    }

    private var isRefundLine: Bool {
        !transaction.isCredit && (transaction.type == "refund" || transaction.channelLabel == "Refund")
    }

    /// Refund: what the client got back, the Stripe card fee Stripe keeps, and the shop's cost.
    @ViewBuilder
    private var refundBreakdown: some View {
        let refunded = transaction.grossAmount > 0 ? transaction.grossAmount : transaction.amount
        let original = viewModel.originalPayment(for: transaction)
        let originalLabel = original.map { o -> String in
            if let l = o.serviceLabel, !l.isEmpty { return l }
            return o.channelLabel
        }
        if let originalLabel, !originalLabel.isEmpty {
            breakdownRow(label: "For", value: originalLabel, valueIsText: true)
            Divider()
        }
        breakdownRow(label: "Client refunded", value: PaymentsViewModel.formatUSD(refunded))
        if let original {
            let serviceCents = Int(round((original.sourcePaymentService ?? original.amount) * 100))
            let cardFeeCents = CardCheckoutPricing.breakdown(serviceCents: max(serviceCents, 0), channel: original.checkoutChannel).cardProcessingFeeCents
            if cardFeeCents > 0 {
                let cardFee = Double(cardFeeCents) / 100
                Divider()
                HStack {
                    Text("Stripe card fee (not returned)")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.textSecondary)
                    Spacer()
                    Text(PaymentsViewModel.formatUSD(cardFee))
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.textPrimary)
                }
                Divider()
                HStack {
                    Text("Your cost")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(PaymentsViewModel.formatUSD(cardFee))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppDesign.textPrimary)
                }
            }
        }
        Text(transaction.status == "pending"
             ? "Stripe sends the refund once the payment finishes processing, usually within 2 business days. Stripe keeps its card fee on refunds. Your 1% platform fee is returned."
             : "Stripe keeps its card fee on refunds. Your 1% platform fee is returned.")
            .font(.caption)
            .foregroundStyle(AppDesign.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var paymentBreakdown: some View {
        if transaction.isPayoutLine {
            payoutBreakdown
        } else if isRefundLine {
            refundBreakdown
        } else {
            if let serviceAmount = transaction.serviceAmount {
                itemRow(label: "Service", name: serviceLabel, amount: serviceAmount)
                if let addonsAmount = transaction.addonsAmount {
                    Divider()
                    itemRow(label: "Add-ons", name: transaction.addonsLabel ?? "", amount: addonsAmount)
                }
            } else {
                breakdownRow(label: "Service", value: serviceLabel, valueIsText: true)
            }
            Divider()
            breakdownRow(
                label: "Client paid",
                value: PaymentsViewModel.formatUSD(transaction.grossAmount > 0 ? transaction.grossAmount : transaction.amount)
            )
            Divider()
            processingFeeRow
            Divider()
            HStack {
                Text("You received")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(PaymentsViewModel.formatUSD(transaction.amount))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(creditColor)
            }
        }
    }

    /// Standard Instant/bank withdraw — no card “Paid by client” fee estimate.
    @ViewBuilder
    private var payoutBreakdown: some View {
        breakdownRow(label: "Service", value: "Payout", valueIsText: true)
        Divider()
        breakdownRow(
            label: "Amount",
            value: PaymentsViewModel.formatUSD(transaction.grossAmount > 0 ? transaction.grossAmount : transaction.amount)
        )
        let payoutFee = transaction.displayedProcessingFee
        if payoutFee > 0 {
            Divider()
            HStack {
                Text("Instant fee")
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.textSecondary)
                Spacer()
                Text(PaymentsViewModel.formatUSD(payoutFee))
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.textPrimary)
            }
        }
        Divider()
        HStack {
            Text(transaction.isCredit ? "Credited" : "Withdrawn")
                .font(.subheadline.weight(.semibold))
            Spacer()
            Text(PaymentsViewModel.formatUSD(transaction.amount))
                .font(.subheadline.weight(.bold))
                .foregroundStyle(transaction.isCredit ? creditColor : AppDesign.textPrimary)
        }
    }

    private var feePopoverMatchesDisplayedFee: Bool {
        let estimated = Double(feeBreakdownForPopover.passThroughFeeCents) / 100.0
        return abs(estimated - transaction.displayedProcessingFee) < 0.02
    }

    private var processingFeeRow: some View {
        let fee = transaction.displayedProcessingFee
        let stripeRate = CardCheckoutPricing.stripeRateLabel(for: transaction.checkoutChannel)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            HStack(spacing: 4) {
                Text("Processing fee")
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.textSecondary)
                Button {
                    showFeeDetails.toggle()
                } label: {
                    Image(systemName: "info.circle")
                        .font(.caption)
                        .foregroundStyle(AppDesign.brandWarm)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Processing fee details")
                .popover(isPresented: $showFeeDetails, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        if feePopoverMatchesDisplayedFee {
                            if feeBreakdownForPopover.cardProcessingFeeCents > 0 {
                                HStack {
                                    Text("Card processing (Stripe \(stripeRate))")
                                    Spacer(minLength: 8)
                                    Text(CardCheckoutPricing.formatUSD(cents: feeBreakdownForPopover.cardProcessingFeeCents))
                                }
                            }
                            if feeBreakdownForPopover.platformFeeCents > 0 {
                                HStack {
                                    Text("Platform fee (1%)")
                                    Spacer(minLength: 8)
                                    Text(CardCheckoutPricing.formatUSD(cents: feeBreakdownForPopover.platformFeeCents))
                                }
                            }
                        } else if fee > 0 {
                            Text("Processing fee \(PaymentsViewModel.formatUSD(fee))")
                            Text("This includes Stripe’s fee for the method the client paid with and the 1% platform fee.")
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .padding(12)
                    .frame(minWidth: 248, idealWidth: 268, maxWidth: 300, alignment: .leading)
                    .background(.ultraThinMaterial)
                    .presentationBackground(.ultraThinMaterial)
                    .presentationCompactAdaptation(.popover)
                }
            }
            Spacer(minLength: 12)
            HStack(spacing: 4) {
                if fee > 0 {
                    Text(PaymentsViewModel.formatUSD(fee))
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.textPrimary)
                }
                if fee > 0 || transaction.processingFeePaidByClient {
                    Text(fee > 0 ? "(Paid by client)" : "Paid by client")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.textSecondary)
                }
            }
            .multilineTextAlignment(.trailing)
        }
    }

    @ViewBuilder
    private func detailCard(title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppDesign.textSecondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .appCard()
    }

    @ViewBuilder
    /// A paid item: label on the left, what it was and its amount on the right.
    private func itemRow(label: String, name: String, amount: Double) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(AppDesign.textSecondary)
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 2) {
                Text(PaymentsViewModel.formatUSD(amount))
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.textPrimary)
                if !name.isEmpty {
                    Text(name)
                        .font(.caption)
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(AppDesign.textSecondary)
                }
            }
        }
    }

    private func breakdownRow(label: String, value: String, valueIsText: Bool = false) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(AppDesign.textSecondary)
            Spacer(minLength: 12)
            Text(value)
                .font(.subheadline)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(valueIsText ? AppDesign.textSecondary : AppDesign.textPrimary)
        }
    }

    @MainActor
    private func loadReceiptDetail() async -> PaymentReceiptDetail? {
        guard let chargeId = transaction.chargeId else { return nil }
        isLoadingReceipt = true
        defer { isLoadingReceipt = false }
        let detail = await viewModel.fetchReceiptDetail(
            chargeId: chargeId,
            fallbackTransaction: transaction,
            businessName: businessName
        )
        receiptDetail = detail
        return detail
    }

    private func openReceipt() async {
        guard await loadReceiptDetail() != nil else { return }
        showReceiptSheet = true
    }

    private func shareReceiptPDF() async {
        isPreparingShare = true
        defer { isPreparingShare = false }
        let detail: PaymentReceiptDetail?
        if let receiptDetail {
            detail = receiptDetail
        } else {
            detail = await loadReceiptDetail()
        }
        guard let detail,
              let url = PaymentReceiptPDFExporter.writePDF(detail: detail) else { return }
        receiptPDFURL = url
        showReceiptShare = true
    }

    private func sendReceiptInMessages() async {
        guard let detail = await loadReceiptDetail() else { return }
        let shareText = detail.messagesShareLinkOrBody()
        UIPasteboard.general.string = shareText
        let phoneGuess = PhoneFormatting.e164US(detail.customerName)
            ?? PhoneFormatting.e164US(transaction.customerName)
        drawerState.openExistingMessagesThread(
            phone: phoneGuess,
            clientName: detail.customerName ?? transaction.clientName ?? transaction.customerName,
            body: shareText
        )
        dismiss()
    }
}
