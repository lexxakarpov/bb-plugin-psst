import SwiftUI
import WebKit

/// Pictures already read from bb, scaled down to what the island can show.
@MainActor
final class MediaStore {
    private let client: Client
    private let cache = NSCache<NSString, NSImage>()
    /// The window is opening or folding.
    var moving = false
    init(client: Client) {
        self.client = client
        cache.totalCostLimit = 40 << 20
    }

    private func key(_ part: ChatPart, _ thread: String) -> NSString { "\(thread)|\(part.source ?? "")|\(part.path ?? "")|\(part.seq ?? 0)|\(part.mark ?? "")" as NSString }
    func ready(_ part: ChatPart, in thread: String) -> NSImage? { cache.object(forKey: key(part, thread)) }

    func image(_ part: ChatPart, in thread: String) async throws -> NSImage {
        if let ready = ready(part, in: thread) { return ready }
        let data = try await client.image(part, in: thread)
        let image: NSImage
        if let small = await Task.detached(priority: .userInitiated, operation: { Self.small(data) }).value {
            image = NSImage(cgImage: small, size: NSSize(width: small.width / 2, height: small.height / 2))
        } else if let vector = NSImage(data: data), vector.size.width > 0 { image = vector } else { throw BBError(message: "The picture could not be read") }
        cache.setObject(image, forKey: key(part, thread), cost: Int(image.size.width * image.size.height * 16))
        return image
    }

    /// The most a picture takes up in a chat.
    nonisolated static let room = CGSize(width: 684, height: 480)
    private nonisolated static func small(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var width = facts[kCGImagePropertyPixelWidth] as? CGFloat, var height = facts[kCGImagePropertyPixelHeight] as? CGFloat,
              width > 0, height > 0 else { return nil }
        // Orientations from 5 on lie on their side.
        if facts[kCGImagePropertyOrientation] as? Int ?? 1 > 4 { swap(&width, &height) }
        let scale = min(1, 2 * room.width / width, 2 * room.height / height)
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: (max(width, height) * scale).rounded(.up)] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }

    /// Has the pictures and pages of a chat ready before it is shown, each with the height it will have.
    func prepare(_ items: ArraySlice<ChatItem>, in thread: String) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await Markdown.prepare(items.flatMap { item in item.parts.compactMap { $0.text.map { Markdown.Source(text: $0, typed: item.role == .user) } } }) }
            for part in items.flatMap(\.parts) where part.kind == .image || part.kind == .page {
                group.addTask { @MainActor [self] in
                    if part.kind == .image { _ = try? await image(part, in: thread) } else if let page = try? await page(part, in: thread), !page.markdown {
                        // The others start once the window has opened.
                        if WebPage.isQuick(page) { await warm(page) }
                    }
                }
            }
        }
    }

    /// Starts the browser for pages, which takes longer than anything else here.
    func wake() async { await WebPage.wake(when: calm) }
    fileprivate func warm(_ page: PageContent) async {
        await WebPage.warm(page, when: calm)
        refill?.cancel()
        refill = Task {
            // When nobody is at it: this takes the time of ten frames.
            repeat { do { try await Task.sleep(for: .milliseconds(500)) } catch { return } }
                while CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .init(rawValue: ~0)!) < 1.5
            await wake()
        }
    }
    private var refill: Task<Void, Never>?
    /// A browser view takes the time of several frames to make, so it waits until nothing moves.
    private func calm() async {
        while moving || CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .scrollWheel) < 0.25, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(30))
        }
    }

    /// Opens the original in the Mac's own viewer.
    func openOriginal(_ part: ChatPart, in thread: String) {
        Task {
            guard let data = try? await client.image(part, in: thread) else { return }
            let folder = FileManager.default.temporaryDirectory.appending(path: "Psst", directoryHint: .isDirectory)
            let name = ((part.path ?? "") as NSString).lastPathComponent
            let file = folder.appending(path: name.contains(".") && !name.hasPrefix(".") && part.source != "web" ? name : "image.png")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard (try? data.write(to: file)) != nil, let viewer = URL(string: "file:///System/Applications/Preview.app") else { return }
            _ = try? await NSWorkspace.shared.open([file], withApplicationAt: viewer, configuration: .init())
        }
    }

    private var pages: [NSString: PageContent] = [:]
    /// As it was last time. The file may have changed since, so it is read again anyway.
    func knownPage(_ part: ChatPart, in thread: String) -> PageContent? {
        part.html.map { PageContent(markdown: false, content: $0, base: nil) } ?? pages[key(part, thread)]
    }
    func page(_ part: ChatPart, in thread: String) async throws -> PageContent {
        let page = if let html = part.html { PageContent(markdown: false, content: html, base: nil) } else { try await client.page(part, in: thread) }
        if part.html == nil { pages[key(part, thread)] = page }
        return page
    }
}

private struct MediaFailure: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "photo.badge.exclamationmark").font(.system(size: 12)).foregroundStyle(Ink.faint)
    }
}

