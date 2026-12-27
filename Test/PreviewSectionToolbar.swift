//
//  PreviewSectionToolbar.swift
//
//  The Edit toolbar while a page section is selected in the preview: Layout, Photo, Color, Buttons, Move,
//  Hide. Each tool opens a small panel above the bar; changes show in the preview right away (through the
//  site's design bridge) and save to the same fields as the web editor.
//

import SwiftUI
import PhotosUI

struct PreviewSectionToolbar: View {
    @ObservedObject var viewModel: DesignViewModel
    var bridge: WebViewQuickEditBridge
    let info: PreviewSectionInfo
    var onColor: () -> Void
    var onDone: () -> Void
    /// Logo settings, shown as a tool on the Header section only.
    var logoPanel: AnyView? = nil

    private enum Tool { case layout, photo, buttons, move, logo, content }

    @State private var tool: Tool?
    @State private var showPhotoPicker = false
    @State private var photoPickerItem: PhotosPickerItem?
    @State private var pendingPhotoSide = "left"
    @State private var confirmDelete = false

    // MARK: What this section offers

    private var theme: String { info.theme.isEmpty ? viewModel.webThemeId : info.theme }
    private var slot: String { SectionLayoutRules.slot(for: info) }
    private var layoutOptions: [SectionLayoutRules.Option] { SectionLayoutRules.layoutOptions(for: info, theme: theme) }
    private var canAlign: Bool { SectionLayoutRules.alignSlots.contains(slot) }
    /// The shared footer has its own arrangement, so the template footer layouts don't apply to it.
    private var usesSharedFooter: Bool { slot == "footer" && viewModel.footerFlag("enabled", defaultOn: false) }
    private var hasLayoutTool: Bool { !usesSharedFooter && (!layoutOptions.isEmpty || canAlign) }
    private var photoAllowed: Bool {
        // Classic and Stonecut About already have a photo; the site doesn't add a second one beside it.
        if info.sectionId == "about" && !theme.contains("luxe") { return false }
        return !info.sectionId.isEmpty && SectionLayoutRules.photoAllowed(sectionId: info.sectionId)
    }
    /// Template photo (flip or hide) when the section has no layouts of its own, like the web editor.
    private var ownPhotoOnly: Bool { info.ownPhoto && !info.sectionId.isEmpty && layoutOptions.isEmpty }
    private var hasPhotoTool: Bool { photoAllowed || ownPhotoOnly }
    private var hasColorTool: Bool { !info.surface.isEmpty || !info.surfaceKey.isEmpty }
    private var sectionPhoto: [String: Any]? { viewModel.webSectionPhotos[info.sectionId] }
    private var sectionPhotoUrl: String { (sectionPhoto?["url"] as? String) ?? "" }

