import Foundation

public enum QualityGrade: String, Sendable, Codable {
    case excellent, good, fair, poor
    public var title: String { rawValue.capitalized }
}

/// Technical quality only. It says nothing about whether a photo matters to someone.
public struct QualityReport: Sendable, Hashable, Codable {
    /// 0...100. Nil when only a low-resolution preview was available, because small previews always look soft.
    public var sharpness: Int?
    public var exposure: Int
    public var contrast: Int
    /// Mean brightness, 0...100. Descriptive, not a score.
    public var brightness: Int
    public var megapixels: Double
    public var overall: Int
    public var findings: [Finding]

    public enum Finding: String, Sendable, Codable, CaseIterable {
        case blurry, soft, tooDark, tooBright, lowContrast, lowResolution, nearlyBlank, sharpnessUnknown

        public var explanation: String {
            switch self {
            case .blurry: return "No part of the frame is in focus"
            case .soft: return "Slightly soft"
            case .tooDark: return "Much of the frame is lost in shadow"
            case .tooBright: return "Highlights are blown out"
            case .lowContrast: return "Flat, low contrast"
            case .lowResolution: return "Low resolution"
            case .nearlyBlank: return "Almost no detail, possibly accidental"
            case .sharpnessUnknown: return "Sharpness not judged: only a small preview is on this iPhone"
            }
        }
    }

    public var grade: QualityGrade {
        switch overall {
        case 80...: return .excellent
        case 60..<80: return .good
        case 40..<60: return .fair
        default: return .poor
        }
    }

    public var resolutionLabel: String {
        switch megapixels {
        case 8...: return "High"
        case 2..<8: return "Medium"
        default: return "Low"
        }
    }

    public func has(_ finding: Finding) -> Bool { findings.contains(finding) }
}

public enum QualityEngine {
    /// Sharpness below this is a candidate for the Blurry screen; see `analyze` for the other conditions.
    static let blurryBelow = 30
    static let softBelow = 45

    /// - Parameter canJudgeSharpness: pass false when the preview is smaller than requested.
    public static func analyze(_ image: LumaImage, pixelWidth: Int, pixelHeight: Int, canJudgeSharpness: Bool = true) -> QualityReport {
        let (mean, deviation) = image.meanAndDeviation
        var shadows = 0, highlights = 0
        for p in image.pixels {
            if p < 8 { shadows += 1 } else if p > 247 { highlights += 1 }
        }
        let n = Double(image.pixels.count)
        let shadowShare = Double(shadows) / n, highlightShare = Double(highlights) / n

        // Exposure: distance from a comfortable mid range, plus clipped areas beyond a tolerated share.
        var exposure = 100.0
        if mean < 70 { exposure -= (70 - mean) * 1.15 }
        if mean > 190 { exposure -= (mean - 190) * 1.3 }
        exposure -= max(0, shadowShare - 0.10) * 60
        exposure -= max(0, highlightShare - 0.10) * 60
        let exposureScore = clamp(exposure)

        let contrastScore = clamp(deviation / 55 * 100)
        let megapixels = Double(pixelWidth * pixelHeight) / 1_000_000
        let resolutionScore = clamp(megapixels / 8 * 100)

        let sharpnessRaw = clamp((log10(tileSharpness(image) + 1) - 0.8) / 2.2 * 100)
        let nearlyBlank = deviation < 5
        // With no texture there is nothing to focus on, so a sharpness verdict would be meaningless.
        let sharpness: Int? = canJudgeSharpness && !nearlyBlank ? sharpnessRaw : nil

        var findings: [QualityReport.Finding] = []
        if nearlyBlank { findings.append(.nearlyBlank) }
        if let s = sharpness {
            // A hazy or foggy scene has weak edges even in focus, so blur also needs reasonable contrast.
            if s < blurryBelow && deviation >= 12 { findings.append(.blurry) } else if s < softBelow { findings.append(.soft) }
        } else if !canJudgeSharpness {
            findings.append(.sharpnessUnknown)
        }
        if mean < 28 || (mean < 45 && shadowShare > 0.3) { findings.append(.tooDark) }
        if mean > 215 && highlightShare > 0.4 { findings.append(.tooBright) }
        if deviation < 18 && !nearlyBlank { findings.append(.lowContrast) }
        if megapixels < 0.5 { findings.append(.lowResolution) }

        var overall: Double
        if let s = sharpness {
            overall = Double(s) * 0.45 + Double(exposureScore) * 0.25 + Double(contrastScore) * 0.15 + Double(resolutionScore) * 0.15
        } else {
            overall = Double(exposureScore) * 0.45 + Double(contrastScore) * 0.3 + Double(resolutionScore) * 0.25
        }
        if nearlyBlank { overall = min(overall, 20) }

        return QualityReport(
            sharpness: sharpness, exposure: exposureScore, contrast: contrastScore,
            brightness: Int((mean / 255 * 100).rounded()), megapixels: megapixels,
            overall: clamp(overall), findings: findings
        )
    }

    /// Variance of the Laplacian per tile, taking the second-sharpest of 36 tiles.
    /// A portrait with a soft background is sharp somewhere; a shaken photo is sharp nowhere.
    static func tileSharpness(_ image: LumaImage) -> Double {
        let w = image.width, h = image.height, grid = 6
        guard w >= grid * 4, h >= grid * 4 else { return 0 }
        var best: [Double] = []
        image.pixels.withUnsafeBufferPointer { p in
            for ty in 0..<grid {
                for tx in 0..<grid {
                    let x0 = max(1, tx * w / grid), x1 = min(w - 1, (tx + 1) * w / grid)
                    let y0 = max(1, ty * h / grid), y1 = min(h - 1, (ty + 1) * h / grid)
                    var sum = 0, squares = 0, count = 0
                    for y in y0..<y1 {
                        let row = y * w
                        for x in x0..<x1 {
                            let i = row + x
                            let l = Int(p[i - 1]) + Int(p[i + 1]) + Int(p[i - w]) + Int(p[i + w]) - 4 * Int(p[i])
                            sum += l
                            squares += l * l
                            count += 1
                        }
                    }
                    let m = Double(sum) / Double(count)
                    best.append(Double(squares) / Double(count) - m * m)
                }
            }
        }
        best.sort(by: >)
        return best[1]
    }

    private static func clamp(_ v: Double) -> Int { Int(max(0, min(100, v)).rounded()) }
}
