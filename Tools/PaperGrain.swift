// Run from the project root with swift -O Tools/PaperGrain.swift.
// Bake a seamless relief map once. Alpha stores signed variations around 0.5
// so the GPU reads the same values in different display color spaces.
import Foundation
import CoreGraphics
import ImageIO

let size = 1024
var state: UInt64 = 32741
func random() -> Double {
    state = state &* 6364136223846793005 &+ 1442695040888963407
    return Double(state >> 32) / 4294967296
}
func index(_ x: Int, _ y: Int) -> Int {
    (y & (size - 1)) * size + (x & (size - 1))
}

func layFibers(count: Int, long: Bool) -> [Double] {
    var relief = [Double](repeating: 0, count: size * size)
    // Lay down tapered pulp fibers with a slight bias in the direction of the roll.
    for _ in 0..<count {
        let x = random() * Double(size), y = random() * Double(size)
        let angle = random() * Double.pi
        let dx = cos(angle) * 0.8, dy = sin(angle)
        let bend = (random() - 0.5) * (long ? 24 : 3)
        let length = long ? 8 + 54 * pow(random(), 1.8) : 2 + 12 * pow(random(), 2.6)
        let amplitude = 0.22 + 0.78 * random()
        let steps = Int(ceil(length * 2))
        for i in 0...steps {
            let t = Double(i) / Double(steps) - 0.5
            let u = x + dx * length * t - dy * bend * t * t
            let v = y + dy * length * t + dx * bend * t * t
            let a = amplitude * (1 - 4 * t * t) * 0.5
            let ix = Int(floor(u)), iy = Int(floor(v))
            let fx = u - floor(u), fy = v - floor(v)
            relief[index(ix, iy)] += a * (1 - fx) * (1 - fy)
            relief[index(ix + 1, iy)] += a * fx * (1 - fy)
            relief[index(ix, iy + 1)] += a * (1 - fx) * fy
            relief[index(ix + 1, iy + 1)] += a * fx * fy
        }
    }
    return relief
}

let relief = layFibers(count: 116000, long: false)
// Uneven fiber density across the sheet, from small tufts to broad clouds.
let field = relief.map { _ in random() - 0.5 }
func density(_ x: Int, _ y: Int, _ span: Int) -> Double {
    let u = x / span, v = y / span
    let a = Double(x % span) / Double(span), b = Double(y % span) / Double(span)
    func sample(_ i: Int, _ j: Int) -> Double { field[index(i * span, j * span)] }
    return (1 - b) * ((1 - a) * sample(u, v) + a * sample(u + 1, v))
        + b * ((1 - a) * sample(u, v + 1) + a * sample(u + 1, v + 1))
}

func bake(_ name: String, relief: [Double], long: Bool) {
    var pixels = [UInt8](repeating: 0, count: size * size * 2)
    for y in 0..<size {
        for x in 0..<size {
            let i = index(x, y)
            let slope = relief[index(x + 1, y + 1)] - relief[index(x - 1, y - 1)]
            let pulp = density(x, y, 4) + 0.7 * density(x, y, 16) + 0.46 * density(x, y, 64)
            let light = long
                ? 0.52 * slope - 0.98 * (relief[i] - 0.09) + 0.38 * field[i] + 0.94 * pulp
                : 0.54 * slope + 0.48 * (relief[i] - 0.18) + 0.87 * field[i] + 0.62 * pulp
            pixels[2 * i + 1] = UInt8(clamping: Int(128 + light * 100))
        }
    }
    let image = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 16,
                        bytesPerRow: size * 2, space: CGColorSpaceCreateDeviceGray(),
                        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                        provider: CGDataProvider(data: Data(pixels) as CFData)!, decode: nil,
                        shouldInterpolate: true, intent: .defaultIntent)!
    let url = URL(fileURLWithPath: "BOOM/Assets.xcassets/\(name).imageset/\(name).png")
    let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    precondition(CGImageDestinationFinalize(destination))
}

bake("PaperGrain", relief: relief, long: false)
bake("WashiGrain", relief: layFibers(count: 12400, long: true), long: true)
