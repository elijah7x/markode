import Foundation

public enum FragmentStatus: String, Codable, Sendable, CaseIterable {
    case staged, delivered
}

/// A vector annotation drawn on a fragment in the session's top-left frame pixels.
public enum FragmentAnnotation: Codable, Hashable, Sendable {
    case arrow(from: PixelPoint, to: PixelPoint)
    case rect(PixelRect)
    case highlight(points: [PixelPoint])

    private enum Kind: String, Codable {
        case arrow
        case rect
        case highlight
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case from
        case to
        case rect
        case points
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(Kind.self, forKey: .kind)
        switch kind {
        case .arrow:
            let from = try container.decode(PixelPoint.self, forKey: .from)
            let to = try container.decode(PixelPoint.self, forKey: .to)
            self = .arrow(from: from, to: to)
        case .rect:
            let rect = try container.decode(PixelRect.self, forKey: .rect)
            self = .rect(rect)
        case .highlight:
            let points = try container.decode([PixelPoint].self, forKey: .points)
            self = .highlight(points: points)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .arrow(from, to):
            try container.encode(Kind.arrow, forKey: .kind)
            try container.encode(from, forKey: .from)
            try container.encode(to, forKey: .to)
        case let .rect(rect):
            try container.encode(Kind.rect, forKey: .kind)
            try container.encode(rect, forKey: .rect)
        case let .highlight(points):
            try container.encode(Kind.highlight, forKey: .kind)
            try container.encode(points, forKey: .points)
        }
    }

    public var boundingRect: PixelRect? {
        switch self {
        case let .arrow(from, to):
            return PixelRect(
                x: min(from.x, to.x),
                y: min(from.y, to.y),
                width: max(1, abs(to.x - from.x)),
                height: max(1, abs(to.y - from.y))
            )
        case let .rect(rect):
            return rect.isEmpty ? nil : rect
        case let .highlight(points):
            guard let first = points.first else { return nil }
            var minX = first.x
            var maxX = first.x
            var minY = first.y
            var maxY = first.y
            for point in points.dropFirst() {
                minX = min(minX, point.x)
                maxX = max(maxX, point.x)
                minY = min(minY, point.y)
                maxY = max(maxY, point.y)
            }
            return PixelRect(
                x: minX,
                y: minY,
                width: max(1, maxX - minX),
                height: max(1, maxY - minY)
            )
        }
    }
}

/// One marked box and its note.
public struct Fragment: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var sessionID: UUID
    /// Pool number shown as #n while marking and in the tray. Assigned by the store, never reused.
    public var number: Int
    public var createdAt: Date
    /// In the session's frame pixels.
    public var rect: PixelRect
    public var note: String
    public var window: WindowContext?
    public var region: RegionHint?
    /// On-device OCR lines inside and around the box, most relevant first, at most 8.
    public var nearbyText: [String]
    public var status: FragmentStatus
    public var deliveredAt: Date?
    /// Optional vector annotations in the session's frame pixels.
    /// `PoolSnapshot.currentSchema` remains `1` because this field is strictly additive;
    /// older versions that rewrite `pool.json` will drop `annotations`.
    public var annotations: [FragmentAnnotation]?

    public init(
        id: UUID = UUID(),
        sessionID: UUID,
        number: Int,
        createdAt: Date = Date(),
        rect: PixelRect,
        note: String,
        window: WindowContext?,
        region: RegionHint?,
        nearbyText: [String],
        status: FragmentStatus = .staged,
        deliveredAt: Date? = nil,
        annotations: [FragmentAnnotation]? = nil
    ) {
        self.id = id
        self.sessionID = sessionID
        self.number = number
        self.createdAt = createdAt
        self.rect = rect
        self.note = note
        self.window = window
        self.region = region
        self.nearbyText = nearbyText
        self.status = status
        self.deliveredAt = deliveredAt
        self.annotations = annotations
    }
}
