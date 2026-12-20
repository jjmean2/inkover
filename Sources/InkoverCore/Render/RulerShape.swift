import AppKit

/// 자의 선, 양 끝의 눈금, 길이를 적은 이름표
struct RulerShape {
    let span: Span
    let text: NSAttributedString
    let label: CGRect
    private let width: CGFloat
    private let tick: CGFloat

    init(_ s: Span, style: Style, scale: CGFloat) {
        span = s
        width = max(style.lineWidth(scale: scale) * 0.4, scale)
        tick = width * 2 + 3 * scale
        let pixels = max(s.rect.width, s.rect.height)
        let value = style.usesPixels ? pixels : pixels / scale
        // 2배율에서는 0.5pt 단위가 나올 수 있다.
        let number = abs(value - value.rounded()) < 0.05 ? String(Int(value.rounded())) : String(format: "%.1f", value)
        text = NSAttributedString(string: style.usesPixels ? number + "px" : number, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: style.fontSize(scale: scale) * 0.6, weight: .semibold),
            .foregroundColor: style.color.contrasting,
        ])
        let size = text.size(), box = CGSize(width: size.width + 8 * scale, height: size.height + 2 * scale)
        let middle = CGPoint(x: s.rect.midX, y: s.rect.midY)
        // 선 위에 얹고, 선이 짧으면 양 끝이 가려지지 않게 옆으로 뺀다.
        let along = s.isVertical ? box.height : box.width
        let fits = pixels > along + tick * 2
        let aside = fits ? 0 : tick + 3 * scale + (s.isVertical ? box.width : box.height) / 2
        let center = s.isVertical ? CGPoint(x: middle.x + aside, y: middle.y) : CGPoint(x: middle.x, y: middle.y + aside)
        label = CGRect(x: center.x - box.width / 2, y: center.y - box.height / 2, width: box.width, height: box.height)
    }

    var bounds: CGRect {
        (span.isVertical ? span.rect.insetBy(dx: -tick, dy: 0) : span.rect.insetBy(dx: 0, dy: -tick)).union(label)
    }

    func draw(_ ctx: CGContext, color: InkColor, drawText: (NSAttributedString, CGPoint, CGContext) -> Void) {
        ctx.setLineWidth(width)
        ctx.setLineCap(.butt)
        // 눈금은 잰 범위 안쪽에 그려 옆 내용을 덮지 않는다.
        let r = span.rect
        if span.isVertical {
            ctx.strokeLineSegments(between: [r.origin, CGPoint(x: r.minX, y: r.maxY)])
            for y in [r.minY, r.maxY - width] { ctx.fill(CGRect(x: r.minX - tick, y: y, width: tick * 2, height: width)) }
        } else {
            ctx.strokeLineSegments(between: [r.origin, CGPoint(x: r.maxX, y: r.minY)])
            for x in [r.minX, r.maxX - width] { ctx.fill(CGRect(x: x, y: r.minY - tick, width: width, height: tick * 2)) }
        }
        let radius = min(label.width, label.height) * 0.3
        ctx.addPath(CGPath(roundedRect: label, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.fillPath()
        let size = text.size()
        drawText(text, CGPoint(x: label.midX - size.width / 2, y: label.midY - size.height / 2), ctx)
    }
}
