import CoreGraphics
import Foundation
import ImageIO

struct Pixels {
    let width: Int
    let height: Int
    let rgba: [UInt8]

    init?(_ image: CGImage, width: Int? = nil) {
        let width = width ?? image.width
        let height = max(1, Int((Double(image.height) * Double(width) / Double(image.width)).rounded()))
        let rowBytes = width * 4
        var bytes = [UInt8](repeating: 0, count: rowBytes * height)
        let rendered = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: rowBytes,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { return nil }
        self.width = width
        self.height = height
        rgba = bytes
    }

    func values(_ channel: Channel) -> [Float] {
        stride(from: 0, to: rgba.count, by: 4).map { index in
            let red = Float(rgba[index])
            let green = Float(rgba[index + 1])
            let blue = Float(rgba[index + 2])
            switch channel {
            case .luma: return 0.25 * red + 0.6 * green + 0.15 * blue
            case .orange: return red - blue
            case .red: return red - max(green, blue)
            case .yellow: return (red + green) / 2 - blue
            }
        }
    }
}

enum Channel: Hashable { case luma, orange, red, yellow }

enum ImageButton: String, CaseIterable {
    case back, home, hud, speed1, speed2, retreat, retreatPaused, ready
    case continueScreen = "continue"
}

private struct Sample {
    let x: Int
    let y: Int
    let value: Float
}

private struct Pattern {
    let width: Int
    let height: Int
    let anchors: [Sample]
    let samples: [Sample]
    let minimumContrast: Float
    let colorMinimum: Float
    let colorSamples: [Sample]

    init?(_ image: CGImage, width: Int, channel: Channel, omitCursor: Bool) {
        guard let pixels = Pixels(image, width: width) else { return nil }
        self.width = pixels.width
        height = pixels.height
        let values = pixels.values(channel)
        var grid: [Sample] = []
        let step = max(1, min(width, height) / 8)
        for y in stride(from: 1, to: height - 1, by: step) {
            for x in stride(from: 1, to: width - 1, by: step) {
                if omitCursor && abs(Double(x) / Double(width) - 0.50) < 0.16 &&
                    abs(Double(y) / Double(height) - 0.56) < 0.15 { continue }
                grid.append(Sample(x: x, y: y, value: values[y * width + x]))
            }
        }
        let ordered = grid.sorted { $0.value < $1.value }
        let extremes = Array(ordered.prefix(7)) + Array(ordered.suffix(7))
        let average = extremes.map(\.value).reduce(0, +) / Float(extremes.count)
        let contrast = (ordered.last?.value ?? 0) - (ordered.first?.value ?? 0)
        guard contrast > 30 else { return nil }
        anchors = extremes.map { Sample(x: $0.x, y: $0.y, value: $0.value - average) }
        let mean = grid.map(\.value).reduce(0, +) / Float(grid.count)
        samples = grid.map { Sample(x: $0.x, y: $0.y, value: $0.value - mean) }
        minimumContrast = contrast * (channel == .red ? 0.19 : 0.27)
        switch channel {
        case .luma: colorMinimum = 0
        case .orange: colorMinimum = 44
        case .red: colorMinimum = 27
        case .yellow: colorMinimum = 48
        }
        colorSamples = Array(ordered.suffix(4))
    }

    func score(_ points: [(offset: Int, value: Float)], _ source: UnsafeBufferPointer<Float>,
               at offset: Int, minimumContrast: Float, patternEnergy: Float) -> Float {
        var sum: Float = 0
        var squareSum: Float = 0
        var dot: Float = 0
        for point in points {
            let value = source[offset + point.offset]
            sum += value
            squareSum += value * value
            dot += point.value * value
        }
        let energy = squareSum - sum * sum / Float(points.count)
        guard energy > minimumContrast * minimumContrast * Float(points.count) else { return 0 }
        return dot / sqrt(energy * patternEnergy)
    }

