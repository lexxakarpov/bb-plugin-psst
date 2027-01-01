import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What goes with a message: a picture, or any other file. Making one takes a good part of a second, so it is done aside,
/// and the window goes on moving.
struct Attachment: Identifiable, Equatable, @unchecked Sendable {
    /// `kept`: bb has it already, from the message that is being changed.
    enum Content { case data(Data), copy(FileCopy), kept(ChatPart) }
    let id: UUID, name: String, mimeType: String, content: Content
    /// What a picture looks like. Nil: it is another file.
    var preview: NSImage?
    /// How large a file is, in bytes.
    let size: Int?
    var isKept: Bool { if case .kept = content { true } else { false } }
    static func == (a: Attachment, b: Attachment) -> Bool { a.id == b.id && a.preview === b.preview }

    /// More bb does not take.
    private static let most = 35 << 20

    // MARK: Pictures

    /// Bigger pictures only get scaled down by the model.
    private static let longestSide = 2600
    /// What models can see.
    private static let seen = ["public.png": ("png", "image/png"), "public.jpeg": ("jpg", "image/jpeg"), "com.compuserve.gif": ("gif", "image/gif"), "org.webmproject.webp": ("webp", "image/webp")]
    /// What can be made a picture like that. Drawings and raw photos stay files.
    private static let pictures: [UTType] = [.png, .jpeg, .gif, .webP, .heic, .heif, .tiff, .bmp] + [UTType("public.avif")].compactMap(\.self)

    init?(image: CGImage, name: String) {
        // JPEG has no transparency, and a full screen as PNG would weigh several megabytes.
        let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) || name.hasPrefix("screen")
        let type = opaque ? "public.jpeg" : "public.png"
        let out = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(out, type as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.86, kCGImageDestinationImageMaxPixelSize: Self.longestSide] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { return nil }
        let data = out as Data
        self.init(name: name + (opaque ? ".jpg" : ".png"), mimeType: opaque ? "image/jpeg" : "image/png", content: .data(data), preview: Self.preview(data) ?? NSImage(cgImage: image, size: .zero), size: nil)
    }

    /// A picture that can be sent as it is.
    private init?(whole data: Data, name: String) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source) as String?, let (ending, mimeType) = Self.seen[type],
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = facts[kCGImagePropertyPixelWidth] as? Int, let height = facts[kCGImagePropertyPixelHeight] as? Int, max(width, height) <= Self.longestSide,
              data.count < 1_500_000 || type == "public.png" && facts[kCGImagePropertyHasAlpha] as? Bool == true,
              let preview = Self.preview(data) else { return nil }
        self.init(name: "\(name).\(ending)", mimeType: mimeType, content: .data(data), preview: preview, size: nil)
    }
    private init?(picture data: Data, name: String) {
        if let whole = Attachment(whole: data, name: name) { self = whole; return }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil), let made = Attachment(image: image, name: name) else { return nil }
        self = made
    }
    /// What was sent with a message.
    init?(sent part: ChatPart) {
        guard part.kind == .image || part.kind == .file, part.path != nil else { return nil }
        self.init(name: part.name ?? "Picture", mimeType: "", content: .kept(part), preview: nil, size: part.size)
    }
    private init(name: String, mimeType: String, content: Content, preview: NSImage?, size: Int?) {
        (id, self.name, self.mimeType, self.content, self.preview, self.size) = (UUID(), name, mimeType, content, preview, size)
    }

    private static func preview(_ data: Data) -> NSImage? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 320,
                       kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return NSImage(cgImage: small, size: NSSize(width: small.width / 2, height: small.height / 2))
    }

    // MARK: Files

    private init(file: URL) throws {
        let name = file.lastPathComponent
        // What an alias stands for is meant, and not the alias.
        let real = ((try? URL(resolvingAliasFileAt: file, options: .withoutUI)) ?? file).resolvingSymlinksInPath()
        guard let facts = try? real.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentTypeKey]) else { throw BBError(message: "“\(name)” could not be read.") }
        guard facts.isDirectory != true else { throw BBError(message: "“\(name)” is a folder, and only files can be attached.") }
        let size = facts.fileSize ?? 0, type = facts.contentType
        if let type, Self.pictures.contains(where: type.conforms), let data = try? Data(contentsOf: real), let picture = Attachment(picture: data, name: file.deletingPathExtension().lastPathComponent) {
            self = picture
            return
        }
        guard size <= Self.most else { throw BBError(message: "“\(name)” has \(Self.words(for: size)). bb takes files of up to 35 MB.") }
        guard let copy = FileCopy(of: real, name: name) else { throw BBError(message: "“\(name)” could not be read.") }
        // An image that got here is none that a model could see.
        let mimeType = type.flatMap { $0.conforms(to: .image) && $0 != .svg ? nil : $0.preferredMIMEType } ?? "application/octet-stream"
        self.init(name: name, mimeType: mimeType, content: .copy(copy), preview: nil, size: size)
    }
    static func words(for size: Int) -> String { Int64(size).formatted(.byteCount(style: .file).locale(Locale(identifier: "en_US"))) }

    // MARK: Where they come from

    /// `promised`: they are only written once someone has taken them, and that has begun.
    enum Source: Sendable { case file(URL), image(Data), promised(Task<[URL], any Error>) }

    /// Files on the pasteboard, or an image without any text next to it. `dragged`: they have just been let go here.
    @MainActor static func found(on board: NSPasteboard, dragged: Bool = false) -> [Source] {
        let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !files.isEmpty { return files.map { .file(($0 as NSURL).filePathURL ?? $0) } }
        if dragged, let promises = board.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver], !promises.isEmpty { return promises.map { .promised(Promise.take($0)) } }
        guard board.string(forType: .string) == nil, let data = board.data(forType: .png) ?? board.data(forType: .tiff) else { return [] }
        return [.image(data)]
    }
    /// What has to be on a pasteboard for the window to take it.
    static let dragged: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff] + NSFilePromiseReceiver.readableDraggedTypes.map { .init($0) }

    static func made(from source: Source) async throws -> [Attachment] {
        let files: [URL]
        switch source {
        case .image(let data):
            guard let picture = await Task.detached(priority: .userInitiated, operation: { Attachment(picture: data, name: "image") }).value else { throw BBError(message: "The picture could not be read.") }
            return [picture]
        case .file(let file): files = [file]
        case .promised(let coming): files = try await coming.value
        }
        return try await Task.detached(priority: .userInitiated) {
            // Written only for this. What is attached is a copy.
            defer { if case .promised = source, let first = files.first { try? FileManager.default.removeItem(at: first.deletingLastPathComponent()) } }
            return try files.map(Attachment.init(file:))
        }.value
    }
}

