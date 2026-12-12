import SwiftUI
import WebKit
import AVFoundation

// MARK: - Page links

/// For some shared reels and posts Instagram sends the post's page (instagram.com/reel/...) instead of a
/// file. Get Bookking plays those in Instagram's own player.
enum InstagramPage {
    /// The clean page link, or nil when this is a file or anything else.
    static func link(_ raw: String?) -> URL? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              let match = raw.firstMatch(
                of: /(?i)^https:\/\/(?:www\.)?instagram\.com\/(?:[A-Za-z0-9._]+\/)?(reels?|p|tv)\/([A-Za-z0-9_\-]{8,60})(?:[\/?#]|$)/
              ) else { return nil }
        let kind = match.1.lowercased() == "reels" ? "reel" : match.1.lowercased()
        return URL(string: "https://www.instagram.com/\(kind)/\(match.2)/")
    }

    /// A /p/ link can be a photo; everything else is a video.
    static func isPost(_ page: URL) -> Bool { page.path.hasPrefix("/p/") }

    /// Older messages saved the page where a file should be: move it to the share's link.
    static func sort(urls: [String], kinds: [String], share: InstagramShare?) -> (urls: [String], kinds: [String], share: InstagramShare?) {
        guard let page = urls.lazy.compactMap({ link($0) }).first else { return (urls, kinds, share) }
        var keptUrls: [String] = []
        var keptKinds: [String] = []
        for (i, raw) in urls.enumerated() where link(raw) == nil {
            keptUrls.append(raw)
            keptKinds.append(i < kinds.count ? kinds[i] : InstagramMediaGroup.guessKind(raw))
        }
        var out = share ?? InstagramShare(kind: isPost(page) ? "post" : "reel", context: "shared")
        if link(out.url) == nil { out.url = page.absoluteString }
        if out.kind == "post", !isPost(page) { out.kind = "reel" }
        return (keptUrls, keptKinds, out)
    }
}

// MARK: - Tile

/// Small Instagram mark for the corner of a tile.
struct InstagramGlyph: View {
    var size: CGFloat = 16

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .strokeBorder(lineWidth: size * 0.1)
            Circle()
                .strokeBorder(lineWidth: size * 0.1)
                .frame(width: size * 0.5, height: size * 0.5)
            Circle()
                .frame(width: size * 0.12, height: size * 0.12)
                .offset(x: size * 0.24, y: -size * 0.24)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A shared reel or post we only have a link for: no cover picture, opens Instagram's player.
struct InstagramPostTile: View {
    let page: URL
    let tag: String
    @Environment(\.instagramTileFlatBottom) private var flatBottom

    private var isPost: Bool { InstagramPage.isPost(page) }

    var body: some View {
        ZStack {
            Rectangle().fill(Color(white: 0.27))
            VStack(spacing: 10) {
                Image(systemName: isPost ? "photo" : "play.fill")
                    .font(.title2)
                    .foregroundStyle(Color(white: 0.17))
                    .frame(width: 50, height: 50)
                    .background(Circle().fill(.white.opacity(0.88)))
                Text(isPost ? "Tap to view" : "Tap to play")
                    .font(.caption)
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 170, height: 250)
        .overlay(alignment: .topLeading) {
            Text(tag)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.black.opacity(0.45)))
                .padding(8)
        }
        .overlay(alignment: .topTrailing) {
            InstagramGlyph()
                .foregroundStyle(.white)
                .padding(10)
        }
        .clipShape(InstagramTileShape(flatBottom: flatBottom))
    }
}

// MARK: - Full-screen player

/// Plays a shared reel (or shows a post) in Instagram's player, without leaving Get Bookking.
struct InstagramPostPlayerView: View {
    let page: URL
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var state: LoadState = .loading

    enum LoadState { case loading, ready, failed }

    private var isPost: Bool { InstagramPage.isPost(page) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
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
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                ZStack {
                    if state != .failed {
                        InstagramPostWebView(page: page, state: $state) { openURL($0) }
                            .opacity(state == .ready ? 1 : 0)
                    }
                    switch state {
                    case .loading:
                        ProgressView().tint(.white)
                    case .failed:
                        VStack(spacing: 18) {
                            InstagramGlyph(size: 28)
                            Text(isPost
                                 ? "This post can't open here. It may be private or deleted."
                                 : "This reel can't play here. It may be private or deleted.")
                                .multilineTextAlignment(.center)
                            openButton
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 32)
                    case .ready:
                        EmptyView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if state != .failed {
                    openButton.padding(.vertical, 12)
                }
            }
        }
        .task {
            // Sound plays even with the silent switch on, like other videos in the app.
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? await Task.sleep(for: .seconds(15))
            if !Task.isCancelled, state == .loading { state = .failed }
        }
    }

