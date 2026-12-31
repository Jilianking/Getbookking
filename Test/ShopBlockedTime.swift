//
//  ShopBlockedTime.swift
//  Shop-wide blocked time and days off on the schedule — the same tenant fields the web calendar uses
//  (blockedTimeRanges, blockedDates, blockedDateLabels). Online booking skips these times.
//

import SwiftUI
import Combine
import FirebaseAuth
import FirebaseFirestore

/// One thing to draw on the schedule for a day: a partial block or the whole day off.
struct ScheduleBlock: Identifiable, Equatable {
    enum Kind: Equatable { case range, allDay }
    let id: String
    let kind: Kind
    let dateYmd: String
    let startMinutes: Int
    let endMinutes: Int
    let label: String?

    var title: String {
        if let label, !label.isEmpty { return label }
        return kind == .allDay ? "Closed all day" : "Blocked"
    }

    var timeLine: String {
        kind == .allDay
            ? "All day"
            : "\(BusinessHoursWeekly.formatTime(minutes: startMinutes)) – \(BusinessHoursWeekly.formatTime(minutes: endMinutes))"
    }
}

@MainActor
final class ShopBlockedTimeStore: ObservableObject {
    @Published private(set) var ranges: [BlockedTimeRange] = []
    @Published private(set) var days: [String] = []
    @Published private(set) var dayLabels: [String: String] = [:]
    @Published var isSaving = false
    @Published var errorMessage: String?
    /// Regular weekly hours and special dates, for marking closed days on the month grid.
    @Published private(set) var weeklyHours: BusinessHoursWeekly?
    @Published private(set) var hourExceptions: [BusinessHoursException] = []
    /// A team member's own days off (the owner's are the shop's).
    @Published private(set) var myDaysOff: [String] = []

    private var listener: ListenerRegistration?
    private var meListener: ListenerRegistration?
    private var tenantId: String?
    private var ownerUid: String?
    private let db = Firestore.firestore()

    static let ymd: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    func start(tenantId: String?, ownerUid: String?) {
        guard let tenantId, !tenantId.isEmpty else { return }
        self.ownerUid = ownerUid
        if self.tenantId == tenantId, listener != nil { return }
        listener?.remove()
        self.tenantId = tenantId
        listener = db.collection("tenants").document(tenantId).addSnapshotListener { [weak self] snap, _ in
            guard let self, let data = snap?.data() else { return }
            Task { @MainActor in
                self.ranges = BlockedTimeRange.parseList(data["blockedTimeRanges"])
                self.days = (data["blockedDates"] as? [String]) ?? []
                self.dayLabels = (data["blockedDateLabels"] as? [String: String]) ?? [:]
                self.weeklyHours = BusinessHoursWeekly.fromFirestore(data["businessHoursWeekly"])
                self.hourExceptions = BusinessHoursException.parseList(data["businessHoursExceptions"])
            }
        }
        meListener?.remove()
        myDaysOff = []
        if let uid = Auth.auth().currentUser?.uid, uid != ownerUid {
            meListener = db.collection("users").document(uid).addSnapshotListener { [weak self] snap, _ in
                let off = ((snap?.data()?["availability"] as? [String: Any])?["blockedDates"] as? [String]) ?? []
                Task { @MainActor in self?.myDaysOff = off }
            }
        }
    }

    /// Closed all day: a full day off, a special date set to closed, or a weekly closed day.
    /// A special date with hours opens a day that is normally closed.
    func isClosed(on date: Date, includingMine: Bool = true) -> Bool {
        let key = Self.ymd.string(from: date)
        if days.contains(key) || (includingMine && myDaysOff.contains(key)) { return true }
        if let special = hourExceptions.first(where: { $0.dateYmd == key }) {
            return special.closedAllDay || special.ranges.isEmpty
        }
        guard let weekly = weeklyHours else { return false }
        let index = (Calendar.current.component(.weekday, from: date) + 5) % 7 // Monday first
        guard weekly.days.indices.contains(index) else { return false }
        return weekly.days[index].isClosed || weekly.days[index].ranges.isEmpty
    }

