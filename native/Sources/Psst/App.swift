import AppKit
import PsstCore

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    private let config: LaunchConfig
    private let model: IslandModel
    private let client: Client
    private var panel: PanelController?
    private var taps: TapWatcher?
    private var settingsTimer: Timer?
    private var terminate: DispatchSourceSignal?
    private var awake: NSObjectProtocol?

    init?(_ config: LaunchConfig) {
        guard let client = Client(config) else { return nil }
        self.config = config
        self.client = client
        model = IslandModel(client: client)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        try? String(getpid()).write(toFile: config.pidFile, atomically: true, encoding: .utf8)
        panel = PanelController(model: model, keys: HotKeys { [weak self] action in
            // Whatever modifier is down for it, it is no tap.
            self?.taps?.spoil()
            self?.model.press(action)
        })
        taps = TapWatcher({ [weak model] in model.flatMap { $0.recording == nil ? $0.shortcuts.taps : [] } ?? [] }) { [weak model] one, gesture in
            guard let model else { return }
            let opens = model.shortcuts[.open].contains(.twice(one)), talks = model.shortcuts[.talk].contains(.twice(one))
            switch gesture {
            case .first: model.approach()
            case .press: if opens { model.press() }
            case .hold where talks: model.listen()
            case .tap, .hold: if opens { model.release() }
            case .nothing: if opens { model.unpress() }
            }
        }
        FileCopy.clear()
        client.start()
        // A helper that mostly waits would be slowed down by the system, and the double tap with it.
        awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Waits for a double tap")
        endOnSignal()
    }
    /// bb ends it with a signal, and it still tidies up.
    private func endOnSignal() {
        Darwin.signal(SIGTERM, SIG_IGN)
        terminate = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        terminate?.setEventHandler { NSApp.terminate(nil) }
        terminate?.activate()
    }

    /// Psst opens itself to come to the front (see `PanelController`), and nothing else is meant by it.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        taps?.stop()
        model.stop()
    }
}

@main
private enum Main {
    @MainActor static func main() {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--config"), arguments.indices.contains(flag + 1) else {
            FileHandle.standardError.write(Data("Psst is started by bb: bb psst start\n".utf8))
            exit(64)
        }
        let path = arguments[flag + 1]
        guard let data = FileManager.default.contents(atPath: path),
              let config = try? JSONDecoder().decode(LaunchConfig.self, from: data),
              let delegate = AppDelegate(config) else { exit(65) }
        // It holds the plugin token, so it does not outlive the launch.
        try? FileManager.default.removeItem(atPath: path)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
