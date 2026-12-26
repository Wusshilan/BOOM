import CoreGraphics
import CoreML
import Foundation

enum PageAILocal {
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let opaqueRGBA = CGImageAlphaInfo.noneSkipLast.rawValue

    static func run(_ operation: PageAIOperation, model: MLModel, image: CGImage,
                    enhancer: PageAIEnhancer) throws -> CGImage {
        switch operation {
        case .enhance: return try enhance(image, model: model, enhancer: enhancer)
        case .colorize: return try colorize(image, model: model)
        }
    }

    private static func enhance(_ image: CGImage, model: MLModel, enhancer: PageAIEnhancer) throws -> CGImage {
        let side: Int, padding: Int, scale: Int, outputInset: Int
        switch enhancer {
        case .realESRGAN: (side, padding, scale, outputInset) = (522, 21, 4, 84)
        case .waifu2x: (side, padding, scale, outputInset) = (156, 7, 2, 0)
        case .anime4k: (side, padding, scale, outputInset) = (128, 10, 2, 20)
        }
        let block = side - 2 * padding
        let w = image.width, h = image.height
        let source = try pixels(image, width: w, height: h)
        let factor = min(Double(scale), 3600 / Double(max(w, h)))
        let width = max(1, Int((Double(w) * factor).rounded()))
        let height = max(1, Int((Double(h) * factor).rounded()))
        var output = [UInt8](repeating: 255, count: width * height * 4)
        var input = [UInt8](repeating: 255, count: side * side * 4)

        for top in stride(from: 0, to: h, by: block) {
            for left in stride(from: 0, to: w, by: block) {
                try Task.checkCancellation()
                for row in 0..<side {
                    let srcRow = min(h - 1, max(0, top + row - padding)) * w
                    for col in 0..<side {
                        let i = (srcRow + min(w - 1, max(0, left + col - padding))) * 4
                        let j = (row * side + col) * 4
                        input[j] = source[i]
                        input[j + 1] = source[i + 1]
                        input[j + 2] = source[i + 2]
                    }
                }
                let prediction = try predict(model, rgb: input, size: side, channels: 3)
                let expected = block * scale + 2 * outputInset
                guard prediction.width == expected, prediction.height == expected else {
                    throw PageAIError("本机增强模型的输出尺寸不符。")
                }
                let startX = Int((Double(left) * factor).rounded())
                let endX = Int((Double(min(w, left + block)) * factor).rounded())
                let startY = Int((Double(top) * factor).rounded())
                let endY = Int((Double(min(h, top + block)) * factor).rounded())
                for y in startY..<endY {
                    let ty = outputInset + min(block * scale - 1, Int(Double(y - startY) * Double(scale) / factor))
                    for x in startX..<endX {
                        let tx = outputInset + min(block * scale - 1, Int(Double(x - startX) * Double(scale) / factor))
                        let index = (y * width + x) * 4
                        for channel in 0..<3 { output[index + channel] = byte(prediction.value(channel, ty, tx)) }
                    }
                }
            }
        }
        return try makeImage(output, width: width, height: height)
    }