/// A copy of a file, so that it is sent as it was when it was attached. It takes no memory, and on the same disk no room
/// either. When nobody needs it any more it is gone.
final class FileCopy: Sendable {
    private static let folder = FileManager.default.temporaryDirectory.appending(path: "\(Bundle.main.bundleIdentifier ?? "Psst")/attached", directoryHint: .isDirectory)
    let url: URL
    init?(of file: URL, name: String) {
        guard let folder = Self.room() else { return nil }
        url = folder.appending(path: name)
        do { try FileManager.default.copyItem(at: file, to: url) } catch {
            try? FileManager.default.removeItem(at: folder)
            return nil
        }
    }
    deinit { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    /// A new, empty folder.
    static func room() -> URL? {
        let next = folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        return (try? FileManager.default.createDirectory(at: next, withIntermediateDirectories: true)) == nil ? nil : next
    }
    /// What the last run has left behind.
    static func clear() { try? FileManager.default.removeItem(at: folder) }
}

/// Files another app writes only now: a picture out of a browser, a letter out of Mail.
private final class Promise: @unchecked Sendable {
    private static let queue = DispatchQueue(label: "promised files")
    private var files: [URL] = [], done: CheckedContinuation<[URL], any Error>?

    /// Has to begin while they are being let go.
    @MainActor static func take(_ receiver: NSFilePromiseReceiver) -> Task<[URL], any Error> {
        let promise = Promise()
        guard let folder = FileCopy.room() else { return Task { throw BBError(message: "The file could not be saved.") } }
        let line = OperationQueue()
        line.underlyingQueue = queue
        receiver.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: line) { file, error in promise.came(file, error, of: max(1, receiver.fileNames.count)) }
        return Task { try await promise.kept() }
    }
    private var failure: (any Error)?, whole = false
    private func came(_ file: URL, _ error: (any Error)?, of count: Int) {
        if let error { failure = error } else { files.append(file) }
        whole = failure != nil || files.count == count
        if whole { finish() }
    }
    private func finish() {
        guard let done else { return }
        self.done = nil
        if let failure { done.resume(throwing: failure) } else { done.resume(returning: files) }
    }
    private func kept() async throws -> [URL] {
        try await withCheckedThrowingContinuation { next in
            Self.queue.async {
                self.done = next
                if self.whole { self.finish() }
            }
            Self.queue.asyncAfter(deadline: .now() + 60) {
                self.failure = self.failure ?? BBError(message: "The app the file comes from did not hand it over.")
                self.finish()
            }
        }
    }
}

// MARK: How they look

/// Pictures and files that will go with the message.
struct AttachmentStrip: View {
    let attachments: [Attachment]
    static let height: CGFloat = Thumb.height + 18
    var body: some View {
        if !attachments.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { ForEach(attachments) { Item(attachment: $0) } }.padding(.vertical, 5)
            }
            .scrollBounceBehavior(.basedOnSize)
            .padding(.bottom, 8)
            .transition(.opacity)
        }
    }

    private struct Item: View {
        @Environment(IslandModel.self) private var model
        let attachment: Attachment
        @State private var hovering = false
        @State private var spot: (@MainActor () -> CGRect?)?
        var body: some View {
            Group { if let picture = attachment.preview { Thumb(image: picture).background { Spot { spot = $0 } }.onTapGesture { model.enlarge(attachment, from: spot?()) }.pointerStyle(.link) } else { FileChip(name: attachment.name, size: attachment.size) } }
                .overlay(alignment: .topTrailing) {
                    Button { model.remove(attachment) } label: {
                        Image(systemName: "xmark").font(.system(size: 7.5, weight: .heavy)).foregroundStyle(.black)
                            .frame(width: 16, height: 16).background(.white, in: Circle()).contentShape(Circle())
                    }
                    .buttonStyle(.plain).offset(x: 5, y: -5).opacity(hovering ? 1 : 0).accessibilityLabel("Remove \(attachment.name)")
                }
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
                .help(attachment.name)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
        }
    }
}

