//
//  PreviewSectionsPanel.swift
//
//  The Sections tool in the Edit toolbar: the page's sections in order. Drag to reorder, tap the eye to
//  show or hide, tap a name to open that section's tools. Header and footer are pinned (they can't move or
//  hide) and open like any other section. Changes show in the preview right away and save to the same
//  field as the web editor (webPage).
//

import SwiftUI

struct PreviewSectionsPanel: View {
    @ObservedObject var viewModel: DesignViewModel
    var bridge: WebViewQuickEditBridge
    let list: PreviewSectionList?
    /// Reorder and hide go into Undo / Redo.
    var history: QuickEditHistoryStore
    /// Called after a row is tapped to open a section, so the panel can close.
    var onOpened: () -> Void

    @State private var items: [PreviewSectionInfo.Item] = []
    @State private var timedOut = false
    @State private var loadTask: Task<Void, Never>?

    private var page: String { list?.page ?? "home" }
    private var rowHeight: CGFloat { 46 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sections")
                .font(.subheadline.weight(.semibold))

            if let list, list.hasHeader {
                pinnedRow(title: "Header", note: "Always first") { open(kind: "header") }
            }

            if items.isEmpty {
                VStack(spacing: 8) {
                    if list != nil {
                        Text("Sections can be moved on your Home page.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else if timedOut {
                        Text("Couldn't load the sections. Check your connection, then try again.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("Try again") { requestList() }
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    } else {
                        ProgressView()
                        Text("Loading…")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 80)
            } else {
                List {
                    ForEach(items, id: \.id) { item in
                        row(item)
                            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .frame(height: rowHeight)
                    }
                    .onMove(perform: move)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.editMode, .constant(.active))
                .frame(height: min(CGFloat(items.count) * rowHeight + 8, 250))
            }

            if list != nil, page == "home" { addSectionRow }

            if let list, list.hasFooter {
                pinnedRow(title: "Footer", note: "Always last") { open(kind: "footer") }
            }
        }
        .onAppear { requestList() }
        .onDisappear { loadTask?.cancel() }
        .onChange(of: list) { _, new in
            if let new {
                items = new.items
                timedOut = false
                loadTask?.cancel()
            }
        }
    }

    // MARK: Add section

    private var addSectionRow: some View {
        let full = viewModel.blockCount(page: page) >= DesignViewModel.maxBlocksPerPage
        return Menu {
            Button { addSection("text") } label: { Label("Text box", systemImage: "text.alignleft") }
            Button { addSection("faq") } label: { Label("FAQ", systemImage: "questionmark.circle") }
            Button { addSection("policies") } label: { Label("Policies", systemImage: "doc.text") }
            Button { addSection("hours") } label: { Label("Hours and map", systemImage: "mappin.and.ellipse") }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus")
                Text(full ? "Section limit reached" : "Add section")
            }
            .font(.subheadline.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 40)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5]))
            )
        }
        .menuOrder(.fixed)
        .disabled(full)
    }

    private func addSection(_ type: String) {
        let order = items.map(\.id)
        Task {
            guard let added = await viewModel.addPageBlock(type: type, page: page, order: order) else { return }
            bridge.sendDesign("blocks", ["page": page, "webBlocks": added.blocks])
            bridge.sendDesign("page-sections", added.pageSections)
            bridge.sendDesign("native-list-sections", [:])
            // Open the new section so its words can be edited right away.
            try? await Task.sleep(nanoseconds: 350_000_000)
            bridge.sendDesign("native-select-section", ["id": added.id])
            await MainActor.run { onOpened() }
        }
    }

    // MARK: Rows

    private func row(_ item: PreviewSectionInfo.Item) -> some View {
        HStack(spacing: 10) {
            Button { open(id: item.id) } label: {
                Text(item.label)
                    .font(.subheadline)
                    .foregroundStyle(item.hidden ? Color.secondary : Color.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button { toggleHidden(item) } label: {
                Image(systemName: item.hidden ? "eye.slash" : "eye")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(item.hidden ? Color.secondary : Color.primary)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.hidden ? "Show \(item.label)" : "Hide \(item.label)")
        }
        .padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(.systemGray6)))
        .padding(.vertical, 2)
    }

    private func pinnedRow(title: String, note: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .frame(height: rowHeight - 6)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.accentColor.opacity(0.10)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(note.lowercased())")
    }

    // MARK: Actions

    private func requestList() {
        if let list { items = list.items }
        timedOut = false
        bridge.sendDesign("native-list-sections", [:])
        // A site that can't answer (offline, or an older version) shouldn't leave this spinning.
        loadTask?.cancel()
        loadTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { if list == nil { timedOut = true } }
        }
    }

    private func open(id: String) {
        bridge.sendDesign("native-select-section", ["id": id])
        onOpened()
    }

    private func open(kind: String) {
        bridge.sendDesign("native-select-section", ["kind": kind])
        onOpened()
    }

    private func snapshot(order: [String]) -> PageSectionsSnapshot {
        PageSectionsSnapshot(order: order, hidden: viewModel.hiddenSections(page: page).sorted())
    }

    private func move(from offsets: IndexSet, to destination: Int) {
        let before = snapshot(order: items.map(\.id))
        items.move(fromOffsets: offsets, toOffset: destination)
        let order = items.map(\.id)
        history.recordSections(page: page, before: before, after: PageSectionsSnapshot(order: order, hidden: before.hidden))
        Task {
            let payload = await viewModel.savePageSections(page: page, order: order)
            bridge.sendDesign("page-sections", payload)
            bridge.sendDesign("native-list-sections", [:])
        }
    }

    private func toggleHidden(_ item: PreviewSectionInfo.Item) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        let before = snapshot(order: items.map(\.id))
        var hiddenAfter = Set(before.hidden)
        if item.hidden { hiddenAfter.remove(item.id) } else { hiddenAfter.insert(item.id) }
        history.recordSections(
            page: page,
            before: before,
            after: PageSectionsSnapshot(order: before.order, hidden: hiddenAfter.sorted())
        )
        items[index] = PreviewSectionInfo.Item(id: item.id, label: item.label, hidden: !item.hidden)
        let order = items.map(\.id)
        Task {
            let payload = await viewModel.savePageSections(
                page: page, order: order, toggleHiddenId: item.id, currentlyHidden: item.hidden
            )
            bridge.sendDesign("page-sections", payload)
            bridge.sendDesign("native-list-sections", [:])
        }
    }
}
