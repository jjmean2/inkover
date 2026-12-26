import InkoverCore
import SwiftUI

@MainActor
final class EditorModel: ObservableObject {
    let renderer: Renderer
    var scale: CGFloat { renderer.scale }

    @Published private(set) var state = EditState()
    @Published var tool: Tool = .draw(.arrow) {
        didSet {
            region = nil
            if case .draw(let kind) = tool, kind.isCover { cover = kind }
        }
    }
    /// 새로 그릴 주석의 모양
    @Published private(set) var style = Style()
    // 영역과 주석은 동시에 선택되지 않는다.
    @Published var selection: Set<Annotation.ID> = [] {
        didSet { if !selection.isEmpty, region != nil { region = nil } }
    }
    /// 마지막으로 쓴 가리기 종류
    @Published private(set) var cover: Annotation.Kind = .blur
    /// 자르기·가리기·맞춤이 함께 쓰는 선택 영역
    @Published var region: CGRect? {
        didSet { if region != nil, !selection.isEmpty { selection = [] } }
    }

    /// 자 도구로 잴 방향
    @Published var rulerAxis = RulerAxis.both
    @Published var colorFormat = ColorFormat(rawValue: UserDefaults.standard.string(forKey: "colorFormat") ?? "") ?? .hex {
        didSet { UserDefaults.standard.set(colorFormat.rawValue, forKey: "colorFormat") }
    }
    /// 잠깐 보여 주는 알림
    @Published private(set) var notice: String?
    private var noticeCount = 0

    private var undoStack: [EditState] = []
    private var redoStack: [EditState] = []
    private var exported = EditState()
    /// 슬라이더를 끄는 것처럼 이어지는 변경을 실행 취소 한 번으로 묶는 데 쓴다.
    private var lastChange: (key: String, time: Date)?
    /// 번호에 마지막으로 숫자를 친 때. 값이 안 바뀐 입력도 이어 치기로 본다.
    private var lastDigit: (id: Annotation.ID, time: Date)?

    /// `restoring` 이 있으면 저장해 둔 편집을 이어서 한다. 그때는 이미 다룬 것으로 보고 닫을 때 묻지 않는다.
    init(image: LoadedImage, restoring restored: SessionStore.Restored? = nil) {
        renderer = Renderer(base: image.image, scale: image.scale)
        if let restored {
            for (id, asset) in restored.assets { _ = renderer.add(asset, id: id) }
            state = restored.state
            exported = restored.state
        }
    }

    /// 주석이 넘친 만큼 넓어진 작업 영역
    var visibleRect: CGRect { renderer.canvasRect(for: state) }
    /// 화면에 보이는 범위. 배경이 있으면 그만큼 넓다.
    var displayRect: CGRect { renderer.outputRect(for: state) }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    /// 복사하거나 저장하지 않은 편집이 있는지
    var hasUnexportedEdits: Bool { state != exported }

    var selectedAll: [Annotation] { state.annotations.filter { selection.contains($0.id) } }

    /// 하나만 선택했을 때의 그 주석
    var selected: Annotation? { selection.count == 1 ? selectedAll.first : nil }

    /// 속성 막대가 보여 줄 종류. 선택한 주석이 없으면 지금 도구를 따른다.
    var activeKinds: Set<Annotation.Kind> {
        if !selection.isEmpty { return Set(selectedAll.map(\.kind)) }
        if case .draw(let kind) = tool { return [kind] }
        return region == nil ? [] : [.redact]
    }

    // MARK: 편집

    /// 실행 취소 기록 없이 바꾼다. 드래그 중에 쓰고, 끝나면 `record(since:)` 를 부른다.
    func updateLive(_ change: (inout EditState) -> Void) { change(&state) }

    /// `key` 가 같은 변경이 1초 안에 이어지면 하나로 묶는다.
    func record(since old: EditState, merging key: String? = nil) {
        guard old != state else { return }
        let now = Date()
        let continues = key != nil && lastChange?.key == key && now.timeIntervalSince(lastChange!.time) < 1 && canUndo
        lastChange = key.map { ($0, now) }
        if !continues { undoStack.append(old) }
        redoStack.removeAll()
    }

