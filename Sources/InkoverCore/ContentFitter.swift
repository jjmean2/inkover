import CoreGraphics

/// 픽셀 배열로 풀어 둔 이미지. 원점은 왼쪽 위다.
struct Bitmap {
    let width: Int
    let height: Int
    private let data: [UInt8]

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

    struct Pixel {
        var r, g, b, a: UInt8

        func isSimilar(to o: Pixel) -> Bool {
            func near(_ x: UInt8, _ y: UInt8) -> Bool { abs(Int(x) - Int(y)) <= 24 }
            return near(r, o.r) && near(g, o.g) && near(b, o.b) && near(a, o.a)
        }
    }

    subscript(x: Int, y: Int) -> Pixel {
        let i = (y * width + x) * 4
        return Pixel(r: data[i], g: data[i + 1], b: data[i + 2], a: data[i + 3])
    }

    /// 영역 테두리에서 가장 흔한 색과 그 비율
    func borderColor(_ box: PixelBox) -> (color: Pixel, share: Double) {
        var counts: [UInt32: (count: Int, pixel: Pixel)] = [:]
        var total = 0
        func add(_ x: Int, _ y: Int) {
            let p = self[x, y]
            let key = UInt32(p.r >> 4) << 24 | UInt32(p.g >> 4) << 16 | UInt32(p.b >> 4) << 8 | UInt32(p.a >> 4)
            counts[key, default: (0, p)].count += 1
            total += 1
        }
        for x in box.left..<box.right { add(x, box.top); add(x, box.bottom - 1) }
        for y in box.top..<box.bottom { add(box.left, y); add(box.right - 1, y) }
        let best = counts.values.max { $0.count < $1.count }!
        return (best.pixel, Double(best.count) / Double(total))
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

enum ContentFitter {
    /// 대충 잡은 영역을 내용의 경계에 맞춘다. 테두리에서 가장 흔한 색을 배경으로 본다.
    /// 테두리가 내용을 가로지르면 내용이 끝나는 곳까지 조금 넓히고, 그다음 빈 배경을 걷어 낸다.
    /// 결과에는 `padding` 만큼 여백을 두되, 옆 내용에 닿지 않게 `minimum` 까지 줄인다.
    static func fit(_ rect: CGRect, in image: CGImage, colorSpace: CGColorSpace, scale: CGFloat,
                    padding: CGFloat, minimum: CGFloat) -> CGRect? {
        let imageRect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let start = rect.integral.intersection(imageRect)
        guard !start.isEmpty else { return nil }
        let reachX = max(start.width * 0.25, 40 * scale), reachY = max(start.height * 0.25, 40 * scale)
        let search = start.insetBy(dx: -reachX, dy: -reachY).integral.intersection(imageRect)
        guard let cropped = image.cropping(to: search), let bitmap = Bitmap(cropped, colorSpace: colorSpace) else { return nil }

        let original = PixelBox(start.offsetBy(dx: -search.minX, dy: -search.minY))
        var box = original
        let (background, share) = bitmap.borderColor(box)
        // 사진처럼 배경이라 할 색이 없으면 맞추지 않는다.
        guard share >= 0.3 else { return nil }
        func isContent(_ x: Int, _ y: Int) -> Bool { !bitmap[x, y].isSimilar(to: background) }
        func row(_ y: Int) -> Bool { (box.left..<box.right).contains { isContent($0, y) } }
        func column(_ x: Int) -> Bool { (box.top..<box.bottom).contains { isContent(x, $0) } }

        // 넓히기. 글자 사이 같은 좁은 틈은 내용의 끝으로 보지 않는다.
        // 줄 간격은 단어 간격보다 좁을 수 있어 세로는 더 작은 틈에서 멈춘다.
        // 끝까지 가도 내용이 안 끝나는 쪽은 원래 자리로 되돌린다. 이미지 끝에 닿은 것은 끝으로 본다.
        struct Side {
            let gap: Int
            let canRevert: Bool
            var blank = 0
            var growing = true
        }
        func grow(_ side: inout Side, atLimit: Bool, revert: () -> Void, step: () -> Void, isBlank: () -> Bool) {
            guard side.growing else { return }
            if side.blank >= side.gap {
                side.growing = false
            } else if atLimit {
                side.growing = false
                if side.canRevert { revert() }
            } else {
                step()
                side.blank = isBlank() ? side.blank + 1 : 0
            }
        }
        let gapX = max(Int(3 * scale), 2), gapY = max(Int(scale), 1)
        var left = Side(gap: gapX, canRevert: search.minX > 0)
        var right = Side(gap: gapX, canRevert: search.maxX < imageRect.maxX)
        var top = Side(gap: gapY, canRevert: search.minY > 0)
        var bottom = Side(gap: gapY, canRevert: search.maxY < imageRect.maxY)
        // 잡은 영역의 가장자리 안쪽이 이미 비어 있으면 그만큼 세어 둔다.
        left.blank = (box.left..<min(box.left + gapX, box.right)).prefix { !column($0) }.count
        right.blank = (max(box.right - gapX, box.left)..<box.right).reversed().prefix { !column($0) }.count
        top.blank = (box.top..<min(box.top + gapY, box.bottom)).prefix { !row($0) }.count
        bottom.blank = (max(box.bottom - gapY, box.top)..<box.bottom).reversed().prefix { !row($0) }.count
        while left.growing || top.growing || right.growing || bottom.growing {
            grow(&left, atLimit: box.left == 0, revert: { box.left = original.left },
                 step: { box.left -= 1 }, isBlank: { !column(box.left) })
            grow(&right, atLimit: box.right == bitmap.width, revert: { box.right = original.right },
                 step: { box.right += 1 }, isBlank: { !column(box.right - 1) })
            grow(&top, atLimit: box.top == 0, revert: { box.top = original.top },
                 step: { box.top -= 1 }, isBlank: { !row(box.top) })
            grow(&bottom, atLimit: box.bottom == bitmap.height, revert: { box.bottom = original.bottom },
                 step: { box.bottom += 1 }, isBlank: { !row(box.bottom - 1) })
        }

        // 줄이기
        while box.top < box.bottom, !row(box.top) { box.top += 1 }
        guard box.top < box.bottom else { return nil }
        while !row(box.bottom - 1) { box.bottom -= 1 }
        while !column(box.left) { box.left += 1 }
        while !column(box.right - 1) { box.right -= 1 }

        // 여백. 바깥쪽 빈 줄을 세어 옆 내용까지의 거리를 넘지 않게 한다.
        let fitted = box
        let wanted = Int(padding.rounded(.up))
        func room(_ available: Int, _ isBlank: (Int) -> Bool) -> CGFloat {
            let blank = (0..<min(wanted, available)).prefix(while: isBlank).count
            // 이미지 끝까지 비어 있으면 막을 내용이 없다.
            return blank == available ? padding : min(max(CGFloat(blank), minimum), padding)
        }
        let l = room(fitted.left) { !column(fitted.left - 1 - $0) }
        let r = room(bitmap.width - fitted.right) { !column(fitted.right + $0) }
        let t = room(fitted.top) { !row(fitted.top - 1 - $0) }
        let b = room(bitmap.height - fitted.bottom) { !row(fitted.bottom + $0) }
        let result = fitted.rect
        return CGRect(x: result.minX - l + search.minX, y: result.minY - t + search.minY,
                      width: result.width + l + r, height: result.height + t + b)
    }
}
