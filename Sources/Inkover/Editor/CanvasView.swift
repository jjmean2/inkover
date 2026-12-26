import AppKit
import Combine
import InkoverCore

/// 이미지와 주석을 보여 주고 마우스·키보드 편집을 처리한다. 뷰 좌표 1 은 이미지의 1 포인트다.
final class CanvasView: NSView, NSTextViewDelegate, GestureHost {
    let model: EditorModel
    var pasteboard = NSPasteboard.general
    var onCopy: (() -> Void)?
    var onOpenPasteboard: ((NSPasteboard) -> Void)?

    private var gesture: Gesture?
    /// 누르고 있는 키로 켠 자나 가이드
    private var held: (code: UInt16, probe: Probe)?
    /// 마우스가 있는 이미지 좌표
    private var hover: CGPoint?
    /// 끄는 동안 모양을 바꾸지 않는 동작에서 쓸 누르기 전 모양
    private var lastCursor = CursorShape.arrow
    /// 뷰 좌표를 정할 때 쓰는 작업 영역. 드래그 중에 영역이 넓어져도 좌표가 흔들리지 않게 고정해 둔다.
    private var layoutRect = CGRect.zero
    /// 작업 영역의 왼쪽 위가 놓인 뷰 좌표
    private(set) var contentOrigin = CGPoint.zero
    /// 처음 열 때 이미지 둘레에 보이는 여백
    static let gutter: CGFloat = 32
    /// 선택한 주석에 손잡이와 함께 상자도 그리는 설정
    static let selectionBoxKey = "showsSelectionBox"
    private var textEditor: InlineTextView?
    private var editingID: Annotation.ID?
    private var textEditOld = EditState()
    private var subscription: AnyCancellable?

