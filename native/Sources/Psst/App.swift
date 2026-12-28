import AppKit

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    private let config: LaunchConfig
    private let model: IslandModel
    private let client: Client
    private var panel: PanelController?
    private var option: OptionWatcher?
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
        panel = PanelController(model: model, arrows: Arrows { [weak self] by in
            self?.option?.spoil()
            self?.model.step(by)
        })
        option = OptionWatcher { [weak model] gesture in
            guard let model, model.settings?.doubleTap != false else { return }
            switch gesture {
            case .first: model.approach()
            case .press: model.press()
            case .tap: model.release()
            case .hold: model.listen()
            case .nothing: model.unpress()
            }
        }
        FileCopy.clear()
        client.start()
        // A helper that mostly waits would be slowed down by the system, and ⌥⌥ with it.
        awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Waits for a double tap of Option")
        endOnSignal()
    }
    /// bb ends it with a signal, and it still tidies up.
    private func endOnSignal() {
        Darwin.signal(SIGTERM, SIG_IGN)
        terminate = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        terminate?.setEventHandler { NSApp.terminate(nil) }
        terminate?.activate()
    }

    func applicationWillTerminate(_ notification: Notification) {
        option?.stop()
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
