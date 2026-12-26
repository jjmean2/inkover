import AppKit

/// 화면 표시와 내보내기가 함께 쓰는 렌더러
public final class Renderer {
    public let scale: CGFloat
    public let colorSpace: CGColorSpace
    /// 처음 연 이미지
    public var base: CGImage { source(nil, 0).image }
    public var fullRect: CGRect { source(nil, 0).rect }

    /// 편집 상태가 가리키는 원본의 크기 (돌린 뒤)
    public func imageSize(for state: EditState) -> CGSize { source(for: state).rect.size }

    private let original: CGImage
    private var assets: [UUID: CGImage] = [:]
    private struct SourceKey: Hashable {
        let base: UUID?
        let turns: Int
    }
    private var sources: [SourceKey: Source] = [:]

    public init(base: CGImage, scale: CGFloat) {
        original = base
        self.scale = scale
        if let space = base.colorSpace, space.model == .rgb, space.supportsOutput {
            colorSpace = space
        } else {
            colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        }
    }

    /// 편집 상태가 ID 로 가리킬 이미지를 맡긴다. 실행 취소로 돌아갈 수 있도록 지우지 않는다.
    public func add(_ image: CGImage, id: UUID = UUID()) -> UUID {
        assets[id] = image
        return id
    }

    /// 처음 연 이미지 (돌리기 전)
    public var originalImage: CGImage { original }

    /// 편집 상태가 가리키는 이미지들
    public func assets(for state: EditState) -> [UUID: CGImage] {
        var ids = Set(state.base.map { [$0] } ?? [])
        for a in state.annotations { if case .image(let id, _, _, _) = a.content { ids.insert(id) } }
        return assets.filter { ids.contains($0.key) }
    }

    public func asset(_ id: UUID) -> CGImage? { assets[id] }

    /// 편집 상태가 가리키는 원본. 원본마다 블러·배경색·검사 결과를 따로 둔다. 같이 쓰면 다른 원본의 픽셀이 나온다.
    func source(for state: EditState) -> Source { source(state.base, state.turns) }

    private func source(_ base: UUID?, _ turns: Int) -> Source {
        let key = SourceKey(base: base, turns: ((turns % 4) + 4) % 4)
        if let source = sources[key] { return source }
        let image = (base.flatMap { assets[$0] } ?? original).rotated(quarterTurns: key.turns, colorSpace: colorSpace)
        let source = Source(image: image, effects: PixelEffects(base: image, scale: scale, colorSpace: colorSpace))
        sources[key] = source
        return source
    }

    /// 원본 하나와 그것에서 만든 결과
    final class Source {
        let image: CGImage
        let effects: PixelEffects
        /// CGRect 는 macOS 15 부터 Hashable 이라 문자열을 키로 쓴다.
        var backgrounds: [String: CGColor] = [:]
        var inspected: (covers: [Annotation], area: CGRect, inspector: Inspector, image: CGImage)?
        /// 내용물 경계. 검사 결과가 바뀌면 다시 만든다.
        var edges: (covers: [Annotation], area: CGRect, edges: ContentEdges)?
        var rect: CGRect { CGRect(x: 0, y: 0, width: image.width, height: image.height) }

        init(image: CGImage, effects: PixelEffects) {
            self.image = image
            self.effects = effects
        }
    }

    /// 배경과 크기 배율까지 적용한 결과
    public func export(_ state: EditState) -> CGImage? {
        render(state, area: outputRect(for: state), outputScale: state.outputScale)
    }

    /// 배경과 크기 배율을 빼고, 편집 좌표 그대로의 결과. 병합과 맞춤이 쓴다.
    public func exportContent(_ state: EditState) -> CGImage? {
        var plain = state
        plain.backdrop = nil
        return render(plain, area: canvasRect(for: plain), outputScale: 1)
    }

    func render(_ state: EditState, area: CGRect, outputScale: CGFloat) -> CGImage? {
        let width = Int((area.width * outputScale).rounded()), height = Int((area.height * outputScale).rounded())
        guard width > 0, height > 0, let ctx = CGContext(data: nil, width: width, height: height,
                                                         bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: outputScale, y: -outputScale)
        ctx.translateBy(x: -area.minX, y: -area.minY)
        draw(state, in: ctx)
        return ctx.makeImage()
    }

