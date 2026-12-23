import Foundation
import InkoverCore

/// 선택한 주석 옮기기
final class MoveGesture: Gesture {
    let cursor: CursorShape? = .grabbing
    private(set) var guides: [SnapGuide] = []
    private let model: EditorModel
    private let old: EditState
    private let from: CGPoint
    private let snapReach: CGFloat
    /// 끌기 시작할 때의 모습. 붙었다 떨어져도 어긋나지 않게 늘 여기서 옮긴다.
    private var originals: [Annotation] = []
    private var snapper: Snapper?
    private var selectingIfStill: Annotation?
    /// 움직이기 시작할 때 사본을 만들어 그것을 옮긴다.
    private var duplicating: Bool

    /// `old` 는 실행 취소로 돌아갈 상태. 방금 놓은 주석을 이어서 옮길 때는 놓기 전 상태를 준다.
    init(_ model: EditorModel, from p: CGPoint, undoingTo old: EditState? = nil, selectingIfStill a: Annotation? = nil,
         duplicating: Bool = false, snapReach: CGFloat = 0) {
        self.model = model
        self.old = old ?? model.state
        from = p
        self.snapReach = snapReach
        selectingIfStill = a
        self.duplicating = duplicating
    }

    func drag(to p: Pointer) {
        guard !originals.isEmpty || p.point != from else { return }
        if originals.isEmpty {
            if duplicating { model.duplicateSelection() }
            originals = model.selectedAll
            snapper = Snapper(model, excluding: model.selection, threshold: snapReach)
            selectingIfStill = nil
        }
        var d = CGPoint(x: p.point.x - from.x, y: p.point.y - from.y)
        let box = originals.map { $0.bounds(scale: model.scale) }.reduce(CGRect.null) { $0.union($1) }
        if let snapper, !box.isNull {
            let snap = snapper.snap(moving: box.offsetBy(dx: d.x, dy: d.y), enabled: !p.control)
            d = CGPoint(x: d.x + snap.offset.x, y: d.y + snap.offset.y)
            guides = snap.guides
        }
        let moved = Dictionary(uniqueKeysWithValues: originals.map { a -> (Annotation.ID, Annotation) in
            var a = a
            a.translate(dx: d.x, dy: d.y)
            return (a.id, a)
        })
        model.updateLive { state in
            for i in state.annotations.indices { if let a = moved[state.annotations[i].id] { state.annotations[i] = a } }
        }
    }

    func end() {
        guides = []
        if let a = selectingIfStill { model.select(a) }
        model.record(since: old)
    }
}

/// 손잡이로 크기나 방향 바꾸기
final class HandleGesture: Gesture {
    private(set) var guides: [SnapGuide] = []
    private let snapper: Snapper
    private let model: EditorModel
    private let old: EditState
    private let original: Annotation
    private let handle: Annotation.Handle
    /// 누른 곳과 실제로 움직일 점의 차이. 손잡이를 조금 빗나가 잡아도 튀지 않게 한다.
    private let offset: CGPoint
    private let ratio: CGFloat

    init(_ model: EditorModel, _ a: Annotation, _ visible: Annotation.Handle, from p: CGPoint, snapReach: CGFloat = 0) {
        self.model = model
        snapper = Snapper(model, excluding: [a.id], threshold: snapReach)
        old = model.state
        original = a
        handle = a.handles(scale: model.scale).first { $0.role == visible.role } ?? visible
        offset = CGPoint(x: handle.position.x - p.x, y: handle.position.y - p.y)
        let r = a.bounds(scale: model.scale)
        ratio = (a.kind == .freehand || a.kind == .image) && r.height > 0 ? r.width / r.height : 1
    }

    func drag(to p: Pointer) {
        var q = CGPoint(x: p.point.x + offset.x, y: p.point.y + offset.y)
        // 번호의 삐침은 중심에서 45° 단위로, 나머지는 맞은편을 기준으로 맞춘다.
        // 이미지는 모서리를 끌면 비율을 지키고, ⇧ 를 누르면 자유롭게 늘인다.
        let keepsRatio = original.kind == .image ? !p.shift : p.shift
        if keepsRatio, let anchor = handle.anchor {
            q = constrain(q, from: anchor, kind: handle.role == .tail ? .line : original.kind, ratio: ratio)
        }
        // 상자의 변과 모서리는 다른 주석에 붙인다. 비율을 지키는 중에는 붙이면 비율이 깨지므로 붙이지 않는다.
        switch handle.role {
        case .box(let x, let y) where !(keepsRatio && handle.anchor != nil) && original.kind != .text:
            let snap = snapper.snap(point: q, x: x != nil, y: y != nil, enabled: !p.control)
            q = snap.point
            guides = snap.guides
        case .start where !keepsRatio, .end where !keepsRatio:
            // 화살표와 선의 끝도 붙는다. 자는 방향이 정해져 있어 그 방향으로만 움직인다.
            let snap = snapper.snap(point: q, enabled: !p.control)
            q = snap.point
            guides = snap.guides
        default:
            guides = []
        }
        var a = original
        a.moveHandle(handle.role, to: q, scale: model.scale, free: p.option)
        model.update(original.id) { $0 = a }
    }

    func end() {
        guides = []
        // 글자 크기를 바꿨으면 다음에 쓸 글자도 그 크기로 시작한다.
        if let a = model.selected { model.select(a) }
        model.record(since: old)
    }
}

/// 상자에 닿는 주석을 더 고르기
final class MarqueeGesture: Gesture {
    private let model: EditorModel
    private let from: CGPoint
    private let keeping: Set<Annotation.ID>
    private(set) var marquee: CGRect?

    init(_ model: EditorModel, from p: CGPoint) {
        self.model = model
        from = p
        keeping = model.selection
    }

    func drag(to p: Pointer) {
        let box = Span(from, p.point).rect
        marquee = box
        model.selection = keeping.union(model.touching(box))
    }
}

/// ⇧: 선은 45° 단위, 도형은 `ratio`(가로/세로) 비율로 맞춘다. 기본은 정사각형이다.
func constrain(_ p: CGPoint, from o: CGPoint, kind: Annotation.Kind, ratio: CGFloat = 1) -> CGPoint {
    let dx = p.x - o.x, dy = p.y - o.y
    if kind.isLine {
        let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
        let length = hypot(dx, dy)
        return CGPoint(x: o.x + cos(angle) * length, y: o.y + sin(angle) * length)
    }
    let height = max(abs(dx) / ratio, abs(dy)), width = height * ratio
    return CGPoint(x: o.x + (dx < 0 ? -width : width), y: o.y + (dy < 0 ? -height : height))
}
