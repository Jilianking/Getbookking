//
//  MessageSelection.swift
//  Select messages in a conversation (texts or Instagram), then delete them from Get Bookking,
//  forward them to other clients, or share them outside the app.
//

import SwiftUI
import Combine
import FirebaseFunctions

/// Shared between the Messages top bar (⋯, Cancel, "2 selected") and the open conversation.
final class MessageThreadChrome: ObservableObject {
    @Published var isSelecting = false
    @Published var selectedIds: Set<String> = []
    /// Bumped by the top bar's "Delete conversation" on an Instagram conversation.
    @Published var hideInstagramThreadRequest = 0

    func start(with id: String? = nil) {
        selectedIds = id.map { [$0] } ?? []
        isSelecting = true
    }

    func reset() {
        isSelecting = false
        selectedIds = []
    }

    func toggle(_ id: String) {
        if selectedIds.contains(id) { selectedIds.remove(id) } else { selectedIds.insert(id) }
    }
}

enum MessageSelectionAPI {
    private static var functions: Functions {
        Functions.functions(region: Constants.Firebase.cloudFunctionsRegion)
    }

    private static func call(_ name: String, _ payload: [String: Any]) async throws {
        do {
            _ = try await functions.httpsCallable(name).call(payload)
        } catch {
            throw NSError(domain: "Messages", code: -1, userInfo: [NSLocalizedDescriptionKey: FirebaseFunctionsErrorHelper.message(from: error)])
        }
    }

    /// Hides messages in Get Bookking only. The client still has them.
    static func hide(threadId: String, messageIds: [String]) async throws {
        try await call("hideInboxMessages", ["threadId": threadId, "messageIds": messageIds])
    }

    struct Media {
        let url: String
        let kind: String
    }

    /// Files we can resend: our saved copies only (Instagram's own links expire and can't be sent on).
    static func forwardableMedia(_ message: Message) -> [Media] {
        message.mediaUrls.enumerated().compactMap { index, raw in
            let url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard url.hasPrefix("https://firebasestorage.googleapis.com/") else { return nil }
            let kind = index < message.mediaKinds.count ? message.mediaKinds[index] : InstagramMediaGroup.guessKind(url)
            guard kind != "missing" else { return nil }
            return Media(url: url, kind: kind)
        }
    }

    static func forwardableText(_ message: Message) -> String {
        guard !message.igUnsent else { return "" }
        return message.content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Sends the messages, in order, to one conversation.
    static func forward(_ messages: [Message], to target: SmsThreadSummary) async throws {
        for message in messages where !message.igUnsent {
            let text = forwardableText(message)
            let media = forwardableMedia(message)
            if target.isInstagram {
                if !text.isEmpty {
                    try await call("sendClientInstagramMessage", ["threadId": target.threadId, "body": text, "clientName": target.clientName])
                }
                for item in media {
                    try await call("sendClientInstagramMessage", ["threadId": target.threadId, "mediaUrl": item.url, "mediaKind": item.kind])
                }
            } else {
                // Texts carry photos (up to 10); videos and extra photos go as links.
                let photos = media.filter { $0.kind == "image" }.map(\.url)
                let attached = Array(photos.prefix(Message.maxPhotosPerText))
                let links = media.filter { !attached.contains($0.url) }.map(\.url)
                let body = ([text] + links).filter { !$0.isEmpty }.joined(separator: "\n")
                guard !body.isEmpty || !attached.isEmpty else { continue }
                var payload: [String: Any] = [
                    "to": target.clientPhoneForSend,
                    "body": body,
                    "clientName": target.clientName,
                    "threadId": target.threadId,
                ]
                if !attached.isEmpty {
                    payload["mediaUrls"] = attached
                    if body.isEmpty { payload["threadPreview"] = Message.photoThreadPreview(count: attached.count) }
                }
                try await call("sendClientSms", payload)
            }
        }
    }
}

/// Bottom bar while selecting: trash on the left, forward / share on the right.
struct MessageSelectionBar: View {
    let count: Int
    let canDelete: Bool
    let canForward: Bool
    var onDelete: () -> Void
    var onForward: () -> Void
    var onShare: () -> Void

