import AppKit
import AVFoundation

/// What macOS lets Psst do only if the user agrees. Everything else, the keys that open the window too, needs no permission.
@MainActor @Observable
final class Permissions {
    enum One: CaseIterable { case microphone, screen }
    enum State { case unasked, allowed, refused }
    private var states: [One: State] = [:]
    subscript(one: One) -> State { states[one] ?? .unasked }

    init() { look() }

    /// macOS tells nobody about a change, so whoever needs to know looks.
    func look() {
        let microphone: State = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .allowed
        case .notDetermined: .unasked
        default: .refused
        }
        // Of the screen it only says whether it is allowed.
        let next = [One.microphone: microphone, .screen: CGPreflightScreenCaptureAccess() ? .allowed : askedForScreen ? .refused : .unasked]
        if next != states { states = next }
    }

    /// The window of macOS comes only the first time. That for the screen leads to System Settings, and once Psst is switched
    /// on there, macOS starts it again.
    func ask(_ one: One) async {
        switch one {
        case .microphone: _ = await AVCaptureDevice.requestAccess(for: .audio)
        case .screen:
            askedForScreen = true
            CGRequestScreenCaptureAccess()
        }
        look()
    }
    private(set) var askedForScreen: Bool {
        get { UserDefaults.standard.bool(forKey: "askedForScreen") }
        set { UserDefaults.standard.set(newValue, forKey: "askedForScreen") }
    }

    static func openSettings(_ one: One) {
        let page = one == .microphone ? "Privacy_Microphone" : "Privacy_ScreenCapture"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + page) { NSWorkspace.shared.open(url) }
    }
}
