import CoreGraphics
import Foundation

public struct PixelSize: Codable, Hashable, Sendable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// A point in frame pixels: origin top-left, y grows downward.
public struct PixelPoint: Codable, Hashable, Sendable {
    public var x: Int
    public var y: Int

    public init(x: Int, y: Int) {
        self.x = x
        self.y = y
    }

    public init(_ point: CGPoint) {
        if !point.x.isFinite || !point.y.isFinite {
            self.x = 0
            self.y = 0
            return
        }
        self.x = Int(point.x.rounded())
        self.y = Int(point.y.rounded())
    }

    public var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }
}

/// A rectangle in frame pixels: origin top-left, y grows downward.
public struct PixelRect: Codable, Hashable, Sendable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// Rounds outward: floor of minX/minY, ceil of maxX/maxY. `rect` is in the same top-left pixel space.
    public init(_ rect: CGRect) {
        if rect.isNull || rect.isInfinite
            || !rect.minX.isFinite || !rect.minY.isFinite
            || !rect.maxX.isFinite || !rect.maxY.isFinite
        {
            self.x = 0
            self.y = 0
            self.width = 0
            self.height = 0
            return
        }
        let minX = Int(rect.minX.rounded(.down))
        let minY = Int(rect.minY.rounded(.down))
        let maxX = Int(rect.maxX.rounded(.up))
        let maxY = Int(rect.maxY.rounded(.up))
        self.x = minX
        self.y = minY
        self.width = maxX - minX
        self.height = maxY - minY
    }

    /// (0, 0, size.width, size.height)
    public init(size: PixelSize) {
        self.x = 0
        self.y = 0
        self.width = size.width
        self.height = size.height
    }

    public var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    public var area: Int {
        isEmpty ? 0 : width * height
    }

    public var midX: Int {
        x + width / 2
    }

    public var midY: Int {
        y + height / 2
    }

    public var isEmpty: Bool {
        width <= 0 || height <= 0
    }

    /// Half-open: x <= px < x + width, and the same for y.
    public func contains(x px: Int, y py: Int) -> Bool {
        guard !isEmpty else { return false }
        return px >= x && px < x + width && py >= y && py < y + height
    }

    /// nil when the overlap is empty.
    public func intersection(_ other: PixelRect) -> PixelRect? {
        guard !isEmpty, !other.isEmpty else { return nil }
        let nx = max(x, other.x)
        let ny = max(y, other.y)
        let maxX = min(x + width, other.x + other.width)
        let maxY = min(y + height, other.y + other.height)
        let nw = maxX - nx
        let nh = maxY - ny
        guard nw > 0, nh > 0 else { return nil }
        return PixelRect(x: nx, y: ny, width: nw, height: nh)
    }

    /// Smallest rectangle enclosing both `self` and `other`.
    public func union(_ other: PixelRect) -> PixelRect {
        if isEmpty { return other }
        if other.isEmpty { return self }
        let minX = min(x, other.x)
        let minY = min(y, other.y)
        let maxX = max(x + width, other.x + other.width)
        let maxY = max(y + height, other.y + other.height)
        return PixelRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Moves every edge outward by `amount` (inward when negative).
    public func expanded(by amount: Int) -> PixelRect {
        PixelRect(
            x: x - amount,
            y: y - amount,
            width: width + 2 * amount,
            height: height + 2 * amount
        )
    }

    /// Intersection with PixelRect(size:); nil when nothing is left.
    public func clamped(to size: PixelSize) -> PixelRect? {
        intersection(PixelRect(size: size))
    }
}

public enum RegionHint: String, Codable, Sendable, CaseIterable {
    case topLeft = "top-left", top, topRight = "top-right"
    case left, center, right
    case bottomLeft = "bottom-left", bottom, bottomRight = "bottom-right"

    /// The cell of a 3×3 grid over `container` that holds (rect.midX, rect.midY). A center outside
    /// the container is clamped into it first. Column: offset < w/3 → left, < 2w/3 → middle,
    /// else right (w = container.width, offset = clampedX − container.x; rows likewise).
    public static func locate(_ rect: PixelRect, in container: PixelRect) -> RegionHint {
        guard !container.isEmpty else { return .center }
        let w = container.width
        let h = container.height
        let clampedX = min(max(rect.midX, container.x), container.x + w - 1)
        let clampedY = min(max(rect.midY, container.y), container.y + h - 1)
        let offsetX = clampedX - container.x
        let offsetY = clampedY - container.y

        let col: Int
        if offsetX < w / 3 {
            col = 0
        } else if offsetX < (2 * w) / 3 {
            col = 1
        } else {
            col = 2
        }

        let row: Int
        if offsetY < h / 3 {
            row = 0
        } else if offsetY < (2 * h) / 3 {
            row = 1
        } else {
            row = 2
        }

        switch (row, col) {
        case (0, 0): return .topLeft
        case (0, 1): return .top
        case (0, 2): return .topRight
        case (1, 0): return .left
        case (1, 1): return .center
        case (1, 2): return .right
        case (2, 0): return .bottomLeft
        case (2, 1): return .bottom
        default: return .bottomRight
        }
    }
}
