//
//  InstagramInbox.swift
//  Instagram DM extras: photos, videos and reels (played in the app), story replies and mentions,
//  "Message unsent", "Delete from Get Bookking", marking a thread seen, and saving older media.
//

import SwiftUI
import AVKit
import FirebaseFunctions

enum InstagramInboxAPI {
    private static var functions: Functions {
        Functions.functions(region: Constants.Firebase.cloudFunctionsRegion)
    }

    /// Hides a message (messageId) or the whole conversation in Get Bookking only.
    static func hide(threadId: String, messageId: String? = nil) async throws {
        var payload: [String: Any] = ["threadId": threadId]
        if let messageId { payload["messageId"] = messageId }
        do {
            _ = try await functions.httpsCallable("hideInstagramInboxItem").call(payload)
        } catch {
            throw NSError(domain: "Instagram", code: -1, userInfo: [NSLocalizedDescriptionKey: FirebaseFunctionsErrorHelper.message(from: error)])
        }
    }

    /// Saves our own copies of older photos and videos in this conversation (Instagram's links expire).
    /// Runs once per conversation on the server. Best effort; errors are ignored.
    static func repairMedia(threadId: String) {
        Task { _ = try? await functions.httpsCallable("repairInstagramThreadMedia").call(["threadId": threadId]) }
    }

    /// Lets the client see "Seen". Best effort; errors are ignored.
    static func markSeen(threadId: String) {
        Task { _ = try? await functions.httpsCallable("markInstagramThreadSeen").call(["threadId": threadId]) }
    }
}

/// "Message unsent" placeholder where the client's deleted message was.
struct InstagramUnsentBubble: View {
    var body: some View {
        Label("Message unsent", systemImage: "arrow.uturn.backward")
            .font(.footnote.italic())
            .foregroundStyle(AppDesign.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(AppDesign.chipBorder, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            )
    }
}

/// Photos, videos/reels and story media in an Instagram message. Several photos or videos show as one
/// bubble you swipe sideways ("1/5"). Photos open the photo viewer; videos play full screen.
/// A "Reel" / "Post" / "Story" tag sits on the first tile.
struct InstagramMediaGroup: View {
    let message: Message
    let isAdmin: Bool
    var onOpenPhotos: (([URL], Int) -> Void)? = nil
    /// Where "Open in Instagram" goes when a photo won't load (this client's Instagram chat).
    var chatLink: URL? = nil

    @State private var playing: InstagramPlayback?

    struct Item: Identifiable {
        let id: Int
        let url: URL?
        let kind: String
    }

    private var items: [Item] {
        let urls = message.mediaUrls.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return urls.enumerated().compactMap { index, raw in
            guard !raw.isEmpty else { return nil }
            let kind = index < message.mediaKinds.count ? message.mediaKinds[index] : Self.guessKind(raw)
            return Item(id: index, url: URL(string: raw), kind: kind)
        }
    }

    private var photoURLs: [URL] {
        items.filter { $0.kind == "image" }.compactMap(\.url)
    }

    static func guessKind(_ raw: String) -> String {
        let path = (raw.components(separatedBy: "?").first ?? raw).lowercased()
        if path.hasSuffix(".mp4") || path.hasSuffix(".mov") || path.hasSuffix(".m4v") { return "video" }
        if path.hasSuffix(".m4a") || path.hasSuffix(".mp3") { return "audio" }
        return "image"
    }

    /// The shared post itself, else this client's Instagram chat.
    private var instagramLink: URL? {
        if let raw = message.igShare?.url, let url = URL(string: raw), url.scheme == "https" { return url }
        return chatLink
    }

    var body: some View {
        VStack(alignment: isAdmin ? .trailing : .leading, spacing: 6) {
            let list = items
            let visual = list.filter { $0.kind != "audio" }
            let tag = message.igShare?.tagLabel
            let page = playerPage
            if list.isEmpty, page == nil, let share = message.igShare {
                InstagramMissingTile(label: share.unavailableLabel, link: instagramLink)
            }
            if let caption = cardCaption, page != nil || !visual.isEmpty {
                // Shared reel/post: the caption sits in a box under the media; tapping it opens Instagram.
                VStack(spacing: 0) {
                    mediaContent(visual, page: page, tag: tag)
                        .environment(\.instagramTileFlatBottom, true)
                    InstagramCaptionBox(text: caption, link: instagramLink)
                }
                .frame(width: page != nil ? 170 : Self.width(of: visual))
                .background(AppDesign.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(AppDesign.chipBorder, lineWidth: 0.5)
                )
            } else {
                mediaContent(visual, page: page, tag: tag)
            }
            ForEach(list.filter { $0.kind == "audio" }) { item in
                tile(for: item, tag: nil, size: nil)
            }
            if let caption = message.igShare?.storyCaption {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(AppDesign.textSecondary)
            }
        }
        .fullScreenCover(item: $playing) { playback in
            if let page = InstagramPage.link(playback.url.absoluteString) {
                InstagramPostPlayerView(page: page)
            } else {
                InstagramVideoPlayerView(url: playback.url)
            }
        }
    }

