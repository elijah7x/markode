import Foundation

public struct DeliveryItem: Hashable, Sendable {
    /// 1…n inside one delivery; matches the boxes drawn on that delivery's overview images.
    public var number: Int
    public var fragment: Fragment

    public init(number: Int, fragment: Fragment) {
        self.number = number
        self.fragment = fragment
    }
}

public enum DeliveryImageKind: String, Codable, Sendable {
    case overview, crop
}

public struct DeliveryImage: Hashable, Sendable {
    public var kind: DeliveryImageKind
    /// "overview-<k>.png" (k = 1-based session order) or "crop-<n>.png" (n = delivery number).
    public var fileName: String
    public var sessionID: UUID
    /// Delivery numbers visible in this image, ascending.
    public var numbers: [Int]
    /// true: sent to the agent as an attachment; false: referenced by absolute path only.
    public var attached: Bool

    public init(
        kind: DeliveryImageKind,
        fileName: String,
        sessionID: UUID,
        numbers: [Int],
        attached: Bool
    ) {
        self.kind = kind
        self.fileName = fileName
        self.sessionID = sessionID
        self.numbers = numbers
        self.attached = attached
    }
}

public struct DeliveryPlan: Equatable, Sendable {
    public var items: [DeliveryItem]
    public var sessions: [CaptureSession]
    /// Attached images first, in attachment order; then path-only images.
    public var images: [DeliveryImage]

    public var attachedImages: [DeliveryImage] {
        images.filter(\.attached)
    }

    public init(items: [DeliveryItem], sessions: [CaptureSession], images: [DeliveryImage]) {
        self.items = items
        self.sessions = sessions
        self.images = images
    }

    /// Fragments whose session is not in `sessions` are skipped.
    public static func make(
        fragments: [Fragment],
        sessions: [CaptureSession],
        attachmentBudget: Int
    ) -> DeliveryPlan {
        var sessionByID: [UUID: (session: CaptureSession, order: Int)] = [:]
        for (idx, session) in sessions.enumerated() where sessionByID[session.id] == nil {
            sessionByID[session.id] = (session, idx)
        }

        let matched: [(fragment: Fragment, session: CaptureSession, sessionOrder: Int)] = fragments
            .compactMap { fragment in
                guard let entry = sessionByID[fragment.sessionID] else { return nil }
                return (fragment, entry.session, entry.order)
            }

        let sorted = matched.sorted { lhs, rhs in
            if lhs.session.createdAt != rhs.session.createdAt {
                return lhs.session.createdAt < rhs.session.createdAt
            }
            if lhs.sessionOrder != rhs.sessionOrder {
                return lhs.sessionOrder < rhs.sessionOrder
            }
            if lhs.fragment.createdAt != rhs.fragment.createdAt {
                return lhs.fragment.createdAt < rhs.fragment.createdAt
            }
            if lhs.fragment.number != rhs.fragment.number {
                return lhs.fragment.number < rhs.fragment.number
            }
            return lhs.fragment.id.uuidString < rhs.fragment.id.uuidString
        }

        let items = sorted.enumerated().map { idx, entry in
            DeliveryItem(number: idx + 1, fragment: entry.fragment)
        }

        var usedSessions: [CaptureSession] = []
        var seenSessionIDs: Set<UUID> = []
        for entry in sorted {
            if seenSessionIDs.insert(entry.session.id).inserted {
                usedSessions.append(entry.session)
            }
        }

        var overviews: [DeliveryImage] = []
        for (idx, session) in usedSessions.enumerated() {
            let nums = items
                .filter { $0.fragment.sessionID == session.id }
                .map(\.number)
            overviews.append(
                DeliveryImage(
                    kind: .overview,
                    fileName: "overview-\(idx + 1).png",
                    sessionID: session.id,
                    numbers: nums,
                    attached: false
                )
            )
        }

        let crops: [DeliveryImage] = items.map { item in
            DeliveryImage(
                kind: .crop,
                fileName: "crop-\(item.number).png",
                sessionID: item.fragment.sessionID,
                numbers: [item.number],
                attached: false
            )
        }

        let budget = max(0, attachmentBudget)
        var priorityList = overviews + crops
        for index in priorityList.indices {
            priorityList[index].attached = index < budget
        }

        let orderedImages = priorityList.filter(\.attached) + priorityList.filter { !$0.attached }
        return DeliveryPlan(items: items, sessions: usedSessions, images: orderedImages)
    }
}