    private static func colorize(_ image: CGImage, model: MLModel) throws -> CGImage {
        let side = 512
        let input = try pixels(image, width: side, height: side)
        let tint = try predict(model, rgb: input, size: side, channels: 2)
        let width = image.width, height = image.height
        var output = try pixels(image, width: width, height: height)
        let linear = (0...255).map { i -> Float in
            let s = Float(i) / 255
            return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        for y in 0..<height {
            if y.isMultiple(of: 32) { try Task.checkCancellation() }
            let ty = (Float(y) + 0.5) * Float(tint.height) / Float(height) - 0.5
            for x in 0..<width {
                let index = (y * width + x) * 4
                let r = linear[Int(output[index])], g = linear[Int(output[index + 1])], b = linear[Int(output[index + 2])]
                let originalLight = 0.2126 * r + 0.7152 * g + 0.0722 * b
                guard originalLight > 0.005 else { continue }
                let tx = (Float(x) + 0.5) * Float(tint.width) / Float(width) - 0.5
                let strength = min(1, originalLight / 0.07)
                let aa = tint.sample(0, ty, tx) * strength
                let bb = tint.sample(1, ty, tx) * strength
                let chroma = abs(aa) + abs(bb)
                // Leave room for color in bright interiors while retaining the original lettering and tone pattern.
                let luminance = min(originalLight, 1 - min(0.16, max(0, chroma - 3) * 0.002))
                let fy = luminance > 0.008856 ? cbrt(luminance) : (903.3 * luminance + 16) / 116
                let xx = 0.95047 * inverseLab(fy + aa / 500)
                let zz = 1.08883 * inverseLab(fy - bb / 200)
                output[index] = srgbByte(3.24045 * xx - 1.53714 * luminance - 0.49853 * zz)
                output[index + 1] = srgbByte(-0.96927 * xx + 1.87601 * luminance + 0.04156 * zz)
                output[index + 2] = srgbByte(0.05564 * xx - 0.20403 * luminance + 1.05723 * zz)
            }
        }
        return try makeImage(output, width: width, height: height)
    }

    private static func inverseLab(_ value: Float) -> Float {
        value > 6.0 / 29 ? value * value * value : (116 * value - 16) / 903.3
    }

    private static func srgbByte(_ value: Float) -> UInt8 {
        let clamped = min(1, max(0, value))
        return byte(clamped <= 0.0031308 ? 12.92 * clamped : 1.055 * pow(clamped, 1 / 2.4) - 0.055)
    }

    private static func byte(_ value: Float) -> UInt8 {
        guard value.isFinite else { return 0 }
        return UInt8((min(1, max(0, value)) * 255).rounded())
    }

    private static func predict(_ model: MLModel, rgb: [UInt8], size: Int, channels: Int) throws -> Tensor {
        guard let input = model.modelDescription.inputDescriptionsByName.first,
              let constraint = input.value.multiArrayConstraint else {
            throw PageAIError("本机模型的输入格式不符。")
        }
        var shape: [NSNumber] = [3, NSNumber(value: size), NSNumber(value: size)]
        if constraint.shape.count == 4 { shape.insert(1, at: 0) }
        let array = try MLMultiArray(shape: shape, dataType: constraint.dataType)
        let plane = size * size
        let values = (0...255).map { Float($0) / 255 }
        func fill<Value>(_ pointer: UnsafeMutablePointer<Value>, convert: (Float) -> Value) {
            for channel in 0..<3 {
                for row in 0..<size {
                    for col in 0..<size {
                        let pixel = rgb[(row * size + col) * 4 + channel]
                        pointer[channel * plane + row * size + col] = convert(values[Int(pixel)])
                    }
                }
            }
        }
        switch constraint.dataType {
        case .float32: fill(array.dataPointer.assumingMemoryBound(to: Float.self)) { $0 }
        case .float16: fill(array.dataPointer.assumingMemoryBound(to: Float16.self)) { Float16($0) }
        case .double: fill(array.dataPointer.assumingMemoryBound(to: Double.self)) { Double($0) }
        default: throw PageAIError("本机模型的输入精度不受支持。")
        }
        let features = try MLDictionaryFeatureProvider(dictionary: [input.key: MLFeatureValue(multiArray: array)])
        let prediction = try model.prediction(from: features)
        guard let name = prediction.featureNames.first, let result = prediction.featureValue(for: name)?.multiArrayValue else {
            throw PageAIError("本机模型没有返回图像数据。")
        }
        return try Tensor(result, channels: channels)
    }

    private struct Tensor {
        // Hold the multi-array for the lifetime of its backing buffer.
        let array: MLMultiArray
        let width: Int
        let height: Int
        let channelStride: Int
        let rowStride: Int
        let columnStride: Int
        let read: (Int) -> Float

        init(_ array: MLMultiArray, channels: Int) throws {
            let shape = array.shape.map(\.intValue)
            let dimensions = Array(shape.suffix(3))
            guard shape.count >= 3, shape.dropLast(3).allSatisfy({ $0 == 1 }),
                  dimensions[0] == channels, dimensions[1] > 0, dimensions[2] > 0 else {
                throw PageAIError("本机模型的输出格式不符。")
            }
            self.array = array
            height = dimensions[1]
            width = dimensions[2]
            let strides = Array(array.strides.suffix(3))
            channelStride = strides[0].intValue
            rowStride = strides[1].intValue
            columnStride = strides[2].intValue
            switch array.dataType {
            case .float32:
                let pointer = array.dataPointer.assumingMemoryBound(to: Float.self)
                read = { pointer[$0] }
            case .float16:
                let pointer = array.dataPointer.assumingMemoryBound(to: Float16.self)
                read = { Float(pointer[$0]) }
            case .double:
                let pointer = array.dataPointer.assumingMemoryBound(to: Double.self)
                read = { Float(pointer[$0]) }
            default: throw PageAIError("本机模型的输出精度不受支持。")
            }
        }

        func value(_ channel: Int, _ y: Int, _ x: Int) -> Float {
            withExtendedLifetime(array) { read(channel * channelStride + y * rowStride + x * columnStride) }
        }

        func sample(_ channel: Int, _ y: Float, _ x: Float) -> Float {
            let fx = min(Float(width - 1), max(0, x)), fy = min(Float(height - 1), max(0, y))
            let x0 = Int(fx), y0 = Int(fy), x1 = min(width - 1, x0 + 1), y1 = min(height - 1, y0 + 1)
            let dx = fx - Float(x0), dy = fy - Float(y0)
            let top = value(channel, y0, x0) * (1 - dx) + value(channel, y0, x1) * dx
            let bottom = value(channel, y1, x0) * (1 - dx) + value(channel, y1, x1) * dx
            return top * (1 - dy) + bottom * dy
        }
    }

    private static func pixels(_ image: CGImage, width: Int, height: Int) throws -> [UInt8] {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        try pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: sRGB, bitmapInfo: opaqueRGBA) else {
                throw PageAIError("无法为漫画页分配图像内存。")
            }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return pixels
    }

    private static func makeImage(_ pixels: [UInt8], width: Int, height: Int) throws -> CGImage {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: sRGB, bitmapInfo: CGBitmapInfo(rawValue: opaqueRGBA),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            throw PageAIError("无法构建处理后的漫画页。")
        }
        return image
    }
}
