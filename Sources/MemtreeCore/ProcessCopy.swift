import Foundation

/// One process row, as copied from the process list.
public struct ProcessCopySubject: Equatable, Sendable {
    public var pid: Int32
    public var name: String
    public var path: String
    public var arguments: [String]?

    public init(pid: Int32, name: String, path: String, arguments: [String]?) {
        self.pid = pid
        self.name = name
        self.path = path
        self.arguments = arguments
    }

    public init(_ member: GroupMember) {
        self.init(pid: member.pid, name: member.name, path: member.path, arguments: member.arguments)
    }
}

public enum ProcessCopyField: Equatable, Sendable {
    case pid
    case name
    case path
    case commandLine
}

/// Text placed on the pasteboard by the process list's Copy menu.
/// Several selected rows become one line each. A subtree uses the same
/// columns as `memtree tree`, without color.
public enum ProcessCopy {
    public static func lines(_ subjects: [ProcessCopySubject], field: ProcessCopyField) -> String {
        subjects.map { line($0, field: field) }.joined(separator: "\n")
    }

    public static func line(_ subject: ProcessCopySubject, field: ProcessCopyField) -> String {
        switch field {
        case .pid:
            return String(subject.pid)
        case .name:
            return subject.name
        case .path:
            return subject.path
        case .commandLine:
            return ProcessArguments.commandLine(path: subject.path, arguments: subject.arguments)
        }
    }

    /// Each selected row's subtree, in `memtree tree` text, separated by a blank line.
    public static func subtrees(_ nodes: [ProcessTreeNode]) -> String {
        nodes.map { ProcessTreeFormat.text([$0], color: false) }.joined(separator: "\n\n")
    }
}
