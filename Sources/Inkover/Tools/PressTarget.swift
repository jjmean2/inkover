import CoreGraphics
import InkoverCore

/// 지금 누르면 일어날 일. 마우스 모양과 실제 동작이 같은 판단을 쓰도록 한 곳에서 정한다.
enum PressTarget: Equatable {
    /// 선택한 주석의 손잡이
    case handle(Annotation.ID, Annotation.Handle)
    case region(RegionPart)
    /// 주석을 고르고 옮긴다. 이미 고른 것이면 함께 고른 것도 옮긴다.
    case move(Annotation.ID)
    case duplicate(Annotation.ID)
    /// ⇧: 고른 것에 더하거나 뺀다.
    case toggle(Annotation.ID)
    case editText(Annotation.ID)
    case marquee
    case newRegion
    case draw(Annotation.Kind)
}

@MainActor
func pressTarget(at p: Pointer, in host: GestureHost) -> PressTarget {
    let model = host.model
    // 여러 개를 골랐어도 손잡이는 그것이 달린 주석만 바꾼다. 겹치면 위에 있는 주석이 먼저다.
    for a in model.selectedAll.reversed() {
        if let handle = visibleHandles(of: a, in: host).first(where: { $0.position.distance(to: p.point) <= host.screenLength(8) }) {
            return .handle(a.id, handle)
        }
    }
    // 다른 도구를 쓰는 중에도 ⌘ 를 누르면 선택 도구처럼 동작한다.
    guard !p.command, case .draw(let kind) = model.tool else {
        // 영역이 있으면 그 안의 주석보다 영역을 먼저 잡는다.
        // ⌥ 는 주석 복제에 쓰므로 영역 안쪽에서는 비켜 주고, 변에서는 한 변 되돌리기로 받는다.
        if !p.shift, let region = model.region, let part = RegionPart(of: region, at: p.point, reach: host.screenLength(8)),
           !(p.option && part == .inside) {
            return .region(part)
        }
        guard let a = model.hit(p.point) else { return p.shift ? .marquee : .newRegion }
        if p.option { return .duplicate(a.id) }
        if p.shift { return .toggle(a.id) }
        return a.kind == .text && p.clicks == 2 ? .editText(a.id) : .move(a.id)
    }
    if kind == .text, let a = model.hit(p.point), a.kind == .text { return .editText(a.id) }
    return .draw(kind)
}

/// 누른 곳과 지금 도구에 맞는 동작을 시작한다.
@MainActor
func startGesture(_ p: Pointer, in host: GestureHost) -> Gesture? {
    let model = host.model
    let target = pressTarget(at: p, in: host)
    func annotation(_ id: Annotation.ID) -> Annotation { model.state[id]! }
    // 화면에서 6pt 안쪽이면 다른 주석에 붙는다.
    let reach = host.screenLength(6)
    if case .region(let part) = target, let region = model.region {
        let gesture = EditRegionGesture(model, region, part, from: p.point, snapReach: reach)
        gesture.option = p.option
        return gesture
    }
    if case .handle = target {} else { model.region = nil }
    switch target {
    case .handle(let id, let handle):
        return HandleGesture(model, annotation(id), handle, from: p.point, snapReach: reach)
    case .region:
        return nil
    case .move(let id):
        let a = annotation(id)
        if model.selection.contains(id) {
            // 여러 개 중 하나를 눌렀다가 안 움직이고 떼면 그것만 남긴다.
            return MoveGesture(model, from: p.point, selectingIfStill: a, snapReach: reach)
        }
        model.select(a)
        return MoveGesture(model, from: p.point, snapReach: reach)
    case .duplicate(let id):
        if !model.selection.contains(id) { model.select(annotation(id)) }
        return MoveGesture(model, from: p.point, duplicating: true, snapReach: reach)
    case .toggle(let id):
        model.selection.formSymmetricDifference([id])
        return model.selection.contains(id) ? MoveGesture(model, from: p.point, snapReach: reach) : nil
    case .editText(let id):
        let a = annotation(id)
        model.select(a)
        host.beginText(a, undoingTo: model.state)
        return nil
    case .marquee:
        return MarqueeGesture(model, from: p.point)
    case .newRegion:
        model.selection = []
        return RegionGesture(model, from: p.point, snapReach: reach, snaps: !p.control)
    case .draw(let kind):
        return startDrawing(kind, p, in: host)
    }
}
