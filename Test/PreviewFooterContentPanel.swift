//
//  PreviewFooterContentPanel.swift
//
//  Footer ▸ Content: the shared Get Bookking footer, which parts it shows, social links, and extra links.
//  Same `webFooter` field and rules as the web editor's Footer content panel.
//

import SwiftUI

struct PreviewFooterContentPanel: View {
    @ObservedObject var viewModel: DesignViewModel
    var bridge: WebViewQuickEditBridge

    private struct Block: Identifiable {
        let key: String
        let label: String
        let on: Bool
        var hint: String? = nil
        var id: String { key }
    }

    private let blocks: [Block] = [
        Block(key: "showName", label: "Shop name", on: true),
        Block(key: "showNav", label: "Page links", on: true, hint: "Links to the pages you have turned on."),
        Block(key: "showSocial", label: "Social icons", on: true),
        Block(key: "showContact", label: "Contact details", on: true, hint: "Address, phone, and email from your business details."),
        Block(key: "showHours", label: "Hours", on: false, hint: "From your business hours."),
        Block(key: "showBook", label: "Book button", on: true)
    ]

    private var enabled: Bool { viewModel.footerFlag("enabled", defaultOn: false) }

    private func redraw() { bridge.sendDesign("footer", viewModel.footerPreviewPayload) }

    private func flagBinding(_ key: String, defaultOn: Bool) -> Binding<Bool> {
        Binding(
            get: { viewModel.footerFlag(key, defaultOn: defaultOn) },
            set: { viewModel.setFooterFlag(key, $0); redraw() }
        )
    }

    private func textBinding(_ key: String) -> Binding<String> {
        Binding(
            get: { viewModel.footerText(key) },
            set: { viewModel.setFooterText(key, $0.trimmingCharacters(in: .whitespaces)); redraw() }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: flagBinding("enabled", defaultOn: false)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Use the Get Bookking footer").font(.subheadline.weight(.medium))
                        Text("Off keeps this template’s own footer.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if enabled {
                    ForEach(blocks) { block in
                        Toggle(isOn: flagBinding(block.key, defaultOn: block.on)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(block.label).font(.subheadline)
                                if let hint = block.hint {
                                    Text(hint).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        if block.key == "showSocial", viewModel.footerFlag("showSocial", defaultOn: true) {
                            socialFields
                        }
                    }
                    linksEditor
                }
            }
        }
        .frame(maxHeight: 340)
    }

    private var socialFields: some View {
        VStack(spacing: 8) {
            labeledField("Instagram", placeholder: "@yourshop", text: Binding(
                get: { viewModel.instagramHandle },
                set: { viewModel.instagramHandle = $0.replacingOccurrences(of: "@", with: "").trimmingCharacters(in: .whitespaces); viewModel.scheduleFooterSave(); redraw() }
            ))
            labeledField("Facebook", placeholder: "Page name or link", text: textBinding("facebook"))
            labeledField("TikTok", placeholder: "@yourshop", text: textBinding("tiktok"))
            Text("Only the ones you fill in show an icon.").font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 4)
    }

    private func labeledField(_ title: String, placeholder: String, text: Binding<String>) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.caption).foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
            TextField(placeholder, text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private var linksEditor: some View {
        let links = viewModel.footerLinks
        return VStack(alignment: .leading, spacing: 8) {
            Text("Extra links").font(.subheadline.weight(.medium)).padding(.top, 6)
            Text("Gift cards, policies, a second location. Shown in a “More” column.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(Array(links.enumerated()), id: \.offset) { index, link in
                HStack(spacing: 6) {
                    TextField("Label", text: linkBinding(index, "label"))
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    TextField("example.com/page", text: linkBinding(index, "url"))
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Button {
                        var next = viewModel.footerLinks
                        guard next.indices.contains(index) else { return }
                        next.remove(at: index)
                        viewModel.setFooterLinks(next); redraw()
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Remove link \(index + 1)")
                }
            }
            if links.count < DesignViewModel.footerMaxLinks {
                Button("Add link") {
                    var next = viewModel.footerLinks
                    next.append(["label": "", "url": ""])
                    viewModel.setFooterLinks(next); redraw()
                }
                .font(.subheadline.weight(.medium))
            }
        }
    }

    private func linkBinding(_ index: Int, _ field: String) -> Binding<String> {
        Binding(
            get: { viewModel.footerLinks.indices.contains(index) ? viewModel.footerLinks[index][field] ?? "" : "" },
            set: { value in
                var next = viewModel.footerLinks
                guard next.indices.contains(index) else { return }
                next[index][field] = value.trimmingCharacters(in: .whitespaces)
                viewModel.setFooterLinks(next); redraw()
            }
        )
    }
}
