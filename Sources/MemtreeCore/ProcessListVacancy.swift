import Foundation

/// What the process list shows when its rows change.
public enum ProcessListVacancyEffect: Equatable, Sendable {
    /// Show the table. A pending auto-close is cancelled.
    case showList
    /// No processes remain, and a search filter is not hiding that.
    /// Show the empty notice and close the window after `closeAfter` seconds.
    case showNotice(closeAfter: TimeInterval)
}

public enum ProcessListVacancy {
    public static let closeDelay: TimeInterval = 3

    /// `remaining` is the process count before the search filter.
    /// An active filter keeps the window open, including when it matches nothing.
    public static func resolve(remaining: Int, filterActive: Bool) -> ProcessListVacancyEffect {
        if filterActive || remaining > 0 {
            return .showList
        }
        return .showNotice(closeAfter: closeDelay)
    }
}

/// Arms, cancels, or fires the three-second close. Time itself stays with the caller.
public struct ProcessListCloseSchedule: Equatable, Sendable {
    public var armed: Bool

    public init(armed: Bool = false) {
        self.armed = armed
    }

    public static let idle = ProcessListCloseSchedule(armed: false)

    public enum Command: Equatable, Sendable {
        case arm(after: TimeInterval)
        case cancel
        case close
        case none
    }

    public mutating func handle(_ effect: ProcessListVacancyEffect) -> Command {
        switch effect {
        case .showNotice(let after):
            if armed { return .none }
            armed = true
            return .arm(after: after)
        case .showList:
            return disarm(.cancel)
        }
    }

    /// The user closed the window or edited the filter. A later refresh may arm again.
    public mutating func cancelForUser() -> Command {
        disarm(.cancel)
    }

    public mutating func delayElapsed() -> Command {
        disarm(.close)
    }

    private mutating func disarm(_ command: Command) -> Command {
        guard armed else { return .none }
        armed = false
        return command
    }
}