    /// A shared reel/post with no file we can show, only its Instagram page: plays in Instagram's player.
    private var playerPage: URL? {
        guard items.allSatisfy({ $0.kind == "missing" }) else { return nil }
        return InstagramPage.link(message.igShare?.url)
    }

    @ViewBuilder
    private func mediaContent(_ visual: [Item], page: URL?, tag: String?) -> some View {
        if let page {
            Button { playing = InstagramPlayback(url: page) } label: {
                InstagramPostTile(page: page, tag: tag ?? "Reel")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(InstagramPage.isPost(page) ? "View post" : "Play reel")
        } else {
            visualContent(visual, tag: tag)
        }
    }

    /// A shared reel's or post's caption (stories use their own one-line label instead).
    private var cardCaption: String? {
        guard let share = message.igShare, share.storyCaption == nil else { return nil }
        let title = (share.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }

    /// Width of the media above a caption box.
    private static func width(of visual: [Item]) -> CGFloat {
        if visual.count > 1 { return 220 }
        switch visual.first?.kind {
        case "video", "missing": return 170
        default: return 220
        }
    }

    @ViewBuilder
    private func visualContent(_ visual: [Item], tag: String?) -> some View {
        if visual.count > 1 {
            InstagramMediaCarousel(count: visual.count) { index, size in
                tile(for: visual[index], tag: index == 0 ? tag : nil, size: size)
            }
        } else if let only = visual.first {
            tile(for: only, tag: tag, size: nil)
        }
    }

    /// size: the carousel's page size; nil for a single tile at its own size.
    @ViewBuilder
    private func tile(for item: Item, tag: String?, size: CGSize?) -> some View {
        switch item.kind {
        case "missing":
            InstagramMissingTile(label: missingLabel(for: item), link: instagramLink, size: size)
        case "video", "audio":
            if let url = item.url {
                Button { playing = InstagramPlayback(url: url) } label: {
                    InstagramVideoTile(url: url, isAudio: item.kind == "audio", tag: tag, size: size)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.kind == "audio" ? "Play voice message" : "Play \(tag ?? "video")")
            }
        default:
            if let url = item.url {
                InstagramPhotoTile(
                    url: url,
                    tag: tag,
                    isAdmin: isAdmin,
                    playsOnFailure: message.igShare?.isReel == true,
                    instagramLink: instagramLink,
                    size: size
                ) {
                    let photos = photoURLs
                    onOpenPhotos?(photos, photos.firstIndex(of: url) ?? 0)
                } onFailed: {
                    // Older messages saved a shared reel's video as a photo: try playing it.
                    playing = InstagramPlayback(url: url)
                }
            }
        }
    }

    private func missingLabel(for item: Item) -> String {
        if let share = message.igShare { return share.unavailableLabel }
        let guess = Self.guessKind(item.url?.absoluteString ?? "")
        return guess == "video" ? "Video no longer available" : "Photo no longer available"
    }
}

/// Several photos/videos in one bubble: swipe sideways, "2/5" in the corner, dots underneath.
struct InstagramMediaCarousel<Page: View>: View {
    let count: Int
    @ViewBuilder var page: (Int, CGSize) -> Page

    @State private var index = 0
    private let size = CGSize(width: 220, height: 280)
    @Environment(\.instagramTileFlatBottom) private var flatBottom

    var body: some View {
        VStack(spacing: 6) {
            TabView(selection: $index) {
                ForEach(0..<count, id: \.self) { i in
                    page(i, size)
                        .frame(width: size.width, height: size.height)
                        .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(width: size.width, height: size.height)
            .clipShape(InstagramTileShape(flatBottom: flatBottom))
            .overlay(alignment: .topTrailing) {
                Text("\(index + 1)/\(count)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.5)))
                    .padding(8)
                    .allowsHitTesting(false)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(count) photos and videos, \(index + 1) of \(count). Swipe to see more.")
            if count <= 10 {
                HStack(spacing: 5) {
                    ForEach(0..<count, id: \.self) { i in
                        Circle()
                            .fill(i == index ? AppDesign.textSecondary : AppDesign.chipBorder)
                            .frame(width: 6, height: 6)
                    }
                }
                .accessibilityHidden(true)
            }
        }
    }
}

/// Caption of a shared reel/post, in a box under the media. Tapping it opens Instagram.
private struct InstagramCaptionBox: View {
    let text: String
    let link: URL?
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            if let link { openURL(link) }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text(text)
                    .font(.caption)
                    .foregroundStyle(AppDesign.textPrimary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if link != nil {
                    Divider().overlay(AppDesign.chipBorder.opacity(0.6))
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.up.right.square")
                        Text("View on Instagram")
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right")
                            .font(.caption2)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppDesign.brandWarm)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(link == nil)
        .accessibilityLabel(link == nil ? text : "\(text). View on Instagram")
    }
}

/// Media tiles inside a caption box have square bottom corners so the box sits flush under them.
private struct InstagramTileFlatBottomKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var instagramTileFlatBottom: Bool {
        get { self[InstagramTileFlatBottomKey.self] }
        set { self[InstagramTileFlatBottomKey.self] = newValue }
    }
}

struct InstagramTileShape: Shape {
    var flatBottom = false
    func path(in rect: CGRect) -> Path {
        let bottom: CGFloat = flatBottom ? 0 : 16
        return UnevenRoundedRectangle(
            topLeadingRadius: 16,
            bottomLeadingRadius: bottom,
            bottomTrailingRadius: bottom,
            topTrailingRadius: 16,
            style: .continuous
        ).path(in: rect)
    }
}

struct InstagramPlayback: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

private struct InstagramTag: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.black.opacity(0.45)))
            .padding(8)
    }
}

private struct InstagramPhotoTile: View {
    let url: URL
    let tag: String?
    let isAdmin: Bool
    /// Only a shared reel may really be a video saved as a photo; a plain photo never turns into a video tile.
    var playsOnFailure = false
    var instagramLink: URL?
    /// Carousel page size; nil for a single photo.
    var size: CGSize?
    var onOpen: () -> Void
    var onFailed: () -> Void
    @Environment(\.instagramTileFlatBottom) private var flatBottom

