import SwiftUI
import AVKit
import Photos
import FirebaseFirestore

// MARK: - Model

/// One photo, video or file from a client's texts, Instagram DMs or booking requests.
struct ClientMediaItem: Identifiable, Hashable {
    /// post: a shared Instagram reel or post we only have a link for (plays in Instagram's player).
    enum Kind: String { case image, video, file, post }
    enum Source: String, CaseIterable {
        case text, instagram, booking

        var filterTitle: String {
            switch self {
            case .text: return "Texts"
            case .instagram: return "Instagram"
            case .booking: return "Booking"
            }
        }

        var label: String {
            switch self {
            case .text: return "Text"
            case .instagram: return "Instagram"
            case .booking: return "Booking request"
            }
        }

        var systemImage: String {
            switch self {
            case .text: return "message.fill"
            case .instagram: return "camera"
            case .booking: return "calendar"
            }
        }
    }

    let id: String
    let url: URL
    let kind: Kind
    let source: Source
    let date: Date
    /// False when the shop sent it.
    let fromClient: Bool
    /// Conversation it came from (texts and Instagram).
    let threadId: String?
    /// Booking request it came from.
    let bookingId: String?
}

// MARK: - Loading

enum ClientMediaLoader {
    /// Everything the client sent or was sent, newest first. Hidden and unsent messages are left out.
    static func load(
        tenantId: String,
        phone: String?,
        instagramThreadId: String?,
        instagramUsername: String?,
        bookings: [BookingRequest]
    ) async -> [ClientMediaItem] {
        let db = Firestore.firestore()
        let tenant = db.collection("tenants").document(tenantId)
        let threadsCol = tenant.collection("smsThreads")

        var threadIds = Set<String>()
        if let e164 = PhoneFormatting.e164US(phone) {
            threadIds.insert(e164)
            // Team member lines use their own thread ids for the same client.
            if let snap = try? await threadsCol.whereField("counterpartPhone", isEqualTo: e164).getDocuments() {
                snap.documents.forEach { threadIds.insert($0.documentID) }
            }
        }
        if let ig = instagramThreadId, PhoneFormatting.isInstagramThreadId(ig) {
            threadIds.insert(ig)
        }
        let handle = (instagramUsername ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        if !handle.isEmpty,
           let snap = try? await threadsCol.whereField("igUsername", isEqualTo: handle).getDocuments() {
            snap.documents.forEach { threadIds.insert($0.documentID) }
        }

        var items: [ClientMediaItem] = []
        await withTaskGroup(of: [ClientMediaItem].self) { group in
            for threadId in threadIds {
                group.addTask { await threadMedia(threadId: threadId, tenant: tenant) }
            }
            for await chunk in group { items.append(contentsOf: chunk) }
        }
        items.append(contentsOf: bookingMedia(bookings))

        var seen = Set<String>()
        return items
            .sorted { $0.date > $1.date }
            .filter { seen.insert($0.url.absoluteString).inserted }
    }

    private static func threadMedia(threadId: String, tenant: DocumentReference) async -> [ClientMediaItem] {
        // A conversation deleted from Get Bookking stays out until the client writes again.
        if let thread = try? await tenant.collection("smsThreads").document(threadId).getDocument(),
           let data = thread.data(),
           let hiddenAt = (data["hiddenAt"] as? Timestamp)?.dateValue() {
            let last = (data["lastMessageAt"] as? Timestamp)?.dateValue() ?? .distantPast
            if last <= hiddenAt { return [] }
        }
        guard let snap = try? await tenant.collection("smsLog")
            .whereField("threadId", isEqualTo: threadId)
            .getDocuments() else { return [] }

        let source: ClientMediaItem.Source = threadId.hasPrefix("ig:") ? .instagram : .text
        var out: [ClientMediaItem] = []
        for doc in snap.documents {
            let data = doc.data()
            if data["hiddenAt"] != nil || (data["igUnsent"] as? Bool ?? false) { continue }
            let sorted = InstagramPage.sort(
                urls: (data["mediaUrls"] as? [Any] ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) },
                kinds: (data["mediaKinds"] as? [Any] ?? []).map { ($0 as? String) ?? "" },
                share: InstagramShare.from(data["igShare"])
            )
            let urls = sorted.urls
            let kinds = sorted.kinds
            let page = kinds.allSatisfy { $0 == "missing" } && kinds.count >= urls.count
                ? InstagramPage.link(sorted.share?.url) : nil
            guard !urls.isEmpty || page != nil else { continue }
            let date = (data["createdAt"] as? Timestamp)?.dateValue() ?? Date()
            let fromClient = (data["direction"] as? String ?? "").lowercased() != "outbound"
            if let page {
                out.append(ClientMediaItem(
                    id: "\(doc.documentID)_post",
                    url: page,
                    kind: .post,
                    source: source,
                    date: date,
                    fromClient: fromClient,
                    threadId: threadId,
                    bookingId: nil
                ))
                continue
            }
            for (i, raw) in urls.enumerated() {
                guard raw.lowercased().hasPrefix("https://"), let url = URL(string: raw) else { continue }
                let stored = i < kinds.count ? kinds[i] : ""
                let kind: ClientMediaItem.Kind
                switch stored.isEmpty ? guessKind(raw) : stored {
                case "missing", "audio": continue
                case "video": kind = .video
                default: kind = .image
                }
                out.append(ClientMediaItem(
                    id: "\(doc.documentID)_\(i)",
                    url: url,
                    kind: kind,
                    source: source,
                    date: date,
                    fromClient: fromClient,
                    threadId: threadId,
                    bookingId: nil
                ))
            }
        }
        return out
    }

