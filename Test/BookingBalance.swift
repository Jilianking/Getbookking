//
//  BookingBalance.swift
//  Booking balances on iPhone, matching the web calendar (web/marketing/assets/app-balance.js):
//  the Payment card on a booking (price, payments, balance due, Collect / Text pay link / Record payment)
//  and the deposit / "$100 due" tags on the schedule. Server: functions/balances.js.
//

import SwiftUI
import FirebaseFirestore
import FirebaseFunctions

/// One payment on a booking (tenants/{t}/bookingRequests/{id}.payments.{id}).
struct BookingPaymentEntry: Identifiable, Equatable {
    let id: String
    let kind: String      // card | tap | link | cash
    let role: String      // deposit | balance | payment
    let cents: Int        // toward the price, before card fees
    let refundedCents: Int
    let at: Date?
    var legacy = false
    /// How a hand-recorded payment was made (cash, card, applepay, venmo, other).
    var method: String = "cash"
    var note: String = ""

    static let methods: [(id: String, name: String)] = [("cash", "Cash"), ("card", "Card"), ("applepay", "Apple Pay"), ("venmo", "Venmo"), ("other", "Other")]

    var netCents: Int { max(0, cents - refundedCents) }

    /// Payments entered by hand with "Record payment", across these bookings, for revenue.
    static func recorded(in bookings: [BookingRequest]) -> [(date: Date, method: String, amount: Double)] {
        bookings.flatMap { b in
            b.bookingPayments.compactMap { p -> (date: Date, method: String, amount: Double)? in
                guard p.kind == "cash", let at = p.at, p.netCents > 0 else { return nil }
                return (at, p.method, Double(p.netCents) / 100)
            }
        }
    }

    var label: String {
        let day = at.map { " " + $0.formatted(.dateTime.month(.abbreviated).day()) } ?? ""
        if kind == "cash" {
            let how = Self.methods.first { $0.id == method }?.name ?? "Cash"
            return "Paid\(day) · \(self.role == "deposit" ? "Deposit" : "Balance") · \(how)"
        }
        let role = ["deposit": "Deposit", "balance": "Balance"][self.role] ?? "Payment"
        let how = ["tap": " · Tap to Pay", "link": " · Pay link"][kind] ?? ""
        return "Paid\(day) · \(role)\(how)"
    }

    static func parse(_ raw: Any?) -> [BookingPaymentEntry] {
        guard let map = raw as? [String: Any] else { return [] }
        return map.compactMap { id, value in
            guard let p = value as? [String: Any] else { return nil }
            return BookingPaymentEntry(
                id: id,
                kind: (p["kind"] as? String) ?? "card",
                role: (p["role"] as? String) ?? "payment",
                cents: BookingRequest.intField(p["cents"]) ?? 0,
                refundedCents: BookingRequest.intField(p["refundedCents"]) ?? 0,
                at: (p["at"] as? Timestamp)?.dateValue(),
                method: (p["method"] as? String) ?? "cash",
                note: (p["note"] as? String) ?? ""
            )
        }
        .sorted { ($0.at ?? .distantPast) < ($1.at ?? .distantPast) }
    }
}

/// Price, payments, and what's still owed on a booking.
struct BookingBalance {
    let price: Int?
    let priceFromService: Bool
    let payments: [BookingPaymentEntry]
    let paid: Int
    let balance: Int?
    /// The shop set a price or took money, so an unpaid balance is real (not just "not recorded").
    let tracked: Bool

    /// Service prices (cents) by service id and "name:<lowercased name>", for bookings without a price.
    @MainActor static var servicePrices: [String: Int] = [:]

    @MainActor
    static func loadServicePrices(tenantId: String) async {
        guard let services = try? await FirebaseService().fetchTenantServices(tenantId: tenantId) else { return }
        var map: [String: Int] = [:]
        for s in services {
            guard let p = s.price, p > 0 else { continue }
            let cents = Int((p * 100).rounded())
            map[s.id] = cents
            map["name:" + s.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] = cents
        }
        servicePrices = map
    }