/// A picture as small as a stamp: it says which one it is and takes no room from the words.
struct Thumb: View {
    let image: NSImage
    static let height: CGFloat = 52, corner: CGFloat = 9
    static func width(_ image: NSImage) -> CGFloat { min(110, max(40, height * image.size.width / max(1, image.size.height))) }
    var body: some View {
        Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
            .frame(width: Self.width(image), height: Self.height)
            .clipShape(RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Self.corner, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
            .contentShape(Rectangle())
    }
}

/// Any other file, as tall as the pictures beside it: of what kind it is, its name, and how large it is.
struct FileChip: View {
    let name: String, size: Int?
    static let icon: CGFloat = 28, lead: CGFloat = 10, words: CGFloat = lead + icon + 8, tail: CGFloat = 13
    static func icon(of name: String) -> NSImage { NSWorkspace.shared.icon(for: UTType(filenameExtension: (name as NSString).pathExtension) ?? .data) }
    static func title(_ name: String) -> NSAttributedString { Paint.words(name, .systemFont(ofSize: 12.5, weight: .medium), Paint.text) }
    static func note(_ size: Int) -> NSAttributedString { Paint.words(Attachment.words(for: size), .systemFont(ofSize: 11), Paint.faint) }
    static func width(_ name: String, _ size: Int?) -> CGFloat {
        let widest = max(title(name).size().width, size.map { note($0).size().width } ?? 0)
        return words + min(150, widest.rounded(.up)) + tail
    }
    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: Self.icon(of: name)).resizable().interpolation(.high).frame(width: Self.icon, height: Self.icon)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Ink.text)
                if let size { Text(Attachment.words(for: size)).font(.system(size: 11)).foregroundStyle(Ink.faint) }
            }
            .lineLimit(1)
        }
        .padding(.leading, Self.lead)
        .frame(width: Self.width(name, size), height: Thumb.height, alignment: .leading)
        .background(Ink.fill, in: RoundedRectangle(cornerRadius: Thumb.corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Thumb.corner, style: .continuous).strokeBorder(Color.white.opacity(0.13), lineWidth: 0.8))
        .contentShape(Rectangle())
    }
}

/// The plus and all to the right of it stay where they are, and its two ways slide out of it to the left. What is there
/// learns of the new width once and not at every step: a text would wrap anew each time.
struct AttachButton: View {
    @Environment(IslandModel.self) private var model
    let desk: Desk
    /// What is to the left does not make room, it goes away for as long.
    var covers = false
    static let one: CGFloat = 26, ways = 2 * one
    static func motion(_ open: Bool) -> Animation { open ? Motion.small : .spring(response: 0.24, dampingFraction: 1) }
    var body: some View {
        let open = model.menu == .attach(desk), room = open ? Self.ways : 0
        Color.clear.frame(width: Self.one + (covers ? 0 : room), height: Self.one).animation(nil, value: open)
            .overlay(alignment: .trailing) {
                HStack(spacing: 0) { screen; file }.fixedSize()
                    .offset(x: open ? 0 : Self.ways)
                    .opacity(open ? 1 : 0).allowsHitTesting(open).accessibilityHidden(!open)
                    // They come out from behind the plus, and never lie on it.
                    .clipped()
                    .padding(.trailing, Self.one)
                    .background(alignment: .trailing) { Capsule().fill(Ink.fill).opacity(open ? 1 : 0).frame(width: Self.one + room) }
                    .overlay(alignment: .trailing) {
                        IconButton(symbol: "plus", help: "Attach a screenshot or files", held: open, turn: .degrees(open ? 45 : 0)) { model.toggleMenu(.attach(desk)) }
                    }
                    .animation(Self.motion(open), value: open)
                    // The room grows at once. Without this the plus would leap to the left and glide back.
                    .geometryGroup()
            }
            // A click past an open menu closes it, and the ways belong to this one also where they cover something.
            .background(alignment: .trailing) { Color.clear.frame(width: Self.one + room).opensMenu(.attach(desk)) }
    }
    private var screen: some View { IconButton(symbol: "camera.viewfinder", help: "Screenshot") { model.closeMenu(); model.captureScreen() } }
    private var file: some View { IconButton(symbol: "doc", help: "Choose files. You can also paste or drop them") { model.closeMenu(); model.onChoose?() } }
}