    deinit {
        listener?.remove()
        meListener?.remove()
    }

    func blocks(on date: Date) -> [ScheduleBlock] {
        let key = Self.ymd.string(from: date)
        var out: [ScheduleBlock] = []
        if days.contains(key) {
            out.append(ScheduleBlock(id: "day-\(key)", kind: .allDay, dateYmd: key, startMinutes: 0, endMinutes: 24 * 60, label: dayLabels[key]))
        }
        out += ranges.filter { $0.dateYmd == key }
            .sorted { $0.startMinutes < $1.startMinutes }
            .map { ScheduleBlock(id: $0.id, kind: .range, dateYmd: key, startMinutes: $0.startMinutes, endMinutes: $0.endMinutes, label: $0.label) }
        return out
    }

    func hasBlocks(on date: Date) -> Bool { !blocks(on: date).isEmpty }

    static let maxDays = 180

    /// The entry on another date that matches `block` (same kind, hours and label).
    private func twin(of block: ScheduleBlock, on date: Date) -> ScheduleBlock? {
        blocks(on: date).first {
            $0.kind == block.kind && $0.startMinutes == block.startMinutes
                && $0.endMinutes == block.endMinutes && ($0.label ?? "") == (block.label ?? "")
        }
    }

    /// Back-to-back days that match are one run, such as a week of vacation. Oldest first.
    func run(containing block: ScheduleBlock) -> [ScheduleBlock] {
        guard let day = Self.ymd.date(from: block.dateYmd) else { return [block] }
        var out = [block]
        for step in [-1, 1] {
            for offset in 1..<Self.maxDays {
                guard let date = Calendar.current.date(byAdding: .day, value: step * offset, to: day),
                      let match = twin(of: block, on: date) else { break }
                if step < 0 { out.insert(match, at: 0) } else { out.append(match) }
            }
        }
        return out
    }

    /// The shop's lists without the given entries.
    private func without(_ targets: [ScheduleBlock]) -> (ranges: [BlockedTimeRange], days: [String], labels: [String: String]) {
        let ids = Set(targets.filter { $0.kind == .range }.map(\.id))
        let offDays = Set(targets.filter { $0.kind == .allDay }.map(\.dateYmd))
        var labels = dayLabels
        offDays.forEach { labels[$0] = nil }
        return (ranges.filter { !ids.contains($0.id) }, days.filter { !offDays.contains($0) }, labels)
    }

