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

    /// 결과 이미지의 범위. 자른 영역(없으면 원본)에서 시작해 주석이 밖으로 나간 쪽을 여백과 함께 넓힌다.
    public func canvasRect(for state: EditState) -> CGRect {
        let area = state.crop ?? fullRect
        var left = area.minX, top = area.minY, right = area.maxX, bottom = area.maxY
        let margin = Self.expansionMargin * scale
        // 원본에 작용하는 종류는 영역을 넓히지 않는다.
        for a in state.annotations where a.kind.layer == .shapes && !a.isClipped {
            // 선 굵기만 살짝 걸친 쪽은 넘친 것으로 보지 않는다.
            let b = a.bounds(scale: scale), paint = a.paintBounds(scale: scale)
            if b.minX < area.minX - 0.5 { left = min(left, paint.minX - margin) }
            if b.minY < area.minY - 0.5 { top = min(top, paint.minY - margin) }
            if b.maxX > area.maxX + 0.5 { right = max(right, paint.maxX + margin) }
            if b.maxY > area.maxY + 0.5 { bottom = max(bottom, paint.maxY + margin) }
        }
        // 소수점 오차 때문에 1px 더 넓어지지 않게 살짝 줄인 뒤 정수로 맞춘다.
        return CGRect(x: left, y: top, width: right - left, height: bottom - top).insetBy(dx: 0.01, dy: 0.01).integral
    }

    /// 넓어진 쪽에서 주석과 가장자리 사이에 두는 여백(포인트)
    public static let expansionMargin: CGFloat = 8

    /// 원본 이미지가 보이는 범위. 잘라낸 부분은 작업 영역이 넓어져도 다시 드러나면 안 된다.
    public func sourceRect(for state: EditState) -> CGRect {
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

    // MARK: 검사

    private var inspected: (covers: [Annotation], area: CGRect, inspector: Inspector)?

    /// 간격과 색을 읽을 그림. 잘라내고 가린 결과에서 읽어 감춘 내용이 새지 않게 한다. 다른 주석은 빼고 본다.
    public func inspector(for state: EditState) -> Inspector? {
        let area = sourceRect(for: state), covers = state.annotations.filter(\.kind.isCover)
        if let inspected, inspected.covers == covers, inspected.area == area { return inspected.inspector }
        guard !area.isEmpty, let image = covers.isEmpty ? base.cropping(to: area) : covered(covers, area),
              let bitmap = Bitmap(image, colorSpace: colorSpace) else { return nil }
        let inspector = Inspector(bitmap: bitmap, area: area, colorSpace: colorSpace)
        inspected = (covers, area, inspector)
        return inspector
    }

    private func covered(_ covers: [Annotation], _ area: CGRect) -> CGImage? {
        var state = EditState()
        state.crop = area
        state.annotations = covers.map { a in
            // 가리기가 영역 밖으로 나가도 그림의 크기는 `area` 그대로여야 한다.
            var a = a
            a.isClipped = true
            return a
        }
        return export(state)
    }

    /// 아직 놓지 않은 주석을 미리 보여 준다.
    public func drawPreview(_ annotations: [Annotation], in ctx: CGContext) {
        for a in annotations where a.kind.layer == .shapes {
            ctx.saveGState()
            drawShape(a, ctx)
            ctx.restoreGState()
        }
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
        dimAroundSpotlights(state, canvas, ctx)
        for a in state.annotations where a.kind.layer == .shapes && a.id != hidden {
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
        effects.draw(state.annotations.filter { $0.kind.layer == .pixels }, visible: source, in: ctx)
    }

    /// 스포트라이트를 모두 합친 바깥을 한 번만 어둡게 한다.
    private func dimAroundSpotlights(_ state: EditState, _ canvas: CGRect, _ ctx: CGContext) {
        let spots = state.annotations.filter { $0.kind == .spotlight }.compactMap(\.span?.rect)
            // 잘려서 안 보이는 스포트라이트가 그림 전체를 어둡게 하면 안 된다.
            .filter { $0.intersects(canvas) }
        guard !spots.isEmpty else { return }
        ctx.saveGState()
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setFillColor(CGColor(gray: 0, alpha: CGFloat(state.spotlightDim) / 10))
        ctx.fill(canvas)
        ctx.setBlendMode(.clear)
        for r in spots {
            let radius = min(4 * scale, r.width / 2, r.height / 2)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.fillPath()
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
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