    private static func bookingMedia(_ bookings: [BookingRequest]) -> [ClientMediaItem] {
        var out: [ClientMediaItem] = []
        for booking in bookings {
            guard let responses = booking.formResponses else { continue }
            let bookingId = booking.documentId ?? booking.id
            var index = 0
            for key in ["referenceImages", "attachments"] {
                guard let value = BookingRequestDetailModel.valueForResponseKey(key, in: responses) else { continue }
                for url in BookingRequestDetailModel.normalizedURLs(from: value) where url.scheme == "https" {
                    out.append(ClientMediaItem(
                        id: "booking_\(bookingId)_\(index)",
                        url: url,
                        kind: BookingRequestDetailModel.isPDFURL(url) ? .file : .image,
                        source: .booking,
                        date: booking.createdAt ?? .distantPast,
                        fromClient: true,
                        threadId: nil,
                        bookingId: bookingId
                    ))
                    index += 1
                }
            }
        }
        return out
    }

    static func guessKind(_ raw: String) -> String {
        let path = (raw.split(separator: "?").first.map(String.init) ?? raw).removingPercentEncoding?.lowercased() ?? raw.lowercased()
        if [".mp4", ".mov", ".m4v", ".3gp", ".3g2", ".webm"].contains(where: path.hasSuffix) { return "video" }
        if [".m4a", ".mp3"].contains(where: path.hasSuffix) { return "audio" }
        return "image"
    }
}

// MARK: - Photos tab

struct ClientPhotosTab: View {
    let items: [ClientMediaItem]
    let isLoading: Bool
    var onShowConversation: (ClientMediaItem) -> Void
    var onOpenBooking: (ClientMediaItem) -> Void