    var body: some View {
        HStack {
            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 20, weight: .medium))
                    .frame(width: 44, height: 44)
            }
            .disabled(count == 0 || !canDelete)
            .accessibilityLabel("Delete selected messages")

            Spacer()
            Text(count == 0 ? "Tap messages to select" : "\(count) selected")
                .font(.footnote)
                .foregroundStyle(AppDesign.textSecondary)
            Spacer()

            Menu {
                if canForward {
                    Button(action: onForward) {
                        Label("Forward to a client", systemImage: "arrowshape.turn.up.right")
                    }
                }
                Button(action: onShare) {
                    Label("Share…", systemImage: "square.and.arrow.up")
                }
            } label: {
                Image(systemName: "arrowshape.turn.up.right")
                    .font(.system(size: 20, weight: .medium))
                    .frame(width: 44, height: 44)
            }
            .disabled(count == 0)
            .accessibilityLabel("Forward or share selected messages")
        }
        .foregroundStyle(AppDesign.textPrimary)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(AppDesign.cardBackground)
        .overlay(alignment: .top) { Divider() }
    }
}

/// Circle beside a message while selecting.
struct MessageSelectCircle: View {
    let isOn: Bool
    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(isOn ? AppDesign.brandDark : AppDesign.chipBorder, lineWidth: 1.5)
                .background(Circle().fill(isOn ? AppDesign.brandDark : Color.clear))
            if isOn {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }
}

/// Pick conversations to forward to.
struct ForwardMessagesSheet: View {
    let messages: [Message]
    let sourceThreadId: String
    let threads: [SmsThreadSummary]
    var onSent: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var search = ""
    @State private var picked: Set<String> = []
    @State private var isSending = false
    @State private var resultMessage: String?

    private var candidates: [SmsThreadSummary] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let digits = query.filter(\.isNumber)
        return threads.filter { thread in
            guard thread.threadId != sourceThreadId, !thread.isHiddenFromInbox else { return false }
            guard !query.isEmpty else { return true }
            if thread.clientName.lowercased().contains(query) { return true }
            if let handle = thread.igUsername?.lowercased(), handle.contains(query.trimmingCharacters(in: CharacterSet(charactersIn: "@"))) { return true }
            if !digits.isEmpty, thread.clientPhoneForSend.filter(\.isNumber).contains(digits) { return true }
            return false
        }
    }

    private func canReceive(_ thread: SmsThreadSummary) -> Bool {
        guard thread.isInstagram else { return true }
        guard let expires = thread.igWindowExpiresAt else { return false }
        return expires > Date()
    }

    private var hasVideo: Bool {
        messages.contains { message in MessageSelectionAPI.forwardableMedia(message).contains { $0.kind != "image" } }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(candidates) { thread in
                    let enabled = canReceive(thread)
                    Button {
                        guard enabled else { return }
                        if picked.contains(thread.threadId) { picked.remove(thread.threadId) } else { picked.insert(thread.threadId) }
                    } label: {
                        HStack(spacing: 12) {
                            MessageSelectCircle(isOn: picked.contains(thread.threadId))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(thread.clientName.isEmpty ? "Client" : thread.clientName)
                                    .foregroundStyle(AppDesign.textPrimary)
                                Text(subtitle(for: thread, enabled: enabled))
                                    .font(.caption)
                                    .foregroundStyle(AppDesign.textSecondary)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                        .opacity(enabled ? 1 : 0.45)
                    }
                    .buttonStyle(.plain)
                    .disabled(isSending)
                }
                if hasVideo {
                    Text("Videos go as a link in texts.")
                        .font(.caption)
                        .foregroundStyle(AppDesign.textSecondary)
                        .listRowBackground(Color.clear)
                }
            }
            .searchable(text: $search, prompt: "Search clients and conversations")
            .navigationTitle(messages.count == 1 ? "Forward 1 message" : "Forward \(messages.count) messages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(isSending)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSending {
                        ProgressView()
                    } else {
                        Button("Send") { Task { await send() } }
                            .fontWeight(.semibold)
                            .disabled(picked.isEmpty)
                    }
                }
            }
            .alert("Forward", isPresented: Binding(
                get: { resultMessage != nil },
                set: { if !$0 { resultMessage = nil } }
            )) {
                Button("OK", role: .cancel) { resultMessage = nil }
            } message: {
                Text(resultMessage ?? "")
            }
        }
    }

    private func subtitle(for thread: SmsThreadSummary, enabled: Bool) -> String {
        if thread.isInstagram { return enabled ? "Instagram · reply open" : "Instagram · reply window closed" }
        return PhoneFormatting.displayUS(thread.clientPhoneForSend)
    }

    private func send() async {
        let targets = threads.filter { picked.contains($0.threadId) }
        isSending = true
        var failures: [String] = []
        var failedIds: Set<String> = []
        for target in targets {
            do {
                try await MessageSelectionAPI.forward(messages, to: target)
            } catch {
                failures.append("\(target.clientName): \(error.localizedDescription)")
                failedIds.insert(target.threadId)
            }
        }
        isSending = false
        if failures.isEmpty {
            onSent()
            dismiss()
        } else {
            // Leave only the ones that failed picked, so Send retries just those.
            picked = failedIds
            resultMessage = "Sent to \(targets.count - failures.count) of \(targets.count).\n" + failures.joined(separator: "\n")
        }
    }
}