    init(model: EditorModel) {
        self.model = model
        super.init(frame: .zero)
        registerForDraggedTypes([.fileURL, .png, .tiff])
        layoutCanvas()
        subscription = model.objectWillChange.sink { [weak self] in
            // objectWillChange 는 값이 바뀌기 전에 오므로 다음 차례에 반영한다.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.modelChanged() } }
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func modelChanged() {
        layoutCanvas()
        styleTextEditor()
        updateCursor()
        needsDisplay = true
    }

    /// 이미지가 창보다 작아도 옮길 수 있도록, 끝까지 밀었을 때 이미지가 조금 남을 만큼 둘레에 여백을 둔다.
    @objc func layoutCanvas() {
        guard gesture == nil, editingID == nil else { return }
        let r = model.displayRect
        let size = CGSize(width: r.width / model.scale, height: r.height / model.scale)
        let clip = superview as? NSClipView
        let viewport = clip?.bounds.size ?? .zero
        let kept = 48 / (enclosingScrollView?.magnification ?? 1)
        let origin = CGPoint(x: max(Self.gutter, viewport.width - kept).rounded(.down),
                             y: max(Self.gutter, viewport.height - kept).rounded(.down))
        let newSize = NSSize(width: size.width + origin.x * 2, height: size.height + origin.y * 2)
        guard newSize != frame.size || origin != contentOrigin || r != layoutRect else { return }

        // 화면 가운데에 보이던 곳이 그대로 가운데에 남게 한다.
        let middle = clip.map { CGPoint(x: $0.bounds.midX, y: $0.bounds.midY) } ?? .zero
        let anchor = imagePoint(inView: middle)
        setFrameSize(newSize)
        contentOrigin = origin
        layoutRect = r
        center(on: anchor)
        needsDisplay = true
    }

    /// 이미지의 `p` 가 화면 가운데에 오게 스크롤한다.
    private func center(on p: CGPoint) {
        guard let clip = superview as? NSClipView else { return }
        let middle = viewPoint(p), viewport = clip.bounds.size
        let target = NSRect(x: middle.x - viewport.width / 2, y: middle.y - viewport.height / 2,
                            width: viewport.width, height: viewport.height)
        // 화면 픽셀에 맞추지 않으면 AppKit 이 나중에 맞추면서 마우스 위치와 그림이 어긋난다.
        let aligned = clip.backingAlignedRect(clip.constrainBoundsRect(target), options: .alignAllEdgesNearest)
        clip.scroll(to: aligned.origin)
        enclosingScrollView?.reflectScrolledClipView(clip)
    }

    /// 이미지 전체가 보이게 하고 가운데에 둔다. 작은 이미지는 키우지 않는다.
    @objc func fitToWindow(_ sender: Any?) {
        guard let scroll = enclosingScrollView else { return }
        let r = model.displayRect, margin = Self.gutter * 2
        scroll.magnification = min(scroll.frame.width / (r.width / model.scale + margin),
                                   scroll.frame.height / (r.height / model.scale + margin), 1)
        layoutCanvas()
        center(on: CGPoint(x: r.midX, y: r.midY))
        needsDisplay = true
    }

    /// 창 크기나 배율이 바뀔 때도 다시 배치한다.
    func observe(_ scroll: NSScrollView) {
        scroll.contentView.postsFrameChangedNotifications = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(layoutCanvas), name: NSView.frameDidChangeNotification, object: scroll.contentView)
        center.addObserver(self, selector: #selector(releaseProbe), name: NSWindow.didResignKeyNotification, object: nil)
        center.addObserver(self, selector: #selector(layoutCanvas), name: NSScrollView.didEndLiveMagnifyNotification, object: scroll)
    }

    // MARK: 좌표

    private func imagePoint(_ event: NSEvent) -> CGPoint {
        imagePoint(inView: convert(event.locationInWindow, from: nil))
    }

    private func imagePoint(inView p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - contentOrigin.x) * model.scale + layoutRect.minX,
                y: (p.y - contentOrigin.y) * model.scale + layoutRect.minY)
    }

    private func viewPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - layoutRect.minX) / model.scale + contentOrigin.x,
                y: (p.y - layoutRect.minY) / model.scale + contentOrigin.y)
    }

    /// 확대 배율과 관계없이 화면에서 같은 크기로 보이는 길이(픽셀 좌표)
    func screenLength(_ points: CGFloat) -> CGFloat {
        points * model.scale / (enclosingScrollView?.magnification ?? 1)
    }

    // MARK: 그리기

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.clip(to: bounds)
        ctx.translateBy(x: contentOrigin.x, y: contentOrigin.y)
        ctx.scaleBy(x: 1 / model.scale, y: 1 / model.scale)
        ctx.translateBy(x: -layoutRect.minX, y: -layoutRect.minY)
        model.renderer.draw(model.state, in: ctx, hiding: editingID)
        if editingID == nil { drawSelection(ctx) }
        drawRegion(ctx, model.visibleRect)
        drawProbe(ctx)
        drawGuides(ctx)
        if let marquee = gesture?.marquee {
            ctx.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor)
            ctx.fill(marquee)
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(screenLength(1))
            ctx.stroke(marquee)
        }
        ctx.restoreGState()
    }

    private func drawSelection(_ ctx: CGContext) {
        ctx.setLineWidth(screenLength(1.5))
        ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
        let r = screenLength(4.5), showsBox = UserDefaults.standard.bool(forKey: Self.selectionBoxKey)
        for a in model.selectedAll {
            let handles = visibleHandles(of: a, in: self)
            // 손잡이가 없으면 무엇이 선택되었는지 알 수 없으므로 상자를 그린다.
            if showsBox || handles.isEmpty {
                let pad = screenLength(3)
                ctx.stroke(a.paintBounds(scale: model.scale).insetBy(dx: -pad, dy: -pad))
            }
            for h in handles {
                let box = CGRect(x: h.position.x - r, y: h.position.y - r, width: r * 2, height: r * 2)
                ctx.setFillColor(.white)
                ctx.fillEllipse(in: box)
                ctx.strokeEllipse(in: box)
            }
        }
    }

    private func drawRegion(_ ctx: CGContext, _ area: CGRect) {
        guard let region = model.region else { return }
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
        ctx.addRect(area)
        ctx.addRect(region)
        ctx.fillPath(using: .evenOdd)
        ctx.setStrokeColor(.white)
        ctx.setLineWidth(screenLength(1))
        ctx.stroke(region)
        let r = screenLength(3.5)
        ctx.setFillColor(.white)
        for x in [region.minX, region.midX, region.maxX] {
            for y in [region.minY, region.midY, region.maxY] where (x, y) != (region.midX, region.midY) {
                if x == region.midX, region.width < screenLength(40) { continue }
                if y == region.midY, region.height < screenLength(40) { continue }
                ctx.fill(CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
        }
        let k = model.style.usesPixels ? 1 : model.scale
        func number(_ v: CGFloat) -> String { String(format: v / k == (v / k).rounded() ? "%.0f" : "%.1f", v / k) }
        drawLabel("\(number(region.width)) × \(number(region.height))", below: CGPoint(x: region.midX, y: region.maxY + screenLength(6)), ctx)
    }

    private func drawLabel(_ string: String, below p: CGPoint, swatch: InkColor? = nil, _ ctx: CGContext) {
        let text = NSAttributedString(string: string, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: screenLength(11), weight: .medium), .foregroundColor: NSColor.white,
        ])
        let size = text.size(), pad = screenLength(5), side = swatch == nil ? 0 : size.height
        let box = CGRect(x: p.x - size.width / 2 - pad - side / 2, y: p.y, width: size.width + pad * 2 + side, height: size.height + pad)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.75).cgColor)
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: pad, cornerHeight: pad, transform: nil))
        ctx.fillPath()
        if let swatch {
            ctx.setFillColor(swatch.nsColor.cgColor)
            ctx.fill(CGRect(x: box.minX + pad * 0.7, y: box.minY + pad * 0.7, width: side * 0.8, height: box.height - pad * 1.4))
        }
        text.draw(at: CGPoint(x: box.minX + pad + side, y: box.minY + pad / 2))
    }

    /// 지금 붙어 있는 정렬선 (테스트용)
    var currentGuides: [SnapGuide]? { gesture?.guides }

    /// 끄는 동안 붙은 정렬선을 작업 영역 끝까지 긋는다.
    private func drawGuides(_ ctx: CGContext) {
        guard let guides = gesture?.guides, !guides.isEmpty else { return }
        let area = model.displayRect
        for g in guides {
            let line = g.vertical ? [CGPoint(x: g.position, y: area.minY), CGPoint(x: g.position, y: area.maxY)]
                                  : [CGPoint(x: area.minX, y: g.position), CGPoint(x: area.maxX, y: g.position)]
            // 어떤 배경에서도 보이게 반투명 흰 테두리를 먼저 깐다. 테두리는 분홍, 가운데는 청록이다.
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.6).cgColor)
            ctx.setLineWidth(screenLength(3.5))
            ctx.strokeLineSegments(between: line)
            ctx.setStrokeColor((g.isCenter ? NSColor.systemTeal : NSColor.systemPink).cgColor)
            ctx.setLineWidth(screenLength(1.5))
            // 스크린샷 속 내용물의 경계에 붙으면 점선
            ctx.setLineDash(phase: 0, lengths: g.isContent ? [screenLength(5), screenLength(3)] : [])
            ctx.strokeLineSegments(between: line)
            ctx.setLineDash(phase: 0, lengths: [])
        }
    }

    // MARK: 자와 가이드

    /// 지금 마우스 위치에 보여 줄 것. 자 도구를 쓰는 중이면 키를 누르지 않아도 보인다.
    private var probe: Probe? {
        guard gesture == nil, editingID == nil else { return nil }
        if let held { return held.probe }
        return model.tool == .draw(.ruler) && model.selection.isEmpty ? .ruler(model.rulerAxis) : nil
    }

    private func drawProbe(_ ctx: CGContext) {
        guard let probe, let hover else { return }
        model.renderer.drawPreview(model.preview(probe, at: hover), for: model.state, in: ctx)
        if case .ruler = probe, let color = model.inspector?.color(at: hover) {
            drawLabel(model.colorFormat.string(color), below: CGPoint(x: hover.x + screenLength(60), y: hover.y + screenLength(18)), swatch: color, ctx)
        }
    }

    @objc private func releaseProbe() {
        guard held != nil else { return }
        held = nil
        needsDisplay = true
    }

    override func keyUp(with event: NSEvent) {
        if held?.code == event.keyCode { releaseProbe() } else { super.keyUp(with: event) }
    }

    override func flagsChanged(with event: NSEvent) {
        if case .guide = held?.probe, !event.modifierFlags.contains(.option) { releaseProbe() }
        // ⌘ 를 누르고 있으면 다른 키를 떼도 keyUp 이 오지 않을 수 있다.
        if event.modifierFlags.contains(.command) { releaseProbe() }
        if let hover { cursor(at: hover, flags: event.modifierFlags).nsCursor.set() }
        super.flagsChanged(with: event)
    }

    override func resignFirstResponder() -> Bool {
        releaseProbe()
        return super.resignFirstResponder()
    }

    // MARK: 마우스 모양

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }

    override func mouseMoved(with event: NSEvent) {
        hover = imagePoint(event)
        updateCursor()
        if probe != nil { needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        hover = nil
        if probe != nil { needsDisplay = true }
    }

    override func cursorUpdate(with event: NSEvent) { updateCursor() }

    /// 마우스가 움직이지 않아도 도구, 선택, 확대, 보조 키가 바뀌면 다시 정한다.
    private func updateCursor() {
        // 글자 입력창 위에서는 입력창이 모양을 정한다.
        guard let hover, window?.isKeyWindow == true, textEditor?.frame.contains(viewPoint(hover)) != true else { return }
        cursor(at: hover).nsCursor.set()
    }

    func cursor(at p: CGPoint, flags: NSEvent.ModifierFlags = NSEvent.modifierFlags) -> CursorShape {
        if let gesture { return gesture.cursor ?? lastCursor }
        guard held == nil, editingID == nil else { return held == nil ? .arrow : .crosshair }
        let pointer = Pointer(point: p, shift: flags.contains(.shift), command: flags.contains(.command), option: flags.contains(.option))
        lastCursor = CursorShape(pressTarget(at: pointer, in: self), tool: model.tool) { [model] id in
            model.state[id].map { a in let r = a.bounds(scale: model.scale); return CGPoint(x: r.midX, y: r.midY) }
        }
        return lastCursor
    }

    // MARK: 마우스

    override func mouseDown(with event: NSEvent) {
        if editingID != nil {
            // 편집 중 바깥을 누르면 입력만 끝낸다.
            commitText()
            return
        }
        window?.makeFirstResponder(self)
        if let held {
            model.stamp(held.probe, at: imagePoint(event))
            return
        }
        gesture = startGesture(pointer(event), in: self)
        hover = imagePoint(event)
        updateCursor()
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        hover = imagePoint(event)
        gesture?.drag(to: pointer(event))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        gesture?.end()
        gesture = nil
        updateCursor()
        needsDisplay = true
        // 드래그 동안 미뤄 둔 영역 변경을 반영한다.
        DispatchQueue.main.async { MainActor.assumeIsolated { self.modelChanged() } }
    }

    private func pointer(_ event: NSEvent) -> Pointer {
        Pointer(point: imagePoint(event), shift: event.modifierFlags.contains(.shift),
                command: event.modifierFlags.contains(.command),
                option: event.modifierFlags.contains(.option), control: event.modifierFlags.contains(.control),
                clicks: event.clickCount)
    }

    // MARK: 키보드

    override func keyDown(with event: NSEvent) {
        // 자를 켠 채 누르고 있으면 같은 키가 되풀이해서 온다.
        if held?.code == event.keyCode { return }
        // 사용자가 정한 단축키 중 메뉴에 넣지 않은 것(⌘·⌃ 없는 조합)은 여기서 받는다.
        if gesture == nil, let shortcut = Shortcut(event: event), !shortcut.isMenuKey, let command = ShortcutStore.shared.command(for: shortcut) {
            // 캔버스에서부터 응답 체인을 따라가고, 앱이 처리하는 명령(스냅 켜고 끄기)은 앱에 보낸다.
            if !tryToPerform(command.action, with: self) { NSApp.sendAction(command.action, to: nil, from: self) }
            return
        }
        let flags = event.modifierFlags
        guard !flags.contains(.control), gesture == nil,
              let command = KeyMap.command(for: event.keyCode, KeyContext(
                  shift: flags.contains(.shift), option: flags.contains(.option), command: flags.contains(.command),
                  hasRegion: model.region != nil, hasSelection: !model.selection.isEmpty, selected: model.selected?.kind))
        else { return super.keyDown(with: event) }
        if case .hold(let probe) = command {
            held = (event.keyCode, probe)
            if hover == nil, let window { hover = imagePoint(inView: convert(window.mouseLocationOutsideOfEventStream, from: nil)) }
            updateCursor()
            needsDisplay = true
        } else {
            perform(command)
        }
    }

    private func perform(_ command: KeyCommand) {
        switch command {
        case .cancel:
            if held != nil { releaseProbe() }
            else if model.region != nil { model.region = nil }
            else if !model.selection.isEmpty { model.selection = [] }
            else { model.tool = .select }
        case .crop: cropToRegion()
        case .fit: fitToContent()
        case .unfit: if !model.unfitRegion() { NSSound.beep() }
        case .delete: model.deleteSelection()
        case .move(let dx, let dy): model.moveSelection(dx: dx * model.scale, dy: dy * model.scale)
        case .resize(let step): model.setSize(model.style.size + step)
        case .color(let color): model.setColor(color)
        case .number(let digit): model.typeNumber(digit)
        case .dim(let dim): model.setSpotlightDim(dim)
        case .toggleOpacity: model.toggleOpacity()
        case .toggleBackdrop: model.toggleBackdrop()
        case .moveRegion(let dx, let dy): if let r = model.region { model.moveRegion(r, dx: dx, dy: dy) }
        case .resizeRegion(let dx, let dy):
            if let r = model.region { model.setRegion(CGRect(x: r.minX, y: r.minY, width: max(r.width + dx, 4), height: max(r.height + dy, 4))) }
        case .growRegion(let d): if let r = model.region, min(r.width, r.height) + d * 2 >= 4 { model.setRegion(r.insetBy(dx: -d, dy: -d)) }
        case .copyAverageColor: copyAverageColor()
        case .copyColor: copyColor(hover.flatMap { model.inspector?.color(at: $0) })
        case .copyTextColor: copyColor(hover.flatMap { model.inspector?.textColor(near: $0) })
        case .hold: break // keyDown 이 처리한다.
        case .choose(.draw(let kind)) where kind.isCover && canConvert: model.convertSelection(toCover: kind)
        case .choose(let tool): choose(tool)
        }
    }

    /// 선택 도구에서 가리기를 골라 둔 상태면 가리기 키는 도구가 아니라 종류를 바꾼다.
    /// 그리기 도구를 쓰는 중에는 방금 그린 것이 선택되어 있어도 다음에 그릴 도구를 고르려는 것으로 본다.
    private var canConvert: Bool {
        model.tool == .select && !model.selection.isEmpty && model.selectedAll.allSatisfy(\.kind.isCover)
    }

    /// 속성 막대에서 가리기 종류를 바꾼다. 다음에 그릴 종류도 함께 바뀐다.
    func chooseCover(_ kind: Annotation.Kind) {
        commitText()
        model.convertSelection(toCover: kind)
        if case .draw(let current) = model.tool, current.isCover { model.tool = .draw(kind) }
        window?.makeFirstResponder(self)
    }

    /// 영역이 있으면 가리는 도구는 바꾸는 대신 영역에 바로 적용한다.
    func choose(_ tool: Tool) {
        commitText()
        if model.region != nil, case .draw(let kind) = tool, kind.isCover {
            model.cover(with: kind)
        } else {
            model.selection = []
            model.tool = tool
        }
        window?.makeFirstResponder(self)
    }

    func copyAverageColor() {
        copyColor(model.region.flatMap { model.inspector?.average(in: $0) })
        window?.makeFirstResponder(self)
    }

    /// 색을 글로 복사한다. 이미지를 내보낸 것이 아니므로 저장하지 않은 편집은 그대로 남아 있는 것으로 본다.
    private func copyColor(_ color: InkColor?) {
        guard let color else { return NSSound.beep() }
        let text = model.colorFormat.string(color)
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        model.show("\(text) 복사됨")
    }

    func cropToRegion() {
        model.cropToRegion()
        window?.makeFirstResponder(self)
    }

    func fitToContent() {
        if !model.fitToContent() { NSSound.beep() }
        window?.makeFirstResponder(self)
    }

    /// 영역 전체 선택. 이어서 A 로 맞추고 ↩ 로 자를 수 있다.
    override func selectAll(_ sender: Any?) {
        commitText()
        model.selectWholeRegion()
    }

    @objc func selectAllAnnotations(_ sender: Any?) {
        commitText()
        model.selectAll()
    }

    /// 워크플로우: 이미지 전체를 영역으로 잡고 안쪽 경계에 맞춘 뒤 자른다.
    @objc func fitAndCropWhole(_ sender: Any?) { _ = runFitAndCrop() }

    /// 워크플로우: 위 동작 뒤에 결과 이미지를 복사한다.
    @objc func fitCropAndCopyWhole(_ sender: Any?) {
        if runFitAndCrop() { copy(nil) }
    }

    /// 맞출 경계를 찾지 못하면 아무것도 하지 않고 false
    private func runFitAndCrop() -> Bool {
        commitText()
        model.selectWholeRegion()
        guard model.fitToContent() else {
            model.region = nil
            NSSound.beep()
            return false
        }
        model.cropToRegion()
        window?.makeFirstResponder(self)
        return true
    }

    @objc func duplicate(_ sender: Any?) {
        commitText()
        guard !model.selection.isEmpty else { return NSSound.beep() }
        let old = model.state
        model.duplicateSelection(dx: 10 * model.scale, dy: 10 * model.scale)
        model.record(since: old)
    }

    // MARK: 텍스트 입력

    func beginText(_ a: Annotation, undoingTo old: EditState) {
        textEditOld = old
        editingID = a.id
        let tv = InlineTextView(frame: .zero)
        tv.delegate = self
        let text = a.text ?? ""
        tv.string = text
        tv.drawsBackground = false
        tv.isRichText = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.size = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        tv.isHorizontallyResizable = true
        tv.onCopyAll = { [weak self] in self?.copy(nil) }
        textEditor = tv
        addSubview(tv)
        styleTextEditor()
        window?.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        needsDisplay = true
    }

    /// 편집 중에 색이나 크기를 바꾸면 바로 반영한다.
    private func styleTextEditor() {
        guard let tv = textEditor, let editingID, let a = model.state[editingID] else { return }
        let font = a.style.font(scale: 1)
        if tv.font != font { tv.font = font }
        if tv.textColor != a.style.color.nsColor { tv.textColor = a.style.color.nsColor }
        tv.insertionPointColor = a.style.color.nsColor
        layoutTextEditor()
    }

    private func layoutTextEditor() {
        guard let tv = textEditor, let editingID, let a = model.state[editingID],
              let manager = tv.layoutManager, let container = tv.textContainer else { return }
        manager.ensureLayout(for: container)
        let used = manager.usedRect(for: container).size
        let origin = viewPoint(a.bounds(scale: model.scale).origin)
        tv.frame = NSRect(x: origin.x, y: origin.y,
                          width: used.width + 4, height: max(used.height, a.style.fontSize(scale: 1) * 1.2))
    }

    func textDidChange(_ notification: Notification) { layoutTextEditor() }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(cancelOperation(_:)) else { return false }
        commitText()
        return true
    }

    func commitText() {
        guard let tv = textEditor, let id = editingID else { return }
        let text = tv.string
        // 먼저 비워야 뷰를 떼면서 다시 불려도 안전하다.
        textEditor = nil
        editingID = nil
        tv.removeFromSuperview()
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            model.updateLive { $0.annotations.removeAll { $0.id == id } }
            model.selection = []
        } else {
            model.update(id) {
                if $0.text != text { $0.isClipped = false }
                $0.text = text
            }
        }
        model.record(since: textEditOld)
        window?.makeFirstResponder(self)
        needsDisplay = true
        DispatchQueue.main.async { MainActor.assumeIsolated { self.modelChanged() } }
    }

    // MARK: 메뉴 명령

    @objc func copy(_ sender: Any?) {
        commitText()
        guard let image = model.exportImage(), image.write(to: pasteboard) else { return NSSound.beep() }
        model.markExported()
        copiedChangeCount = pasteboard.changeCount
        onCopy?()
    }

    /// 이 창에서 마지막으로 복사한 클립보드. 자기 결과를 다시 얹지 않게 한다.
    private var copiedChangeCount: Int?

    /// 클립보드 이미지를 화면 가운데에 얹는다. 새 창으로 열려면 메뉴 막대의 "클립보드 이미지 열기"를 쓴다.
    @objc func paste(_ sender: Any?) { pasteImage(beside: false) }

    /// 클립보드 이미지를 작업 영역 오른쪽에 붙인다.
    @objc func pasteBeside(_ sender: Any?) { pasteImage(beside: true) }

    private func pasteImage(beside: Bool) {
        commitText()
        if pasteboard.changeCount == copiedChangeCount { return model.show("이 창에서 복사한 이미지라 붙이지 않았습니다") }
        guard let image = LoadedImage(pasteboard: pasteboard) else { return model.show("클립보드에 이미지가 없습니다") }
        let clip = enclosingScrollView?.contentView.bounds ?? bounds
        model.addImage(image, center: imagePoint(inView: CGPoint(x: clip.midX, y: clip.midY)), beside: beside)
    }

    @objc func rotateClockwise(_ sender: Any?) { rotate(clockwise: true) }
    @objc func rotateCounterclockwise(_ sender: Any?) { rotate(clockwise: false) }

    private func rotate(clockwise: Bool) {
        commitText()
        model.rotate(clockwise: clockwise)
        // 가로세로가 바뀌므로 창에 다시 맞춘다.
        DispatchQueue.main.async { MainActor.assumeIsolated { self.fitToWindow(nil) } }
    }

    @objc func toggleBackdrop(_ sender: Any?) {
        commitText()
        model.toggleBackdrop()
    }

    @objc func rasterize(_ sender: Any?) {
        commitText()
        model.rasterize()
    }

    @objc func undo(_ sender: Any?) {
        if let tv = textEditor { tv.undoManager?.undo() } else if gesture == nil { model.undo() }
    }

    @objc func redo(_ sender: Any?) {
        if let tv = textEditor { tv.undoManager?.redo() } else if gesture == nil { model.redo() }
    }

    @objc func resetCrop(_ sender: Any?) {
        commitText()
        model.resetCrop()
    }

    @objc func zoomIn(_ sender: Any?) { zoom(by: 1.25) }
    @objc func zoomOut(_ sender: Any?) { zoom(by: 0.8) }
    @objc func actualSize(_ sender: Any?) {
        guard let scroll = enclosingScrollView else { return }
        zoom(by: 1 / scroll.magnification)
    }

    /// `p`(뷰 좌표, 없으면 화면 가운데)에 있는 이미지 지점이 화면의 같은 자리에 남도록 확대한다.
    func zoom(by factor: CGFloat, at p: CGPoint? = nil) {
        guard gesture == nil, let scroll = enclosingScrollView else { return }
        let clip = scroll.contentView, old = scroll.magnification
        let p = p ?? CGPoint(x: clip.bounds.midX, y: clip.bounds.midY)
        let anchor = imagePoint(inView: p)
        // 화면에서의 위치는 확대 전 배율로 잰 거리다.
        let onScreen = CGPoint(x: (p.x - clip.bounds.minX) * old, y: (p.y - clip.bounds.minY) * old)
        scroll.magnification = min(max(old * factor, scroll.minMagnification), scroll.maxMagnification)
        layoutCanvas()
        let new = scroll.magnification, q = viewPoint(anchor)
        let target = NSRect(origin: CGPoint(x: q.x - onScreen.x / new, y: q.y - onScreen.y / new), size: clip.bounds.size)
        clip.scroll(to: clip.backingAlignedRect(clip.constrainBoundsRect(target), options: .alignAllEdgesNearest).origin)
        scroll.reflectScrolledClipView(clip)
        updateCursor()
        needsDisplay = true
    }

    // MARK: 파일 끌어 놓기

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let onOpenPasteboard else { return false }
        onOpenPasteboard(sender.draggingPasteboard)
        return true
    }
}

/// 선택한 글자가 없을 때 ⌘C 를 누르면 글자 대신 이미지 전체를 복사한다.
final class InlineTextView: NSTextView {
    var onCopyAll: (() -> Void)?

    override func copy(_ sender: Any?) {
        if selectedRange().length == 0 { onCopyAll?() } else { super.copy(sender) }
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        item.action == #selector(copy(_:)) || super.validateUserInterfaceItem(item)
    }
}