/// An inline-vis page, shown the way bb shows it: as tall as its content, right on the glass and in a frame that
/// can reach nothing. A Markdown file sits on a card, also like in bb.
struct InlinePage: View {
    @Environment(IslandModel.self) private var model
    let part: ChatPart
    let thread: String
    @Environment(Geometry.self) private var geometry
    @Environment(\.asleep) private var asleep
    @State private var fresh: PageContent?
    @State private var height: CGFloat?
    @State private var failure: String?
    private var ready: PageContent? { model.media.knownPage(part, in: thread).flatMap { $0.markdown || WebPage.isKept($0) ? $0 : nil } }

    var body: some View {
        Group {
            if let page = fresh ?? ready {
                if page.markdown {
                    Markdown(source: page.content).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(red: 0.078, green: 0.078, blue: 0.086).opacity(0.82), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    WebPage(page: page, asleep: asleep) { height = $0 }
                        .id(page)
                        .frame(height: min(height ?? WebPage.height(of: page) ?? 120, CGFloat(part.height ?? 2000)))
                }
            } else if let failure { MediaFailure(text: failure).padding(.vertical, 10) } else {
                Spinner().frame(maxWidth: .infinity).frame(height: 120)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .clipped()
        // A browser view takes a few frames to start, so the first one waits until the window has opened.
        .task(id: [part.path ?? "", part.html ?? "", geometry.still ? "still" : ""]) {
            guard geometry.still else { return }
            do {
                let page = try await model.media.page(part, in: thread)
                // Laid out unseen, the chat was still a moment ago, and by now the window is on its way.
                try Task.checkCancellation()
                // It comes with its height, so the chat moves once at the most.
                if !page.markdown { await model.media.warm(page) }
                try Task.checkCancellation()
                fresh = page; failure = nil
            } catch is CancellationError {
            } catch { failure = "\(part.path ?? "Page"): \(error.localizedDescription)" }
        }
    }
}

/// Passes vertical scrolling on to the chat: the page itself is never taller than its frame.
private final class PassiveWebView: WKWebView {
    /// Files are for the window and not for the page.
    override func registerForDraggedTypes(_ types: [NSPasteboard.PasteboardType]) {}
    var page: PageContent?
    /// Not on screen.
    var free = false
    let reporter = WebPage.Reporter()
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) { nextResponder?.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
    }
}

private struct WebPage: NSViewRepresentable {
    let page: PageContent
    let asleep: Bool
    let onHeight: (CGFloat) -> Void

    /// The pages on screen and a few seen before. A browser view takes long to start, and the same chat is
    /// opened again and again.
    private static var kept: [PassiveWebView] = []
    private static var heights: [Int: CGFloat] = [:]
    static func isKept(_ page: PageContent) -> Bool { kept.contains { $0.page == page } }
    static func height(of page: PageContent) -> CGFloat? { heights[page.mark] }
    /// The width of a page in a chat, on which its height depends.
    private static let width: CGFloat = 684