    /// 화면과 결과 이미지에 보이는 범위. 배경이 있으면 그만큼 넓다.
    public func outputRect(for state: EditState) -> CGRect {
        let canvas = canvasRect(for: state)
        guard let backdrop = state.backdrop else { return canvas }
        let pad = (backdrop.padding * scale).rounded()
        return canvas.insetBy(dx: -pad, dy: -pad)
    }

    // MARK: 영역

    /// 결과 이미지의 범위. 자른 영역(없으면 원본)에서 시작해 주석이 밖으로 나간 쪽을 여백과 함께 넓힌다.
    public func canvasRect(for state: EditState) -> CGRect {
        let area = state.crop ?? source(for: state).rect
        var left = area.minX, top = area.minY, right = area.maxX, bottom = area.maxY
        let margin = Self.expansionMargin * scale
        // 원본에 작용하는 종류는 영역을 넓히지 않는다.
        for a in state.annotations where a.kind.canExpand && !a.isClipped {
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
        let full = source(for: state).rect
        let r = (state.crop ?? full).intersection(full)
        return r.isNull ? .zero : r
    }

    /// 넓어진 부분을 채울 색. 보이는 이미지의 가장자리에서 가장 흔한 색이고, 뚜렷하지 않으면 흰색이다.
    private func background(around area: CGRect, of source: Source) -> CGColor {
        let key = "\(area)"
        if let color = source.backgrounds[key] { return color }
        var color = NSColor.white.cgColor
        if !area.isEmpty, let image = source.image.cropping(to: area), let bitmap = Bitmap(image, colorSpace: colorSpace) {
            let (p, share) = bitmap.borderColor(PixelBox(CGRect(origin: .zero, size: area.size)))
            if share >= 0.5 {
                let alpha = CGFloat(p.a) / 255
                let parts = [p.r, p.g, p.b].map { alpha > 0 ? min(CGFloat($0) / 255 / alpha, 1) : 0 }
                color = CGColor(colorSpace: colorSpace, components: parts + [alpha]) ?? color
            }
        }
        source.backgrounds[key] = color
        return color
    }

    // MARK: 검사

    /// 간격과 색을 읽을 그림. 잘라내고 가린 결과에서 읽어 감춘 내용이 새지 않게 한다. 다른 주석은 빼고 본다.
    public func inspector(for state: EditState) -> Inspector? {
        inspected(state)?.inspector
    }

    /// 스크린샷 속의 길고 곧은 경계선. 자르고 가린 결과에서 찾으므로 가린 곳의 경계는 없다.
    public func contentEdges(for state: EditState) -> ContentEdges? {
        guard let inspected = inspected(state) else { return nil }
        let source = source(for: state)
        if let edges = source.edges, edges.covers == inspected.covers, edges.area == inspected.area { return edges.edges }
        let edges = ContentEdges.detect(inspected.inspector.bitmap, area: inspected.area, scale: scale)
        source.edges = (inspected.covers, inspected.area, edges)
        return edges
    }

    /// 자르고 가린 원본. 돋보기도 이것을 확대해야 가린 내용이 드러나지 않는다.
    func coveredImage(for state: EditState) -> (image: CGImage, area: CGRect)? {
        inspected(state).map { ($0.image, $0.area) }
    }

    private func inspected(_ state: EditState) -> (covers: [Annotation], area: CGRect, inspector: Inspector, image: CGImage)? {
        let source = source(for: state), area = sourceRect(for: state), covers = state.annotations.filter(\.kind.isCover)
        if let inspected = source.inspected, inspected.covers == covers, inspected.area == area { return inspected }
        guard !area.isEmpty, let image = covers.isEmpty ? source.image.cropping(to: area) : covered(covers, area, state),
              let bitmap = Bitmap(image, colorSpace: colorSpace) else { return nil }
        source.inspected = (covers, area, Inspector(bitmap: bitmap, area: area, colorSpace: colorSpace), image)
        return source.inspected
    }

    private func covered(_ covers: [Annotation], _ area: CGRect, _ original: EditState) -> CGImage? {
        var state = EditState()
        state.base = original.base
        state.turns = original.turns
        state.crop = area
        state.annotations = covers.map { a in
            // 가리기가 영역 밖으로 나가도 그림의 크기는 `area` 그대로여야 한다.
            var a = a
            a.isClipped = true
            return a
        }
        return exportContent(state)
    }

    /// 아직 놓지 않은 주석을 미리 보여 준다.
    public func drawPreview(_ annotations: [Annotation], for state: EditState, in ctx: CGContext) {
        for a in annotations where a.kind.layer == .shapes {
            ctx.saveGState()
            drawShape(a, state, ctx)
            ctx.restoreGState()
        }
    }

    /// 대충 잡은 영역을 내용에 맞춘다. `composite` 면 주석까지 포함한 결과를 기준으로 한다.
    public enum Side { case top, left, bottom, right }

    /// 영역의 한 변만 안쪽의 다음 경계로 옮긴다. 다른 변은 그대로다. 옮길 곳이 없으면 nil
    public func fitSide(_ side: Side, of rect: CGRect, state: EditState) -> CGRect? {
        let area = canvasRect(for: state)
        let start = rect.integral.intersection(area)
        guard !start.isNull, let image = exportContent(state),
              let cropped = image.cropping(to: start.offsetBy(dx: -area.minX, dy: -area.minY)),
              let bitmap = Bitmap(cropped, colorSpace: colorSpace), let fitter = RectangleFitter(bitmap, scale: scale) else { return nil }
        let mapped: RectangleFitter.Side = side == .top ? .top : side == .left ? .left : side == .bottom ? .bottom : .right
        guard let p = fitter.nextPosition(mapped).map(CGFloat.init) else { return nil }
        switch side {
        case .top: return CGRect(x: start.minX, y: start.minY + p, width: start.width, height: start.height - p)
        case .left: return CGRect(x: start.minX + p, y: start.minY, width: start.width - p, height: start.height)
        case .bottom: return CGRect(x: start.minX, y: start.minY, width: start.width, height: p)
        case .right: return CGRect(x: start.minX, y: start.minY, width: p, height: start.height)
        }
    }

    /// 결과는 언제나 `rect` 안쪽이다. 더 맞출 곳이 없으면 nil
    public func fit(_ rect: CGRect, state: EditState, composite: Bool, padding: CGFloat = 0, padsBoxEdges: Bool = false) -> CGRect? {
        let area = composite ? canvasRect(for: state) : sourceRect(for: state)
        guard !area.isEmpty, let image = composite ? exportContent(state) : source(for: state).image.cropping(to: area) else { return nil }
        return ContentFitter.fit(rect.offsetBy(dx: -area.minX, dy: -area.minY), in: image, colorSpace: colorSpace, scale: scale,
                                 padding: padding, padsBoxEdges: padsBoxEdges)?
            .offsetBy(dx: area.minX, dy: area.minY)
    }

    // MARK: 합성

    /// 아래에서 위로 정해진 순서대로 그린다. 순서의 이유는 docs/design.md 의 "합성 순서" 참고.
    /// `ctx` 는 원점이 왼쪽 위인 픽셀 좌표계여야 한다.
    public func draw(_ state: EditState, in ctx: CGContext, hiding hidden: Annotation.ID? = nil) {
        let canvas = canvasRect(for: state), source = sourceRect(for: state)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if let backdrop = state.backdrop { drawBackdrop(backdrop, around: canvas, outputRect(for: state), ctx) }
        ctx.clip(to: canvas)
        fillExpandedArea(canvas, around: source, of: self.source(for: state), ctx)
        drawSource(state, source, ctx)
        dimAroundSpotlights(state, canvas, ctx)
        // 다른 주석은 늘 얹은 이미지 위에 놓인다.
        for a in state.annotations.filter({ $0.kind.layer == .overlay }) + state.annotations.filter({ $0.kind.layer == .shapes })
        where a.id != hidden {
            ctx.saveGState()
            drawShape(a, state, ctx)
            ctx.restoreGState()
        }
    }

    /// 배경과 그림자는 이미지 크기나 배경 설정이 바뀔 때만 달라지므로 한 번 그려 두고 다시 쓴다.
    private var backdropCache: (key: [CGFloat], image: CGImage)?

    /// 배경을 칠하고, 이미지 자리에 그림자를 드리운 뒤 모서리를 둥글게 깎는다.
    private func drawBackdrop(_ backdrop: Backdrop, around canvas: CGRect, _ output: CGRect, _ ctx: CGContext) {
        let radius = min(backdrop.cornerRadius * scale, canvas.width / 2, canvas.height / 2)
        let shape = CGPath(roundedRect: canvas, cornerWidth: radius, cornerHeight: radius, transform: nil)
        let key = [CGFloat(backdrop.fill), radius, backdrop.hasShadow ? 1 : 0, canvas.minX, canvas.minY, canvas.width, canvas.height,
                   output.minX, output.minY, output.width, output.height]
        if backdropCache?.key != key, let layer = CGContext(data: nil, width: Int(output.width), height: Int(output.height),
                                                            bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            layer.translateBy(x: 0, y: output.height)
            layer.scaleBy(x: 1, y: -1)
            layer.translateBy(x: -output.minX, y: -output.minY)
            paintBackdrop(backdrop, shape, output, layer)
            backdropCache = layer.makeImage().map { (key, $0) }
        }
        if let image = backdropCache?.image { ctx.drawImage(image, in: output) } else { paintBackdrop(backdrop, shape, output, ctx) }
        ctx.addPath(shape)
        ctx.clip()
    }

    private func paintBackdrop(_ backdrop: Backdrop, _ shape: CGPath, _ output: CGRect, _ ctx: CGContext) {
        let colors = Backdrop.fills[min(max(backdrop.fill, 0), Backdrop.fills.count - 1)].colors.map(\.nsColor.cgColor)
        ctx.saveGState()
        ctx.clip(to: output)
        if colors.count > 1, let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: nil) {
            ctx.drawLinearGradient(gradient, start: output.origin, end: CGPoint(x: output.maxX, y: output.maxY), options: [])
        } else {
            ctx.setFillColor(colors[0])
            ctx.fill(output)
        }
        if backdrop.hasShadow {
            ctx.setShadow(offset: CGSize(width: 0, height: 8 * scale), blur: 28 * scale, color: CGColor(gray: 0, alpha: 0.4))
            ctx.addPath(shape)
            ctx.setFillColor(.black)
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    private func fillExpandedArea(_ canvas: CGRect, around area: CGRect, of source: Source, _ ctx: CGContext) {
        guard canvas != area else { return }
        ctx.setFillColor(background(around: area, of: source))
        ctx.addRect(canvas)
        ctx.addRect(area)
        ctx.fillPath(using: .evenOdd)
    }

    /// 원본 이미지와 픽셀 효과. 자른 범위 밖은 그리지 않는다.
    private func drawSource(_ state: EditState, _ source: CGRect, _ ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: source)
        let image = self.source(for: state)
        ctx.drawImage(image.image, in: image.rect)
        image.effects.draw(state.annotations.filter { $0.kind.layer == .pixels }, visible: source, in: ctx)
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

extension CGImage {
    /// 시계 방향으로 90° 씩 돌린 이미지
    func rotated(quarterTurns turns: Int, colorSpace: CGColorSpace) -> CGImage {
        guard turns % 4 != 0 else { return self }
        let swaps = turns % 2 == 1
        let w = swaps ? height : width, h = swaps ? width : height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return self }
        // CoreGraphics 는 원점이 왼쪽 아래이므로 반시계 방향으로 돌리면 화면에서는 시계 방향이 된다.
        ctx.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
        ctx.rotate(by: -CGFloat(turns) * .pi / 2)
        ctx.draw(self, in: CGRect(x: -CGFloat(width) / 2, y: -CGFloat(height) / 2, width: CGFloat(width), height: CGFloat(height)))
        return ctx.makeImage() ?? self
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