    private var openButton: some View {
        Button { openURL(page) } label: {
            HStack(spacing: 6) {
                Text("Open in Instagram")
                Image(systemName: "arrow.up.right").font(.caption)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .overlay(Capsule().stroke(.white.opacity(0.4), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

/// Instagram's embedded player. Nothing it stores is kept after closing; its links open outside.
private struct InstagramPostWebView: UIViewRepresentable {
    let page: URL
    @Binding var state: InstagramPostPlayerView.LoadState
    let onOpenLink: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(WeakHandler(context.coordinator), name: "post")
        config.userContentController.addUserScript(
            WKUserScript(source: Self.playerScript, injectionTime: .atDocumentEnd, forMainFrameOnly: false)
        )
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.backgroundColor = .black
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        web.loadHTMLString(Self.html(for: page), baseURL: URL(string: "https://getbookking.com/"))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.stopLoading()
        web.configuration.userContentController.removeAllScriptMessageHandlers()
        web.loadHTMLString("", baseURL: nil)
    }

    /// Instagram's player sits in a frame and reports its own height. A broken post loads but never "mounts".
    private static func html(for page: URL) -> String {
        """
        <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">
        <style>html,body{margin:0;background:#000;height:100%}body{display:flex;flex-direction:column}
        iframe{display:block;width:100%;max-width:480px;height:640px;border:0;margin:auto;background:#fff;flex:none}</style></head><body>
        <iframe id="f" scrolling="no" allow="autoplay; encrypted-media; fullscreen" allowfullscreen></iframe>
        <script>
        (function(){
          var f=document.getElementById("f"),mounted=false;
          function tell(s){window.webkit.messageHandlers.post.postMessage(s);}
          window.addEventListener("message",function(e){
            if(e.origin!=="https://www.instagram.com"||e.source!==f.contentWindow)return;
            var d=e.data;try{if(typeof d==="string")d=JSON.parse(d);}catch(_){return;}
            if(!d||!d.type)return;
            if(d.type==="MEASURE"&&d.details&&d.details.height>0)f.style.height=Math.ceil(d.details.height)+"px";
            if(d.type==="MOUNTED"){mounted=true;tell("ready");}
            if(d.type==="LOADING")setTimeout(function(){if(!mounted)tell("failed");},8000);
          });
          f.src="\(page.absoluteString)embed/?cr=1&v=14&wp="+Math.min(480,window.innerWidth)+
            "&rd="+encodeURIComponent("https://getbookking.com")+"&rp=%2F#"+encodeURIComponent('{"ci":0,"os":100}');
        })();
        </script></body></html>
        """
    }

    /// Runs inside Instagram's frame: start playing without a second tap, notice a missing post, and fit
    /// a wide video in its frame (Instagram gives every reel a tall box, which cuts wide ones in half).
    private static let playerScript = """
    (function(){
      if(!/(^|\\.)instagram\\.com$/.test(location.hostname))return;
      var s=document.createElement("style");s.textContent='.EmbedVideo{overflow:hidden}.EmbedVideo>[style*="padding-bottom"]{padding-bottom:0!important;height:100%!important}.EmbedVideo>div{height:100%!important}';document.head.appendChild(s);
      var n=0,t=setInterval(function(){
        n+=1;
        if(document.querySelector(".EmbedBrokenMedia")){clearInterval(t);window.webkit.messageHandlers.post.postMessage("failed");return;}
        var play=document.querySelector('[role="button"][aria-label="Play"],button[aria-label="Play"]');
        var v=document.querySelector("video");
        if(v&&!v.paused){clearInterval(t);return;}
        var c=document.querySelector('[aria-label="Control"]')||play;
        if(v&&c&&n%4===0)c.click();
        if(n>24)clearInterval(t);
      },250);
    })();
    """

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        private let parent: InstagramPostWebView
        init(_ parent: InstagramPostWebView) { self.parent = parent }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            switch message.body as? String {
            case "ready": if parent.state == .loading { parent.state = .ready }
            case "failed": parent.state = .failed
            default: break
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            let leaving = action.targetFrame == nil || action.navigationType == .linkActivated
            guard leaving else { return .allow }
            open(action.request.url)
            return .cancel
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for action: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            open(action.request.url)
            return nil
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if parent.state == .loading { parent.state = .failed }
        }

        private func open(_ url: URL?) {
            guard let url, url.scheme == "https" else { return }
            parent.onOpenLink(url)
        }
    }

    /// The web view keeps its handler alive; a weak step in between lets the player close cleanly.
    private final class WeakHandler: NSObject, WKScriptMessageHandler {
        weak var target: Coordinator?
        init(_ target: Coordinator) { self.target = target }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            target?.userContentController(controller, didReceive: message)
        }
    }
}
