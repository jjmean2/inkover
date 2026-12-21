import AppKit

/// 원본 위에 얹는 주석 그리기
extension Renderer {
    func drawShape(_ a: Annotation, _ state: EditState, _ ctx: CGContext) {
        let alpha = a.style.color.alpha
        // 반투명한 색은 겹친 부분이 더 진해지지 않도록 한 장으로 그린 뒤 투명하게 한다.
        // 형광펜은 아래 그림과 직접 섞어야 하고, 가리기는 언제나 불투명하다.
        if alpha < 1, a.kind != .highlight, a.kind != .redact {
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