    @MainActor
    static func servicePrice(for r: BookingRequest) -> Int {
        if let id = r.serviceId, let c = servicePrices[id] { return c }
        let name = (r.serviceName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return servicePrices["name:" + name] ?? 0
    }

    init(_ r: BookingRequest, servicePriceCents: Int) {
        var list = r.bookingPayments
        if list.isEmpty, let paid = r.paidCents, paid > 0 {
            // Older bookings: one payment, before the payments list existed.
            list = [BookingPaymentEntry(
                id: "legacy", kind: "card", role: r.depositPaidAt != nil ? "deposit" : "payment",
                cents: (r.depositPartCents ?? 0) > 0 ? r.depositPartCents! : paid, refundedCents: 0,
                at: r.paidAt ?? r.depositPaidAt, legacy: true
            )]
        }
        payments = list
        if let p = r.priceCents {
            price = p; priceFromService = false
        } else if let trip = r.tripCents, trip > 0 {
            price = trip + (r.addonCents ?? 0); priceFromService = false
        } else if servicePriceCents > 0 {
            price = servicePriceCents; priceFromService = true
        } else {
            price = nil; priceFromService = false
        }
        let paidTotal = list.reduce(0) { $0 + $1.netCents }
        paid = paidTotal
        balance = price.map { max(0, $0 - paidTotal) }
        tracked = r.priceCents != nil || (r.tripCents ?? 0) > 0 || !list.isEmpty
    }

    struct ScheduleTags {
        var deposit: Int? = nil
        var due: Int? = nil
        var paidInFull = false
    }

    /// Money tags on the schedule: deposit taken, what's still due, or paid in full.
    @MainActor
    static func scheduleTags(_ r: BookingRequest) -> ScheduleTags {
        let s = BookingRequestStatus.normalized(r.status)
        guard [BookingRequestStatus.confirmed, "completed", BookingRequestStatus.pendingDeposit, BookingRequestStatus.pendingPayment].contains(s),
              r.noShowAt == nil else { return ScheduleTags() }
        let b = BookingBalance(r, servicePriceCents: servicePrice(for: r))
        guard b.tracked else { return ScheduleTags() }
        let deposit = b.payments.filter { $0.role == "deposit" }.reduce(0) { $0 + $1.netCents }
        return ScheduleTags(
            deposit: deposit > 0 ? deposit : nil,
            due: (b.balance ?? 0) > 0 ? b.balance : nil,
            paidInFull: b.balance == 0 && b.paid > 0
        )
    }

    /// "$ due" for the Home card.
    @MainActor
    static func dueCents(_ r: BookingRequest) -> Int? { scheduleTags(r).due }

    static func usd(_ cents: Int) -> String {
        let v = Double(cents) / 100
        return v.formatted(.currency(code: "USD").precision(.fractionLength(cents % 100 == 0 ? 0 : 2)))
    }
}

/// Small "$50 deposit" / "$100 due" / "Paid in full" tags for schedule rows.
struct BalanceTags: View {
    var deposit: Int?
    var due: Int?
    var paidInFull = false

    var body: some View {
        if deposit != nil || due != nil || paidInFull {
            VStack(alignment: .leading, spacing: 3) {
                if let deposit { tag("\(BookingBalance.usd(deposit)) deposit", text: "#23663A", fill: "#DFEEE2") }
                if let due { tag("\(BookingBalance.usd(due)) due", text: "#7A5418", fill: "#F6E7C8") }
                else if paidInFull { tag("Paid in full", text: "#23663A", fill: "#DFEEE2") }
            }
        }
    }

    private func tag(_ label: String, text: String, fill: String) -> some View {
        Text(label)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(Color(hex: text))
            .background(Capsule().fill(Color(hex: fill)))
    }
}

// MARK: - Server calls

extension RequestsViewModel {
    private var balanceFunctions: Functions { Functions.functions(region: Constants.Firebase.cloudFunctionsRegion) }

    func setBookingPrice(requestId: String, cents: Int?) async throws {
        _ = try await balanceFunctions.httpsCallable("setBookingPrice").call(["requestId": requestId, "priceCents": cents.map { $0 as Any } ?? NSNull()])
    }