    func edit(_ change: (inout EditState) -> Void) {
        let old = state
        change(&state)
        record(since: old)
    }

    func update(_ id: Annotation.ID, _ change: (inout Annotation) -> Void) {
        updateLive { state in
            guard let i = state.annotations.firstIndex(where: { $0.id == id }) else { return }
            change(&state.annotations[i])
        }
    }

    func updateSelected(_ change: (inout Annotation) -> Void) {
        updateLive { state in
            for i in state.annotations.indices where selection.contains(state.annotations[i].id) {
                change(&state.annotations[i])
            }
        }
    }

    func undo() {
        guard let old = undoStack.popLast() else { return }
        redoStack.append(state)
        restore(old)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(state)
        restore(next)
    }

    private func restore(_ new: EditState) {
        state = new
        lastChange = nil
        region = nil
        selection = Set(selectedAll.map(\.id))
    }

    func deleteSelection() {
        guard !selection.isEmpty else { return }
        edit { $0.annotations.removeAll { selection.contains($0.id) } }
        selection = []
    }

    /// 새로 그릴 모양을 바꾸고, 선택한 주석에도 적용한다.
    func setStyle(merging key: String? = nil, _ change: (inout Style) -> Void) {
        change(&style)
        changeSelected(merging: key) { change(&$0.style) }
    }

    func setColor(_ new: InkColor) {
        // 색상 창은 받은 색을 조금 다른 값으로 되돌려 주기도 한다.
        guard !new.isClose(to: style.color) || selectedAll.contains(where: { !new.isClose(to: $0.style.color) }) else { return }
        setStyle(merging: "color") { $0.color = new }
    }

    func setSize(_ new: CGFloat) {
        let size = min(max(new, Style.sizes.lowerBound), Style.sizes.upperBound)
        style.size = size
        changeSelected(merging: "size") {
            $0.style.size = size
            $0.isClipped = false
        }
    }

    func moveSelection(dx: CGFloat, dy: CGFloat) {
        changeSelected { $0.translate(dx: dx, dy: dy) }
    }

    private func changeSelected(merging key: String? = nil, _ change: (inout Annotation) -> Void) {
        let old = state
        updateSelected(change)
        record(since: old, merging: key.map { key in "\(key) \(selection.map(\.uuidString).sorted())" })
    }

    /// 손그림 모양을 새로 뽑는다.
    func reshuffleSketch() {
        changeSelected { $0.seed = .random(in: 0...UInt64.max) }
    }

    func setSpotlightDim(_ dim: Int) {
        let old = state
        state.spotlightDim = min(max(dim, 1), 9)
        record(since: old, merging: "dim")
    }

    /// 번호를 고르고 숫자를 치면 값이 바뀐다. 이어서 치면 두 자리까지 받는다.
    func typeNumber(_ digit: Int) {
        guard let a = selected, let number = a.number else { return }
        let isContinuing = lastDigit?.id == a.id && Date().timeIntervalSince(lastDigit!.time) < 1
        lastDigit = (a.id, Date())
        let old = state
        update(a.id) { $0.number = isContinuing && number < 10 ? number * 10 + digit : digit }
        record(since: old, merging: "number \(a.id)")
    }

    /// 선택한 주석이 모두 가리기면 종류를 바꾼다.
    func convertSelection(toCover kind: Annotation.Kind) {
        cover = kind
        changeSelected { $0.convert(toCover: kind) }
    }

    /// 선택한 주석의 사본을 맨 위에 놓고 사본을 선택한다. 실행 취소에는 기록하지 않는다.
    func duplicateSelection(dx: CGFloat = 0, dy: CGFloat = 0) {
        let copies = selectedAll.map { a in
            var copy = a.duplicated()
            if dx != 0 || dy != 0 { copy.translate(dx: dx, dy: dy) }
            return copy
        }
        state.annotations += copies
        selection = Set(copies.map(\.id))
    }

