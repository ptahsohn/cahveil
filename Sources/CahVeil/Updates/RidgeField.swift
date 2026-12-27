import Foundation

/// The What's New artwork: fingerprint ridges with the version number raised out of
/// them. The pattern is seeded by the version, so every release draws its own and no
/// release needs new art. Only arithmetic here; `RidgeArt` supplies the number's shape.
struct RidgeField {
    typealias RGB = (r: Float, g: Float, b: Float)
    let width: Int, height: Int
    /// 0...1 per pixel: how far inside the number it is.
    private let mask: [Float]
    private let field: [Float]
    private let distance: [Float]
    private let left: RGB, right: RGB
    /// The grey between the ridges: near black, or near white for a Mac in light mode.
    private let ground: Float

    init(version: AppVersion, width: Int, height: Int, mask: [Float], onLight: Bool = false) {
        precondition(mask.count == width * height)
        self.width = width
        self.height = height
        self.mask = mask
        ground = onLight ? 246 : 14
        let palettes: [(RGB, RGB)] = [((255, 176, 72), (255, 112, 120)),   // amber to coral
                                      ((150, 220, 96), (70, 205, 190)),    // leaf to teal
                                      ((61, 199, 242), (134, 240, 205))]   // CahVeil blue to mint
        let pair = palettes[(version.major + version.minor) % palettes.count]
        let shade: Float = onLight ? 0.62 : 1 // deeper, so the number stands out on white
        left = (pair.0.r * shade, pair.0.g * shade, pair.0.b * shade)
        right = (pair.1.r * shade, pair.1.g * shade, pair.1.b * shade)

        let random = Self.generator(seed: version.description)
        let scale = Float(width) / 780
        let waves = (0..<5).map { _ in
            (x: (random() - 0.5) * 0.022 / scale, y: (random() - 0.5) * 0.022 / scale,
             phase: random() * 2 * .pi, height: 9 + random() * 15)
        }
        let cx = Float(width) * (0.3 + random() * 0.4), cy = Float(height) * (0.75 + random() * 0.5)
        var field = [Float](), distance = [Float]()
        field.reserveCapacity(mask.count)
        distance.reserveCapacity(mask.count)
        for y in 0..<height {
            for x in 0..<width {
                let fx = Float(x), fy = Float(y)
                var value = hypotf((fx - cx) * 0.82, fy - cy) / scale
                for w in waves { value += w.height * sinf(fx * w.x + fy * w.y + w.phase) }
                field.append(value * 0.56)
                distance.append(hypotf(fx - Float(width) / 2, fy - Float(height) / 2) / scale)
            }
        }
        self.field = field
        self.distance = distance
    }

    /// RGBA bytes, top row first. `progress` 0...1 sweeps the number in from the centre;
    /// 1 is the finished picture.
    func pixels(progress: Float) -> [UInt8] {
        let reach = progress * 560
        var out = [UInt8](repeating: 255, count: width * height * 4)
        out.withUnsafeMutableBufferPointer { out in
            for i in 0..<field.count {
                let on = clamp((reach - distance[i]) / 70)
                let inside = mask[i] * on, edge = on * (1 - on) * 4
                let ridge = 0.5 + 0.5 * sinf(field[i] + inside * .pi + edge * 2.2)
                let faint = clamp((ridge - 0.62) * 6), bright = clamp((ridge - 0.28) * 6)
                let light = min(1, faint * (1 - inside) * 0.24 + bright * inside + edge * faint * 0.5)
                let across = Float(i % width) / Float(width)
                func channel(_ a: Float, _ b: Float) -> UInt8 {
                    UInt8(ground + light * (a + (b - a) * across - ground))
                }
                out[i * 4] = channel(left.r, right.r)
                out[i * 4 + 1] = channel(left.g, right.g)
                out[i * 4 + 2] = channel(left.b, right.b)
            }
        }
        return out
    }

    private func clamp(_ v: Float) -> Float { max(0, min(1, v)) }

    /// The same numbers for the same version on every Mac (Swift's own hashing is not).
    private static func generator(seed: String) -> () -> Float {
        var state: UInt32 = 2_166_136_261
        for byte in seed.utf8 { state = (state ^ UInt32(byte)) &* 16_777_619 }
        return {
            state = (state ^ (state >> 15)) &* 2_246_822_507
            state ^= state >> 13
            return Float(state % 10_000) / 10_000
        }
    }
}
