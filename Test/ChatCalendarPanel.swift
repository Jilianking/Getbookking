//
//  ChatCalendarPanel.swift
//  A calendar that drops down from the top of a chat: check dates while texting, offer several
//  times in the message, or start a deposit for one of them.
//

import SwiftUI
import FirebaseAuth

/// One offered time. `time` nil means the whole day.
struct ChatCalendarPick: Identifiable, Equatable {
    let day: Date
    let time: Date?
    var id: String { "\(day.timeIntervalSince1970)-\(time?.timeIntervalSince1970 ?? -1)" }
}

/// Open times for a day, from the shop's hours, blocked time and bookings.
enum ChatCalendarSlots {
    static let maxPicks = 6
    static let slotMinutes = 60

    struct Day {
        /// Opening to closing, in minutes from midnight. Nil when closed.
        var hours: (open: Int, close: Int)?
        var times: [Date] = []
        var allDayFree = false
    }

    static func day(
        _ date: Date,
        weekly: BusinessHoursWeekly,
        exceptions: [BusinessHoursException],
        closed: Bool,
        blocked: [ScheduleBlock],
        busy: [(start: Date, end: Date)],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Day {
        let dayStart = calendar.startOfDay(for: date)
        guard !closed, dayStart >= calendar.startOfDay(for: now) else { return Day() }
        let key = ShopBlockedTimeStore.ymd.string(from: date)
        var ranges: [BusinessHourTimeRange]
        if let special = exceptions.first(where: { $0.dateYmd == key }) {
            ranges = special.closedAllDay ? [] : special.ranges
        } else {
            let index = (calendar.component(.weekday, from: date) + 5) % 7 // Monday first
            guard weekly.days.indices.contains(index), !weekly.days[index].isClosed else { return Day() }
            ranges = weekly.days[index].ranges
        }
        ranges = ranges.filter { $0.endMinutes > $0.startMinutes }
        guard let open = ranges.map(\.startMinutes).min(), let close = ranges.map(\.endMinutes).max() else { return Day() }

        func at(_ minutes: Int) -> Date {
            calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: dayStart) ?? dayStart
        }
        let taken = busy.filter { calendar.isDate($0.start, inSameDayAs: date) }
            + blocked.filter { $0.kind == .range }.map { (start: at($0.startMinutes), end: at($0.endMinutes)) }

        var times: Set<Date> = []
        for range in ranges {
            // On the hour from opening, plus the moment each appointment ends.
            var starts = Array(stride(from: range.startMinutes, to: range.endMinutes, by: slotMinutes)).map(at)
            starts += taken.map(\.end).filter { $0 >= at(range.startMinutes) }
            for start in starts {
                let end = start.addingTimeInterval(TimeInterval(slotMinutes * 60))
                guard start > now, end <= at(range.endMinutes),
                      !taken.contains(where: { start < $0.end && $0.start < end }) else { continue }
                times.insert(start)
            }
        }
        var result = Day()
        result.hours = (open, close)
        result.times = times.sorted()
        result.allDayFree = taken.isEmpty && at(open) > now
        return result
    }

    /// "Fri, Jan 8: 11:30 AM or 1:00 PM" — one line per day, oldest first.
    static func message(for picks: [ChatCalendarPick]) -> String {
        let days = Dictionary(grouping: picks, by: \.day)
        let lines = days.keys.sorted().map { day -> String in
            let times = (days[day] ?? []).compactMap(\.time).sorted()
                .map { $0.formatted(date: .omitted, time: .shortened) }
            let label = day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
            if times.isEmpty { return "\(label): all day" }
            let joined = times.count == 1 ? times[0] : times.dropLast().joined(separator: ", ") + " or " + times[times.count - 1]
            return "\(label): \(joined)"
        }
        let intro = picks.count == 1 ? "Here's an open time:" : "Here are some open times:"
        let ask = picks.count == 1 ? "Does that work for you?" : "Which works best for you?"
        return "\(intro)\n\(lines.joined(separator: "\n"))\n\n\(ask)"
    }
}