    func recordPayment(requestId: String, cents: Int, role: String, method: String, note: String) async throws {
        _ = try await balanceFunctions.httpsCallable("recordBookingCashPayment")
            .call(["requestId": requestId, "cents": cents, "role": role, "method": method, "note": note])
    }

    func editPayment(requestId: String, paymentId: String, cents: Int, role: String, method: String, note: String) async throws {
        _ = try await balanceFunctions.httpsCallable("editBookingCashPayment")
            .call(["requestId": requestId, "paymentId": paymentId, "cents": cents, "role": role, "method": method, "note": note])
    }

    func removeCashPayment(requestId: String, paymentId: String) async throws {
        _ = try await balanceFunctions.httpsCallable("removeBookingCashPayment").call(["requestId": requestId, "paymentId": paymentId])
    }

    /// A secure link for the client to pay the balance on the shop's site.
    func createBalanceLink(requestId: String) async throws -> (url: String, cents: Int) {
        let res = try await balanceFunctions.httpsCallable("createBookingBalanceLink").call(["requestId": requestId])
        let d = res.data as? [String: Any] ?? [:]
        guard let url = d["url"] as? String, !url.isEmpty else { throw URLError(.badServerResponse) }
        return (url, (d["cents"] as? NSNumber)?.intValue ?? 0)
    }
}

// MARK: - Payment card

struct BookingPaymentSection: View {
    let request: BookingRequest
    @ObservedObject var viewModel: RequestsViewModel
    let canManage: Bool
    let shopName: String
    /// Opens Tap to Pay / card checkout for this amount (nil when it isn't available in this build).
    var onCollect: ((Int) -> Void)?
    /// Default deposit (cents) when the booking doesn't remember what was asked for.
    var defaultDepositCents: Int = 0
    /// Reloads bookings after a change.
    var onChanged: () async -> Void

    @State private var servicePriceCents = 0
    @State private var busy = false
    @State private var message: String?
    @State private var messageOk = true
    @State private var linkURL: String?
    @State private var showPriceAlert = false
    @State private var showRecordSheet = false
    @State private var amountText = ""
    @State private var editing: BookingPaymentEntry?
    @State private var showDepositAlert = false

    private var model: BookingBalance { BookingBalance(request, servicePriceCents: servicePriceCents) }
    private var status: String { BookingRequestStatus.normalized(request.status) }
    private var live: Bool {
        ["confirmed", "completed", "pending_deposit", "pending_payment", "pending_consultation", "new", "pending"].contains(status)
    }
    private var mayAct: Bool { canManage && live && !(request.documentId ?? "").isEmpty }

