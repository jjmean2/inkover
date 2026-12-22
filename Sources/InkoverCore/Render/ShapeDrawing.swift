import AppKit

/// 원본 위에 얹는 주석 그리기
extension Renderer {
    func drawShape(_ a: Annotation, _ state: EditState, _ ctx: CGContext) {
        let alpha = a.style.color.alpha
        // 반투명한 색은 겹친 부분이 더 진해지지 않도록 한 장으로 그린 뒤 투명하게 한다.
        // 형광펜은 아래 그림과 직접 섞어야 하고, 가리기는 언제나 불투명하다.
        if alpha < 1, a.kind.usesColor, a.kind != .highlight, a.kind != .redact {
            // 범위를 좁히지 않으면 주석마다 그림 전체 크기의 레이어가 생겨 매우 느리다. 글자 가장자리만큼 여유를 둔다.
            ctx.clip(to: a.paintBounds(scale: scale).insetBy(dx: -4 * scale, dy: -4 * scale))
            ctx.setAlpha(alpha)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            drawOpaque(a, state, ctx)
            ctx.endTransparencyLayer()
        } else {
            drawOpaque(a, state, ctx)
        }
    }

    private func drawOpaque(_ a: Annotation, _ state: EditState, _ ctx: CGContext) {
        let color = a.style.color.nsColor.withAlphaComponent(1)
        let width = a.style.lineWidth(scale: scale)
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        // 둥근 끝이 틈을 선 굵기만큼 메우므로 틈을 더 넓게 둔다.
        if a.style.isDashed, a.kind.canDash { ctx.setLineDash(phase: 0, lengths: [width * 1.5, width * 2.5]) }

        if a.style.isSketchy, a.kind.canSketch, a.kind != .text { return drawSketch(a, ctx) }

        switch a.content {
        case .line(let s):
            ctx.strokeLineSegments(between: [s.start, s.end])
        case .arrow(let s, let bend):
            let shape = ArrowShape(s, bend: bend, style: a.style, scale: scale)
            if let shaft = shape.shaft {
                ctx.addPath(shaft)
                ctx.strokePath()
            }
            if !shape.head.isEmpty {
                ctx.addLines(between: shape.head)
                ctx.closePath()
                ctx.fillPath()
            }
        case .freehand(let points):
            drawFreehand(points, width, ctx)
        case .rectangle(let s):
            let r = s.rect
            let radius = min(width, r.width / 2, r.height / 2)
            drawClosed(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil), a.style, ctx)
        case .ellipse(let s):
            drawClosed(CGPath(ellipseIn: s.rect, transform: nil), a.style, ctx)
        case .highlight(let s):
            // 곱하기는 어두운 배경에서 보이지 않으므로 반대로 밝힌다.
            ctx.setBlendMode(isDark(s.rect, in: source(for: state).image) ? .screen : .multiply)
            ctx.setFillColor(color.withAlphaComponent(0.5 * a.style.color.alpha).cgColor)
            ctx.fill(s.rect)
        case .redact(let s):
            // 경계가 반투명해지지 않도록 픽셀에 맞춘다.
            ctx.fill(s.rect.integral)
        case .number(let number, let center, let tail):
            let shape = BadgeShape(center: center, radius: a.style.badgeRadius(scale: scale), tail: tail)
            let r = shape.circle
            ctx.fillEllipse(in: r)
            if let path = shape.pinPath {
                // 테두리를 함께 그어 뾰족한 끝을 둥글린다.
                ctx.setLineWidth(shape.radius * BadgeShape.tipRounding * 2)
                ctx.addPath(path)
                ctx.drawPath(using: .fillStroke)
            }
            if shape.tail?.hasLeader == true, let from = shape.pinTip, let to = shape.target {
                // 도면의 지시선처럼 가리키는 면에 점을 찍는다.
                ctx.setLineWidth(shape.radius * BadgeShape.leaderWidth)
                ctx.strokeLineSegments(between: [from, to])
                let dot = shape.radius * BadgeShape.dotRadius
                ctx.fillEllipse(in: CGRect(x: to.x - dot, y: to.y - dot, width: dot * 2, height: dot * 2))
            }
            let text = NSAttributedString(string: "\(number)", attributes: [
                .font: NSFont.systemFont(ofSize: r.width * (number > 99 ? 0.42 : 0.58), weight: .bold),
                .foregroundColor: a.style.color.contrasting,
            ])
            let size = text.size()
            drawText(text, at: CGPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2), ctx)
        case .text(let text, let origin):
            drawText(NSAttributedString(string: text, attributes: [
                .font: a.style.font(scale: scale), .foregroundColor: color,
            ]), at: origin, ctx)
        case .image(let id, let frame, let opacity, let turns):
            guard let image = asset(id) else { return }
            ctx.setAlpha(opacity)
            ctx.interpolationQuality = .high
            // 돌린 이미지는 가로세로가 바뀐 채로 frame 을 채운다.
            ctx.translateBy(x: frame.midX, y: frame.midY)
            ctx.rotate(by: CGFloat(turns) * .pi / 2)
            let size = turns % 2 == 0 ? frame.size : CGSize(width: frame.height, height: frame.width)
            ctx.drawImage(image, in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
        case .magnifier(let lens):
            drawLens(lens, a.style, state, ctx)
        case .ruler(let s):
            RulerShape(s, style: a.style, scale: scale).draw(ctx, color: a.style.color, drawText: drawText)
        case .pixelate, .blur, .erase, .spotlight:
            break // 원본에 작용하는 종류라 Renderer 가 먼저 그린다.
        }
    }

    /// 원본에서 해당 영역의 평균 밝기가 절반보다 어두운지
    private func isDark(_ rect: CGRect, in image: CGImage) -> Bool {
        let r = rect.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !r.isEmpty, let part = image.cropping(to: r),
              let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return false }
        ctx.interpolationQuality = .high
        ctx.draw(part, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let gray = ctx.data?.load(as: UInt8.self) else { return false }
        return gray < 128
    }

    /// 손그림 스타일. 채우기는 반듯하게 깔고 선만 흔든다.
    private func drawSketch(_ a: Annotation, _ ctx: CGContext) {
        var sketch = Sketch(seed: a.seed, amplitude: a.style.sketchAmplitude(scale: scale))
        let path = CGMutablePath()
        switch a.content {
        case .line(let s):
            sketch.line(s.start, s.end, into: path)
        case .arrow(let s, let bend):
            guard s.length > 0 else { return }
            let curve = ArrowCurve(s, bend: bend)
            if bend == 0 { sketch.line(s.start, s.end, into: path) } else { sketch.curve(s.start, curve.control, s.end, into: path) }
            // 손으로 그린 화살촉은 채우지 않고 두 획으로 긋는다.
            let size = a.style.arrowHead(length: s.length, scale: scale) * 1.1
            let back = curve.point(curve.parameter(beforeEnd: min(size, s.length)))
            let d = back - s.end, length = max(hypot(d.x, d.y), .ulpOfOne), u = d * (1 / length)
            for angle in [-0.5, 0.5] as [CGFloat] {
                let side = CGPoint(x: u.x * cos(angle) - u.y * sin(angle), y: u.x * sin(angle) + u.y * cos(angle))
                sketch.line(s.end, s.end + side * size, into: path)
            }
        case .rectangle(let s):
            fillShape(CGPath(rect: s.rect, transform: nil), a.style, ctx)
            sketch.rectangle(s.rect, into: path)
        case .ellipse(let s):
            fillShape(CGPath(ellipseIn: s.rect, transform: nil), a.style, ctx)
            sketch.ellipse(s.rect, into: path)
        default:
            return
        }
        ctx.addPath(path)
        ctx.strokePath()
    }

    private func fillShape(_ path: CGPath, _ style: Style, _ ctx: CGContext) {
        guard style.fill != .none else { return }
        ctx.saveGState()
        ctx.setFillColor(style.color.nsColor.withAlphaComponent(style.fill == .solid ? 1 : 0.25).cgColor)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.restoreGState()
    }

    /// 가린 결과를 확대해 보여 준다. 원본을 확대하면 가린 내용이 드러난다.
    private func drawLens(_ lens: Lens, _ style: Style, _ state: EditState, _ ctx: CGContext) {
        let width = style.lineWidth(scale: scale)
        ctx.setLineWidth(width * 0.6)
        ctx.strokeEllipse(in: lens.sourceCircle)
        if let (from, to) = lens.connector { ctx.strokeLineSegments(between: [from, to]) }
        let circle = lens.targetCircle
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 2 * scale), blur: Lens.shadowRadius * scale,
                      color: CGColor(gray: 0, alpha: 0.35))
        ctx.setFillColor(.white)
        ctx.fillEllipse(in: circle)
        ctx.restoreGState()
        if let (image, area) = coveredImage(for: state) {
            ctx.saveGState()
            ctx.addEllipse(in: circle)
            ctx.clip()
            ctx.interpolationQuality = .none
            ctx.translateBy(x: lens.target.x, y: lens.target.y)
            ctx.scaleBy(x: lens.zoom, y: lens.zoom)
            ctx.translateBy(x: -lens.source.x, y: -lens.source.y)
            ctx.drawImage(image, in: area)
            ctx.restoreGState()
        }
        ctx.setLineWidth(width)
        ctx.strokeEllipse(in: circle)
    }

    private func drawClosed(_ path: CGPath, _ style: Style, _ ctx: CGContext) {
        if style.fill != .none {
            ctx.saveGState()
            ctx.setFillColor(style.color.nsColor.withAlphaComponent(style.fill == .solid ? 1 : 0.25).cgColor)
            ctx.addPath(path)
            ctx.fillPath()
            ctx.restoreGState()
        }
        ctx.addPath(path)
        ctx.strokePath()
    }

    /// 점 사이를 곡선으로 이어 손떨림을 줄인다. 점이 하나면 동그란 점을 찍는다.
    private func drawFreehand(_ points: [CGPoint], _ width: CGFloat, _ ctx: CGContext) {
        guard let first = points.first, let last = points.last else { return }
        guard points.count > 1 else {
            return ctx.fillEllipse(in: CGRect(x: first.x - width / 2, y: first.y - width / 2, width: width, height: width))
        }
        ctx.move(to: first)
        for (a, b) in zip(points, points.dropFirst()).dropFirst() { ctx.addQuadCurve(to: (a + b) * 0.5, control: a) }
        ctx.addLine(to: last)
        ctx.strokePath()
    }

    private func drawText(_ text: NSAttributedString, at point: CGPoint, _ ctx: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        text.draw(at: point)
        NSGraphicsContext.restoreGraphicsState()
    }
}
