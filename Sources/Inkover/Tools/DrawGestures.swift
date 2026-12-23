import CoreGraphics
import InkoverCore

@MainActor
func startDrawing(_ kind: Annotation.Kind, _ p: Pointer, in host: GestureHost) -> Gesture? {
    let model = host.model, old = model.state
    model.region = nil
    // 그리기 시작하는 점도 다른 주석에 붙는다. 글자와 자는 붙이지 않는다.
    let snapper = Snapper(model, excluding: [], threshold: host.screenLength(6))
    var p = p
    var guides: [SnapGuide] = []
    if kind != .text, kind != .ruler, kind != .freehand {
        let snap = snapper.snap(point: p.point, enabled: !p.control)
        p.point = snap.point
        guides = snap.guides
    }
    switch kind {
    case .text:
        // 누른 곳이 첫 줄의 가운데쯤 오게 한다.
        let origin = CGPoint(x: p.point.x, y: p.point.y - model.style.fontSize(scale: model.scale) * 0.6)
        let a = Annotation(.text("", at: origin), style: model.style)
        model.updateLive { $0.annotations.append(a) }
        model.selection = [a.id]
        host.beginText(a, undoingTo: old)
        return nil
    case .number:
        let a = Annotation(.number(model.nextNumber, at: p.point, tail: model.nextTail), style: model.style)
        model.updateLive { $0.annotations.append(a) }
        model.selection = [a.id]
        return MoveGesture(model, from: p.point, undoingTo: old, snapReach: host.screenLength(6))
    case .ruler:
        return RulerGesture(model, from: p.point)
    case .freehand:
        return FreehandGesture(model, from: p.point)
    case .image:
        return nil // 붙여넣어 만든다.
    case .arrow, .line, .rectangle, .ellipse, .highlight, .spotlight, .magnifier, .redact, .erase, .pixelate, .blur:
        return CreateGesture(model, kind, from: p.point, snapper: snapper, guides: guides)
    }
}

/// 끌어서 새 주석 그리기
final class CreateGesture: Gesture {
    private(set) var guides: [SnapGuide]
    private let snapper: Snapper
    private let model: EditorModel
    private let old: EditState
    private let id: Annotation.ID
    private let from: CGPoint
    private let kind: Annotation.Kind
    private var span: Span

    init(_ model: EditorModel, _ kind: Annotation.Kind, from p: CGPoint, snapper: Snapper, guides: [SnapGuide] = []) {
        self.model = model
        self.snapper = snapper
        self.guides = guides
        old = model.state
        from = p
        self.kind = kind
        span = Span(p, p)
        let a = Annotation(kind, Span(p, p), style: model.style)
        id = a.id
        model.selection = []
        model.updateLive { $0.annotations.append(a) }
    }

    func drag(to p: Pointer) {
        var to = p.point
        if p.shift {
            // 맞춘 정사각형이나 각도가 깨지지 않게 붙이지 않는다.
            to = constrain(to, from: from, kind: kind)
            guides = []
        } else if kind != .magnifier {
            // 돋보기는 끌어서 반지름을 정하므로 끝점을 붙이지 않는다.
            let snap = snapper.snap(point: to, enabled: !p.control)
            to = snap.point
            guides = snap.guides
        }
        span = Span(from, to)
        model.update(id) { $0.content = Annotation.Content(kind, Span(from, to)) }
    }

    func end() {
        guides = []
        // 실수로 누른 정도의 크기는 버린다. 돋보기는 반지름을 끈다.
        let size = kind.isLine || kind == .magnifier ? span.length : min(span.rect.width, span.rect.height)
        if size < 3 * model.scale {
            model.updateLive { $0 = old }
        } else {
            model.selection = [id]
            model.record(since: old)
        }
    }
}

/// 움직이는 대로 그리기. 누르기만 하면 점이 찍힌다.
final class FreehandGesture: Gesture {
    private let model: EditorModel
    private let old: EditState
    private let id: Annotation.ID
    private var points: [CGPoint]

    init(_ model: EditorModel, from p: CGPoint) {
        self.model = model
        old = model.state
        points = [p]
        let a = Annotation(.freehand(points), style: model.style)
        id = a.id
        model.selection = []
        model.updateLive { $0.annotations.append(a) }
    }

    func drag(to p: Pointer) {
        // 너무 촘촘한 점은 손떨림만 남기므로 건너뛴다.
        guard let last = points.last, last.distance(to: p.point) >= model.scale else { return }
        points.append(p.point)
        model.update(id) { $0.content = .freehand(points) }
    }

    /// 글씨처럼 이어 그릴 때 획마다 선택 상자가 나타나지 않도록 선택하지 않는다.
    func end() { model.record(since: old) }
}

/// 누르면 그 자리의 간격을 재고, 끌면 끈 만큼을 가로나 세로로 잰다.
final class RulerGesture: Gesture {
    private let model: EditorModel
    private let old: EditState
    private let from: CGPoint
    private var id: Annotation.ID?

    init(_ model: EditorModel, from p: CGPoint) {
        self.model = model
        old = model.state
        from = CGPoint(x: p.x.rounded(), y: p.y.rounded())
        model.selection = []
    }

    func drag(to p: Pointer) {
        let d = CGPoint(x: abs(p.point.x - from.x), y: abs(p.point.y - from.y))
        guard id != nil || max(d.x, d.y) >= 3 * model.scale else { return }
        let end = d.x >= d.y ? CGPoint(x: p.point.x.rounded(), y: from.y) : CGPoint(x: from.x, y: p.point.y.rounded())
        guard end != from else { return }
        if let id {
            model.update(id) { $0.span = Span(from, end) }
        } else {
            let a = Annotation(.ruler, Span(from, end), style: model.style)
            id = a.id
            model.updateLive { $0.annotations.append(a) }
        }
    }

    func end() {
        if id == nil { model.stamp(.ruler(model.rulerAxis), at: from) } else { model.record(since: old) }
    }
}
