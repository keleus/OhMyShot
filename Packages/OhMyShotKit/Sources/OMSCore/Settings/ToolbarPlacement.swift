import Foundation

/// Where All-In-One's under-area toolbar and in-place annotation's toolbar stand beside the selection: below or above
/// it (switching sides when there is no room, then stepping inside), and aligned with its left edge, middle, or right
/// edge.
public struct ToolbarPlacement: Equatable, Hashable, Codable, Sendable {
    public enum Edge: String, CaseIterable, Codable, Sendable {
        case below
        case above
    }

    public enum Alignment: String, CaseIterable, Codable, Sendable {
        case leading
        case center
        case trailing
    }

    public var edge: Edge
    public var alignment: Alignment

    public init(edge: Edge = .below, alignment: Alignment = .center) {
        self.edge = edge
        self.alignment = alignment
    }

    public static let `default` = ToolbarPlacement(edge: .below, alignment: .center)

    public var isDefault: Bool { self == .default }
}