    var body: some View {
        VStack(spacing: 6) {
            if let tool {
                panel(for: tool)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color(.systemBackground))
                            .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
                    )
            }
            bar
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoPickerItem, matching: .images)
        .onChange(of: photoPickerItem) { _, item in
            guard let item else { return }
            let side = pendingPhotoSide
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let photos = await viewModel.uploadSectionPhoto(sectionId: info.sectionId, side: side, imageData: data) {
                    sendSectionPhotos(photos)
                }
                photoPickerItem = nil
            }
        }
        .onChange(of: info.sectionId) { _, _ in tool = nil }
        .confirmationDialog("Delete this section?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete section", role: .destructive) { deleteBlock() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its words are deleted too.")
        }
    }

    // MARK: Added sections

    private func changeBlockItems(by delta: Int) {
        let id = info.sectionId
        let current = ((viewModel.webBlocks[id] as? [String: Any])?["count"] as? Int) ?? 3
        guard current + delta >= 1, current + delta <= DesignViewModel.maxBlockItems else { return }
        Task {
            guard let blocks = await viewModel.setBlockItemCount(id: id, count: current + delta) else { return }
            bridge.sendDesign("blocks", ["page": info.page, "webBlocks": blocks])
            bridge.sendDesign("native-select-section", ["id": id])
        }
    }

    private func deleteBlock() {
        let id = info.sectionId
        let page = info.page
        let order = info.order
        Task {
            guard let result = await viewModel.deletePageBlock(id: id, page: page, order: order) else { return }
            bridge.sendDesign("blocks", ["page": page, "webBlocks": result.blocks])
            bridge.sendDesign("page-sections", result.pageSections)
            bridge.sendDesign("native-list-sections", [:])
            await MainActor.run { onDone() }
        }
    }

    // MARK: Bar

    private var bar: some View {
        HStack(alignment: .center, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .center, spacing: 10) {
                    if hasLayoutTool { toolButton(.layout, title: "Layout", systemImage: "rectangle.3.group") }
                    if hasPhotoTool { toolButton(.photo, title: "Photo", systemImage: "photo") }
                    if hasColorTool {
                        actionButton(title: "Color", systemImage: "paintpalette") { tool = nil; onColor() }
                    }
                    if !info.buttons.isEmpty { toolButton(.buttons, title: info.buttons.count > 1 ? "Buttons" : "Button", systemImage: "capsule") }
                    if slot == "footer" { toolButton(.content, title: "Content", systemImage: "list.bullet.rectangle") }
                    if slot == "header", logoPanel != nil { toolButton(.logo, title: "Logo", systemImage: "crown") }
                    if info.isMovable { toolButton(.move, title: "Move", systemImage: "arrow.up.arrow.down") }
                    if info.isBlock, info.blockType == "faq" || info.blockType == "policies" {
                        let noun = info.blockType == "faq" ? "question" : "policy"
                        actionButton(title: "Add", systemImage: "plus") { changeBlockItems(by: 1) }
                            .accessibilityLabel("Add \(noun)")
                        actionButton(title: "Remove", systemImage: "minus") { changeBlockItems(by: -1) }
                            .accessibilityLabel("Remove last \(noun)")
                    }
                    if info.isBlock {
                        actionButton(title: "Delete", systemImage: "trash") { confirmDelete = true }
                    }
                    if !info.sectionId.isEmpty {
                        actionButton(title: info.hidden ? "Show" : "Hide", systemImage: info.hidden ? "eye" : "eye.slash") {
                            toggleHidden()
                        }
                    }
                }
                .padding(.horizontal, 2)
            }
            .frame(maxWidth: .infinity)

            VStack(spacing: 4) {
                Text(info.label)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .frame(maxWidth: 72)
                Button("Done") { onDone() }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(.systemBackground))
                .shadow(color: .black.opacity(0.1), radius: 12, y: 4)
        )
    }

    private func toolButton(_ t: Tool, title: String, systemImage: String) -> some View {
        let isOn = tool == t
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) { tool = isOn ? nil : t }
        } label: {
            toolLabel(title: title, systemImage: systemImage, isOn: isOn)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func actionButton(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            toolLabel(title: title, systemImage: systemImage, isOn: false)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func toolLabel(title: String, systemImage: String, isOn: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 40, height: 40)
                .background(isOn ? Color.accentColor.opacity(0.15) : Color(.systemGray6))
                .clipShape(Circle())
                .overlay { if isOn { Circle().strokeBorder(Color.accentColor, lineWidth: 2) } }
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
        }
    }

    // MARK: Panels

    @ViewBuilder
    private func panel(for t: Tool) -> some View {
        switch t {
        case .layout: layoutPanel
        case .photo: photoPanel
        case .buttons: buttonsPanel
        case .move: movePanel
        case .logo: logoPanel
        case .content: PreviewFooterContentPanel(viewModel: viewModel, bridge: bridge)
        }
    }

    private var currentLayout: String {
        viewModel.webSectionLayouts[slot] ?? SectionLayoutRules.defaultLayout(slot: slot, theme: theme)
    }

    private var layoutPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !layoutOptions.isEmpty {
                Text("Layout").font(.subheadline.weight(.medium))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(layoutOptions) { opt in
                            // A section photo replaces the template layout, so none is picked while one is set.
                            let isOn = opt.id == currentLayout && sectionPhotoUrl.isEmpty
                            Button { pickLayout(opt.id) } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: SectionLayoutRules.symbol(for: opt.id, slot: slot))
                                        .font(.system(size: 20))
                                        .frame(width: 64, height: 44)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(isOn ? Color.primary : Color(.systemGray4), lineWidth: isOn ? 2 : 1)
                                        )
                                    Text(opt.label)
                                        .font(.caption2)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.center)
                                        .frame(width: 70)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(opt.label)
                            .accessibilityAddTraits(isOn ? .isSelected : [])
                        }
                    }
                }
            }
            if canAlign {
                HStack(spacing: 10) {
                    Text("Align").font(.subheadline)
                    Picker("Align", selection: Binding(
                        get: { viewModel.webSectionLayouts[slot + "Align"] ?? (info.align.isEmpty ? "left" : info.align) },
                        set: { value in
                            Task {
                                let map = await viewModel.setSectionLayout(key: slot + "Align", value: value)
                                bridge.sendDesign("layouts", map)
                            }
                        }
                    )) {
                        Image(systemName: "text.alignleft").tag("left")
                        Image(systemName: "text.aligncenter").tag("center")
                        Image(systemName: "text.alignright").tag("right")
                    }
                    .pickerStyle(.segmented)
                }
            }
        }
    }

    private func pickLayout(_ value: String) {
        Task {
            let map = await viewModel.setSectionLayout(key: slot, value: value)
            bridge.sendDesign("layouts", map)
            if photoAllowed, !sectionPhotoUrl.isEmpty {
                sendSectionPhotos(await viewModel.setSectionPhoto(sectionId: info.sectionId, nil))
            }
        }
    }

    @ViewBuilder
    private var photoPanel: some View {
        if ownPhotoOnly {
            let side: String = {
                if let p = sectionPhoto, (p["own"] as? Bool) == true, let s = p["side"] as? String, s == "right" || s == "none" { return s }
                return info.ownPhotoSide == "right" || info.ownPhotoSide == "none" ? info.ownPhotoSide : "left"
            }()
            VStack(alignment: .leading, spacing: 8) {
                Text("Photo").font(.subheadline.weight(.medium))
                Picker("Photo", selection: Binding(
                    get: { side },
                    set: { next in
                        Task {
                            sendSectionPhotos(await viewModel.setSectionPhoto(
                                sectionId: info.sectionId,
                                next == "left" ? nil : ["own": true, "side": next]
                            ))
                        }
                    }
                )) {
                    Text("No photo").tag("none")
                    Text("Left").tag("left")
                    Text("Right").tag("right")
                }
                .pickerStyle(.segmented)
            }
        } else {
            let side: String = sectionPhotoUrl.isEmpty ? "none" : ((sectionPhoto?["side"] as? String) == "right" ? "right" : "left")
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Photo beside the text").font(.subheadline.weight(.medium))
                    Spacer(minLength: 8)
                    if viewModel.isUploadingSectionPhoto {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(sectionPhotoUrl.isEmpty ? "Choose photo" : "Replace photo") {
                            pendingPhotoSide = side == "right" ? "right" : "left"
                            showPhotoPicker = true
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                }
                Picker("Photo side", selection: Binding(
                    get: { side },
                    set: { next in
                        if next == "none" {
                            Task { sendSectionPhotos(await viewModel.setSectionPhoto(sectionId: info.sectionId, nil)) }
                        } else if sectionPhotoUrl.isEmpty {
                            pendingPhotoSide = next
                            showPhotoPicker = true
                        } else {
                            let url = sectionPhotoUrl
                            Task { sendSectionPhotos(await viewModel.setSectionPhoto(sectionId: info.sectionId, ["url": url, "side": next])) }
                        }
                    }
                )) {
                    Text("No photo").tag("none")
                    Text("Left").tag("left")
                    Text("Right").tag("right")
                }
                .pickerStyle(.segmented)
            }
        }
    }

    private var buttonsPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(info.buttons, id: \.key) { button in
                if info.buttons.count > 1 {
                    Text(button.label).font(.caption).foregroundStyle(.secondary)
                }
                Picker(button.label, selection: Binding(
                    get: { viewModel.webButtonStyles[button.key] ?? "solid" },
                    set: { look in
                        Task {
                            let map = await viewModel.setButtonStyle(key: button.key, look: look)
                            bridge.sendDesign("button-styles", ["webButtonStyles": map])
                        }
                    }
                )) {
                    Text("Solid").tag("solid")
                    Text("Outline").tag("outline")
                    Text("Pill").tag("pill")
                    Text("Link").tag("link")
                }
                .pickerStyle(.segmented)
            }
        }
    }

    private var movePanel: some View {
        let index = info.position ?? 0
        let count = info.items.count
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(info.label).font(.subheadline.weight(.medium))
                Text("\(index + 1) of \(count) on this page").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            moveButton(systemImage: "arrow.up", label: "Move up", enabled: index > 0) { move(by: -1) }
            moveButton(systemImage: "arrow.down", label: "Move down", enabled: index < count - 1) { move(by: 1) }
        }
    }

    private func moveButton(systemImage: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 40, height: 40)
                .background(Color(.systemGray6))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }

    // MARK: Actions

    private func move(by step: Int) {
        guard let from = info.position else { return }
        let to = from + step
        guard to >= 0, to < info.items.count else { return }
        var order = info.order
        order.insert(order.remove(at: from), at: to)
        Task {
            let payload = await viewModel.savePageSections(page: info.page, order: order)
            bridge.sendDesign("page-sections", payload)
        }
    }

    private func toggleHidden() {
        Task {
            let payload = await viewModel.savePageSections(
                page: info.page,
                order: info.order.isEmpty ? [info.sectionId] : info.order,
                toggleHiddenId: info.sectionId,
                currentlyHidden: info.hidden
            )
            bridge.sendDesign("page-sections", payload)
        }
    }

    private func sendSectionPhotos(_ photos: [String: [String: Any]]) {
        bridge.sendDesign("section-photos", ["webSectionPhotos": photos])
    }
}
