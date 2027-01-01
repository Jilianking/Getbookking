//
//  HomeCards.swift
//
//  The insight cards on Home that each person can turn on, off and reorder.
//

import SwiftUI

enum HomeCard: String, CaseIterable, Identifiable {
    case revenue, balances, recent, today, depositsWaiting, ahead, busiest, winBack

    var id: String { rawValue }

    // The two lists in Customize need different row ids. With one id, adding a card moves
    // the same row, which then has no delete button or drag handle.
    var shownRowID: String { "shown." + rawValue }
    var addRowID: String { "add." + rawValue }

    var title: String {
        switch self {
        case .revenue: return "Revenue over time"
        case .balances: return "Balances due"
        case .recent: return "Recent requests"
        case .today: return "Today's schedule"
        case .depositsWaiting: return "Deposits waiting"
        case .ahead: return "Booked ahead, next 30 days"
        case .busiest: return "Busiest times"
        case .winBack: return "Clients to win back"
        }
    }

    /// Cards worked out from the whole shop's history (the Insights numbers).
    var usesInsights: Bool { self == .ahead || self == .busiest || self == .winBack }

    static let defaults: [HomeCard] = [.revenue, .balances, .recent]

    private static func key(_ uid: String?) -> String { "home.cards." + (uid ?? "") }

    /// This person's cards on this phone. An empty saved list means they removed them all.
    static func load(uid: String?) -> [HomeCard] {
        guard let saved = UserDefaults.standard.string(forKey: key(uid)) else { return defaults }
        return saved.split(separator: ",").compactMap { HomeCard(rawValue: String($0)) }
    }

    static func save(_ cards: [HomeCard], uid: String?) {
        UserDefaults.standard.set(cards.map(\.rawValue).joined(separator: ","), forKey: key(uid))
    }
}

struct HomeCustomizeSheet: View {
    @Binding var cards: [HomeCard]
    /// Cards this person is allowed to add.
    let available: [HomeCard]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("On Home, drag to reorder") {
                    ForEach(cards.filter { available.contains($0) }, id: \.shownRowID) { card in
                        Text(card.title)
                    }
                    .onMove { from, to in
                        var shown = cards.filter { available.contains($0) }
                        shown.move(fromOffsets: from, toOffset: to)
                        cards = shown
                    }
                    .onDelete { offsets in
                        var shown = cards.filter { available.contains($0) }
                        shown.remove(atOffsets: offsets)
                        cards = shown
                    }
                }
                let more = available.filter { !cards.contains($0) }
                if !more.isEmpty {
                    Section("Add more") {
                        ForEach(more, id: \.addRowID) { card in
                            Button {
                                withAnimation { cards.append(card) }
                            } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: "plus.circle.fill").foregroundStyle(AppDesign.accentGreen)
                                    Text(card.title).foregroundStyle(AppDesign.textPrimary)
                                }
                            }
                        }
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Customize Home")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

/// Today's appointments, or the deposits still waiting to be paid.
struct HomeBookingListCard: View {
    enum Kind { case today, depositsWaiting }

    let kind: Kind
    let bookings: [BookingRequest]
    let onOpen: (BookingRequest) -> Void

    private var rows: [BookingRequest] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return bookings.filter { b in
            guard let start = b.departureStart else { return false }
            let status = BookingRequestStatus.normalized(b.status)
            switch kind {
            case .today:
                return cal.isDateInToday(start) && InsightsEngine.bookedStatuses.contains(status)
            case .depositsWaiting:
                return start >= today && status == BookingRequestStatus.pendingDeposit
            }
        }
        .sorted { ($0.departureStart ?? .distantFuture) < ($1.departureStart ?? .distantFuture) }
    }

    private var waitingCents: Int { rows.reduce(0) { $0 + ($1.depositRequestCents ?? 0) } }

    var body: some View {
        let list = rows
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(kind == .today ? "Today's schedule" : "Deposits waiting")
                    .font(.headline).foregroundStyle(AppDesign.textPrimary)
                Spacer()
                if !list.isEmpty {
                    Text(kind == .today
                         ? "\(list.count)"
                         : "\(list.count)" + (waitingCents > 0 ? " · " + BookingBalance.usd(waitingCents) : ""))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppDesign.textSecondary)
                }
            }
            if list.isEmpty {
                Text(kind == .today ? "Nothing booked today." : "No deposits waiting.")
                    .font(.subheadline).foregroundStyle(AppDesign.textSecondary)
            } else {
                ForEach(list.prefix(6), id: \.id) { b in
                    Button { onOpen(b) } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(b.customerName ?? "Client")
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(AppDesign.textPrimary)
                                Text(detail(b)).font(.caption).foregroundStyle(AppDesign.textSecondary)
                            }
                            Spacer()
                            if kind == .depositsWaiting, let cents = b.depositRequestCents, cents > 0 {
                                Text(BookingBalance.usd(cents))
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(AppDesign.textPrimary)
                            }
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold)).foregroundStyle(AppDesign.textSecondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if list.count > 6 {
                    Text("+ \(list.count - 6) more").font(.caption).foregroundStyle(AppDesign.textSecondary)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard()
    }

    private func detail(_ b: BookingRequest) -> String {
        let start = b.departureStart ?? Date()
        let when = kind == .today
            ? start.formatted(date: .omitted, time: .shortened)
            : start.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        let service = (b.serviceName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return service.isEmpty ? when : "\(when) · \(service)"
    }
}

/// Booked ahead, busiest times and win back, using the same numbers as Insights.
struct HomeInsightsCard: View {
    let card: HomeCard
    let snapshot: InsightsSnapshot
    let isLoading: Bool
    let showMoney: Bool
    let isCharter: Bool
    let onText: (InsightsWinBack) -> Void

    var body: some View {
        InsightsCard(title: card.title, trailing: card == .busiest ? "last 30 days" : nil) {
            if isLoading {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 12)
            } else {
                switch card {
                case .ahead:
                    InsightsAheadView(s: snapshot, showMoney: showMoney, isCharter: isCharter)
                case .busiest:
                    if snapshot.bookings > 0 {
                        InsightsHeatmap(heat: snapshot.heat, hours: snapshot.heatHours)
                    } else {
                        Text("Nothing in the last 30 days yet.").font(.caption).foregroundStyle(AppDesign.textSecondary)
                    }
                default:
                    if snapshot.winBack.isEmpty {
                        Text("Everyone's been in within the last 60 days.")
                            .font(.caption).foregroundStyle(AppDesign.textSecondary)
                    } else {
                        ForEach(snapshot.winBack) { w in
                            HStack {
                                Text(w.name).font(.subheadline)
                                Text("· \(w.daysAway) days").font(.caption).foregroundStyle(AppDesign.textSecondary)
                                Spacer()
                                if !w.phone.isEmpty {
                                    Button("Text ›") { onText(w) }
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppDesign.brandWarm)
                                        .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