    func best(in area: CGRect, source: [Float], width frameWidth: Int, height frameHeight: Int,
              minimum: Float) -> (location: CGPoint, score: Float)? {
        let minX = max(0, Int(area.minX * Double(frameWidth)) - width / 2)
        let minY = max(0, Int(area.minY * Double(frameHeight)) - height / 2)
        let maxX = min(frameWidth - width, Int(area.maxX * Double(frameWidth)) - width / 2)
        let maxY = min(frameHeight - height, Int(area.maxY * Double(frameHeight)) - height / 2)
        guard minX <= maxX, minY <= maxY else { return nil }
        let probes = anchors.map { ($0.y * frameWidth + $0.x, $0.value) }
        let colorOffsets = colorSamples.map { $0.y * frameWidth + $0.x }
        let offsets = samples.map { ($0.y * frameWidth + $0.x, $0.value) }
        let probeEnergy = anchors.reduce(Float(0)) { $0 + $1.value * $1.value }
        let patternEnergy = samples.reduce(Float(0)) { $0 + $1.value * $1.value }
        var best: (x: Int, y: Int, score: Float) = (0, 0, minimum)
        source.withUnsafeBufferPointer { source in
            for y in stride(from: minY, through: maxY, by: 2) {
                for x in stride(from: minX, through: maxX, by: 2) {
                    let offset = y * frameWidth + x
                    if colorMinimum > 0 && !colorOffsets.contains(where: { source[offset + $0] >= colorMinimum }) {
                        continue
                    }
                    let quick = score(probes, source, at: offset, minimumContrast: minimumContrast,
                                      patternEnergy: probeEnergy)
                    guard quick > 0.32 else { continue }
                    for yy in max(minY, y - 1)...min(maxY, y + 1) {
                        for xx in max(minX, x - 1)...min(maxX, x + 1) {
                            let result = score(offsets, source, at: yy * frameWidth + xx,
                                               minimumContrast: minimumContrast * 0.50,
                                               patternEnergy: patternEnergy)
                            if result > best.score { best = (xx, yy, result) }
                        }
                    }
                }
            }
        }
        guard best.score > minimum else { return nil }
        return (CGPoint(x: (Double(best.x) + Double(width) / 2) / Double(frameWidth),
                        y: (Double(best.y) + Double(height) / 2) / Double(frameHeight)), best.score)
    }
}

private struct ButtonTemplate {
    let channel: Channel
    let area: CGRect
    let threshold: Float
    let patterns: [Pattern]
}

struct Detector {
    static let frameWidth = 1260
    private let templates: [ImageButton: ButtonTemplate]

    init(resources: URL) {
        let back = CGRect(x: 0.025, y: 0.036, width: 0.080, height: 0.093)
        let hud = CGRect(x: 0.355, y: 0.030, width: 0.090, height: 0.082)
        let speed = CGRect(x: 0.789, y: 0.038, width: 0.103, height: 0.130)
        let retreat = CGRect(x: 0.14, y: 0.085, width: 0.74, height: 0.68)
        let ready = CGRect(x: 0.22, y: 0.19, width: 0.76, height: 0.73)
        let next = CGRect(x: 0.40, y: 0.83, width: 0.22, height: 0.16)
        let descriptions: [(ImageButton, Channel, CGRect, Float)] = [
            (.back, .luma, back, 0.85), (.home, .luma, back, 0.82),
            (.hud, .orange, hud, 0.79),
            (.speed1, .luma, speed, 0.82), (.speed2, .luma, speed, 0.82),
            (.retreat, .red, retreat, 0.86), (.retreatPaused, .red, retreat, 0.86),
            (.ready, .yellow, ready, 0.80), (.continueScreen, .luma, next, 0.83)
        ]
        var loaded: [ImageButton: ButtonTemplate] = [:]
        for (button, channel, area, threshold) in descriptions {
            let url = resources.appendingPathComponent(button.rawValue + ".png")
            guard let file = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(file, 0, nil) else { continue }
            let referenceWidth = Double(image.width) * Double(Self.frameWidth) / 3942
            let widths = Set([1, 0.94, 1.06].map { Int((referenceWidth * $0).rounded()) })
            let patterns = widths.sorted().compactMap {
                Pattern(image, width: $0, channel: channel, omitCursor: button == .speed2)
            }
            loaded[button] = ButtonTemplate(channel: channel, area: area, threshold: threshold, patterns: patterns)
        }
        templates = loaded
    }

    func point(for buttons: [ImageButton], in pixels: Pixels) -> CGPoint? {
        var channels: [Channel: [Float]] = [:]
        var best: (location: CGPoint, quality: Float)?
        for button in buttons {
            guard let template = templates[button] else { continue }
            let source = channels[template.channel] ?? pixels.values(template.channel)
            channels[template.channel] = source
            for pattern in template.patterns {
                guard let match = pattern.best(in: template.area, source: source, width: pixels.width,
                                               height: pixels.height, minimum: template.threshold) else { continue }
                let quality = (match.score - template.threshold) / (1 - template.threshold)
                if quality > (best?.quality ?? 0) { best = (match.location, quality) }
            }
        }
        return best?.location
    }
}