struct ChatCalendarPanel: View {
    @ObservedObject var requestsViewModel: RequestsViewModel
    @ObservedObject var blockedTime: ShopBlockedTimeStore
    /// Nil hides the team switcher (solo shops, or staff who only see their own).
    let canSwitchMember: Bool
    /// Nil when a deposit can't be sent from this chat.
    var onSendDeposit: ((_ pick: ChatCalendarPick, _ allDayMinutes: Int?) -> Void)?
    var depositNote: String?
    var onOpenBooking: (BookingRequest) -> Void
    var onAddToMessage: (String) -> Void
    /// Hides the keyboard so the times fit.
    var onPickDay: () -> Void

    @State private var month = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date())) ?? Date()
    @State private var selectedDay: Date?
    @State private var picks: [ChatCalendarPick] = []
    @State private var memberUid: String?
    /// The month shrinks to the picked week to make room for the day's list.
    @State private var showWholeMonth = true

    private let calendar = Calendar.current
    private var myUid: String? { Auth.auth().currentUser?.uid }
    private var roster: [TenantTeamMember] { requestsViewModel.teamFilterRoster }
    private var shownMember: TenantTeamMember? {
        roster.first { $0.uid == (memberUid ?? myUid) } ?? roster.first { $0.accessRole == .owner }
    }

    private struct Booked: Identifiable {
        let id: String
        let booking: BookingRequest
        let start: Date
        let end: Date
    }

    /// Bookings for the person shown. Unassigned bookings count for everyone.
    private var booked: [Booked] {
        let member = shownMember
        let charter = requestsViewModel.isCharterPlan
        return requestsViewModel.bookingRequests.compactMap { booking in
            if !charter, roster.count > 1, let member, booking.hasAssignedMember,
               !booking.matchesAssigneeFilter(key: member.uid, roster: [member]) { return nil }
            guard let event = CalendarViewModel.event(from: booking, isCharterPlan: charter) else { return nil }
            return Booked(
                id: booking.documentId ?? "\(event.start.timeIntervalSince1970)",
                booking: booking,
                start: event.start,
                end: event.end ?? event.start.addingTimeInterval(3600)
            )
        }
    }

    private var busy: [(start: Date, end: Date)] { booked.map { ($0.start, $0.end) } }

    private func info(_ day: Date, busy: [(start: Date, end: Date)]) -> ChatCalendarSlots.Day {
        ChatCalendarSlots.day(
            day,
            weekly: blockedTime.weeklyHours ?? .defaultOfficeHours,
            exceptions: blockedTime.hourExceptions,
            closed: isClosed(day),
            blocked: blockedTime.blocks(on: day),
            busy: busy
        )
    }

    /// My own days off don't close someone else's calendar.
    private func isClosed(_ day: Date) -> Bool {
        blockedTime.isClosed(on: day, includingMine: shownMember == nil || shownMember?.uid == myUid)
    }

    var body: some View {
        let busy = busy
        VStack(spacing: 8) {
            header
            grid(busy: busy)
            if let selectedDay {
                if !showWholeMonth {
                    Button { showWholeMonth = true } label: {
                        Label("Month", systemImage: "chevron.down").font(.caption2.weight(.semibold))
                    }
                    .tint(AppDesign.textSecondary)
                }
                dayDetail(selectedDay, info: info(selectedDay, busy: busy))
            } else {
                Text("Tap a date to see open times. Striped days are closed.")
                    .font(.caption)
                    .foregroundStyle(AppDesign.textSecondary)
            }
            if !picks.isEmpty { tray(busy: busy) }
            // Swipe up to close.
            Capsule().fill(Color.secondary.opacity(0.35)).frame(width: 36, height: 4)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(AppDesign.cardBackground)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button { shift(-1) } label: { Image(systemName: "chevron.left").frame(width: 34, height: 28) }
                .accessibilityLabel("Previous month")
            Spacer()
            Text(month.formatted(.dateTime.month(.wide).year())).font(.subheadline.weight(.bold))
            if canSwitchMember {
                Menu {
                    ForEach(roster) { member in
                        Button(member.displayName) {
                            memberUid = member.uid
                            picks = []
                        }
                    }
                } label: {
                    Label(shownMember?.uid == myUid ? "Me" : (shownMember?.displayName ?? "Team"), systemImage: "person.crop.circle")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
            }
            Spacer()
            Button { shift(1) } label: { Image(systemName: "chevron.right").frame(width: 34, height: 28) }
                .accessibilityLabel("Next month")
        }
        .tint(AppDesign.brandWarm)
    }

    private func grid(busy: [(start: Date, end: Date)]) -> some View {
        let symbols = calendar.veryShortWeekdaySymbols
        let offset = calendar.firstWeekday - 1
        let ordered = Array(symbols[offset...]) + Array(symbols[..<offset])
        let count = calendar.range(of: .day, in: .month, for: month)?.count ?? 30
        let leading = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        let weeks = (leading + count + 6) / 7
        let pickedWeek = selectedDay.map { (leading + calendar.component(.day, from: $0) - 1) / 7 }
        let shown = showWholeMonth ? Array(0..<weeks) : (pickedWeek.map { [$0] } ?? Array(0..<weeks))
        return VStack(spacing: 2) {
            HStack(spacing: 2) {
                ForEach(Array(ordered.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol).font(.caption2.weight(.semibold)).foregroundStyle(AppDesign.textSecondary)
                        .frame(maxWidth: .infinity)
                }
            }
            ForEach(shown, id: \.self) { week in
                HStack(spacing: 2) {
                    ForEach(0..<7, id: \.self) { column in
                        let number = week * 7 + column - leading
                        if number >= 0, number < count, let day = calendar.date(byAdding: .day, value: number, to: month) {
                            dayCell(day, busy: busy)
                        } else {
                            Color.clear.frame(maxWidth: .infinity).frame(height: 28)
                        }
                    }
                }
                .id("\(month.timeIntervalSince1970)-\(week)")
            }
        }
    }

    private func dayCell(_ day: Date, busy: [(start: Date, end: Date)]) -> some View {
        let closed = isClosed(day)
        let past = day < calendar.startOfDay(for: Date())
        let selected = selectedDay == day
        let picked = picks.contains { $0.day == day }
        let booked = busy.contains { calendar.isDate($0.start, inSameDayAs: day) }
        return Button {
            selectedDay = day
            showWholeMonth = false
            onPickDay()
        } label: {
            VStack(spacing: 1) {
                Text("\(calendar.component(.day, from: day))")
                    .font(.footnote.weight(selected ? .bold : .regular))
                    .foregroundStyle(selected ? Color.white : (closed || past ? AppDesign.textSecondary.opacity(0.55) : AppDesign.textPrimary))
                    .frame(width: 26, height: 24)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 7).fill(AppDesign.brandDark)
                        } else if closed {
                            ClosedDayStripes()
                        }
                    }
                    .overlay {
                        if picked && !selected {
                            RoundedRectangle(cornerRadius: 7).stroke(Color.orange, lineWidth: 1.5)
                        }
                    }
                Capsule()
                    .fill(booked ? AppDesign.brandWarm : Color.clear)
                    .frame(width: 16, height: 3)
            }
            .frame(maxWidth: .infinity, minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(past)
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).month().day()) + (closed ? ", closed" : "") + (booked ? ", has bookings" : ""))
    }

    @ViewBuilder
    private func dayDetail(_ day: Date, info: ChatCalendarSlots.Day) -> some View {
        let title = day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        let dayBookings = booked.filter { calendar.isDate($0.start, inSameDayAs: day) }.sorted { $0.start < $1.start }
        if !dayBookings.isEmpty { bookedList(dayBookings) }
        if info.hours == nil {
            Text("\(title) · closed").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
        } else if info.times.isEmpty && !info.allDayFree {
            Text("\(title) · no open times").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(title) · open").font(.subheadline.weight(.semibold))
                timeChips(day, info: info)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func bookedList(_ items: [Booked]) -> some View {
        let rows = VStack(spacing: 5) {
            ForEach(items) { bookedRow($0) }
        }
        return VStack(alignment: .leading, spacing: 5) {
            Text("Booked (\(items.count))")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppDesign.textSecondary)
            if items.count > 3 {
                ScrollView { rows }.frame(height: 170)
            } else {
                rows
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func bookedRow(_ item: Booked) -> some View {
        let name = (item.booking.customerName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let service = (item.booking.serviceName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let minutes = Int(item.end.timeIntervalSince(item.start) / 60)
        let length = minutes >= 60 ? "\((Double(minutes) / 60).formatted(.number.precision(.fractionLength(0...1)))) hr" : "\(minutes) min"
        let tags = BookingBalance.scheduleTags(item.booking)
        return Button { onOpenBooking(item.booking) } label: {
            HStack(spacing: 8) {
                Text(item.start.formatted(date: .omitted, time: .shortened))
                    .font(.footnote.weight(.semibold))
                    .frame(width: 66, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name.isEmpty ? "Client" : name).font(.footnote.weight(.medium)).lineLimit(1)
                    Text(service.isEmpty ? length : "\(service) · \(length)")
                        .font(.caption2)
                        .foregroundStyle(AppDesign.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                BalanceTags(deposit: tags.deposit, due: tags.due, paidInFull: tags.paidInFull)
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(AppDesign.textSecondary)
            }
            .foregroundStyle(AppDesign.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.22), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func timeChips(_ day: Date, info: ChatCalendarSlots.Day) -> some View {
        let allDay = picks.contains { $0.day == day && $0.time == nil }
        // Nil stands for the All day choice.
        let choices: [Date?] = (info.allDayFree ? [nil] : []) + info.times.map { Optional($0) }
        let rows = stride(from: 0, to: choices.count, by: 4).map { Array(choices[$0..<min($0 + 4, choices.count)]) }
        let list = VStack(spacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 6) {
                    ForEach(0..<4, id: \.self) { column in
                        if column >= row.count {
                            Color.clear.frame(maxWidth: .infinity).frame(height: 1)
                        } else if let time = row[column] {
                            chip(time.formatted(date: .omitted, time: .shortened), on: picks.contains { $0.time == time }) {
                                toggle(ChatCalendarPick(day: day, time: time))
                            }
                            .disabled(allDay)
                            .opacity(allDay ? 0.35 : 1)
                        } else {
                            chip("All day", on: allDay) { toggle(ChatCalendarPick(day: day, time: nil)) }
                        }
                    }
                }
            }
        }
        return Group {
            if rows.count > 3 {
                ScrollView { list }.frame(height: 112)
            } else {
                list
            }
        }
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .foregroundStyle(on ? Color.white : AppDesign.textPrimary)
                .background(Capsule().fill(on ? AppDesign.brandDark : Color.secondary.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func tray(busy: [(start: Date, end: Date)]) -> some View {
        VStack(spacing: 6) {
            Divider()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(picks) { pick in
                        Button { picks.removeAll { $0 == pick } } label: {
                            Text("\(pick.day.formatted(.dateTime.month(.abbreviated).day())) · \(pick.time?.formatted(date: .omitted, time: .shortened) ?? "All day")  ✕")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(Color.orange.opacity(0.18)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if picks.count == 1, let pick = picks.first {
                if let onSendDeposit {
                    Button {
                        let hours = info(pick.day, busy: busy).hours
                        onSendDeposit(pick, pick.time == nil ? hours.map { $0.close - $0.open } : nil)
                    } label: {
                        Text("Send deposit").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppDesign.brandDark)
                } else if let depositNote {
                    Text(depositNote).font(.caption).foregroundStyle(AppDesign.textSecondary)
                }
            }
            Button {
                onAddToMessage(ChatCalendarSlots.message(for: picks))
                picks = []
            } label: {
                Text(picks.count == 1 ? "Add time to message" : "Add \(picks.count) times to message").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(AppDesign.brandWarm)
        }
    }

    private func toggle(_ pick: ChatCalendarPick) {
        if let index = picks.firstIndex(of: pick) {
            picks.remove(at: index)
            return
        }
        // All day covers that day's single times.
        if pick.time == nil { picks.removeAll { $0.day == pick.day } }
        guard picks.count < ChatCalendarSlots.maxPicks else { return }
        picks.append(pick)
    }

    private func shift(_ value: Int) {
        if let next = calendar.date(byAdding: .month, value: value, to: month) {
            month = next
            selectedDay = nil
            showWholeMonth = true
        }
    }
}

/// The deposit being started from the chat calendar.
struct ChatDepositRequest: Identifiable {
    let id = UUID()
    let start: Date
    let allDayMinutes: Int?
}
