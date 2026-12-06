import Foundation

/// One-second treemap refresh. Samples are for the open window only.
public enum BurstRefresh {
    public static let interval: TimeInterval = 1
    public static let idleInterval: TimeInterval = 4

    /// Burst samples are not written into the 24-hour or 7-day history.
    public static let recordsHistory = false

    /// Sampling runs only while burst is on and the window is on screen.
    /// Another desktop or a miniaturized window pauses it. Closing the window turns it off.
    public static func isSampling(enabled: Bool, windowVisible: Bool) -> Bool {
        enabled && windowVisible
    }

    /// Seconds until the next treemap sample. Nil means do not sample.
    /// Pause wins over burst. Burst off keeps the 4 second refresh.
    public static func refreshInterval(paused: Bool, burstEnabled: Bool, windowVisible: Bool) -> TimeInterval? {
        if paused {
            return nil
        }
        if burstEnabled {
            return isSampling(enabled: true, windowVisible: windowVisible) ? interval : nil
        }
        return idleInterval
    }

    /// A paused picture is stale, so the history ring takes its own sample.
    public static func reusesSnapshotForHistory(paused: Bool) -> Bool {
        !paused
    }
}

public enum PauseStamp {
    /// Local clock time, fixed at the moment pause was pressed.
    public static func text(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        return String(format: "%02d:%02d:%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
    }
}