    private var width: CGFloat { size?.width ?? 220 }

    var body: some View {
        RemotePhoto(url: url) { image in
            Button(action: onOpen) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: size?.height ?? 280)
                    .clipped()
                    .overlay(alignment: .topLeading) { if let tag { InstagramTag(text: tag) } }
                    .clipShape(InstagramTileShape(flatBottom: flatBottom))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tag.map { "View \($0.lowercased())" } ?? "View photo")
        } loading: {
            VStack(spacing: 8) {
                ProgressView()
                Text("Loading photo")
                    .font(.caption)
                    .foregroundStyle(AppDesign.textSecondary)
            }
            .frame(width: width, height: size?.height ?? 160)
            .background(isAdmin ? AppDesign.messageSentBackground : AppDesign.searchBackground)
            .clipShape(InstagramTileShape(flatBottom: flatBottom))
        } failed: { retry in
            if playsOnFailure {
                Button(action: onFailed) {
                    InstagramVideoTile(url: url, isAudio: false, tag: tag, loadThumbnail: false, size: size)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Play")
            } else {
                InstagramPhotoFailedTile(link: instagramLink, size: size, onRetry: retry)
            }
        }
    }
}

/// A photo that didn't load: open it in Instagram, or try again. Never shown as a video.
private struct InstagramPhotoFailedTile: View {
    var link: URL?
    var size: CGSize?
    var onRetry: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "photo.badge.exclamationmark")
                .font(.title3)
            Text("Photo didn't load")
                .font(.footnote)
            if let link {
                Button("Open in Instagram") { openURL(link) }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppDesign.brandWarm)
            }
            Button("Try again", action: onRetry)
                .font(.footnote)
                .foregroundStyle(AppDesign.textSecondary)
        }
        .foregroundStyle(AppDesign.textSecondary)
        .padding(12)
        .frame(width: size?.width ?? 220, height: size?.height ?? 160)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(AppDesign.chipBorder, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        )
    }
}

/// Video or reel tile: first frame, play button, length.
struct InstagramVideoTile: View {
    let url: URL
    var isAudio = false
    var tag: String?
    var loadThumbnail = true
    /// Carousel page size; nil for the usual tile size.
    var size: CGSize? = nil

