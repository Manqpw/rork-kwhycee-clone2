import Foundation

/// Living stills ship in every configuration now that the iPhone 17 Safari
/// baseline (K-00) is committed. The runtime gate still requires a still on
/// an active feed, the app in the foreground, and the camera free.
nonisolated enum LivingStills {
    static var isAvailable: Bool { true }
}
