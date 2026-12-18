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
        let source: [CGFloat]
    }
    private var backgrounds: [String: CGColor] = [:]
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
        let area = canvasRect(for: state)
        guard let ctx = CGContext(data: nil, width: Int(area.width), height: Int(area.height),
                                  bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: area.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -area.minX, y: -area.minY)
        draw(state, in: ctx)
        return ctx.makeImage()
    }

    // MARK: 영역

    /// 결과 이미지의 범위. 자른 영역(없으면 원본)에서 시작해 밖으로 나간 주석만큼 넓힌다.
    public func canvasRect(for state: EditState) -> CGRect {
        let area = state.crop ?? fullRect
        return state.annotations.reduce(area) { result, a in
            // 픽셀화·블러는 원본에만 적용되고, 선 굵기만 살짝 걸친 것은 넘친 것으로 보지 않는다.
            guard a.kind != .pixelate, a.kind != .blur, !a.isClipped,
                  !area.insetBy(dx: -0.5, dy: -0.5).contains(a.bounds(scale: scale)) else { return result }
            return result.union(a.paintBounds(scale: scale))
        }
        // 소수점 오차 때문에 1px 더 넓어지지 않게 살짝 줄인 뒤 정수로 맞춘다.
        .insetBy(dx: 0.01, dy: 0.01).integral
    }

    /// 원본 이미지가 보이는 범위. 잘라낸 부분은 작업 영역이 넓어져도 다시 드러나면 안 된다.
    private func sourceRect(for state: EditState) -> CGRect {
        let r = (state.crop ?? fullRect).intersection(fullRect)
        return r.isNull ? .zero : r
    }

    /// 넓어진 부분을 채울 색. 보이는 이미지의 가장자리에서 가장 흔한 색이고, 뚜렷하지 않으면 흰색이다.
    private func background(around source: CGRect) -> CGColor {
        let key = "\(source)"
        if let color = backgrounds[key] { return color }
        var color = NSColor.white.cgColor
        if !source.isEmpty, let image = base.cropping(to: source), let bitmap = Bitmap(image, colorSpace: colorSpace) {
            let (p, share) = bitmap.borderColor(PixelBox(CGRect(origin: .zero, size: source.size)))
            if share >= 0.5 {
                let alpha = CGFloat(p.a) / 255
                let parts = [p.r, p.g, p.b].map { alpha > 0 ? min(CGFloat($0) / 255 / alpha, 1) : 0 }
                color = CGColor(colorSpace: colorSpace, components: parts + [alpha]) ?? color
            }
        }
        backgrounds[key] = color
        return color
    }

    /// 대충 잡은 영역을 내용에 맞춘다. `composite` 면 주석까지 포함한 결과를 기준으로 한다.
    public func fit(_ rect: CGRect, state: EditState, composite: Bool,
                    padding: CGFloat = 0, minimum: CGFloat = 0) -> CGRect? {
        let area = composite ? canvasRect(for: state) : sourceRect(for: state)
        guard !area.isEmpty, let image = composite ? export(state) : base.cropping(to: area) else { return nil }
        return ContentFitter.fit(rect.offsetBy(dx: -area.minX, dy: -area.minY), in: image, colorSpace: colorSpace, scale: scale,
                                 padding: padding, minimum: minimum)?
            .offsetBy(dx: area.minX, dy: area.minY)
    }

    /// `ctx` 는 원점이 왼쪽 위인 픽셀 좌표계여야 한다.
    public func draw(_ state: EditState, in ctx: CGContext, hiding hidden: UUID? = nil) {
        let annotations = state.annotations
        let canvas = canvasRect(for: state), source = sourceRect(for: state)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: canvas)
        if canvas != source {
            ctx.setFillColor(background(around: source))
            ctx.addRect(canvas)
            ctx.addRect(source)
            ctx.fillPath(using: .evenOdd)
        }
        ctx.saveGState()
        ctx.clip(to: source)
        drawImage(base, in: fullRect, ctx)
        // 픽셀화·블러는 원본에서 만들므로 먼저 그려야 다른 주석을 지우지 않는다.
        for a in annotations where a.kind == .pixelate || a.kind == .blur { drawEffect(a, source, ctx) }
        ctx.restoreGState()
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
        let head = a.arrowHead(scale: scale)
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

    private func drawEffect(_ a: Annotation, _ source: CGRect, _ ctx: CGContext) {
        let r = a.rect.integral.intersection(source)
        guard !r.isEmpty else { return }
        let size = a.effectSize(scale: scale)
        let key = EffectKey(kind: a.kind, x: Int(r.minX), y: Int(r.minY), w: Int(r.width), h: Int(r.height), size: Int(size),
                            source: [source.minX, source.minY, source.width, source.height])
        if effects[key] == nil {
            if effects.count > 32 { effects.removeAll() }
            effects[key] = makeEffect(a.kind, r, size, source)
        }
        if let image = effects[key] {
            drawImage(image, in: r, ctx)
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
