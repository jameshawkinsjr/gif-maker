import Foundation

/// Turns edit settings into a concrete list of frames: which moments of the
/// source to sample, in what order to show them, and for how long.
public struct FramePlan: Equatable, Sendable {
    /// Moments of the source recording to sample, ascending and never inside a cut.
    /// Empty when the cuts leave nothing to show.
    public let sourceTimes: [Double]
    /// Indices into `sourceTimes` in the order they are shown.
    public let sequence: [Int]
    /// How long each output frame is shown, in seconds.
    public let frameDelay: Double
    public let outputWidth: Int
    public let outputHeight: Int

    /// GIF players can't reliably show frames faster than 50 fps.
    public static let maximumOutputFPS = 50.0

    public var frameCount: Int { sequence.count }
    public var duration: Double { Double(sequence.count) * frameDelay }
    public var outputFPS: Double { 1 / frameDelay }

    public init(
        settings: EditSettings, sourceWidth: Int, sourceHeight: Int, sourceDuration: Double,
        evenDimensions: Bool = false
    ) {
        let start = max(0, min(settings.trimStart, sourceDuration))
        let end = max(start, min(settings.trimEnd, sourceDuration))
        var clamped = settings
        clamped.trimStart = start
        clamped.trimEnd = end
        let kept = clamped.keptRanges
        let speed = min(max(settings.speed, EditSettings.speedRange.lowerBound), EditSettings.speedRange.upperBound)

        // Speed changes how long each frame is shown rather than which frames are
        // used, until that would exceed what players can show; then sample less often.
        var sampleFPS = settings.frameRate.framesPerSecond
        if sampleFPS * speed > Self.maximumOutputFPS {
            sampleFPS = Self.maximumOutputFPS / speed
        }
        frameDelay = 1 / (sampleFPS * speed)

        var times: [Double] = []
        if !kept.isEmpty {
            var piece = 0
            var pieceOffset = 0.0  // when the piece starts, in seconds of kept video
            for index in 0..<max(1, Int((clamped.keptDuration * sampleFPS).rounded())) {
                let offset = Double(index) / sampleFPS
                while piece < kept.count - 1, offset - pieceOffset >= kept[piece].upperBound - kept[piece].lowerBound {
                    pieceOffset += kept[piece].upperBound - kept[piece].lowerBound
                    piece += 1
                }
                // Rounding must never push a sample over the edge of a cut.
                let range = kept[piece]
                times.append(max(range.lowerBound, min(range.lowerBound + offset - pieceOffset, range.upperBound - 0.001)))
            }
        } else if (settings.cuts ?? []).isEmpty {
            times = [start]
        }
        sourceTimes = times
        let count = times.count

        switch settings.loopType {
        case .normal:
            sequence = Array(0..<count)
        case .reverse:
            sequence = Array((0..<count).reversed())
        case .pingPong:
            // Forward, then back again without repeating either end frame.
            sequence = Array(0..<count) + (count > 2 ? Array((1..<(count - 1)).reversed()) : [])
        }

        var width = max(1, min(settings.outputWidth, sourceWidth))
        var height = max(1, Int((Double(width) * Double(sourceHeight) / Double(max(1, sourceWidth))).rounded()))
        if evenDimensions {
            // Video encoders need even dimensions.
            width = max(2, width - width % 2)
            height = max(2, height - height % 2)
        }
        outputWidth = width
        outputHeight = height
    }
}
