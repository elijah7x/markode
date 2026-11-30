import Foundation

public enum FragmentStatus: String, Codable, Sendable, CaseIterable {
    case staged, delivered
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
        deliveredAt: Date? = nil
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
    }
}
