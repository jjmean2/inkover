import AppKit
import CoreImage

/// 원본 픽셀을 바꾸는 블러, 픽셀화, 지우기. 만든 결과는 다시 쓴다.
/// 겹치면 먼저 적용한 결과 위에 다시 적용한다. 원본에서 새로 만들면 지운 내용이 블러로 되살아난다.
final class PixelEffects {
    private let base: CGImage
    private let scale: CGFloat
    private let colorSpace: CGColorSpace
    private lazy var ciContext = CIContext()
    /// 블러할 때마다 새로 만들면 원본을 매번 GPU 로 올려 느리다.
    private lazy var baseImage = CIImage(cgImage: base)

    private struct Effect: Hashable {
        let kind: Annotation.Kind
        let left, top, width, height: Int
        let size: Int
        let textOnly: Bool
        var rect: CGRect { CGRect(x: left, y: top, width: width, height: height) }
    }
    private struct Key: Hashable {
        let effect: Effect
        /// 읽는 범위와 그 안에 먼저 적용된 효과
        let area: [CGFloat]
        let below: [Key]
    }
    private var cache: [Key: CGImage] = [:]

    init(base: CGImage, scale: CGFloat, colorSpace: CGColorSpace) {
        self.base = base
        self.scale = scale
        self.colorSpace = colorSpace
    }

    /// `visible` 은 자르고 남은 원본의 범위다. 효과는 그 안에만, 그 안의 픽셀로만 만든다.
    func draw(_ annotations: [Annotation], visible: CGRect, in ctx: CGContext) {
        var below: [Key] = []
        for a in annotations {
            guard let r = a.span?.rect.integral.intersection(visible), !r.isNull, !r.isEmpty else { continue }
            let effect = Effect(kind: a.kind, left: Int(r.minX), top: Int(r.minY), width: Int(r.width), height: Int(r.height),
                                size: Int(a.style.effectSize(scale: scale).rounded()), textOnly: a.style.textOnly)
            // 블러는 주변 색이 번져 들어오고, 나머지는 바로 바깥 한 줄로 배경을 추정한다.
            let reach = CGFloat(a.kind == .blur ? effect.size * 4 : 1)
            let area = r.insetBy(dx: -reach, dy: -reach).intersection(visible)
            let key = Key(effect: effect, area: [area.minX, area.minY, area.width, area.height],
                          below: below.filter { $0.effect.rect.intersects(area) })
            paint(key, in: ctx)
            below.append(key)
        }
    }

    private func paint(_ key: Key, in ctx: CGContext) {
        if cache[key] == nil {
            if cache.count > 32 { cache.removeAll() }
            cache[key] = make(key)
        }
        if let image = cache[key] {
            ctx.drawImage(image, in: key.effect.rect)
        } else {
            // 효과를 못 만들었을 때 원본이 드러나지 않게 덮는다.
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fill(key.effect.rect)
        }
    }

    private func make(_ key: Key) -> CGImage? {
        let area = CGRect(x: key.area[0], y: key.area[1], width: key.area[2], height: key.area[3])
        let effect = key.effect, local = effect.rect.offsetBy(dx: -area.minX, dy: -area.minY)
        if effect.kind == .blur, !effect.textOnly, key.below.isEmpty {
            return blurred(baseImage, height: base.height, area, effect.rect, CGFloat(effect.size))
        }
        guard let input = input(area, key.below) else { return nil }
        let result: CGImage?
        switch effect.kind {
        case .pixelate: result = pixelated(input, local, CGFloat(effect.size))
        case .blur: 
            result = key.below.isEmpty
                ? blurred(baseImage, height: base.height, area, effect.rect, CGFloat(effect.size))
                : blurred(CIImage(cgImage: input), height: input.height, CGRect(origin: .zero, size: area.size), local, CGFloat(effect.size))
        default: result = nil
        }
        guard effect.kind == .erase || effect.textOnly else { return result }
        return filled(input, PixelBox(local), effect, with: result)
    }

    /// 먼저 적용된 효과까지 그린 `area` 의 그림
    private func input(_ area: CGRect, _ below: [Key]) -> CGImage? {
        guard let cropped = base.cropping(to: area) else { return nil }
        guard !below.isEmpty else { return cropped }
        guard let ctx = context(Int(area.width), Int(area.height)) else { return nil }
        ctx.translateBy(x: 0, y: area.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -area.minX, y: -area.minY)
        ctx.drawImage(cropped, in: area)
        for key in below { paint(key, in: ctx) }
        return ctx.makeImage()
    }

    private func context(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// `image` 의 `area` 만 읽어 `r` 을 만든다. 좌표는 왼쪽 위가 원점이다.
    private func blurred(_ image: CIImage, height: Int, _ area: CGRect, _ r: CGRect, _ size: CGFloat) -> CGImage? {
        func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: CGFloat(height) - r.maxY, width: r.width, height: r.height) }
        let output = image.cropped(to: flip(area)).clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: size])
        return ciContext.createCGImage(output, from: flip(r), format: .RGBA8, colorSpace: colorSpace)
    }

    /// 블록 평균색으로 줄였다가 보간 없이 되돌린다.
    private func pixelated(_ input: CGImage, _ r: CGRect, _ size: CGFloat) -> CGImage? {
        let columns = max(Int((r.width / size).rounded()), 1), rows = max(Int((r.height / size).rounded()), 1)
        guard let source = input.cropping(to: r), let small = context(columns, rows),
              let large = context(Int(r.width), Int(r.height)) else { return nil }
        small.interpolationQuality = .high
        small.draw(source, in: CGRect(x: 0, y: 0, width: columns, height: rows))
        guard let blocks = small.makeImage() else { return nil }
        large.interpolationQuality = .none
        large.draw(blocks, in: CGRect(origin: .zero, size: r.size))
        return large.makeImage()
    }

    /// 지우기는 추정한 배경색으로, "글자만" 블러는 글자 둘레만 `cover` 로 채우고 나머지는 그대로 둔다.
    private func filled(_ input: CGImage, _ box: PixelBox, _ effect: Effect, with cover: CGImage?) -> CGImage? {
        guard let bitmap = Bitmap(input, colorSpace: colorSpace) else { return nil }
        let fill = BackgroundFill(bitmap, around: box)
        var coverBitmap: Bitmap?
        if effect.kind != .erase {
            guard let cover, let b = Bitmap(cover, colorSpace: colorSpace) else { return nil }
            coverBitmap = b
        }
        // 블러는 글자 모양이 그대로 드러나지 않게 넉넉히 넓힌다.
        let radius = effect.kind == .erase ? Int((scale * 1.5).rounded(.up)) : effect.size
        let mask = effect.textOnly ? fill.contentMask(bitmap, radius: radius) : nil
        var result = Bitmap(width: effect.width, height: effect.height)
        for y in 0..<effect.height {
            for x in 0..<effect.width {
                let px = x + box.left, py = y + box.top
                if mask?[y * effect.width + x] ?? true {
                    result[x, y] = coverBitmap?[x, y] ?? fill.color(px, py)
                } else {
                    result[x, y] = bitmap[px, py]
                }
            }
        }
        return result.makeImage(colorSpace)
    }
}
