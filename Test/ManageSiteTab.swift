//
//  ManageSiteTab.swift
//
//  Manage ▸ Site ▸ Search and sharing: the title and description Google shows for the website, in one form.
//  Saved to `seoTitle` and `seoDescription` (same fields and limits the AI assistant uses).
//  Empty means the site uses the business name.
//

import SwiftUI

/// Manage ▸ Site: settings that apply to the whole website, not one page.
struct ManageSiteTabContent: View {
    @ObservedObject var viewModel: DesignViewModel

    @State private var title = ""
    @State private var descriptionText = ""
    @State private var isSaving = false
    @State private var justSaved = false
    @State private var didLoad = false
    @FocusState private var focused: Field?

    private enum Field { case title, description }

    private var titleLimit: Int { DesignViewModel.seoTitleLimit }
    private var descriptionLimit: Int { DesignViewModel.seoDescriptionLimit }

    private var controlsDisabled: Bool {
        !viewModel.hasTenant || viewModel.isLoading || viewModel.isDemoReadOnly
    }

    private var siteHost: String {
        let url = viewModel.publicSiteUrl
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
        return url.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private var shownTitle: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return t }
        let name = viewModel.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Your business" : name
    }

    private var changed: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines) != viewModel.seoTitle
            || descriptionText.trimmingCharacters(in: .whitespacesAndNewlines) != viewModel.seoDescription
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ManageSectionHeader("How you look in Google")
            ManageCard {
                VStack(alignment: .leading, spacing: 3) {
                    if !siteHost.isEmpty {
                        Text(siteHost).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(shownTitle)
                        .font(.headline)
                        .foregroundStyle(Color.blue)
                        .lineLimit(2)
                    let d = descriptionText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !d.isEmpty {
                        Text(d).font(.footnote).foregroundStyle(.secondary).lineLimit(4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }

            ManageSectionHeader("Search and sharing")
            ManageCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Title").font(.body.weight(.medium))
                    TextField("Your business name", text: $title, axis: .vertical)
                        .lineLimit(1...3)
                        .focused($focused, equals: .title)
                        .onChange(of: title) { _, new in
                            justSaved = false
                            if new.count > titleLimit { title = String(new.prefix(titleLimit)) }
                        }
                    HStack {
                        Text("Shows in Google and the browser tab.")
                        Spacer()
                        Text("\(title.count) / \(titleLimit)")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                ManageCardDivider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("Description").font(.body.weight(.medium))
                    TextField("Tell people what you do", text: $descriptionText, axis: .vertical)
                        .lineLimit(3...6)
                        .focused($focused, equals: .description)
                        .onChange(of: descriptionText) { _, new in
                            justSaved = false
                            if new.count > descriptionLimit { descriptionText = String(new.prefix(descriptionLimit)) }
                        }
                    HStack {
                        Text("The line under the title. Google may use its own words.")
                        Spacer()
                        Text("\(descriptionText.count) / \(descriptionLimit)")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .disabled(controlsDisabled)

            Text("Leave the title empty to use your business name.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button {
                focused = nil
                Task {
                    isSaving = true
                    let ok = await viewModel.saveSearchAndSharing(title: title, description: descriptionText)
                    isSaving = false
                    justSaved = ok
                }
            } label: {
                Group {
                    if isSaving {
                        ProgressView()
                    } else {
                        Text(justSaved ? "Saved" : "Save").fontWeight(.semibold)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isSaving || !changed || controlsDisabled)
        }
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            title = viewModel.seoTitle
            descriptionText = viewModel.seoDescription
        }
        .onChange(of: viewModel.seoTitle) { _, _ in resyncIfUntouched() }
        .onChange(of: viewModel.seoDescription) { _, _ in resyncIfUntouched() }
    }

    /// The saved values load after this tab can already be on screen; fill the form once they arrive.
    private func resyncIfUntouched() {
        guard !changed || (title.isEmpty && descriptionText.isEmpty) else { return }
        title = viewModel.seoTitle
        descriptionText = viewModel.seoDescription
    }
}
