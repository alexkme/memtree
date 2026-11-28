import Foundation

/// One-second treemap refresh. Samples are for the open window only.
public enum BurstRefresh {
    public static let interval: TimeInterval = 1

    /// Burst samples are not written into the 24-hour or 7-day history.
    public static let recordsHistory = false

    /// Sampling runs only while burst is on and the window is on screen.
    /// Another desktop or a miniaturized window pauses it. Closing the window turns it off.
    public static func isSampling(enabled: Bool, windowVisible: Bool) -> Bool {
        enabled && windowVisible
    }
}
