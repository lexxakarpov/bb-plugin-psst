import SwiftUI

/// Content that is laid out ahead and that nobody sees yet has nothing to animate: a pulse costs as much there as on
/// screen.
private struct AsleepKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var asleep: Bool {
        get { self[AsleepKey.self] }
        set { self[AsleepKey.self] = newValue }
    }
}
struct Sleeper<Content: View>: View {
    @Environment(Geometry.self) private var geometry
    @ViewBuilder let content: Content
    var body: some View { content.environment(\.asleep, geometry.asleep) }
}
