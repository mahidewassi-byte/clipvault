import Foundation

public enum ClipKind: String, Codable, Sendable {
    case text, image, file, other
}

/// Everything about a copied item except its raw pasteboard data.
public struct Clip: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public var kind: ClipKind
    /// Full text for text clips, file paths for files, a short label otherwise.
    public var text: String
    public var copyCount: Int
    public var firstCopied: Date
    public var lastCopied: Date
    public var pinned: Bool
    public var sourceApp: String?
}

/// Raw data by pasteboard type, one dictionary per pasteboard item.
public typealias ClipContent = [[String: Data]]
