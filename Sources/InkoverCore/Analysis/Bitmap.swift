import CoreGraphics

/// 픽셀 배열로 풀어 둔 이미지. 원점은 왼쪽 위다.
struct Bitmap {
    let width: Int
    let height: Int
    private(set) var data: [UInt8]

    init?(_ image: CGImage, colorSpace: CGColorSpace) {
        let w = image.width, h = image.height
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        let ok = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        width = w
        height = h
        data = buffer
    }

    /// 투명한 빈 이미지
    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        data = [UInt8](repeating: 0, count: width * height * 4)
    }

    func makeImage(_ colorSpace: CGColorSpace) -> CGImage? {
        var copy = data
        return copy.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
    }

    /// 알파를 미리 곱한 값
    struct Pixel: Equatable {
        var r, g, b, a: UInt8

        func isSimilar(to o: Pixel, tolerance: Int = 24) -> Bool {
            func near(_ x: UInt8, _ y: UInt8) -> Bool { abs(Int(x) - Int(y)) <= tolerance }
            return near(r, o.r) && near(g, o.g) && near(b, o.b) && near(a, o.a)
        }
    }

    subscript(x: Int, y: Int) -> Pixel {
        get {
            let i = (y * width + x) * 4
            return Pixel(r: data[i], g: data[i + 1], b: data[i + 2], a: data[i + 3])
        }
        set {
            let i = (y * width + x) * 4
            data[i] = newValue.r
            data[i + 1] = newValue.g
            data[i + 2] = newValue.b
            data[i + 3] = newValue.a
        }
    }

    /// 가장 흔한 색과 그 비율
    static func dominant(_ pixels: some Sequence<Pixel>) -> (color: Pixel, share: Double)? {
        var counts: [UInt32: (count: Int, pixel: Pixel)] = [:]
        var total = 0
        for p in pixels {
            let key = UInt32(p.r >> 4) << 24 | UInt32(p.g >> 4) << 16 | UInt32(p.b >> 4) << 8 | UInt32(p.a >> 4)
            counts[key, default: (0, p)].count += 1
            total += 1
        }
        return counts.values.max { $0.count < $1.count }.map { ($0.pixel, Double($0.count) / Double(total)) }
    }

    /// 영역 테두리에서 가장 흔한 색과 그 비율
    func borderColor(_ box: PixelBox) -> (color: Pixel, share: Double) {
        var pixels: [Pixel] = []
        for x in box.left..<box.right { pixels.append(self[x, box.top]); pixels.append(self[x, box.bottom - 1]) }
        for y in box.top..<box.bottom { pixels.append(self[box.left, y]); pixels.append(self[box.right - 1, y]) }
        return Self.dominant(pixels)!
    }
}

/// right, bottom 은 포함하지 않는다.
struct PixelBox: Equatable {
    var left, top, right, bottom: Int

    init(_ r: CGRect) {
        left = Int(r.minX); top = Int(r.minY); right = Int(r.maxX); bottom = Int(r.maxY)
    }

    var rect: CGRect { CGRect(x: left, y: top, width: right - left, height: bottom - top) }
}
