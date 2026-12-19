import AppKit

/// 화면 표시와 내보내기가 함께 쓰는 렌더러
public final class Renderer {
    public let base: CGImage
    public let scale: CGFloat
    public let colorSpace: CGColorSpace
    public var fullRect: CGRect { CGRect(x: 0, y: 0, width: base.width, height: base.height) }

    private var backgrounds: [String: CGColor] = [:]
    private let effects: PixelEffects

    public init(base: CGImage, scale: CGFloat) {
        self.base = base
        self.scale = scale
        if let space = base.colorSpace, space.model == .rgb, space.supportsOutput {
            colorSpace = space
        } else {
            colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        }
        effects = PixelEffects(base: base, scale: scale, colorSpace: colorSpace)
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
            guard !a.kind.isPixelEffect, !a.isClipped,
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

    // MARK: 합성

    /// 아래에서 위로 정해진 순서대로 그린다. 순서의 이유는 docs/design.md 의 "합성 순서" 참고.
    /// `ctx` 는 원점이 왼쪽 위인 픽셀 좌표계여야 한다.
    public func draw(_ state: EditState, in ctx: CGContext, hiding hidden: Annotation.ID? = nil) {
        let canvas = canvasRect(for: state), source = sourceRect(for: state)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: canvas)
        fillExpandedArea(canvas, around: source, ctx)
        drawSource(state, source, ctx)
        for a in state.annotations where !a.kind.isPixelEffect && a.id != hidden {
            ctx.saveGState()
            drawShape(a, ctx)
            ctx.restoreGState()
        }
    }

    private func fillExpandedArea(_ canvas: CGRect, around source: CGRect, _ ctx: CGContext) {
        guard canvas != source else { return }
        ctx.setFillColor(background(around: source))
        ctx.addRect(canvas)
        ctx.addRect(source)
        ctx.fillPath(using: .evenOdd)
    }

    /// 원본 이미지와 픽셀 효과. 자른 범위 밖은 그리지 않는다.
    private func drawSource(_ state: EditState, _ source: CGRect, _ ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: source)
        ctx.drawImage(base, in: fullRect)
        for a in state.annotations where a.kind.isPixelEffect { effects.draw(a, visible: source, in: ctx) }
    }
}

extension CGContext {
    /// 원점이 왼쪽 위인 좌표계에 이미지를 바로 세워 그린다.
    func drawImage(_ image: CGImage, in rect: CGRect) {
        saveGState()
        translateBy(x: rect.minX, y: rect.maxY)
        scaleBy(x: 1, y: -1)
        draw(image, in: CGRect(origin: .zero, size: rect.size))
        restoreGState()
    }
}
