//
//  PaymentNameSheet.swift
//  Payments → "+ Add name" (or Change): put a client on a payment that's already in.
//  Same picker as deposit links: search clients, + New client (saved to Clients), or Guest.
//

import SwiftUI

struct PaymentNameSheet: View {
    let transaction: PaymentTransaction
    @ObservedObject var viewModel: PaymentsViewModel
    @EnvironmentObject private var sessionStore: TenantSessionStore
    @Environment(\.dismiss) private var dismiss

    @State private var choice: DepositLinkClientChoice?
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var cardLabel: String?
    @State private var loadingCard = true

    private var hasName: Bool { !(transaction.clientName ?? "").isEmpty }

    private var dateLine: String {
        guard let createdAt = transaction.createdAt else { return "—" }
        let day = createdAt.formatted(.dateTime.month(.abbreviated).day().year())
        let time = createdAt.formatted(.dateTime.hour().minute())
        return "\(day) · \(time)"
    }

    /// Receipt-style summary of the payment being named.
    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(transaction.displayTitle)
                    .font(.headline)
                    .foregroundStyle(AppDesign.textPrimary)
                    .lineLimit(2)
                Spacer(minLength: 12)
                Text(transaction.amount, format: .currency(code: "USD"))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(AppDesign.textPrimary)
            }
            .padding(.bottom, 12)
            Divider()
                .padding(.bottom, 6)
            summaryRow("Date") {
                Text(dateLine)
            }
            if loadingCard || cardLabel != nil {
                summaryRow("Paid by") {
                    if let cardLabel {
                        Text(cardLabel)
                    } else {
                        Text("Loading…").foregroundStyle(AppDesign.textSecondary)
                    }
                }
            }
            summaryRow("Current name") {
                if let name = transaction.nameLabel {
                    PaymentNameLabel(name: name)
                } else {
                    Text("None yet").foregroundStyle(AppDesign.textSecondary)
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(AppDesign.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(AppDesign.chipBorder, lineWidth: 1))
    }

    private func summaryRow<Value: View>(_ label: String, @ViewBuilder value: () -> Value) -> some View {
        HStack {
            Text(label)
                .foregroundStyle(AppDesign.textSecondary)
            Spacer(minLength: 12)
            value()
                .foregroundStyle(AppDesign.textPrimary)
        }
        .font(.subheadline)
        .padding(.vertical, 6)
    }

    /// `customer` for setPaymentCustomer. A guest with no name is saved as "Guest".
    private var payload: [String: Any]? {
        switch choice {
        case .none:
            return nil
        case .guest(let name):
            return ["guest": true, "name": name.trimmingCharacters(in: .whitespacesAndNewlines)]
        case .some(let other):
            return other.payload
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    summaryCard

                    DepositLinkClientField(
                        clients: sessionStore.customers,
                        choice: $choice,
                        showsRecentClients: true,
                        showsLabel: false,
                        guestEmptyHint: "Not saved to Clients · shows as Guest",
                        guestNamedHint: "Not saved to Clients"
                    )
                    .disabled(isSaving)

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                .padding(20)
            }
            .appScreenBackground()
            .navigationTitle(hasName ? "Change name" : "Add name")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Save") { Task { await save() } }
                            .fontWeight(.semibold)
                            .disabled(payload == nil)
                    }
                }
            }
            .task { await sessionStore.loadCustomersIfNeeded() }
            .task {
                if let chargeId = transaction.chargeId {
                    cardLabel = await viewModel.paymentCardLabel(chargeId: chargeId)
                }
                loadingCard = false
            }
        }
        .presentationDetents([.large])
    }

    private func save() async {
        guard let payload else { return }
        isSaving = true
        errorMessage = nil
        do {
            _ = try await viewModel.setPaymentCustomer(transaction, customer: payload)
            if case .newClient = choice {
                await sessionStore.loadCustomersIfNeeded(force: true)
            }
            isSaving = false
            dismiss()
        } catch {
            isSaving = false
            errorMessage = (error as NSError).localizedDescription
        }
    }
}
