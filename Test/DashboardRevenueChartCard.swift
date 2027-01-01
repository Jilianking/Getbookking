//
//  DashboardRevenueChartCard.swift
//
//  Revenue on Home: pick day, week, month or year, swipe back, tap a bar.
//

import SwiftUI

private enum RevenuePeriod: String, CaseIterable, Identifiable {
    case day, week, month, year

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var barsOnScreen: Int { self == .year ? 3 : 7 }

    var component: Calendar.Component {
        switch self {
        case .day: return .day
        case .week: return .weekOfYear
        case .month: return .month
        case .year: return .year
        }
    }

    func start(of date: Date) -> Date {
        Calendar.current.dateInterval(of: component, for: date)?.start ?? date
    }

    func date(_ date: Date, adding count: Int) -> Date {
        Calendar.current.date(byAdding: component, value: count, to: date) ?? date
    }
}

private struct RevenueBar: Identifiable {
    let id: Int
    let start: Date
    let amount: Double
}

struct DashboardRevenueChartCard: View {
    let entries: [(date: Date, amount: Double)]
    var showsConnectPrompt: Bool = false

    @State private var period: RevenuePeriod = .week
    @State private var customRange: ClosedRange<Date>?
    @State private var selectedID: Int?
    @State private var leadingID: Int?
    @State private var showingDates = false

    private let barAreaHeight: CGFloat = 140

