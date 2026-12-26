import AppKit
import InkoverCore

/// 영역에서 마우스로 잡은 부분
enum RegionPart: Equatable {
    case inside
    /// 움직일 변. 모서리는 둘 다 있다.
    case edge(x: Annotation.Handle.Edge?, y: Annotation.Handle.Edge?)

    /// `reach` 는 변에서 안팎으로 잡히는 거리. 작은 영역은 안쪽을 잡을 자리가 남게 줄인다.
    init?(of r: CGRect, at p: CGPoint, reach: CGFloat) {
        guard r.insetBy(dx: -reach, dy: -reach).contains(p) else { return nil }
        func pick(_ v: CGFloat, _ low: CGFloat, _ high: CGFloat) -> Annotation.Handle.Edge? {
            let inner = min(reach, (high - low) / 4)
            return v <= low + inner ? .start : v >= high - inner ? .end : nil
        }
        let x = pick(p.x, r.minX, r.maxX), y = pick(p.y, r.minY, r.maxY)
        self = x == nil && y == nil ? .inside : .edge(x: x, y: y)
    }
}

/// 영역을 옮기거나 크기를 바꾼다. 작업 영역을 벗어나지 않고 정수 픽셀에 맞는다.
final class EditRegionGesture: Gesture {
    private(set) var guides: [SnapGuide] = []
    private let snapper: Snapper
    var cursor: CursorShape? { part == .inside ? .grabbing : nil }
    private let model: EditorModel
    private let original: CGRect
    private let part: RegionPart
    private let from: CGPoint
    /// 움직이지 않고 떼면 영역 대신 고를 주석
    private let underneath: Annotation?
    private var hasMoved = false
    /// 누를 때 ⌥ 를 눌렀는지
    var option = false

    init(_ model: EditorModel, _ region: CGRect, _ part: RegionPart, from p: CGPoint, snapReach: CGFloat = 0) {
        self.model = model
        snapper = Snapper(model, excluding: [], threshold: snapReach)
        original = region
        self.part = part
        from = p
        underneath = model.hit(p)
    }

    func drag(to p: Pointer) {
        guard hasMoved || p.point != from else { return }
        hasMoved = true
        let d = CGPoint(x: p.point.x - from.x, y: p.point.y - from.y)
        switch part {
        case .inside:
            let snap = snapper.snap(moving: original.offsetBy(dx: d.x, dy: d.y), enabled: !p.control)
            guides = snap.guides
            model.moveRegion(original, dx: d.x + snap.offset.x, dy: d.y + snap.offset.y)
        case .edge(let x, let y):
            var s = Span(original)
            var corner = CGPoint(x: x == .start ? s.start.x : s.end.x, y: y == .start ? s.start.y : s.end.y)
            corner = CGPoint(x: corner.x + d.x, y: corner.y + d.y)
            let snap = snapper.snap(point: corner, x: x != nil, y: y != nil, enabled: !p.control)
            guides = snap.guides
            if x == .start { s.start.x = snap.point.x } else if x == .end { s.end.x = snap.point.x }
            if y == .start { s.start.y = snap.point.y } else if y == .end { s.end.y = snap.point.y }
            model.setRegion(s.rect)
        }
    }

    func end() {
        guides = []
        // 변을 움직이지 않고 누르기만 하면 그 변만 다음 경계로 맞춘다. ⌥ 와 함께면 되돌린다.
        if !hasMoved, case .edge(let x, let y) = part, (x == nil) != (y == nil) {
            let side: Renderer.Side = x == .start ? .left : x == .end ? .right : y == .start ? .top : .bottom
            if !model.fitRegionSide(side, inward: !option) { NSSound.beep() }
            return
        }
        guard !hasMoved, part == .inside else { return }
        model.region = nil
        if let underneath { model.select(underneath) }
    }
}

/// 자르기·가리기에 쓸 영역 고르기
final class RegionGesture: Gesture {
    private(set) var guides: [SnapGuide] = []
    private let snapper: Snapper
    private let model: EditorModel
    private let from: CGPoint

    init(_ model: EditorModel, from p: CGPoint, snapReach: CGFloat = 0, snaps: Bool = true) {
        self.model = model
        snapper = Snapper(model, excluding: [], threshold: snapReach)
        let r = model.visibleRect
        let start = snapper.snap(point: p, enabled: snaps)
        from = CGPoint(x: min(max(start.point.x, r.minX), r.maxX), y: min(max(start.point.y, r.minY), r.maxY))
        guides = start.guides
    }

    func drag(to p: Pointer) {
        var to = p.point
        if p.shift {
            to = constrain(to, from: from, kind: .rectangle)
            guides = []
        } else {
            let snap = snapper.snap(point: to, enabled: !p.control)
            to = snap.point
            guides = snap.guides
        }
        if !model.setRegion(Span(from, to).rect) { model.region = nil }
    }

    func end() { guides = [] }
}