    func select(_ a: Annotation?) {
        selection = a.map { [$0.id] } ?? []
        if let a { style.adopt(a.style, from: a.kind) }
    }

    /// 선택 상자에 닿은 주석. 잘려서 안 보이는 것은 뺀다.
    func touching(_ box: CGRect) -> Set<Annotation.ID> {
        let visible = box.intersection(visibleRect)
        guard !visible.isNull else { return [] }
        return Set(state.annotations.filter { $0.touches(visible, scale: scale) }.map(\.id))
    }

    /// 작업 영역 전체를 영역으로 고른다.
    func selectWholeRegion() {
        tool = .select
        selection = []
        region = visibleRect
    }

    func selectAll() {
        tool = .select
        selection = Set(state.annotations.filter { $0.paintBounds(scale: scale).intersects(visibleRect) }.map(\.id))
    }

    func hit(_ p: CGPoint) -> Annotation? {
        // 화면에서 위에 보이는 것부터 찾는다. 픽셀 효과와 스포트라이트는 항상 아래에 그려진다.
        let ordered = Annotation.Kind.Layer.allCases.flatMap { layer in state.annotations.filter { $0.kind.layer == layer } }
        guard !ordered.isEmpty else { return nil }
        let visible = visibleRect
        // 잘려서 안 보이는 주석은 잡히지 않게 한다.
        return ordered.last { $0.hitTest(p, scale: scale) && $0.paintBounds(scale: scale).intersects(visible) }
    }

    /// 마지막 번호의 다음 값
    var nextNumber: Int { (state.annotations.last { $0.number != nil }?.number ?? 0) + 1 }

    /// 새 번호의 삐침은 마지막 번호의 방향만 따르고 길이는 기본 핀이다. 지시선은 번호마다 가리킬 곳이 다르다.
    var nextTail: Annotation.Tail? {
        guard let last = state.annotations.last(where: { $0.number != nil }) else { return Annotation.Content.defaultTail }
        return last.tail?.pin
    }

    // MARK: 영역

    /// 작업 영역 안의 정수 픽셀로 맞춘다. 너무 작으면 바꾸지 않고 false
    @discardableResult
    func setRegion(_ rect: CGRect) -> Bool {
        let r = rect.intersection(visibleRect)
        guard !r.isNull else { return false }
        let new = CGRect(x: r.minX.rounded(), y: r.minY.rounded(), width: r.maxX.rounded() - r.minX.rounded(),
                         height: r.maxY.rounded() - r.minY.rounded())
        guard min(new.width, new.height) >= 4 else { return false }
        region = new
        return true
    }

    /// 크기를 유지한 채 작업 영역 안에서 옮긴다.
    func moveRegion(_ r: CGRect, dx: CGFloat, dy: CGFloat) {
        let v = visibleRect
        setRegion(CGRect(x: min(max((r.minX + dx).rounded(), v.minX), v.maxX - r.width),
                         y: min(max((r.minY + dy).rounded(), v.minY), v.maxY - r.height), width: r.width, height: r.height))
    }

    // MARK: 재기와 색

    var inspector: Inspector? { renderer.inspector(for: state) }

    /// `p` 에 놓일 자나 가이드
    func preview(_ probe: Probe, at p: CGPoint) -> [Annotation] {
        switch probe {
        case .ruler(let axis):
            guard let inspector else { return [] }
            return axis.directions.compactMap { inspector.gap(at: p, vertical: $0) }.map { Annotation(.ruler, $0, style: style) }
        case .guide(let vertical):
            let r = renderer.sourceRect(for: state)
            guard r.contains(p) else { return [] }
            let line = vertical ? Span(CGPoint(x: p.x, y: r.minY), CGPoint(x: p.x, y: r.maxY))
                                : Span(CGPoint(x: r.minX, y: p.y), CGPoint(x: r.maxX, y: p.y))
            return [Annotation(.line, line, style: Style(color: style.color, size: 0))]
        }
    }

