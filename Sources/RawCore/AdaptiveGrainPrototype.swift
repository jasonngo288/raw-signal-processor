import Foundation

/// Isolated Candidate A experiment. This is deliberately not part of `GrainProfile` or any stock configuration.
/// It attenuates the completed RSP grain field in smooth display-shadow regions; callers opt in explicitly.
public struct AdaptiveGrainPrototype: Codable, Equatable, Sendable {
    /// Candidate A's experiment set. The default is a baseline, not a production architectural constant.
    public static let allowedMapLongEdges: Set<Int> = [128, 192, 256]
    public static let baselineMapLongEdge = 192

    /// Long edge of the low-resolution confidence map before smoothing and bicubic upscaling.
    public var mapLongEdge: Int
    /// Maximum grain-amplitude reduction in a smooth shadow. Zero is an exact baseline bypass.
    public var alpha: Float

    public init(mapLongEdge: Int = AdaptiveGrainPrototype.baselineMapLongEdge, alpha: Float = 0.35) {
        self.mapLongEdge = mapLongEdge
        self.alpha = alpha
    }

    public var isEnabled: Bool { alpha > 0 }

    public func validate() throws {
        guard Self.allowedMapLongEdges.contains(mapLongEdge) else {
            throw RawCoreError.invalidSettings("adaptive grain mapLongEdge must be one of 128, 192, 256")
        }
        guard alpha.isFinite, (0...1).contains(alpha) else {
            throw RawCoreError.invalidSettings("adaptive grain alpha must be finite and in 0...1")
        }
    }
}
