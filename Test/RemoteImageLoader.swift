//
//  RemoteImageLoader.swift
//  Loads chat photos once and keeps them. A download keeps going when its bubble scrolls off screen
//  (SwiftUI's AsyncImage gives up then and never tries again), retries a couple of times, and the
//  photo is kept in memory and in the disk cache so scrolling back shows it right away.
//

import SwiftUI
import ImageIO

@MainActor
final class RemoteImageLoader {
    static let shared = RemoteImageLoader()

    private let memory = NSCache<NSURL, UIImage>()
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]
    private let session: URLSession

    private init() {
        memory.countLimit = 150
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 30 * 1024 * 1024, diskCapacity: 300 * 1024 * 1024)
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = 30
        session = URLSession(configuration: config)
    }

    func cached(_ url: URL) -> UIImage? {
        memory.object(forKey: url as NSURL)
    }

    /// The photo, or nil if it couldn't be loaded after a few tries.
    func image(for url: URL) async -> UIImage? {
        if let hit = cached(url) { return hit }
        if let running = inFlight[url] { return await running.value }
        let session = self.session
        // Not tied to the bubble: leaving the screen doesn't cancel it.
        let task = Task.detached(priority: .userInitiated) { () -> UIImage? in
            await Self.download(url, session: session)
        }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        if let image { memory.setObject(image, forKey: url as NSURL) }
        return image
    }

    /// "Try again": forget the cached copy so the next load starts fresh.
    func forget(_ url: URL) {
        memory.removeObject(forKey: url as NSURL)
        session.configuration.urlCache?.removeCachedResponse(for: URLRequest(url: url))
    }

    nonisolated private static func download(_ url: URL, session: URLSession) async -> UIImage? {
        let waits: [UInt64] = [0, 800_000_000, 2_000_000_000]
        for wait in waits {
            if wait > 0 { try? await Task.sleep(nanoseconds: wait) }
            do {
                let (data, response) = try await session.data(from: url)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 200
                if (400..<500).contains(status) && status != 408 && status != 429 {
                    return nil // Expired or refused: another try won't help.
                }
                guard (200..<300).contains(status) else { continue }
                if let image = decode(data) { return image }
                return nil
            } catch {
                continue
            }
        }
        return nil
    }

    /// Decodes at chat size (not full camera size) to keep memory low.
    nonisolated private static func decode(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 1400,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// A chat photo loaded with RemoteImageLoader.
struct RemotePhoto<Content: View, Loading: View, Failed: View>: View {
    let url: URL
    @ViewBuilder var content: (UIImage) -> Content
    @ViewBuilder var loading: () -> Loading
    /// Gets a "try again" action.
    @ViewBuilder var failed: (@escaping () -> Void) -> Failed

    @State private var image: UIImage?
    @State private var didFail = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if let shown = image ?? RemoteImageLoader.shared.cached(url) {
                content(shown)
            } else if didFail {
                failed {
                    RemoteImageLoader.shared.forget(url)
                    didFail = false
                    attempt += 1
                }
            } else {
                loading()
            }
        }
        .task(id: "\(url.absoluteString)#\(attempt)") {
            if let hit = RemoteImageLoader.shared.cached(url) {
                image = hit
                didFail = false
                return
            }
            image = nil
            let loaded = await RemoteImageLoader.shared.image(for: url)
            if Task.isCancelled && loaded == nil { return }
            image = loaded
            didFail = loaded == nil
        }
    }
}