    /// Loads a page out of sight and waits until its height is known.
    static func warm(_ page: PageContent, when calm: () async -> Void) async {
        if !isKept(page) {
            let html = await Task.detached(priority: .userInitiated) { shell(page) }.value
            if spare == nil { await calm() }
            guard !Task.isCancelled else { return }
            if !isKept(page) {
                let view = load(page, html)
                view.free = true
                view.frame.size = CGSize(width: width, height: 300)
                view.reporter.onHeight = { heights[page.mark] = $0 }
                while kept.count(where: \.free) > 6, let oldest = kept.firstIndex(where: { $0.free && $0 !== view }) { kept.remove(at: oldest).stopLoading() }
            }
        }
        for _ in 0..<60 where heights[page.mark] == nil && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) }
    }
    /// Every page starts a browser process of its own, which holds everything else up for some frames. One is always
    /// running already, with nothing in it, for the next page.
    private static var spare: PassiveWebView?
    /// It takes no time to speak of.
    static func isQuick(_ page: PageContent) -> Bool { spare != nil || isKept(page) }
    static func wake(when calm: () async -> Void) async {
        await calm()
        guard spare == nil else { return }
        spare = browser()
        spare?.loadHTMLString("", baseURL: nil)
    }

    func makeNSView(context: Context) -> PassiveWebView {
        let view = Self.kept.first { $0.page == page && $0.free } ?? Self.load(page, Self.shell(page))
        view.free = false
        view.isHidden = asleep
        view.reporter.onHeight = { [page] in
            Self.heights[page.mark] = $0
            onHeight($0)
        }
        return view
    }
    /// A page nobody sees has no reason to run.
    func updateNSView(_ view: PassiveWebView, context: Context) { if view.isHidden != asleep { view.isHidden = asleep } }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PassiveWebView, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions(by: .zero) }
    static func dismantleNSView(_ view: PassiveWebView, coordinator: ()) {
        view.reporter.onHeight = nil
        view.isHidden = false
        view.free = true
        // The one left last goes to the end of the queue.
        kept.removeAll { $0 === view }
        kept.append(view)
        if kept.count(where: \.free) > 3, let oldest = kept.firstIndex(where: \.free) { kept.remove(at: oldest).stopLoading() }
    }

    private static func load(_ page: PageContent, _ html: String) -> PassiveWebView {
        let view = spare ?? browser()
        spare = nil
        view.page = page
        view.loadHTMLString(html, baseURL: nil)
        kept.append(view)
        return view
    }
    /// The pages have it in common, or each of them would look through all the fonts of the Mac.
    private static let pool = WKProcessPool()
    private static func browser() -> PassiveWebView {
        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = .nonPersistent()
        setup.processPool = pool
        // Otherwise the whole app stands still until a page that comes back on screen has been painted.
        if setup.responds(to: Selector(("_setWaitsForPaintAfterViewDidMoveToWindow:"))) { setup.setValue(false, forKey: "waitsForPaintAfterViewDidMoveToWindow") }
        let view = PassiveWebView(frame: .zero, configuration: setup)
        view.configuration.userContentController.add(view.reporter, name: "height")
        view.setValue(false, forKey: "drawsBackground")
        view.navigationDelegate = view.reporter
        return view
    }

    final class Reporter: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var onHeight: ((CGFloat) -> Void)?
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let value = message.body as? Double, value.isFinite, value > 0 else { return }
            onHeight?(min(2000, max(40, value)))
        }
        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url, url.scheme != "about" else { return .allow }
            if action.navigationType == .linkActivated, ["http", "https"].contains(url.scheme) { NSWorkspace.shared.open(url) }
            return .cancel
        }
    }

    /// The page is an agent's work, so it runs in a sandboxed frame without an origin, like in bb.
    /// The shell around it only passes the height on.
    private nonisolated static func shell(_ page: PageContent) -> String {
        let base = page.base.map { "<base href=\"\($0)\">" } ?? ""
        let document = "<!doctype html><meta charset=\"utf-8\">\(base)<style>\(theme)</style><script>\(reporter)</script>\(page.content)"
        let quoted = (try? String(data: JSONEncoder().encode(document), encoding: .utf8)) ?? "\"\""
        return """
        <!doctype html><meta charset="utf-8">
        <style>html,body{margin:0;background:transparent;overflow:hidden}iframe{display:block;border:0;width:100%;height:2000px;color-scheme:dark}</style>
        <iframe id="page" sandbox="allow-scripts allow-forms"></iframe>
        <script>
        const page = document.getElementById("page");
        addEventListener("message", ({ source, data }) => {
          if (source === page.contentWindow && typeof data?.psstHeight === "number") webkit.messageHandlers.height.postMessage(data.psstHeight);
        });
        page.srcdoc = \(quoted.replacingOccurrences(of: "</", with: "<\\/"));
        </script>
        """
    }

    private nonisolated static let reporter = """
    (() => {
      let last = 0;
      const tell = () => {
        const height = Math.ceil(document.documentElement.getBoundingClientRect().height);
        if (height && height !== last) parent.postMessage({ psstHeight: last = height }, "*");
      };
      const watch = new ResizeObserver(tell);
      watch.observe(document.documentElement);
      addEventListener("DOMContentLoaded", tell);
      addEventListener("load", tell);
    })();
    """

    /// The variables bb promises to inline-vis pages, in the island's own colours. The page itself has no background:
    /// it lies on the glass, and so quiet text, lines and buttons are see-through white like in `Ink`.
    /// `--background` stays solid for the parts of a page that cover others.
    private nonisolated static let theme = """
    :root{color-scheme:dark;--background:#141416;--foreground:#f1f1f3;--muted:#26262a;--muted-foreground:rgb(255 255 255/.7);--subtle-foreground:rgb(255 255 255/.48);
    --card:#1c1c20;--card-foreground:#f1f1f3;--popover:#1f1f23;--popover-foreground:#f1f1f3;--surface-raised:#1f1f23;--surface-recessed:#0e0e10;
    --primary:#f1f1f3;--primary-foreground:#141416;--secondary:rgb(255 255 255/.08);--secondary-foreground:#f1f1f3;--accent:rgb(255 255 255/.13);--accent-foreground:#f1f1f3;
    --border:rgb(255 255 255/.12);--input:rgb(255 255 255/.12);--ring:#6bb3ff;--brand:#6bccff;--destructive:#ff6b6b;--destructive-foreground:#141416;--destructive-text:#ff8585;
    --warning:#ffb347;--warning-text:#ffc46b;--success:#5cdb8f;--attention:#ffb347;--diff-added:#5cdb8f;--diff-removed:#ff6b6b;
    --chart-1:#6bb3ff;--chart-2:#cc9eff;--chart-3:#5cdb8f;--chart-4:#ffb347;--chart-5:#ff7ab3;--chart-6:#59e6db;
    --radius:10px;--shadow-xs:none;--shadow-sm:none;--shadow-md:none;--shadow-lg:none;--font-sans:-apple-system,system-ui;--font-mono:ui-monospace,Menlo}
    html{background:transparent;color:var(--foreground);font:14px/1.5 var(--font-sans);-webkit-font-smoothing:antialiased;scrollbar-width:none}
    body{margin:0}code,kbd,pre,samp{font-family:var(--font-mono)}
    """
}
