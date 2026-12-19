import AppKit
import CoreImage

/// 원본 픽셀로 만드는 블러와 픽셀화. 만든 결과는 다시 쓴다.
final class PixelEffects {
    private let base: CGImage
    private let scale: CGFloat
    private let colorSpace: CGColorSpace

    private struct Key: Hashable {
        let kind: Annotation.Kind
        let x, y, w, h, size: Int
        let source: [CGFloat]
    }
    private var cache: [Key: CGImage] = [:]
    private lazy var ciContext = CIContext()

    init(base: CGImage, scale: CGFloat, colorSpace: CGColorSpace) {
        self.base = base
        self.scale = scale
        self.colorSpace = colorSpace
    }

    /// `visible` 은 자르고 남은 원본의 범위다. 효과는 그 안에만, 그 안의 픽셀로만 만든다.
    func draw(_ a: Annotation, visible source: CGRect, in ctx: CGContext) {
        guard let span = a.span else { return }
        let r = span.rect.integral.intersection(source)
        guard !r.isEmpty else { return }
        let size = a.style.effectSize(scale: scale).rounded()
        let key = Key(kind: a.kind, x: Int(r.minX), y: Int(r.minY), w: Int(r.width), h: Int(r.height), size: Int(size),
                      source: [source.minX, source.minY, source.width, source.height])
        if cache[key] == nil {
            if cache.count > 32 { cache.removeAll() }
            cache[key] = makeEffect(a.kind, r, size, source)
        }
        if let image = cache[key] {
            ctx.drawImage(image, in: r)
        } else {
            // 효과를 못 만들었을 때 원본이 드러나지 않게 덮는다.
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fill(r)
        }
    }

    private func makeEffect(_ kind: Annotation.Kind, _ r: CGRect, _ size: CGFloat, _ source: CGRect) -> CGImage? {
        if kind == .pixelate { return makePixelated(r, size) }
        func flip(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX, y: CGFloat(base.height) - r.maxY, width: r.width, height: r.height)
        }
        let ciRect = flip(r)
        // 잘라낸 부분의 색이 번져 들어오지 않도록 보이는 범위만 쓴다.
        let output = CIImage(cgImage: base).cropped(to: flip(source)).clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: size])
        return ciContext.createCGImage(output, from: ciRect, format: .RGBA8, colorSpace: colorSpace)
    }

    /// 블록 평균색으로 줄였다가 보간 없이 되돌린다.
    private func makePixelated(_ r: CGRect, _ size: CGFloat) -> CGImage? {
        func context(_ w: Int, _ h: Int) -> CGContext? {
            CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        let columns = max(Int((r.width / size).rounded()), 1), rows = max(Int((r.height / size).rounded()), 1)
        guard let source = base.cropping(to: r), let small = context(columns, rows),
              let large = context(Int(r.width), Int(r.height)) else { return nil }
        small.interpolationQuality = .high
        small.draw(source, in: CGRect(x: 0, y: 0, width: columns, height: rows))
        guard let blocks = small.makeImage() else { return nil }
        large.interpolationQuality = .none
        large.draw(blocks, in: CGRect(origin: .zero, size: r.size))
        return large.makeImage()
    }
}
