import SwiftUI

/// `@State` under a name of its own. From the SDK of macOS 27 on, `@State` is a macro, and only Xcode has what it takes to
/// compile it: with the Command Line Tools alone the app could not be built. The type behind it has stayed what it was.
typealias Kept = SwiftUI.State
