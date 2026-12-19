import AppKit

/// 원본 위에 얹는 주석 그리기
extension Renderer {
    func drawShape(_ a: Annotation, _ ctx: CGContext) {
        let color = a.style.color.nsColor
        let width = a.style.lineWidth(scale: scale)
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch a.content {
        case .line(let s):
            ctx.strokeLineSegments(between: [s.start, s.end])
        case .arrow(let s):
            drawArrow(s, head: a.style.arrowHead(length: s.length, scale: scale), ctx)
        case .rectangle(let s):
            let r = s.rect
            let radius = min(width, r.width / 2, r.height / 2)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.strokePath()
        case .ellipse(let s):
            ctx.strokeEllipse(in: s.rect)
        case .highlight(let s):
            // 곱하기는 어두운 배경에서 보이지 않으므로 반대로 밝힌다.
            ctx.setBlendMode(isDark(s.rect) ? .screen : .multiply)
            ctx.setFillColor(color.withAlphaComponent(0.5).cgColor)
            ctx.fill(s.rect)
        case .redact(let s):
            // 경계가 반투명해지지 않도록 픽셀에 맞추고, 반투명한 색이어도 완전히 덮는다.
            ctx.setFillColor(color.withAlphaComponent(1).cgColor)
            ctx.fill(s.rect.integral)
        case .number(let number, _):
            let r = a.bounds(scale: scale)
            ctx.fillEllipse(in: r)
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
        case .pixelate, .blur:
            break // PixelEffects 가 그린다.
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

    private func drawArrow(_ a: Span, head: CGFloat, _ ctx: CGContext) {
        let length = a.length
        guard length > 0 else { return }
        let ux = (a.end.x - a.start.x) / length, uy = (a.end.y - a.start.y) / length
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
}
