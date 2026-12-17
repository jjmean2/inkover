import AppKit
import CoreImage

/// 화면 표시와 내보내기가 함께 쓰는 렌더러
public final class Renderer {
    public let base: CGImage
    public let scale: CGFloat
    public let colorSpace: CGColorSpace
    public var fullRect: CGRect { CGRect(x: 0, y: 0, width: base.width, height: base.height) }

    private struct EffectKey: Hashable {
        let kind: Annotation.Kind
        let x, y, w, h, size: Int
    }
    private var effects: [EffectKey: CGImage] = [:]
    private lazy var ciContext = CIContext()

    public init(base: CGImage, scale: CGFloat) {
        self.base = base
        self.scale = scale
        if let space = base.colorSpace, space.model == .rgb, space.supportsOutput {
            colorSpace = space
        } else {
            colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        }
    }

    public func export(_ state: EditState) -> CGImage? {
        let area = state.crop ?? fullRect
        guard let ctx = CGContext(data: nil, width: Int(area.width), height: Int(area.height),
                                  bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: area.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -area.minX, y: -area.minY)
        draw(state.annotations, in: ctx)
        return ctx.makeImage()
    }

    /// `ctx` 는 원점이 왼쪽 위인 픽셀 좌표계여야 한다.
    public func draw(_ annotations: [Annotation], in ctx: CGContext, hiding hidden: UUID? = nil) {
        drawImage(base, in: fullRect, ctx)
        // 픽셀화·블러는 원본에서 만들므로 먼저 그려야 다른 주석을 지우지 않는다.
        for a in annotations where a.kind == .pixelate || a.kind == .blur { drawEffect(a, ctx) }
        for a in annotations where a.kind != .pixelate && a.kind != .blur && a.id != hidden {
            ctx.saveGState()
            drawShape(a, ctx)
            ctx.restoreGState()
        }
    }

    private func drawImage(_ image: CGImage, in rect: CGRect, _ ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    private func drawShape(_ a: Annotation, _ ctx: CGContext) {
        let color = a.color.nsColor.cgColor
        let width = a.lineWidth(scale: scale)
        ctx.setStrokeColor(color)
        ctx.setFillColor(color)
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch a.kind {
        case .line:
            ctx.strokeLineSegments(between: [a.start, a.end])
        case .arrow:
            drawArrow(a, width, ctx)
        case .rectangle:
            let r = a.rect
            let radius = min(width, r.width / 2, r.height / 2)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.strokePath()
        case .ellipse:
            ctx.strokeEllipse(in: a.rect)
        case .highlight:
            // 곱하기는 어두운 배경에서 보이지 않으므로 반대로 밝힌다.
            ctx.setBlendMode(isDark(a.rect) ? .screen : .multiply)
            ctx.setFillColor(a.color.nsColor.withAlphaComponent(0.5).cgColor)
            ctx.fill(a.rect)
        case .redact:
            // 경계가 반투명해지지 않도록 픽셀에 맞춘다.
            ctx.setFillColor(a.color.nsColor.cgColor)
            ctx.fill(a.rect.integral)
        case .number:
            let r = a.bounds(scale: scale)
            ctx.fillEllipse(in: r)
            let text = NSAttributedString(string: "\(a.number)", attributes: [
                .font: NSFont.systemFont(ofSize: r.width * (a.number > 99 ? 0.42 : 0.58), weight: .bold),
                .foregroundColor: a.color.contrasting,
            ])
            let size = text.size()
            drawText(text, at: CGPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2), ctx)
        case .text:
            drawText(NSAttributedString(string: a.text, attributes: [
                .font: a.font(scale: scale), .foregroundColor: a.color.nsColor,
            ]), at: a.start, ctx)
        case .pixelate, .blur:
            break
        }
    }

    /// 원본에서 해당 영역의 평균 밝기가 절반보다 어두운지
    private func isDark(_ rect: CGRect) -> Bool {
        let r = rect.integral.intersection(fullRect)
        guard !r.isEmpty, let part = base.cropping(to: r),
              let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return false }
        ctx.interpolationQuality = .high
        ctx.draw(part, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let gray = ctx.data?.load(as: UInt8.self) else { return false }
        return gray < 128
    }

    private func drawArrow(_ a: Annotation, _ width: CGFloat, _ ctx: CGContext) {
        let dx = a.end.x - a.start.x, dy = a.end.y - a.start.y
        let length = hypot(dx, dy)
        guard length > 0 else { return }
        let ux = dx / length, uy = dy / length
        let head = min(width * 3 + 6 * scale, length)
        let half = head * 0.5
        let neck = CGPoint(x: a.end.x - ux * head, y: a.end.y - uy * head)
        if length > head {
            let shaftEnd = CGPoint(x: neck.x + ux * head * 0.3, y: neck.y + uy * head * 0.3)
            ctx.strokeLineSegments(between: [a.start, shaftEnd])
        }
        ctx.move(to: a.end)
        ctx.addLine(to: CGPoint(x: neck.x - uy * half, y: neck.y + ux * half))
        ctx.addLine(to: CGPoint(x: neck.x + uy * half, y: neck.y - ux * half))
        ctx.closePath()
        ctx.fillPath()
    }

    private func drawText(_ text: NSAttributedString, at point: CGPoint, _ ctx: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        text.draw(at: point)
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawEffect(_ a: Annotation, _ ctx: CGContext) {
        let r = a.rect.integral.intersection(fullRect)
        guard !r.isEmpty else { return }
        let size = a.effectSize(scale: scale)
        let key = EffectKey(kind: a.kind, x: Int(r.minX), y: Int(r.minY), w: Int(r.width), h: Int(r.height), size: Int(size))
        if effects[key] == nil {
            if effects.count > 32 { effects.removeAll() }
            effects[key] = makeEffect(a.kind, r, size)
        }
        if let image = effects[key] {
            drawImage(image, in: r, ctx)
        } else {
            // 효과를 못 만들었을 때 원본이 드러나지 않게 덮는다.
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fill(r)
        }
    }

    private func makeEffect(_ kind: Annotation.Kind, _ r: CGRect, _ size: CGFloat) -> CGImage? {
        if kind == .pixelate { return makePixelated(r, size) }
        let ciRect = CGRect(x: r.minX, y: CGFloat(base.height) - r.maxY, width: r.width, height: r.height)
        let output = CIImage(cgImage: base).clampedToExtent()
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
