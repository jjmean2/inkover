import CoreGraphics

/// 영역 바로 바깥의 색으로 추정한 배경. 네 변의 색을 거리에 따라 섞으므로 단색과 완만한 그라디언트를 이어 준다.
struct BackgroundFill {
    let box: PixelBox
    private var left: [Bitmap.Pixel]?, right: [Bitmap.Pixel]?, top: [Bitmap.Pixel]?, bottom: [Bitmap.Pixel]?

    init(_ bitmap: Bitmap, around box: PixelBox) {
        self.box = box
        func column(_ x: Int) -> [Bitmap.Pixel] { (box.top..<box.bottom).map { bitmap[x, $0] } }
        func row(_ y: Int) -> [Bitmap.Pixel] { (box.left..<box.right).map { bitmap[$0, y] } }
        if box.left > 0 { left = column(box.left - 1) }
        if box.right < bitmap.width { right = column(box.right) }
        if box.top > 0 { top = row(box.top - 1) }
        if box.bottom < bitmap.height { bottom = row(box.bottom) }
        if left == nil, right == nil, top == nil, bottom == nil {
            // 이미지 전체를 고르면 바깥이 없으므로 안쪽 가장자리를 쓴다.
            left = column(box.left); right = column(box.right - 1); top = row(box.top); bottom = row(box.bottom - 1)
        }
        // 한 색이 대부분이면 그 색이 배경이고, 나머지는 영역에 걸친 글자 등이므로 배경색으로 본다.
        let all = [left, right, top, bottom].compactMap { $0 }.joined()
        guard let (color, share) = Bitmap.dominant(all), share >= 0.5 else { return }
        func clean(_ side: inout [Bitmap.Pixel]?) { side = side?.map { $0.isSimilar(to: color, tolerance: 10) ? $0 : color } }
        clean(&left); clean(&right); clean(&top); clean(&bottom)
    }

    /// `x`, `y` 는 비트맵 좌표
    func color(_ x: Int, _ y: Int) -> Bitmap.Pixel {
        var r: Float = 0, g: Float = 0, b: Float = 0, a: Float = 0, total: Float = 0
        func add(_ side: [Bitmap.Pixel]?, _ index: Int, _ distance: Int) {
            guard let p = side?[index] else { return }
            let w = 1 / Float(distance + 1)
            r += Float(p.r) * w; g += Float(p.g) * w; b += Float(p.b) * w; a += Float(p.a) * w
            total += w
        }
        add(left, y - box.top, x - box.left)
        add(right, y - box.top, box.right - 1 - x)
        add(top, x - box.left, y - box.top)
        add(bottom, x - box.left, box.bottom - 1 - y)
        func byte(_ v: Float) -> UInt8 { UInt8(min(max((v / total).rounded(), 0), 255)) }
        return Bitmap.Pixel(r: byte(r), g: byte(g), b: byte(b), a: byte(a))
    }

    /// 배경과 다른 픽셀을 글자로 본다. 희미한 가장자리까지 덮도록 `radius` 만큼 넓힌다. 영역 안의 행 순서다.
    func contentMask(_ bitmap: Bitmap, radius: Int) -> [Bool] {
        let w = box.right - box.left, h = box.bottom - box.top
        var mask = [Bool](repeating: false, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let px = x + box.left, py = y + box.top
                mask[y * w + x] = !bitmap[px, py].isSimilar(to: color(px, py), tolerance: 8)
            }
        }
        Self.dilate(&mask, count: h, length: w, stride: 1, lineStride: w, radius)
        Self.dilate(&mask, count: w, length: h, stride: w, lineStride: 1, radius)
        return mask
    }

    /// 줄마다 켜진 칸을 양옆으로 넓힌다.
    private static func dilate(_ mask: inout [Bool], count: Int, length: Int, stride: Int, lineStride: Int, _ radius: Int) {
        for line in 0..<count {
            let start = line * lineStride
            var reach = -1
            let source = (0..<length).map { mask[start + $0 * stride] }
            for i in 0..<length {
                if source[i] { reach = i + radius }
                if i <= reach { mask[start + i * stride] = true }
            }
            reach = length
            for i in (0..<length).reversed() {
                if source[i] { reach = i - radius }
                if i >= reach { mask[start + i * stride] = true }
            }
        }
    }
}