    @State private var thumbnail: UIImage?
    @Environment(\.instagramTileFlatBottom) private var flatBottom
    @State private var duration: String?

    var body: some View {
        ZStack {
            Rectangle().fill(Color(white: 0.27))
            if let thumbnail {
                Image(uiImage: thumbnail).resizable().scaledToFill()
            }
            if isAudio {
                Image(systemName: "waveform")
                    .font(.largeTitle)
                    .foregroundStyle(.white.opacity(0.7))
                    .offset(y: -44)
            }
            Image(systemName: "play.fill")
                .font(.title2)
                .foregroundStyle(Color(white: 0.17))
                .frame(width: 50, height: 50)
                .background(Circle().fill(.white.opacity(0.88)))
        }
        .frame(width: size?.width ?? (isAudio ? 200 : 170), height: size?.height ?? (isAudio ? 140 : 250))
        .clipped()
        .overlay(alignment: .topLeading) {
            if let tag { InstagramTag(text: tag) } else if isAudio { InstagramTag(text: "Voice message") }
        }
        .overlay(alignment: .bottomTrailing) {
            if let duration {
                Text(duration)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .shadow(radius: 2)
                    .padding(8)
            }
        }
        .clipShape(InstagramTileShape(flatBottom: flatBottom))
        .task(id: url) {
            guard loadThumbnail else { return }
            await load()
        }
    }

    private func load() async {
        let asset = AVURLAsset(url: url)
        if let length = try? await asset.load(.duration), length.isNumeric, length.seconds > 0 {
            let total = Int(length.seconds.rounded())
            duration = String(format: "%d:%02d", total / 60, total % 60)
        }
        guard !isAudio else { return }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 400, height: 600)
        if let frame = try? await generator.image(at: .zero).image {
            thumbnail = UIImage(cgImage: frame)
        }
    }
}

/// Dashed tile for a file Instagram no longer has.
struct InstagramMissingTile: View {
    let label: String
    var link: URL?
    var size: CGSize? = nil
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "film")
                .font(.title3)
            Text(label)
                .font(.footnote)
                .multilineTextAlignment(.center)
            if let link {
                Button("Open in Instagram") { openURL(link) }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppDesign.brandWarm)
            }
        }
        .foregroundStyle(AppDesign.textSecondary)
        .padding(12)
        .frame(width: size?.width ?? 170, height: size?.height ?? (link == nil ? 100 : 124))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(AppDesign.chipBorder, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        )
    }
}

/// Full-screen player with sound. "Save" downloads the file and opens the share sheet (Save Video).
struct InstagramVideoPlayerView: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var failed = false
    @State private var savedFile: URL?
    @State private var isPreparingSave = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if failed {
                VStack(spacing: 8) {
                    Image(systemName: "film").font(.title)
                    Text("This video is no longer available.")
                }
                .foregroundStyle(.white.opacity(0.8))
            } else if let player {
                VideoPlayer(player: player)
                    .ignoresSafeArea(edges: .bottom)
            } else {
                ProgressView().tint(.white)
            }
        }
        .overlay(alignment: .top) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(.white.opacity(0.15)))
                }
                .accessibilityLabel("Close")
                Spacer()
                if let savedFile {
                    ShareLink(item: savedFile) {
                        Text("Save").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    }
                } else if !failed {
                    Button {
                        Task { await prepareSave() }
                    } label: {
                        if isPreparingSave { ProgressView().tint(.white) } else {
                            Text("Save").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        }
                    }
                    .disabled(isPreparingSave)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .task { await start() }
        .onDisappear { player?.pause() }
    }

    private func start() async {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        let asset = AVURLAsset(url: url)
        let playable = (try? await asset.load(.isPlayable)) ?? false
        guard playable else {
            failed = true
            return
        }
        let newPlayer = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        player = newPlayer
        newPlayer.play()
    }

    private func prepareSave() async {
        isPreparingSave = true
        defer { isPreparingSave = false }
        guard let (temp, response) = try? await URLSession.shared.download(from: url) else { return }
        let type = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? ""
        let ext = type.contains("quicktime") ? "mov" : type.hasPrefix("audio") ? "m4a" : "mp4"
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("Instagram-\(UUID().uuidString.prefix(8)).\(ext)")
        try? FileManager.default.removeItem(at: dest)
        guard (try? FileManager.default.moveItem(at: temp, to: dest)) != nil else { return }
        savedFile = dest
    }
}