    var body: some View {
        let m = model
        VStack(alignment: .leading, spacing: 10) {
            BookingRequestSectionHeader(title: "Payment")
            row(label: "Price" + (m.priceFromService ? " · from service" : ""), value: m.price.map(BookingBalance.usd) ?? "Not set") {
                if mayAct {
                    Button(m.price == nil || m.priceFromService ? "Set" : "Edit") {
                        amountText = m.price.map { String(format: "%.2f", Double($0) / 100) } ?? ""
                        showPriceAlert = true
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppDesign.brandWarm)
                    .disabled(busy)
                }
            }
            ForEach(m.payments) { p in
                row(label: p.label + (p.refundedCents > 0 ? " · \(BookingBalance.usd(p.refundedCents)) refunded" : ""), value: BookingBalance.usd(p.netCents), muted: true) {
                    if mayAct && p.kind == "cash" && !p.legacy {
                        Button("Edit") { editing = p }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppDesign.brandWarm)
                            .disabled(busy)
                    }
                }
                if !p.note.isEmpty {
                    Text("“\(p.note)”").font(.caption).foregroundStyle(AppDesign.textSecondary)
                }
            }
            if status == "pending_deposit" {
                row(label: "Deposit requested · waiting", value: (request.depositRequestCents ?? 0) > 0 ? BookingBalance.usd(request.depositRequestCents!) : "—", muted: true) { EmptyView() }
            }
            Divider().overlay(AppDesign.textPrimary)
            if let due = m.balance {
                if due <= 0 {
                    Label("Paid in full", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppDesign.accentGreen)
                } else {
                    HStack {
                        Text("Balance due").font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(BookingBalance.usd(due)).font(.headline)
                    }
                }
            } else {
                HStack {
                    Text("Balance due").font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("Set a price").font(.subheadline).foregroundStyle(AppDesign.textSecondary)
                }
            }
            if mayAct && status == "pending_deposit" {
                Button {
                    let cents = (request.depositRequestCents ?? 0) > 0 ? request.depositRequestCents! : defaultDepositCents
                    if cents >= 50 {
                        Task { await resendDeposit(cents: cents) }
                    } else {
                        amountText = ""
                        showDepositAlert = true
                    }
                } label: {
                    Label("Resend deposit link", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(AppDesign.brandDark)
                .disabled(busy)
            }
            // Same buttons with or without a price. Without one, Collect and Text pay link ask for it first.
            if mayAct, status != "pending_deposit", m.balance != 0 {
                let due = m.balance
                VStack(spacing: 8) {
                    if let onCollect {
                        Button {
                            guard let due else { return askForPrice() }
                            Task {
                                await ensurePrice()
                                onCollect(due)
                            }
                        } label: {
                            Label(due.map { "Collect \(BookingBalance.usd($0))" } ?? "Collect", systemImage: "wave.3.right")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AppDesign.brandDark)
                    }
                    HStack(spacing: 8) {
                        Button {
                            guard let due else { return askForPrice() }
                            Task { await textPayLink(due: due) }
                        } label: {
                            Text("Text pay link").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        Button { showRecordSheet = true } label: {
                            Text("Record payment").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .disabled(busy)
            }
            if busy { ProgressView().frame(maxWidth: .infinity) }
            if let message {
                Text(message).font(.caption).foregroundStyle(messageOk ? AppDesign.accentGreen : .red)
            }
            if let linkURL {
                HStack(spacing: 8) {
                    Text(linkURL).font(.caption2).lineLimit(1).truncationMode(.middle).foregroundStyle(AppDesign.textSecondary)
                    Spacer(minLength: 4)
                    Button("Copy") {
                        UIPasteboard.general.string = linkURL
                        say("Link copied.", ok: true)
                    }
                    .font(.caption.weight(.semibold))
                    if URL(string: linkURL) != nil {
                        // Share as plain text so Messages keeps a working, tappable link.
                        ShareLink(item: linkURL) { Image(systemName: "square.and.arrow.up") }
                            .font(.caption.weight(.semibold))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .appCard()
        .task(id: request.serviceId ?? request.serviceName ?? "") {
            if let tid = request.tenantId ?? viewModel.tenantId {
                await BookingBalance.loadServicePrices(tenantId: tid)
            }
            servicePriceCents = BookingBalance.servicePrice(for: request)
        }
        .alert(model.price == nil || model.priceFromService ? "Set price" : "Edit price", isPresented: $showPriceAlert) {
            TextField("Total price", text: $amountText).keyboardType(.decimalPad)
            Button("Cancel", role: .cancel) {}
            Button("Save") { Task { await savePrice() } }
            if request.priceCents != nil {
                Button("Remove price", role: .destructive) { Task { await removePrice() } }
            }
        } message: {
            Text("The total for this booking. The balance updates right away.")
        }
        .sheet(isPresented: $showRecordSheet) {
            RecordPaymentSheet(
                startsAsDeposit: model.paid == 0,
                depositCents: (request.depositRequestCents ?? 0) > 0 ? request.depositRequestCents! : defaultDepositCents,
                balanceCents: model.balance ?? 0
            ) { amount, role, method, note in
                Task { await saveRecorded(amount: amount, role: role, method: method, note: note) }
            }
        }
        .alert("Deposit amount", isPresented: $showDepositAlert) {
            TextField("Deposit", text: $amountText).keyboardType(.decimalPad)
            Button("Cancel", role: .cancel) {}
            Button("Send") {
                if let c = cents(amountText), c >= 50 { Task { await resendDeposit(cents: c) } }
                else { say("Enter at least $0.50.", ok: false) }
            }
        } message: {
            Text("The client gets a text with a link to pay it.")
        }
        .sheet(item: $editing) { p in
            RecordPaymentSheet(
                startsAsDeposit: p.role == "deposit",
                depositCents: 0,
                balanceCents: 0,
                editing: p,
                onRemove: { Task { await removeCash(p) } }
            ) { amount, role, method, note in
                Task { await saveEdit(p, amount: amount, role: role, method: method, note: note) }
            }
        }
    }

    @ViewBuilder
    private func row<Trailing: View>(label: String, value: String, muted: Bool = false, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.subheadline).foregroundStyle(muted ? AppDesign.textSecondary : AppDesign.textPrimary)
            Spacer(minLength: 6)
            Text(value).font(.subheadline.weight(.semibold))
            trailing()
        }
    }

    private func cents(_ text: String) -> Int? {
        let cleaned = text.replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        guard let v = Double(cleaned), v > 0, v <= 50_000 else { return nil }
        return Int((v * 100).rounded())
    }

    private func say(_ text: String, ok: Bool) {
        message = text
        messageOk = ok
    }

    private func friendly(_ error: Error, _ fallback: String) -> String {
        let msg = (error as NSError).localizedDescription
        return msg.isEmpty || msg.lowercased() == "internal" ? fallback : msg
    }

    /// The service price becomes the booking's price before money is recorded against it.
    private func ensurePrice() async {
        let m = model
        guard m.priceFromService, let p = m.price, let id = request.documentId else { return }
        try? await viewModel.setBookingPrice(requestId: id, cents: p)
    }

    private func savePrice() async {
        guard let id = request.documentId else { return }
        guard let c = cents(amountText) else { return say("Enter a price between $0.01 and $50,000.", ok: false) }
        busy = true
        defer { busy = false }
        do {
            try await viewModel.setBookingPrice(requestId: id, cents: c)
            await onChanged()
            say("Price saved.", ok: true)
        } catch {
            say(friendly(error, "Couldn't save the price. Try again."), ok: false)
        }
    }

    private func askForPrice() {
        amountText = ""
        showPriceAlert = true
    }

    private func removePrice() async {
        guard let id = request.documentId else { return }
        busy = true
        defer { busy = false }
        do {
            try await viewModel.setBookingPrice(requestId: id, cents: nil)
            await onChanged()
            say("Price removed.", ok: true)
        } catch {
            say(friendly(error, "Couldn't remove the price. Try again."), ok: false)
        }
    }

    private func saveRecorded(amount: String, role: String, method: String, note: String) async {
        guard let id = request.documentId else { return }
        guard let c = cents(amount) else { return say("Enter an amount between $0.01 and $50,000.", ok: false) }
        busy = true
        defer { busy = false }
        do {
            await ensurePrice()
            try await viewModel.recordPayment(requestId: id, cents: c, role: role, method: method, note: note)
            await onChanged()
            say("\(BookingBalance.usd(c)) recorded.", ok: true)
        } catch {
            say(friendly(error, "Couldn't save the payment. Try again."), ok: false)
        }
    }

    private func saveEdit(_ p: BookingPaymentEntry, amount: String, role: String, method: String, note: String) async {
        guard let id = request.documentId else { return }
        guard let c = cents(amount) else { return say("Enter an amount between $0.01 and $50,000.", ok: false) }
        busy = true
        defer { busy = false }
        do {
            try await viewModel.editPayment(requestId: id, paymentId: p.id, cents: c, role: role, method: method, note: note)
            await onChanged()
            say("Payment updated.", ok: true)
        } catch {
            say(friendly(error, "Couldn't update the payment. Try again."), ok: false)
        }
    }

    private func removeCash(_ p: BookingPaymentEntry) async {
        guard let id = request.documentId else { return }
        busy = true
        defer { busy = false }
        do {
            try await viewModel.removeCashPayment(requestId: id, paymentId: p.id)
            await onChanged()
            say("Payment removed.", ok: true)
        } catch {
            say(friendly(error, "Couldn't remove it. Try again."), ok: false)
        }
    }

    private func resendDeposit(cents: Int) async {
        busy = true
        linkURL = nil
        say("Making the deposit link…", ok: true)
        defer { busy = false }
        guard let res = await viewModel.sendDepositLinkViaSms(for: request, depositAmount: Double(cents) / 100) else {
            say(viewModel.actionError ?? "Couldn't make the deposit link.", ok: false)
            return
        }
        linkURL = res.url
        say(res.texted ? "Deposit link texted." : "The text didn't send: \(res.error ?? "unknown reason") Copy or share the link below.", ok: res.texted)
        if res.texted { viewModel.actionError = nil }
        await onChanged()
    }

    private func textPayLink(due: Int) async {
        guard let id = request.documentId else { return }
        busy = true
        linkURL = nil
        say("Making the pay link…", ok: true)
        defer { busy = false }
        do {
            await ensurePrice()
            let link = try await viewModel.createBalanceLink(requestId: id)
            linkURL = link.url
            let first = BookingTextCopy.firstName(request.customerName)
            let when = BookingTextCopy.whenPhrase(request.departureStart)
            let body = "Hi\(first.isEmpty ? "" : " " + first), here's your link to pay the \(BookingBalance.usd(link.cents)) balance for \(request.serviceName ?? "your appointment")\(when): \(link.url) — \(shopName)"
            let sent = await viewModel.sendBookingText(to: request.customerPhone, clientName: request.customerName, body: body, preview: "Pay link · \(BookingBalance.usd(link.cents))")
            say(sent ? "Pay link texted\(first.isEmpty ? "" : " to " + first)." : "Couldn't text it. Copy or share the link below.", ok: sent)
        } catch {
            say(friendly(error, "Couldn't make the pay link. Check that card payments are set up."), ok: false)
        }
    }
}

// MARK: - Record payment

/// Money taken outside Get Bookking. It's only written down; nothing is charged.
private struct RecordPaymentSheet: View {
    let startsAsDeposit: Bool
    let depositCents: Int
    let balanceCents: Int
    /// Set when correcting a payment already recorded.
    var editing: BookingPaymentEntry? = nil
    var onRemove: (() -> Void)? = nil
    let onSave: (_ amount: String, _ role: String, _ method: String, _ note: String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var role = "deposit"
    @State private var amount = ""
    @State private var method = "cash"
    @State private var note = ""
    @State private var confirmRemove = false

    var body: some View {
        NavigationStack {
            Form {
                Picker("For", selection: $role) {
                    Text("Deposit").tag("deposit")
                    Text("Balance").tag("balance")
                }
                .pickerStyle(.menu)
                Section("Amount") {
                    TextField("$0.00", text: $amount).keyboardType(.decimalPad)
                }
                Section("Paid with") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92))], spacing: 8) {
                        ForEach(BookingPaymentEntry.methods, id: \.id) { m in
                            Button(m.name) { method = m.id }
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .foregroundStyle(method == m.id ? Color.white : AppDesign.textPrimary)
                                .background(Capsule().fill(method == m.id ? AppDesign.brandDark : Color.secondary.opacity(0.12)))
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(method == m.id ? .isSelected : [])
                        }
                    }
                }
                Section {
                    TextField("Note (optional)", text: $note)
                } footer: {
                    Text("This only records it. No money is moved or charged.")
                }
                if onRemove != nil {
                    Section {
                        Button("Remove payment", role: .destructive) { confirmRemove = true }
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .confirmationDialog("Remove this recorded payment?", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    onRemove?()
                    dismiss()
                }
                Button("Keep it", role: .cancel) {}
            } message: {
                Text("Use this only if it was entered by mistake.")
            }
            .navigationTitle(editing == nil ? "Record payment" : "Edit payment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(amount, role, method, note)
                        dismiss()
                    }
                    .disabled(amount.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                role = startsAsDeposit ? "deposit" : "balance"
                if let editing {
                    amount = String(format: "%.2f", Double(editing.cents) / 100)
                    method = editing.method.isEmpty ? "cash" : editing.method
                    note = editing.note
                } else {
                    fill()
                }
            }
            .onChange(of: role) { _, _ in if editing == nil { fill() } }
        }
        .presentationDetents([.large])
    }

    private func fill() {
        var cents = role == "deposit" ? depositCents : balanceCents
        if balanceCents > 0 { cents = min(cents, balanceCents) }
        amount = cents > 0 ? String(format: "%.2f", Double(cents) / 100) : ""
    }
}

// MARK: - Home: Balances due

/// Deposits waiting and money still owed: today first (collect before they leave), then the next 7 days,
/// then past visits that were never paid off (last 30 days). Same rules as the web Home card.
struct BalancesDueCard: View {
    let bookings: [BookingRequest]
    let isCharter: Bool
    let onOpen: (BookingRequest) -> Void

    private struct Row: Identifiable {
        let id: String
        let booking: BookingRequest
        let start: Date
        let cents: Int
        let waiting: Bool
    }

    @MainActor
    private var rows: [Row] {
        let cal = Calendar.current
        let now = Date()
        let today = cal.startOfDay(for: now)
        let until = cal.date(byAdding: .day, value: 8, to: today) ?? now
        let from = cal.date(byAdding: .day, value: -30, to: today) ?? now
        let list: [Row] = bookings.compactMap { b in
            guard let start = b.departureStart, start >= from, start < until, b.noShowAt == nil else { return nil }
            let s = BookingRequestStatus.normalized(b.status)
            let waiting = s == BookingRequestStatus.pendingDeposit || s == BookingRequestStatus.pendingPayment
            let cents = waiting ? (b.depositRequestCents ?? 0) : (BookingBalance.dueCents(b) ?? 0)
            guard waiting || cents > 0 else { return nil }
            return Row(id: b.documentId ?? b.id, booking: b, start: start, cents: cents, waiting: waiting)
        }
        func rank(_ r: Row) -> Int { cal.isDate(r.start, inSameDayAs: now) ? 0 : (r.start > now ? 1 : 2) }
        return list.sorted { a, b in
            let ra = rank(a), rb = rank(b)
            if ra != rb { return ra < rb }
            return ra == 2 ? a.start > b.start : a.start < b.start
        }
    }

    var body: some View {
        let r = rows
        let total = r.filter { !$0.waiting }.reduce(0) { $0 + $1.cents }
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Balances due").font(.headline).foregroundStyle(AppDesign.textPrimary)
                    if !r.isEmpty {
                        Text("\(r.count) \(isCharter ? (r.count == 1 ? "trip" : "trips") : (r.count == 1 ? "booking" : "bookings"))")
                            .font(.caption).foregroundStyle(AppDesign.textSecondary)
                    }
                }
                Spacer()
                // Deposits still waiting aren't counted as owed, so with only those there's no total.
                if total > 0 {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(BookingBalance.usd(total)).font(.title3.weight(.semibold)).foregroundStyle(AppDesign.textPrimary)
                        Text("owed to you").font(.caption).foregroundStyle(AppDesign.textSecondary)
                    }
                }
            }
            if r.isEmpty {
                Text(isCharter
                     ? "Nothing owed. Trips with a balance or a deposit waiting show up here, today's departures first."
                     : "Nothing owed. Appointments with a balance or a deposit waiting show up here, today's first.")
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.textSecondary)
            } else {
                ForEach(r.prefix(6)) { row in
                    Button { onOpen(row.booking) } label: {
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.booking.customerName ?? "Client").font(.subheadline.weight(.semibold)).foregroundStyle(AppDesign.textPrimary)
                                Text(whenText(row.start) + ((row.booking.serviceName ?? "").isEmpty ? "" : " · " + (row.booking.serviceName ?? "")))
                                    .font(.caption).foregroundStyle(AppDesign.textSecondary).lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            if row.waiting {
                                Text("Deposit\(row.cents > 0 ? " " + BookingBalance.usd(row.cents) : "") waiting")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppDesign.statusPending)
                            } else {
                                BalanceTags(due: row.cents)
                            }
                            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(AppDesign.textSecondary)
                        }
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if row.id != r.prefix(6).last?.id { Divider() }
                }
                if r.count > 6 {
                    Text("+ \(r.count - 6) more").font(.caption).foregroundStyle(AppDesign.textSecondary)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard()
    }

    private func whenText(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today " + d.formatted(date: .omitted, time: .shortened) }
        if d < Date() { return d.formatted(.dateTime.month(.abbreviated).day()) + " · unpaid" }
        return d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
    }
}
