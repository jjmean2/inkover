import CoreGraphics
import InkoverCore

@MainActor
func startDrawing(_ kind: Annotation.Kind, _ p: Pointer, in host: GestureHost) -> Gesture? {
    let model = host.model, old = model.state
    model.region = nil
    switch kind {
    case .text:
        if let a = model.hit(p.point), a.kind == .text {
            model.select(a)
            host.beginText(a, undoingTo: old)
            return nil
        }
        // 누른 곳이 첫 줄의 가운데쯤 오게 한다.
        let origin = CGPoint(x: p.point.x, y: p.point.y - model.style.fontSize(scale: model.scale) * 0.6)
        let a = Annotation(.text("", at: origin), style: model.style)
        model.updateLive { $0.annotations.append(a) }
        model.selection = [a.id]
        host.beginText(a, undoingTo: old)
        return nil
    case .number:
        let a = Annotation(.number(model.nextNumber, at: p.point), style: model.style)
        model.updateLive { $0.annotations.append(a) }
        model.selection = [a.id]
        return MoveGesture(model, from: p.point, undoingTo: old)
    case .arrow, .line, .rectangle, .ellipse, .highlight, .redact, .pixelate, .blur:
        return CreateGesture(model, kind, from: p.point)
    }
}

/// 끌어서 새 주석 그리기
final class CreateGesture: Gesture {
    private let model: EditorModel
    private let old: EditState
    private let id: Annotation.ID
    private let from: CGPoint

    init(_ model: EditorModel, _ kind: Annotation.Kind, from p: CGPoint) {
        self.model = model
        old = model.state
        from = p
        let a = Annotation(kind, Span(p, p), style: model.style)
        id = a.id
        model.selection = []
        model.updateLive { $0.annotations.append(a) }
    }

    func drag(to p: Pointer) {
        model.update(id) { $0.span = Span(from, p.shift ? constrain(p.point, from: from, kind: $0.kind) : p.point) }
    }

    func end() {
        guard let a = model.state[id], let span = a.span else { return }
        // 실수로 누른 정도의 크기는 버린다.
        let size = a.kind == .arrow || a.kind == .line ? span.length : min(span.rect.width, span.rect.height)
        if size < 3 * model.scale {
            model.updateLive { $0 = old }
        } else {
            model.selection = [id]
            model.record(since: old)
        }
    }
}