/// Downloads the selected messages' photos and videos, then opens the iPhone share sheet.
struct MessageShareLoader: View {
    let messages: [Message]
    @Environment(\.dismiss) private var dismiss
    @State private var items: [Any]?

    var body: some View {
        Group {
            if let items {
                MessageActivitySheet(items: items) { dismiss() }
                    .ignoresSafeArea()
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Getting your messages ready…")
                        .font(.footnote)
                        .foregroundStyle(AppDesign.textSecondary)
                    Button("Cancel") { dismiss() }
                        .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { await prepare() }
        .presentationDetents([.medium, .large])
    }

    private func prepare() async {
        var out: [Any] = []
        let text = messages.map { MessageSelectionAPI.forwardableText($0) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        if !text.isEmpty { out.append(text) }
        for message in messages where !message.igUnsent {
            for (index, raw) in message.mediaUrls.enumerated() {
                let kind = index < message.mediaKinds.count ? message.mediaKinds[index] : InstagramMediaGroup.guessKind(raw)
                guard kind != "missing", let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else { continue }
                if let file = await download(url, kind: kind) { out.append(file) }
            }
            // A shared reel/post we only have a link for: share the link.
            if message.mediaUrls.isEmpty, let page = InstagramPage.link(message.igShare?.url) { out.append(page) }
        }
        items = out.isEmpty ? [""] : out
    }

    private func download(_ url: URL, kind: String) async -> URL? {
        guard let (temp, response) = try? await URLSession.shared.download(from: url) else { return nil }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        let type = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let ext: String
        if type.contains("png") { ext = "png" }
        else if type.contains("quicktime") { ext = "mov" }
        else if type.hasPrefix("video") || kind == "video" { ext = "mp4" }
        else if type.hasPrefix("audio") || kind == "audio" { ext = "m4a" }
        else { ext = "jpg" }
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("Message-\(UUID().uuidString.prefix(8)).\(ext)")
        guard (try? FileManager.default.moveItem(at: temp, to: dest)) != nil else { return nil }
        return dest
    }
}

/// iPhone share sheet that closes its holder when the person finishes or cancels.
private struct MessageActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    var onFinish: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in onFinish() }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
