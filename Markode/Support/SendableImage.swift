import CoreGraphics

// CGImage is immutable, so sharing it across threads is safe.
nonisolated struct SendableImage: @unchecked Sendable {
    let cgImage: CGImage
}