    /// Saves a block on every day from `date` through `endDate`, replacing the `targets` being edited.
    func save(date: Date, endDate: Date, allDay: Bool, startMinutes: Int, endMinutes: Int, label: String, replacing targets: [ScheduleBlock]) async -> Bool {
        var (nextRanges, nextDays, nextLabels) = without(targets)
        let trimmed = String(label.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        let lastKey = Self.ymd.string(from: endDate)
        var day = date
        var count = 0
        while Self.ymd.string(from: day) <= lastKey && count < Self.maxDays {
            let key = Self.ymd.string(from: day)
            if allDay {
                if !nextDays.contains(key) { nextDays.append(key) }
                if !trimmed.isEmpty { nextLabels[key] = trimmed }
            } else {
                // Keep the id when the same entry is only being changed.
                let keepId = count == 0 && targets.count == 1 && targets[0].kind == .range
                let id = keepId ? targets[0].id : "blk_" + UUID().uuidString.prefix(12).lowercased()
                nextRanges.append(BlockedTimeRange(id: id, dateYmd: key, startMinutes: startMinutes, endMinutes: endMinutes, label: trimmed))
            }
            count += 1
            guard let next = Calendar.current.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        nextDays.sort()
        return await write(ranges: nextRanges, days: nextDays, labels: nextLabels)
    }

    func delete(_ targets: [ScheduleBlock]) async -> Bool {
        let next = without(targets)
        return await write(ranges: next.ranges, days: next.days, labels: next.labels)
    }

    private func write(ranges nextRanges: [BlockedTimeRange], days nextDays: [String], labels nextLabels: [String: String]) async -> Bool {
        guard let tenantId, !isSaving else { return false }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        let sorted = nextRanges.sorted {
            $0.dateYmd != $1.dateYmd ? $0.dateYmd < $1.dateYmd : $0.startMinutes < $1.startMinutes
        }
        let rangeMaps = sorted.map { $0.firestoreMap() }
        do {
            try await db.collection("tenants").document(tenantId).updateData([
                "blockedTimeRanges": rangeMaps,
                "blockedDates": nextDays,
                "blockedDateLabels": nextLabels,
            ])
            // Mirror to the owner's own availability, like the web and Settings → Availability do.
            if let uid = Auth.auth().currentUser?.uid, let ownerUid, uid == ownerUid {
                try? await db.collection("users").document(uid).setData([
                    "availability": ["blockedTimeRanges": rangeMaps, "blockedDates": nextDays]
                ], merge: true)
            }
            ranges = sorted
            days = nextDays
            dayLabels = nextLabels
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}

/// Add or edit a block: start and end date, all day or a time range, optional label.
struct BlockTimeSheet: View {
    @ObservedObject var store: ShopBlockedTimeStore
    let editing: ScheduleBlock?
    let initialDate: Date
    @Environment(\.dismiss) private var dismiss

    @State private var date: Date
    @State private var endDate: Date
    @State private var wholeRun = false
    @State private var run: [ScheduleBlock] = []
    @State private var allDay: Bool
    @State private var start: Date
    @State private var end: Date
    @State private var label: String
    @State private var showDeleteConfirm = false
    @State private var localError: String?

    init(store: ShopBlockedTimeStore, editing: ScheduleBlock?, initialDate: Date) {
        self.store = store
        self.editing = editing
        self.initialDate = initialDate
        let cal = Calendar.current
        let day = editing.flatMap { ShopBlockedTimeStore.ymd.date(from: $0.dateYmd) } ?? cal.startOfDay(for: initialDate)
        _date = State(initialValue: day)
        _endDate = State(initialValue: day)
        _allDay = State(initialValue: editing?.kind == .allDay)
        let s = editing?.kind == .range ? editing!.startMinutes : 12 * 60
        let e = editing?.kind == .range ? editing!.endMinutes : 13 * 60
        _start = State(initialValue: cal.date(byAdding: .minute, value: s, to: cal.startOfDay(for: day)) ?? day)
        _end = State(initialValue: cal.date(byAdding: .minute, value: e, to: cal.startOfDay(for: day)) ?? day)
        _label = State(initialValue: editing?.label ?? "")
    }

    private func minutes(_ d: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    var body: some View {
        NavigationStack {
            Form {
                if run.count > 1 {
                    Section {
                        Picker("Change", selection: $wholeRun) {
                            Text("Just this day").tag(false)
                            Text("All \(run.count) days").tag(true)
                        }
                        .pickerStyle(.segmented)
                    }
                }
                Section {
                    DatePicker("Starts", selection: $date, displayedComponents: .date)
                    DatePicker("Ends", selection: $endDate, in: date..., displayedComponents: .date)
                    Toggle("All day", isOn: $allDay)
                    if !allDay {
                        DatePicker("From", selection: $start, displayedComponents: .hourAndMinute)
                        DatePicker("To", selection: $end, displayedComponents: .hourAndMinute)
                    }
                    TextField("Label (optional) — Lunch, Time off…", text: $label)
                        .textInputAutocapitalization(.sentences)
                } footer: {
                    Text((dayCount > 1 ? "\(dayCount) days. " : "") + "Online booking won't offer this time. Existing appointments stay booked.")
                }
                if let msg = localError ?? store.errorMessage {
                    Section { Text(msg).foregroundStyle(.red).font(.footnote) }
                }
                if editing != nil {
                    Section {
                        Button(role: .destructive) { showDeleteConfirm = true } label: {
                            HStack { Spacer(); Text(targets.count > 1 ? "Delete all \(targets.count) days" : "Delete blocked time"); Spacer() }
                        }
                        .disabled(store.isSaving)
                    }
                }
            }
            .navigationTitle(editing == nil ? "Block time" : "Blocked time")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(store.isSaving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(store.isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if store.isSaving {
                        ProgressView()
                    } else {
                        Button("Save") { Task { await save() } }
                    }
                }
            }
            .onAppear {
                if let editing, run.isEmpty { run = store.run(containing: editing) }
            }
            // Moving the start date keeps the same number of days.
            .onChange(of: date) { old, new in
                let span = Calendar.current.dateComponents([.day], from: old, to: endDate).day ?? 0
                endDate = Calendar.current.date(byAdding: .day, value: max(0, span), to: new) ?? new
            }
            .onChange(of: wholeRun) { _, all in
                guard let editing else { return }
                let first = all ? run.first?.dateYmd : editing.dateYmd
                let last = all ? run.last?.dateYmd : editing.dateYmd
                guard let start = first.flatMap({ ShopBlockedTimeStore.ymd.date(from: $0) }),
                      let end = last.flatMap({ ShopBlockedTimeStore.ymd.date(from: $0) }) else { return }
                date = start
                // After the start date's own adjustment has run.
                DispatchQueue.main.async { endDate = end }
            }
            .confirmationDialog(targets.count > 1 ? "Delete all \(targets.count) days?" : "Delete this blocked time?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    guard editing != nil else { return }
                    let doomed = targets
                    Task { if await store.delete(doomed) { dismiss() } }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    /// The saved entries that Save replaces and Delete removes.
    private var targets: [ScheduleBlock] {
        guard let editing else { return [] }
        return wholeRun ? run : [editing]
    }

    private var dayCount: Int {
        let cal = Calendar.current
        return (cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: endDate)).day ?? 0) + 1
    }

    private func save() async {
        localError = nil
        let s = minutes(start)
        let e = minutes(end)
        if !allDay && e <= s {
            localError = "The end time has to be after the start time."
            return
        }
        if dayCount > ShopBlockedTimeStore.maxDays {
            localError = "Block up to \(ShopBlockedTimeStore.maxDays) days at a time."
            return
        }
        if await store.save(date: date, endDate: endDate, allDay: allDay, startMinutes: s, endMinutes: e, label: label, replacing: targets) {
            dismiss()
        }
    }
}

/// Striped row used in the day's appointment list.
struct ScheduleBlockRow: View {
    let block: ScheduleBlock

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: block.kind == .allDay ? "moon.zzz" : "nosign")
                .foregroundStyle(AppDesign.textSecondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(block.title).font(.subheadline.weight(.semibold)).foregroundStyle(AppDesign.textPrimary)
                Text(block.timeLine).font(.caption).foregroundStyle(AppDesign.textSecondary)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(ScheduleBlockStripes().opacity(0.9))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(AppDesign.textSecondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        )
    }
}

/// Diagonal stripes for blocked time (matches the web calendar).
struct ScheduleBlockStripes: View {
    var body: some View {
        GeometryReader { geo in
            Path { path in
                let step: CGFloat = 10
                var x: CGFloat = -geo.size.height
                while x < geo.size.width {
                    path.move(to: CGPoint(x: x, y: geo.size.height))
                    path.addLine(to: CGPoint(x: x + geo.size.height, y: 0))
                    x += step
                }
            }
            .stroke(AppDesign.textSecondary.opacity(0.14), lineWidth: 4)
        }
        .background(AppDesign.textSecondary.opacity(0.05))
        .clipped()
    }
}