    func stamp(_ probe: Probe, at p: CGPoint) {
        let new = preview(probe, at: p)
        if !new.isEmpty { edit { $0.annotations += new } }
    }

    /// 영역의 가로와 세로 길이를 아래와 오른쪽에 자로 남긴다.
    func stampRegionSize() {
        guard let r = region else { return }
        let new = [Span(CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)),
                   Span(CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY))].map { Annotation(.ruler, $0, style: style) }
        edit { $0.annotations += new }
    }

    func show(_ text: String) {
        notice = text
        noticeCount += 1
        let count = noticeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated { if self?.noticeCount == count { self?.notice = nil } }
        }
    }

    // MARK: 이미지

    /// 이미지를 얹는다. `beside` 면 작업 영역 오른쪽에 붙이고, 아니면 `center` 에 둔다.
    func addImage(_ image: LoadedImage, center: CGPoint, beside: Bool) {
        let id = renderer.add(image.image)
        // 눈에 보이는 크기가 같도록 배율을 맞추고, 너무 크면 작업 영역 안에 들어오게 줄인다.
        var size = CGSize(width: CGFloat(image.image.width) * scale / image.scale, height: CGFloat(image.image.height) * scale / image.scale)
        let area = visibleRect
        var origin = CGPoint(x: (center.x - size.width / 2).rounded(), y: (center.y - size.height / 2).rounded())
        if beside {
            origin = CGPoint(x: area.maxX, y: area.minY)
        } else if size == renderer.imageSize(for: state) {
            // 원본과 같은 크기면 전후 비교용이므로 그대로 겹친다.
            origin = renderer.sourceRect(for: state).origin == .zero ? .zero : area.origin
        } else if size.width > area.width || size.height > area.height {
            let fit = min(area.width / size.width, area.height / size.height)
            size = CGSize(width: (size.width * fit).rounded(), height: (size.height * fit).rounded())
            origin = CGPoint(x: (center.x - size.width / 2).rounded(), y: (center.y - size.height / 2).rounded())
        }
        let a = Annotation(.image(id, frame: CGRect(origin: origin, size: size), opacity: 1, turns: 0))
        edit { $0.annotations.append(a) }
        tool = .select
        selection = [a.id]
    }

    func toggleOpacity() {
        changeSelected {
            if case .image(let id, let frame, let opacity, let turns) = $0.content {
                $0.content = .image(id, frame: frame, opacity: opacity < 1 ? 1 : 0.5, turns: turns)
            }
        }
    }

    /// 지금 보이는 결과를 새 원본으로 삼는다. 이후의 블러·자르기는 주석까지 포함한 그림에 작용한다.
    func rasterize() {
        // 배경과 크기 배율은 합치지 않고 그대로 둔다.
        guard let image = renderer.exportContent(state) else { return }
        let base = renderer.add(image)
        edit { state in
            var new = EditState()
            new.base = base
            new.spotlightDim = state.spotlightDim
            new.outputScale = state.outputScale
            new.backdrop = state.backdrop
            state = new
        }
        selection = []
    }

    // MARK: 회전, 크기, 배경

    func rotate(clockwise: Bool) {
        let size = renderer.imageSize(for: state)
        edit { $0.rotate(clockwise: clockwise, size: size, scale: scale) }
        region = nil
    }

    /// 결과 이미지의 픽셀 크기
    var outputSize: CGSize {
        let r = displayRect
        return CGSize(width: (r.width * state.outputScale).rounded(), height: (r.height * state.outputScale).rounded())
    }

    func setOutputScale(_ value: CGFloat) { edit { $0.outputScale = value } }

    /// 껐다 다시 켜면 마지막 설정으로 돌아온다.
    private var lastBackdrop = Backdrop()

    func toggleBackdrop() {
        edit { $0.backdrop = $0.backdrop == nil ? lastBackdrop : nil }
    }

    func setBackdrop(merging key: String? = nil, _ change: (inout Backdrop) -> Void) {
        guard var backdrop = state.backdrop else { return }
        change(&backdrop)
        lastBackdrop = backdrop
        let old = state
        state.backdrop = backdrop
        record(since: old, merging: key.map { "backdrop " + $0 })
    }

    // MARK: 영역 명령

    func cropToRegion() {
        guard let rect = region else { return }
        edit { state in
            state.crop = rect
            for i in state.annotations.indices {
                state.annotations[i].isClipped = !rect.contains(state.annotations[i].paintBounds(scale: scale))
            }
        }
        tool = .select
    }

    /// 블러·픽셀화·단색으로 영역을 덮는다.
    func cover(with kind: Annotation.Kind) {
        guard let rect = region else { return }
        let a = Annotation(kind, Span(rect), style: style)
        edit { $0.annotations.append(a) }
        cover = kind
        tool = .select
        selection = [a.id]
    }

    func resetCrop() {
        edit { state in
            state.crop = nil
            for i in state.annotations.indices { state.annotations[i].isClipped = false }
        }
    }

    // MARK: 내용에 맞춤

    /// 선택 영역이나 하나만 선택한 사각형 계열 주석을 맞출 수 있다.
    var canFit: Bool {
        if region != nil { return true }
        switch selected?.kind {
        case .rectangle, .highlight, .spotlight, .pixelate, .blur, .erase, .redact: return true
        default: return false
        }
    }

    /// 영역을 맞출 때마다 이전 영역을 쌓아 ⇧A 로 되돌린다. 영역을 손으로 바꾸면 무효가 된다.
    private var regionHistory: [(before: CGRect, after: CGRect)] = []

    /// 맞출 내용을 찾지 못하면 false
    func fitToContent() -> Bool {
        guard canFit else { return false }
        if let region {
            guard let r = renderer.fit(region, state: state, composite: true, padding: 6 * scale) else { return false }
            let fitted = r.integral.intersection(visibleRect)
            if regionHistory.last?.after != region { regionHistory = [] }
            regionHistory.append((region, fitted))
            self.region = fitted
            return true
        }
        guard let a = selected, let span = a.span else { return false }
        // 테두리는 내용에 닿지 않게, 가리기는 글자 가장자리까지 덮이게 상자의 변에서도 여유를 둔다.
        let stroke = a.kind == .rectangle ? a.style.lineWidth(scale: scale) : 0
        let padding = stroke > 0 ? stroke + 4 * scale : 2 * scale
        guard let r = renderer.fit(span.rect, state: state, composite: false, padding: padding, padsBoxEdges: true) else { return false }
        let box = r.insetBy(dx: stroke / 2, dy: stroke / 2)
        changeSelected {
            $0.span = Span(box)
            $0.isClipped = false
        }
        return true
    }

    /// ⇧A: 바로 이전 맞춤 전의 영역으로 돌아간다.
    func unfitRegion() -> Bool {
        guard let region, let last = regionHistory.last, last.after == region else { return false }
        regionHistory.removeLast()
        self.region = last.before
        return true
    }

    /// 영역의 한 변만 안쪽의 다음 경계로 옮긴다. ⌥ 와 함께면 그 변을 옮기기 전으로 되돌린다.
    func fitRegionSide(_ side: Renderer.Side, inward: Bool) -> Bool {
        guard let region else { return false }
        if inward {
            guard let r = renderer.fitSide(side, of: region, state: state) else { return false }
            if regionHistory.last?.after != region { regionHistory = [] }
            regionHistory.append((region, r))
            self.region = r
            return true
        }
        return unfitRegion()
    }

    // MARK: 내보내기

    func exportImage() -> LoadedImage? {
        renderer.export(state).map { LoadedImage(image: $0, scale: scale) }
    }

    func markExported() { exported = state }
}