    /// One bar per day, week, month or year, from the first payment (or a full screen) to now.
    private var bars: [RevenueBar] {
        let cal = Calendar.current
        var counted = entries.filter { $0.date <= Date() }
        let first: Date
        let last: Date
        if let range = customRange {
            let from = cal.startOfDay(for: range.lowerBound)
            let until = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: range.upperBound)) ?? range.upperBound
            counted = counted.filter { $0.date >= from && $0.date < until }
            first = period.start(of: from)
            last = period.start(of: range.upperBound)
        } else {
            last = period.start(of: Date())
            let oneScreen = period.date(last, adding: -(period.barsOnScreen - 1))
            let oldest = counted.map(\.date).min().map { period.start(of: $0) } ?? oneScreen
            first = min(oldest, oneScreen)
        }

        var totals: [Date: Double] = [:]
        for entry in counted { totals[period.start(of: entry.date), default: 0] += entry.amount }

        var result: [RevenueBar] = []
        var start = first
        while start <= last {
            result.append(RevenueBar(id: result.count, start: start, amount: totals[start] ?? 0))
            start = period.date(start, adding: 1)
        }
        return result
    }

    var body: some View {
        let all = bars
        let visible = visibleBars(in: all)
        // After a swipe, a tapped bar that is off screen gives way to the newest one showing.
        let selected = visible.first { $0.id == selectedID } ?? visible.last
        // Picked dates are totalled whole; otherwise it follows what is on screen.
        let counted = customRange == nil ? visible : all
        let total = counted.reduce(0) { $0 + $1.amount }

        VStack(alignment: .leading, spacing: 12) {
            Text("Revenue over time")
                .font(.headline)
                .foregroundStyle(AppDesign.textPrimary)

            periodPicker

            Button { showingDates = true } label: {
                HStack(spacing: 4) {
                    Text(rangeText(visible))
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(AppDesign.brandWarm)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(money(selected?.amount ?? 0))
                    .font(.system(size: 32, weight: .semibold, design: .rounded))
                    .foregroundStyle(AppDesign.textPrimary)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                Text(selected.map { fullLabel($0.start) } ?? "")
                    .font(.caption)
                    .foregroundStyle(AppDesign.textSecondary)
            }

            if entries.isEmpty {
                Text("No revenue data yet")
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 165, alignment: .center)
            } else {
                chart(all, selectedID: selected?.id)
                if all.count > period.barsOnScreen {
                    Text("Swipe for earlier · tap a bar")
                        .font(.caption)
                        .foregroundStyle(AppDesign.textSecondary)
                        .frame(maxWidth: .infinity)
                }
            }

            HStack(spacing: 12) {
                statBox(title: "Total", value: total)
                statBox(title: "Avg per \(period.rawValue)", value: counted.isEmpty ? 0 : total / Double(counted.count))
            }

            if showsConnectPrompt {
                Text("Connect Stripe in Payments to track revenue automatically.")
                    .font(.caption)
                    .foregroundStyle(AppDesign.textSecondary)
            }
        }
        .padding(16)
        .appCard()
        .sheet(isPresented: $showingDates) {
            RevenueDateRangeSheet(range: customRange) { range in
                let days = Calendar.current.dateComponents([.day], from: range.lowerBound, to: range.upperBound).day ?? 0
                reset(to: days < 31 ? .day : (days < 200 ? .week : .month), range: range)
            }
        }
    }

    private var periodPicker: some View {
        HStack(spacing: 0) {
            ForEach(RevenuePeriod.allCases) { option in
                let isOn = option == period
                Button { reset(to: option, range: nil) } label: {
                    Text(option.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isOn ? AppDesign.cardBackground : AppDesign.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(isOn ? AppDesign.textPrimary : .clear,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background(AppDesign.searchBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func chart(_ all: [RevenueBar], selectedID: Int?) -> some View {
        let tallest = max(all.map(\.amount).max() ?? 0, 1)
        return GeometryReader { geo in
            let slot = geo.size.width / CGFloat(period.barsOnScreen)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .bottom, spacing: 0) {
                    ForEach(all) { bar in
                        Button { self.selectedID = bar.id } label: {
                            VStack(spacing: 6) {
                                Spacer(minLength: 0)
                                UnevenRoundedRectangle(topLeadingRadius: 5, topTrailingRadius: 5)
                                    .fill(bar.id == selectedID ? AppDesign.chartBarFill : AppDesign.chartBarFill.opacity(0.28))
                                    .frame(width: slot * 0.6, height: CGFloat(bar.amount / tallest) * barAreaHeight + 3)
                                Text(shortLabel(bar.start))
                                    .font(.caption2)
                                    .foregroundStyle(AppDesign.textSecondary)
                                    .lineLimit(1)
                                    .fixedSize()
                            }
                            .frame(width: slot, height: 165)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(fullLabel(bar.start)), \(money(bar.amount))")
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $leadingID)
            .defaultScrollAnchor(.trailing)
        }
        .frame(height: 165)
        // A new view per period or range, so it opens on the newest bar.
        .id("\(period.rawValue)-\(customRange?.lowerBound.timeIntervalSince1970 ?? 0)-\(customRange?.upperBound.timeIntervalSince1970 ?? 0)-\(all.count)")
    }

    private func reset(to newPeriod: RevenuePeriod, range: ClosedRange<Date>?) {
        period = newPeriod
        customRange = range
        selectedID = nil
        leadingID = nil
    }

    private func visibleBars(in all: [RevenueBar]) -> [RevenueBar] {
        guard !all.isEmpty else { return [] }
        let size = period.barsOnScreen
        let lastStart = max(0, all.count - size)
        let start = min(leadingID ?? lastStart, lastStart)
        return Array(all[start..<min(all.count, start + size)])
    }

    private func money(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(value >= 1000 ? 0 : 2)))
    }

    private func shortLabel(_ date: Date) -> String {
        switch period {
        case .day, .week: return date.formatted(.dateTime.month(.abbreviated).day())
        case .month: return date.formatted(.dateTime.month(.abbreviated))
        case .year: return date.formatted(.dateTime.year())
        }
    }

    private func fullLabel(_ date: Date) -> String {
        switch period {
        case .day:
            return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year())
        case .week:
            let end = Calendar.current.date(byAdding: .day, value: 6, to: date) ?? date
            return "Week of \(shortLabel(date)) to \(shortLabel(end))"
        case .month:
            return date.formatted(.dateTime.month(.wide).year())
        case .year:
            return shortLabel(date)
        }
    }

    private func rangeText(_ visible: [RevenueBar]) -> String {
        let full = Date.FormatStyle.dateTime.month(.abbreviated).day().year()
        if let range = customRange {
            return "\(range.lowerBound.formatted(full)) to \(range.upperBound.formatted(full))"
        }
        guard let first = visible.first?.start, let last = visible.last?.start else { return "Pick dates" }
        switch period {
        case .day, .week:
            let end = period == .week ? (Calendar.current.date(byAdding: .day, value: 6, to: last) ?? last) : last
            return "\(first.formatted(.dateTime.month(.abbreviated).day())) to \(min(end, Date()).formatted(full))"
        case .month:
            let month = Date.FormatStyle.dateTime.month(.abbreviated).year()
            return "\(first.formatted(month)) to \(last.formatted(month))"
        case .year:
            return "\(shortLabel(first)) to \(shortLabel(last))"
        }
    }

    private func statBox(title: String, value: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(AppDesign.textSecondary)
            Text(money(value))
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppDesign.textPrimary)
                .minimumScaleFactor(0.8)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(AppDesign.searchBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct RevenueDateRangeSheet: View {
    let onShow: (ClosedRange<Date>) -> Void
    @State private var from: Date
    @State private var to: Date
    @Environment(\.dismiss) private var dismiss

    init(range: ClosedRange<Date>?, onShow: @escaping (ClosedRange<Date>) -> Void) {
        self.onShow = onShow
        let monthAgo = Calendar.current.date(byAdding: .day, value: -29, to: Date()) ?? Date()
        _from = State(initialValue: range?.lowerBound ?? monthAgo)
        _to = State(initialValue: range?.upperBound ?? Date())
    }

    /// As far back as payments are loaded.
    private var earliest: Date {
        Calendar.current.date(byAdding: .day, value: -731, to: Date()) ?? Date()
    }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("From", selection: $from, in: earliest...Date(), displayedComponents: .date)
                DatePicker("To", selection: $to, in: from...max(from, Date()), displayedComponents: .date)
            }
            .navigationTitle("Dates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Show") {
                        onShow(from...max(from, to))
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
