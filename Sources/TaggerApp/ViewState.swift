import SwiftUI

/// The `State` property wrapper under another name.
///
/// In the macOS 27 SDK, `@State` resolves to a SwiftUI macro whose plugin (`SwiftUIMacros`) ships only
/// with Xcode, not with the Command Line Tools. Spelling the attribute differently selects the
/// property wrapper type, which behaves exactly like `@State` on every OS version.
typealias ViewState = SwiftUI.State
