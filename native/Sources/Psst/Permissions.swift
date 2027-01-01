import AppKit
import AVFoundation

/// What macOS lets Psst do only if the user agrees. Everything else, the keys that open the window too, needs no permission.
@MainActor @Observable
final class Permissions {
    /// `menus`: where those of the app in front end. macOS has no smaller permission for that than Accessibility.
    enum One: CaseIterable { case microphone, screen, menus }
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
        // Of the others it only says whether it is allowed.
        let next = [One.microphone: microphone, .screen: CGPreflightScreenCaptureAccess() ? .allowed : askedForScreen ? .refused : .unasked, .menus: AXIsProcessTrusted() ? .allowed : askedForMenus ? .refused : .unasked]
        if next != states { states = next }
    }

    /// The window of macOS comes only the first time. That for the screen and for Accessibility leads to System Settings. Once
    /// Psst may see the screen, macOS starts it again.
    func ask(_ one: One) async {
        switch one {
        case .microphone: _ = await AVCaptureDevice.requestAccess(for: .audio)
        case .screen:
            askedForScreen = true
            CGRequestScreenCaptureAccess()
        case .menus:
            askedForMenus = true
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        look()
    }
    private(set) var askedForScreen: Bool {
        get { UserDefaults.standard.bool(forKey: "askedForScreen") }
        set { UserDefaults.standard.set(newValue, forKey: "askedForScreen") }
    }
    private var askedForMenus: Bool {
        get { UserDefaults.standard.bool(forKey: "askedForMenus") }
        set { UserDefaults.standard.set(newValue, forKey: "askedForMenus") }
    }

    /// Nothing smaller than full control tells where menus and icons are, and macOS says so there. Since 27.3 it is no longer called
    /// Accessibility, and its list has no switches.
    static var menusInSettings: String {
        if #available(macOS 27.3, *) { "Press + there and choose Psst." } else { "Switch Psst on in the list." }
    }
    static func openSettings(_ one: One) {
        // An app is in the list for the screen only once it has asked, and the entry can be gone since: removed there, or by
        // build.sh. If it is still there, this does nothing.
        if one == .screen { CGRequestScreenCaptureAccess() }
        let page = switch one {
        case .microphone: "Privacy_Microphone"
        case .screen: "Privacy_ScreenCapture"
        case .menus: "Privacy_Accessibility"
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + page) { NSWorkspace.shared.open(url) }
    }
}
