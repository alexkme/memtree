import Foundation

/// Mouse and trackpad gestures used by the treemap window.
public enum TreemapPointerCommand: Equatable, Sendable {
    case back
    case forward

    /// NSEvent.buttonNumber for the typical mouse back / forward buttons.
    public static let backButton = 3
    public static let forwardButton = 4

    public static func resolveMouseButton(_ buttonNumber: Int) -> TreemapPointerCommand? {
        switch buttonNumber {
        case backButton: return .back
        case forwardButton: return .forward
        default: return nil
        }
    }

    /// A swipe to the right (positive deltaX) goes back; to the left goes forward.
    public static func resolveSwipe(deltaX: Double) -> TreemapPointerCommand? {
        if deltaX > 0 { return .back }
        if deltaX < 0 { return .forward }
        return nil
    }
}

/// Page offset plus a short forward stack for the treemap drill-down.
public struct TreemapNavState: Equatable, Sendable {
    public private(set) var offset: Int
    public private(set) var pageSize: Int
    public private(set) var forwardOffsets: [Int]

    public init(offset: Int = 0, pageSize: Int = TreemapPaging.pageSize, forwardOffsets: [Int] = []) {
        self.offset = max(0, offset)
        self.pageSize = max(1, pageSize)
        self.forwardOffsets = forwardOffsets
    }

    public var canGoBack: Bool { offset > 0 }
    public var canGoForward: Bool { !forwardOffsets.isEmpty }

    @discardableResult
    public mutating func goBack() -> Bool {
        guard canGoBack else { return false }
        forwardOffsets.append(offset)
        offset = max(0, offset - pageSize)
        return true
    }

    @discardableResult
    public mutating func goForward() -> Bool {
        guard let next = forwardOffsets.popLast() else { return false }
        offset = max(0, next)
        return true
    }

    public mutating func drill() {
        forwardOffsets.removeAll()
        offset += pageSize
    }

    public mutating func jump(to newOffset: Int, rememberForward: Bool = true) {
        let target = max(0, newOffset)
        if target == offset {
            if !rememberForward {
                forwardOffsets.removeAll()
            }
            return
        }
        if rememberForward, target < offset {
            forwardOffsets.append(offset)
        } else {
            forwardOffsets.removeAll()
        }
        offset = target
    }

    public mutating func reset(pageSize newPageSize: Int? = nil) {
        offset = 0
        if let newPageSize {
            pageSize = max(1, newPageSize)
        }
        forwardOffsets.removeAll()
    }

    public mutating func resizePage(to newPageSize: Int) {
        let next = max(1, newPageSize)
        offset = (offset / next) * next
        pageSize = next
        forwardOffsets.removeAll()
    }

    /// Move up one page without recording the empty page as a forward target.
    public mutating func retreatFromEmpty() {
        guard offset > 0 else { return }
        let empty = offset
        offset = max(0, offset - pageSize)
        forwardOffsets.removeAll { $0 >= empty }
    }
}

/// A click on a treemap tile: one click selects, a double click opens.
public enum TreemapTileClick: Equatable, Sendable {
    case select
    case drillOther
    case openGroup

    public static func resolve(clickCount: Int, isOther: Bool) -> TreemapTileClick? {
        switch clickCount {
        case ...1: return .select
        case 2: return isOther ? .drillOther : .openGroup
        default: return nil
        }
    }
}