    @State private var filter: ClientMediaItem.Source?
    @State private var viewing: ClientMediaViewerSelection?
    @State private var playingPost: InstagramPlayback?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 3)

    private var visible: [ClientMediaItem] {
        guard let filter else { return items }
        return items.filter { $0.source == filter }
    }

    private var sources: [ClientMediaItem.Source] {
        ClientMediaItem.Source.allCases.filter { s in items.contains { $0.source == s } }
    }

    /// Month sections, newest first.
    private var sections: [(title: String, items: [ClientMediaItem])] {
        let cal = Calendar.current
        let thisYear = cal.component(.year, from: Date())
        var order: [String] = []
        var groups: [String: [ClientMediaItem]] = [:]
        for item in visible {
            let year = cal.component(.year, from: item.date)
            let title = item.date.formatted(year == thisYear ? .dateTime.month(.wide) : .dateTime.month(.wide).year())
            if groups[title] == nil { order.append(title) }
            groups[title, default: []].append(item)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isLoading && items.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.top, 40)
            } else if items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "photo.on.rectangle")
                        .font(.largeTitle)
                        .foregroundStyle(AppDesign.textSecondary)
                    Text("Nothing here yet")
                        .font(.headline)
                    Text("Photos and videos from texts, Instagram, and booking requests show up here.")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
                .padding(.horizontal, 24)
            } else {
                if sources.count > 1 { filterRow }
                ForEach(sections, id: \.title) { section in
                    Text(section.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AppDesign.textSecondary)
                        .padding(.top, 6)
                    LazyVGrid(columns: columns, spacing: 3) {
                        ForEach(section.items) { item in
                            Button {
                                if item.kind == .post {
                                    playingPost = InstagramPlayback(url: item.url)
                                    return
                                }
                                let list = visible.filter { $0.kind != .post }
                                viewing = ClientMediaViewerSelection(
                                    items: list,
                                    startIndex: list.firstIndex(of: item) ?? 0
                                )
                            } label: {
                                ClientMediaTile(item: item)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .fullScreenCover(item: $playingPost) { InstagramPostPlayerView(page: $0.url) }
        .fullScreenCover(item: $viewing) { selection in
            ClientMediaViewer(
                items: selection.items,
                startIndex: selection.startIndex,
                onShowConversation: onShowConversation,
                onOpenBooking: onOpenBooking
            )
        }
    }

    private var filterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                filterChip(title: "All \(items.count)", isOn: filter == nil) { filter = nil }
                ForEach(sources, id: \.self) { source in
                    filterChip(title: source.filterTitle, isOn: filter == source) { filter = source }
                }
            }
        }
    }

    private func filterChip(title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(isOn ? Color.white : AppDesign.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(isOn ? AppDesign.brandDark : AppDesign.cardBackground)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(isOn ? Color.clear : AppDesign.chipBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

struct ClientMediaViewerSelection: Identifiable {
    let id = UUID()
    let items: [ClientMediaItem]
    let startIndex: Int
}

/// Square grid tile with a small source badge.
private struct ClientMediaTile: View {
    let item: ClientMediaItem

    private var kindLabel: String {
        switch item.kind {
        case .image: return "Photo"
        case .video: return "Video"
        case .file: return "File"
        case .post: return InstagramPage.isPost(item.url) ? "Post" : "Reel"
        }
    }

    var body: some View {
        Color(white: 0.85)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                switch item.kind {
                case .image:
                    AsyncImage(url: item.url) { phase in
                        switch phase {
                        case .success(let image): image.resizable().scaledToFill()
                        case .failure: Image(systemName: "photo").foregroundStyle(.secondary)
                        default: ProgressView()
                        }
                    }
                case .video:
                    ClientMediaVideoThumb(url: item.url)
                case .post:
                    ZStack {
                        Color(white: 0.27)
                        Image(systemName: InstagramPage.isPost(item.url) ? "photo" : "play.fill")
                            .font(.title3)
                            .foregroundStyle(.white)
                    }
                case .file:
                    VStack(spacing: 4) {
                        Image(systemName: "doc.text").font(.title2)
                        Text("PDF").font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(AppDesign.textSecondary)
                }
            }
            .clipped()
            .overlay(alignment: .bottomLeading) {
                Image(systemName: item.source.systemImage)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(.black.opacity(0.55)))
                    .padding(4)
            }
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .accessibilityLabel("\(kindLabel) from \(item.source.label), \(item.date.formatted(date: .abbreviated, time: .omitted))")
    }
}

/// First frame, play icon and length.
private struct ClientMediaVideoThumb: View {
    let url: URL
    @State private var thumbnail: UIImage?
    @State private var duration: String?

    var body: some View {
        ZStack {
            Color(white: 0.27)
            if let thumbnail {
                Image(uiImage: thumbnail).resizable().scaledToFill()
            }
            Image(systemName: "play.fill")
                .font(.title3)
                .foregroundStyle(.white)
                .shadow(radius: 3)
        }
        .overlay(alignment: .bottomTrailing) {
            if let duration {
                Text(duration)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .background(RoundedRectangle(cornerRadius: 4).fill(.black.opacity(0.55)))
                    .padding(4)
            }
        }
        .task(id: url) {
            let asset = AVURLAsset(url: url)
            if let length = try? await asset.load(.duration), length.isNumeric, length.seconds > 0 {
                let total = Int(length.seconds.rounded())
                duration = String(format: "%d:%02d", total / 60, total % 60)
            }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 300, height: 300)
            if let frame = try? await generator.image(at: .zero).image {
                thumbnail = UIImage(cgImage: frame)
            }
        }
    }
}

// MARK: - Full-screen viewer

struct ClientMediaViewer: View {
    let items: [ClientMediaItem]
    var onShowConversation: (ClientMediaItem) -> Void
    var onOpenBooking: (ClientMediaItem) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var index: Int
    @State private var isZoomed = false
    @State private var isWorking = false
    @State private var notice: String?

    init(
        items: [ClientMediaItem],
        startIndex: Int,
        onShowConversation: @escaping (ClientMediaItem) -> Void,
        onOpenBooking: @escaping (ClientMediaItem) -> Void
    ) {
        self.items = items
        self.onShowConversation = onShowConversation
        self.onOpenBooking = onOpenBooking
        _index = State(initialValue: min(max(0, startIndex), max(0, items.count - 1)))
    }

    private var current: ClientMediaItem? {
        items.indices.contains(index) ? items[index] : nil
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            TabView(selection: $index) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    page(for: item, isActive: i == index)
                        .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .scrollDisabled(isZoomed)
            footer
        }
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .top) {
            if let notice {
                Text(notice)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(.white))
                    .padding(.top, 64)
                    .transition(.opacity)
            }
        }
        .onChange(of: index) { _, _ in isZoomed = false }
    }

    @ViewBuilder
    private func page(for item: ClientMediaItem, isActive: Bool) -> some View {
        switch item.kind {
        case .image:
            ZoomableRemoteImagePage(url: item.url, isZoomed: $isZoomed)
        case .video:
            ClientMediaVideoPage(url: item.url, isActive: isActive)
        case .file:
            VStack(spacing: 14) {
                Image(systemName: "doc.text").font(.system(size: 48))
                Link("Open file", destination: item.url)
                    .font(.headline)
            }
            .foregroundStyle(.white)
        case .post:
            // Opened in Instagram's player from the grid instead.
            EmptyView()
        }
    }

    private var header: some View {
        HStack {
            Button("Done") { dismiss() }
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 70, alignment: .leading)
            Spacer()
            if let current {
                VStack(spacing: 2) {
                    Text("\(current.source.label) · \(current.date.formatted(.dateTime.month(.abbreviated).day()))")
                        .font(.subheadline.weight(.semibold))
                    Text("\(index + 1) of \(items.count) · \(current.fromClient ? "From client" : "You sent")")
                        .font(.caption)
                        .opacity(0.7)
                }
                .foregroundStyle(.white)
            }
            Spacer()
            Button {
                Task { await share() }
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.headline)
                    .foregroundStyle(.white)
            }
            .frame(width: 70, alignment: .trailing)
            .disabled(isWorking)
            .accessibilityLabel("Share")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var footer: some View {
        VStack(spacing: 8) {
            if let current {
                if current.threadId != nil {
                    footerButton("Show in conversation") {
                        dismiss()
                        onShowConversation(current)
                    }
                } else if current.bookingId != nil {
                    footerButton("Open booking request") {
                        dismiss()
                        onOpenBooking(current)
                    }
                }
                if current.kind != .file {
                    footerButton(isWorking ? "Saving…" : "Save to Photos") {
                        Task { await saveToPhotos(current) }
                    }
                    .disabled(isWorking)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private func footerButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .overlay(Capsule().stroke(.white.opacity(0.35), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: Save and share

    /// Downloads to a temp file with the right extension.
    private func download(_ item: ClientMediaItem) async throws -> URL {
        let (temp, response) = try await URLSession.shared.download(from: item.url)
        let type = ((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let ext: String
        if item.kind == .video {
            ext = type.contains("quicktime") ? "mov" : type.contains("3gpp") ? "3gp" : "mp4"
        } else if item.kind == .file {
            ext = "pdf"
        } else {
            ext = type.contains("png") ? "png" : type.contains("heic") ? "heic" : type.contains("gif") ? "gif" : "jpg"
        }
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("Get-Bookking-\(UUID().uuidString.prefix(8)).\(ext)")
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: temp, to: dest)
        return dest
    }

    @MainActor
    private func saveToPhotos(_ item: ClientMediaItem) async {
        isWorking = true
        defer { isWorking = false }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            show("Allow Photos access in Settings to save.")
            return
        }
        do {
            let file = try await download(item)
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: item.kind == .video ? .video : .photo, fileURL: file, options: nil)
            }
            show("Saved to Photos")
        } catch {
            show("Couldn't save. Try again.")
        }
    }

    @MainActor
    private func share() async {
        guard let current else { return }
        isWorking = true
        defer { isWorking = false }
        guard let file = try? await download(current) else {
            show("Couldn't prepare to share.")
            return
        }
        let activity = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        guard let presenter = Self.topViewController() else { return }
        if let popover = activity.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(x: presenter.view.bounds.maxX - 40, y: presenter.view.safeAreaInsets.top + 20, width: 1, height: 1)
        }
        presenter.present(activity, animated: true)
    }

    private func show(_ text: String) {
        withAnimation { notice = text }
        Task {
            try? await Task.sleep(for: .seconds(2))
            await MainActor.run { withAnimation { notice = nil } }
        }
    }

    @MainActor
    private static func topViewController(
        base: UIViewController? = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController
    ) -> UIViewController? {
        if let nav = base as? UINavigationController { return topViewController(base: nav.visibleViewController) }
        if let tab = base as? UITabBarController { return topViewController(base: tab.selectedViewController) }
        if let presented = base?.presentedViewController { return topViewController(base: presented) }
        return base
    }
}

/// Plays only while its page is showing.
private struct ClientMediaVideoPage: View {
    let url: URL
    let isActive: Bool
    @State private var player: AVPlayer?
    @State private var failed = false

    var body: some View {
        ZStack {
            if failed {
                VStack(spacing: 8) {
                    Image(systemName: "film").font(.title)
                    Text("This video is no longer available.")
                }
                .foregroundStyle(.white.opacity(0.8))
            } else if let player {
                VideoPlayer(player: player)
            } else {
                ProgressView().tint(.white)
            }
        }
        .task(id: isActive) {
            guard isActive else {
                player?.pause()
                return
            }
            if player == nil {
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
                let asset = AVURLAsset(url: url)
                guard (try? await asset.load(.isPlayable)) ?? false else {
                    failed = true
                    return
                }
                player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
            }
            player?.play()
        }
        .onDisappear { player?.pause() }
    }
}
