import AppKit
import InkoverCore
import ImageIO
import XCTest
@testable import Inkover
@testable import InkoverCore

@MainActor
final class InkoverTests: XCTestCase {
    /// 왼쪽은 검정, 오른쪽은 흰색에 글자가 있는 2배율 이미지
    private func sample(width: Int = 1200, height: Int = 800, scale: CGFloat = 2) -> LoadedImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.displayP3)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        for row in 0..<(height / 80) {
            NSAttributedString(string: "\(row) password=hunter2 안녕하세요 sample text 1234567890",
                               attributes: [.font: NSFont.systemFont(ofSize: 36)])
                .draw(at: CGPoint(x: 30, y: height - 70 - row * 80))
        }
        NSGraphicsContext.current = nil
        return LoadedImage(image: ctx.makeImage()!, scale: scale)
    }

    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> NSColor {
        var b = [UInt8](repeating: 0, count: 4)
        CGContext(data: &b, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            .draw(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1))!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let c = b.map { CGFloat($0) / 255 }
        return NSColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: c[3])
    }

    private func editor(_ image: LoadedImage? = nil, snapping: Bool = false) -> EditorWindowController {
        _ = NSApplication.shared
        // 대부분의 테스트는 픽셀 단위로 위치를 확인하므로 스냅을 끈다.
        UserDefaults.standard.set(snapping, forKey: Snapper.enabledKey)
        addTeardownBlock {
            UserDefaults.standard.removeObject(forKey: Snapper.enabledKey)
            UserDefaults.standard.removeObject(forKey: Snapper.contentKey)
        }
        let editor = EditorWindowController(image: image ?? sample(), title: "test")
        let board = NSPasteboard(name: .init("inkover-test-\(UUID().uuidString)"))
        editor.canvas.pasteboard = board
        addTeardownBlock { @MainActor in board.releaseGlobally() }
        return editor
    }

    /// 이미지 포인트 좌표로 실제 마우스 이벤트를 보낸다.
    private func mouse(_ e: EditorWindowController, _ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat,
                       flags: NSEvent.ModifierFlags = [], clicks: Int = 1) {
        send(e, type, at: windowPoint(e, x, y), flags: flags, clicks: clicks)
    }

    /// 작업 영역 왼쪽 위를 기준으로 한 포인트 좌표를 창 좌표로 바꾼다.
    private func windowPoint(_ e: EditorWindowController, _ x: CGFloat, _ y: CGFloat) -> NSPoint {
        e.canvas.convert(NSPoint(x: x + e.canvas.contentOrigin.x, y: y + e.canvas.contentOrigin.y), to: nil)
    }

    private func send(_ e: EditorWindowController, _ type: NSEvent.EventType, at p: NSPoint,
                      flags: NSEvent.ModifierFlags = [], clicks: Int = 1) {
        let event = NSEvent.mouseEvent(with: type, location: p, modifierFlags: flags, timestamp: 0,
                                       windowNumber: e.window!.windowNumber, context: nil, eventNumber: 0,
                                       clickCount: clicks, pressure: 1)!
        switch type {
        case .leftMouseDown: e.canvas.mouseDown(with: event)
        case .leftMouseDragged: e.canvas.mouseDragged(with: event)
        default: e.canvas.mouseUp(with: event)
        }
    }

    private func drag(_ e: EditorWindowController, _ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat,
                      flags: NSEvent.ModifierFlags = []) {
        mouse(e, .leftMouseDown, x1, y1, flags: flags)
        mouse(e, .leftMouseDragged, x2, y2, flags: flags)
        mouse(e, .leftMouseUp, x2, y2, flags: flags)
    }

    private func key(_ e: EditorWindowController, _ code: UInt16, _ chars: String = "", flags: NSEvent.ModifierFlags = []) {
        e.window!.firstResponder!.keyDown(with: keyEvent(e, .keyDown, code, chars, flags))
    }

    private func keyEvent(_ e: EditorWindowController, _ type: NSEvent.EventType, _ code: UInt16, _ chars: String = "",
                          _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: e.window!.windowNumber,
            context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
    }

    private func hover(_ e: EditorWindowController, _ x: CGFloat, _ y: CGFloat) {
        e.canvas.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: windowPoint(e, x, y), modifierFlags: [], timestamp: 0,
                                                     windowNumber: e.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
    }

    /// 앞서 예약된 화면 갱신이 모두 끝날 때까지 기다린다.
    private func settle() {
        for _ in 0..<2 {
            var isDone = false
            DispatchQueue.main.async { isDone = true }
            let limit = Date().addingTimeInterval(5)
            while !isDone, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        }
    }

    /// 원본이 바뀌면 블러·배경색·검사 결과도 새 원본에서 만들어야 한다.
    func testCachesBelongToTheirBase() throws {
        let first = sample().image, renderer = Renderer(base: first, scale: 2)
        let second = try XCTUnwrap(Renderer(base: framed().image, scale: 1).export(EditState()))
        var state = EditState()
        state.annotations = [Annotation(.blur, Span(CGRect(x: 250, y: 250, width: 100, height: 100))),
                             Annotation(.redact, Span(CGRect(x: 700, y: 0, width: 10, height: 10)))]
        state.crop = CGRect(x: 0, y: 0, width: 590, height: 590)
        let before = try XCTUnwrap(renderer.export(state))
        _ = renderer.inspector(for: state)
        state.base = renderer.add(second)
        let after = try XCTUnwrap(renderer.export(state))
        XCTAssertGreaterThan(pixel(after, 300, 300).blueComponent, 0.99, "새 원본의 흰 부분을 블러했다")
        XCTAssertGreaterThan(pixel(after, 300, 300).redComponent, 0.99)
        XCTAssertLessThan(pixel(after, 580, 580).redComponent, 0.01)
        let color = try XCTUnwrap(renderer.inspector(for: state)?.color(at: CGPoint(x: 580, y: 10)))
        XCTAssertEqual(color.red + color.green, 0, accuracy: 0.01)
        state.base = nil
        XCTAssertEqual(pixel(try XCTUnwrap(renderer.export(state)), 300, 300), pixel(before, 300, 300))
    }

    func testCopyKeepsPixelsAndRetinaScale() throws {
        let e = editor()
        drag(e, 50, 50, 200, 150)
        e.canvas.copy(nil)
        let out = try XCTUnwrap(LoadedImage(pasteboard: e.canvas.pasteboard))
        XCTAssertEqual(out.image.width, 1200)
        XCTAssertEqual(out.image.height, 800)
        XCTAssertEqual(out.scale, 2)
        XCTAssertFalse(e.model.hasUnexportedEdits)
    }

    func testUneditedPixelsAreUnchanged() throws {
        let source = sample()
        let out = try XCTUnwrap(Renderer(base: source.image, scale: 2).export(EditState()))
        for (x, y) in [(35, 40), (100, 50), (400, 130), (1199, 799), (0, 0)] {
            XCTAssertEqual(pixel(out, x, y), pixel(source.image, x, y))
        }
    }

    func testDrawUndoRedoDelete() {
        let e = editor()
        drag(e, 50, 50, 200, 150)
        XCTAssertEqual(e.model.state.annotations.first?.span?.start, CGPoint(x: 100, y: 100))
        XCTAssertEqual(e.model.state.annotations.first?.span?.end, CGPoint(x: 400, y: 300))
        e.canvas.undo(nil)
        XCTAssertTrue(e.model.state.annotations.isEmpty)
        e.canvas.redo(nil)
        XCTAssertEqual(e.model.state.annotations.count, 1)
        e.model.selection = [e.model.state.annotations[0].id]
        key(e, 51)
        XCTAssertTrue(e.model.state.annotations.isEmpty)
        e.canvas.undo(nil)
        XCTAssertEqual(e.model.state.annotations.count, 1)
    }

    func testClickWithoutDragLeavesNothing() {
        let e = editor()
        drag(e, 50, 50, 50, 50)
        XCTAssertTrue(e.model.state.annotations.isEmpty)
        XCTAssertFalse(e.model.canUndo)
    }

    func testToolKeysWorkWithKoreanInput() {
        let e = editor()
        key(e, 15, "ㄱ")
        XCTAssertEqual(e.model.tool, .draw(.rectangle))
        key(e, 7, "ㅌ")
        XCTAssertEqual(e.model.tool, .draw(.redact))
        XCTAssertEqual(Set(Tool.allCases.map(\.key.code)).count, Tool.allCases.count)
    }

    func testMoveAndResize() {
        let e = editor()
        key(e, 15)
        drag(e, 50, 50, 150, 120)
        drag(e, 150, 120, 200, 180) // 방금 그린 것의 끝점 손잡이
        XCTAssertEqual(e.model.state.annotations.count, 1)
        XCTAssertEqual(e.model.state.annotations[0].span?.rect, CGRect(x: 100, y: 100, width: 300, height: 260))
        key(e, 9)
        drag(e, 85, 50, 95, 60) // 윗변을 잡아 옮기기
        XCTAssertEqual(e.model.state.annotations[0].span?.rect, CGRect(x: 120, y: 120, width: 300, height: 260))
    }

    func testShiftMakesSquareAndStraightLine() {
        let e = editor()
        key(e, 15)
        drag(e, 50, 50, 150, 90, flags: .shift)
        let r = e.model.state.annotations[0].span!.rect
        XCTAssertEqual(r.width, r.height)
        key(e, 37)
        drag(e, 250, 50, 350, 60, flags: .shift)
        XCTAssertEqual(e.model.state.annotations[1].span!.end.y, 100, accuracy: 0.001)
    }

    func testTextEditing() {
        let e = editor()
        key(e, 17)
        mouse(e, .leftMouseDown, 100, 100)
        let tv = e.window!.firstResponder as? NSTextView
        XCTAssertNotNil(tv)
        // 입력 중의 a, r 은 도구를 바꾸지 않고 글자로 들어가야 한다.
        tv?.insertText("ar 한글", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(e.model.tool, .draw(.text))
        tv?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        XCTAssertEqual(e.model.state.annotations.map(\.text), ["ar 한글"])
        XCTAssertTrue(e.window!.firstResponder === e.canvas)
        e.canvas.undo(nil)
        XCTAssertTrue(e.model.state.annotations.isEmpty)

        mouse(e, .leftMouseDown, 100, 100)
        e.canvas.commitText()
        XCTAssertTrue(e.model.state.annotations.isEmpty, "빈 글자는 남지 않는다")
    }

    func testCopyWhileTypingIncludesText() {
        let e = editor()
        key(e, 17)
        mouse(e, .leftMouseDown, 100, 100)
        let tv = e.window!.firstResponder as! NSTextView
        tv.insertText("메모", replacementRange: NSRange(location: NSNotFound, length: 0))
        tv.copy(nil)
        XCTAssertEqual(e.model.state.annotations.map(\.text), ["메모"])
        XCTAssertNotNil(LoadedImage(pasteboard: e.canvas.pasteboard))
    }

    func testNumbersIncrease() {
        let e = editor()
        key(e, 8)
        for x in [50, 100, 150] as [CGFloat] { drag(e, x, 50, x, 50) }
        XCTAssertEqual(e.model.state.annotations.map(\.number), [1, 2, 3])
    }

    func testCropAndUndo() throws {
        let e = editor()
        key(e, 9)
        drag(e, 100, 50, 300, 200)
        key(e, 36)
        var out = try XCTUnwrap(e.model.exportImage())
        XCTAssertEqual([out.image.width, out.image.height], [400, 300])
        settle()
        // 자른 뒤에 그린 위치도 원본 좌표와 맞아야 한다.
        key(e, 7)
        drag(e, 10, 10, 50, 50)
        XCTAssertEqual(e.model.state.annotations[0].span!.start, CGPoint(x: 220, y: 120))
        e.canvas.undo(nil)
        e.canvas.undo(nil)
        out = try XCTUnwrap(e.model.exportImage())
        XCTAssertEqual(out.image.width, 1200)
    }

    func testRedactIsFullyOpaque() throws {
        var state = EditState()
        state.annotations = [Annotation(.redact, Span(CGPoint(x: 20.4, y: 20.6), CGPoint(x: 500.3, y: 90.2)), style: Style(color: .black))]
        let out = try XCTUnwrap(Renderer(base: sample().image, scale: 2).export(state))
        let first = pixel(out, 20, 20)
        for y in 20..<91 { for x in stride(from: 20, to: 501, by: 5) { XCTAssertEqual(pixel(out, x, y), first) } }
    }

    func testHighlightIsVisibleOnDarkAndLight() throws {
        for (background, scale) in [(NSColor(srgbRed: 0.1, green: 0.1, blue: 0.12, alpha: 1), 2.0), (.white, 1.0)] {
            let ctx = CGContext(data: nil, width: 600, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(background.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 200))
            var state = EditState()
            state.annotations = [Annotation(.highlight, Span(CGPoint(x: 100, y: 50), CGPoint(x: 500, y: 150)), style: Style(color: .yellow))]
            let out = try XCTUnwrap(Renderer(base: ctx.makeImage()!, scale: scale).export(state))
            let a = pixel(out, 10, 10), b = pixel(out, 300, 100)
            let difference = abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent) + abs(a.blueComponent - b.blueComponent)
            XCTAssertGreaterThan(difference, 0.3)
        }
    }

    func testPixelateAndBlurChangeOnlyTheirArea() throws {
        let base = sample()
        for kind in [Annotation.Kind.pixelate, .blur] {
            var state = EditState()
            state.annotations = [Annotation(kind, Span(CGPoint(x: 20, y: 20), CGPoint(x: 500, y: 90)))]
            let out = try XCTUnwrap(Renderer(base: base.image, scale: 2).export(state))
            let a = NSBitmapImageRep(cgImage: base.image), b = NSBitmapImageRep(cgImage: out)
            var inside = 0, outside = 0
            for y in stride(from: 0, to: 200, by: 3) {
                for x in stride(from: 0, to: 700, by: 3) where a.colorAt(x: x, y: y) != b.colorAt(x: x, y: y) {
                    if (20..<500).contains(x), (20..<90).contains(y) { inside += 1 } else { outside += 1 }
                }
            }
            XCTAssertGreaterThan(inside, 500)
            XCTAssertEqual(outside, 0)
        }
    }

    // MARK: 작업 영역 확장

    /// 바깥은 파랑, 가운데 (200,200)-(400,400) 은 흰색인 600x600 이미지
    private func framed(scale: CGFloat = 1) -> LoadedImage {
        let ctx = CGContext(data: nil, width: 600, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 200, y: 200, width: 200, height: 200))
        return LoadedImage(image: ctx.makeImage()!, scale: scale)
    }

    func testCanvasGrowsAndShrinksWithAnnotation() throws {
        let base = sample()
        let renderer = Renderer(base: base.image, scale: 2)
        var state = EditState()
        state.annotations = [Annotation(.redact, Span(CGPoint(x: -100, y: -60), CGPoint(x: 50, y: 20)))]
        XCTAssertEqual(renderer.canvasRect(for: state), CGRect(x: -116, y: -76, width: 1316, height: 876), "넘친 쪽에만 8pt 여백")
        let out = try XCTUnwrap(renderer.export(state))
        XCTAssertEqual([out.width, out.height], [1316, 876])
        for (x, y) in [(60, 40), (100, 50), (405, 133), (1199, 799)] {
            XCTAssertEqual(pixel(out, x + 116, y + 76), pixel(base.image, x, y), "원본 픽셀은 그대로 옮겨져야 한다")
        }
        XCTAssertEqual(pixel(out, 1000, 10), pixel(base.image, 1199, 0), "넓어진 곳은 가장자리 색")
        state.annotations[0].translate(dx: 200, dy: 200)
        XCTAssertEqual(renderer.canvasRect(for: state), renderer.fullRect)
    }

    func testStrokeAndEffectsDoNotGrowCanvas() {
        let renderer = Renderer(base: sample().image, scale: 2)
        var state = EditState()
        state.annotations = [
            Annotation(.rectangle, Span(.zero, CGPoint(x: 1200, y: 800))),
            Annotation(.blur, Span(CGPoint(x: -50, y: -50), CGPoint(x: 100, y: 100))),
            Annotation(.pixelate, Span(CGPoint(x: 1100, y: 700), CGPoint(x: 1300, y: 900))),
        ]
        XCTAssertEqual(renderer.canvasRect(for: state), renderer.fullRect)
    }

    func testExpansionNeverRevealsCroppedContent() throws {
        let renderer = Renderer(base: framed().image, scale: 1)
        var state = EditState()
        state.crop = CGRect(x: 220, y: 220, width: 160, height: 160) // 흰 부분만
        state.annotations = [
            Annotation(.blur, Span(CGPoint(x: 150, y: 150), CGPoint(x: 450, y: 450)), style: Style(size: 4)),
            Annotation(.redact, Span(CGPoint(x: 100, y: 100), CGPoint(x: 110, y: 110)), style: Style(color: .white)),
            Annotation(.redact, Span(CGPoint(x: 490, y: 490), CGPoint(x: 500, y: 500)), style: Style(color: .white)),
        ]
        let out = try XCTUnwrap(renderer.export(state))
        XCTAssertEqual([out.width, out.height], [416, 416])
        for y in stride(from: 0, to: 400, by: 7) {
            for x in stride(from: 0, to: 400, by: 7) { XCTAssertGreaterThan(pixel(out, x, y).redComponent, 0.99) }
        }
    }

    func testCropWinsOverAnnotationsItCuts() {
        let e = editor(framed())
        key(e, 15)
        drag(e, 50, 50, 300, 300)
        key(e, 9)
        drag(e, 100, 100, 400, 400)
        key(e, 36)
        XCTAssertEqual(e.model.visibleRect, CGRect(x: 100, y: 100, width: 300, height: 300))
        e.canvas.resetCrop(nil)
        XCTAssertEqual(e.model.visibleRect, e.model.renderer.fullRect)
    }

    func testPointerStaysPutWhileCanvasGrows() {
        let e = editor()
        let from = windowPoint(e, 50, 50), to = windowPoint(e, -30, -20)
        send(e, .leftMouseDown, at: from)
        for _ in 0..<4 {
            send(e, .leftMouseDragged, at: to)
            settle()
        }
        send(e, .leftMouseUp, at: to)
        XCTAssertEqual(e.model.state.annotations[0].span!.end, CGPoint(x: -60, y: -40))
        settle()
        XCTAssertLessThan(e.model.visibleRect.minX, -59)
        // 넓어진 뒤에도 화면 위치와 이미지 좌표가 맞아야 한다.
        key(e, 7)
        let origin = e.model.visibleRect.origin
        drag(e, 0, 0, 20, 20)
        XCTAssertEqual(e.model.state.annotations[1].span!.start, origin)
    }

    /// 이미지 가운데가 화면 가운데에서 떨어진 거리(포인트)
    private func offsetFromCenter(_ e: EditorWindowController) -> CGPoint {
        let clip = e.canvas.enclosingScrollView!.contentView, r = e.model.visibleRect, o = e.canvas.contentOrigin
        return CGPoint(x: o.x + r.width / e.model.scale / 2 - clip.bounds.midX, y: o.y + r.height / e.model.scale / 2 - clip.bounds.midY)
    }

    func testFittingImageCanBePannedAndStaysPut() {
        let e = editor()
        let scroll = e.canvas.enclosingScrollView!, clip = scroll.contentView
        XCTAssertFalse(scroll.usesPredominantAxisScrolling)
        XCTAssertEqual(scroll.magnification, 1)
        XCTAssertEqual(offsetFromCenter(e).x, 0, accuracy: 1)
        XCTAssertEqual(offsetFromCenter(e).y, 0, accuracy: 1)

        clip.scroll(to: clip.constrainBoundsRect(clip.bounds.offsetBy(dx: 120, dy: -70)).origin)
        XCTAssertEqual(offsetFromCenter(e).x, -120, accuracy: 1)
        XCTAssertEqual(offsetFromCenter(e).y, 70, accuracy: 1)
        // 그려서 작업 영역이 넓어져도 이미지는 화면의 그 자리에 있어야 한다.
        let before = e.canvas.convert(e.canvas.contentOrigin, to: nil)
        drag(e, 50, 50, -30, 60)
        settle()
        XCTAssertLessThan(e.model.visibleRect.minX, 0)
        let grown = -e.model.visibleRect.minX / e.model.scale
        let after = e.canvas.convert(CGPoint(x: e.canvas.contentOrigin.x + grown, y: e.canvas.contentOrigin.y), to: nil)
        XCTAssertEqual(after.x, before.x, accuracy: 1)
        XCTAssertEqual(after.y, before.y, accuracy: 1)

        // 끝까지 밀어도 이미지가 조금은 남는다.
        clip.scroll(to: clip.constrainBoundsRect(clip.bounds.offsetBy(dx: 9999, dy: 9999)).origin)
        let image = CGRect(origin: e.canvas.contentOrigin, size: CGSize(width: e.model.visibleRect.width / 2, height: e.model.visibleRect.height / 2))
        XCTAssertGreaterThan(image.intersection(clip.bounds).width, 20)
        e.canvas.fitToWindow(nil)
        XCTAssertEqual(offsetFromCenter(e).x, 0, accuracy: 1)
    }

    /// 큰 스크린샷은 축소된 채로 열린다.
    func testPointerMappingWhenZoomedOut() {
        let e = editor(sample(width: 6000, height: 4000))
        XCTAssertLessThan(e.canvas.enclosingScrollView!.magnification, 1)
        let from = windowPoint(e, 50, 50), to = windowPoint(e, -30, -20)
        send(e, .leftMouseDown, at: from)
        for _ in 0..<4 {
            send(e, .leftMouseDragged, at: to)
            settle()
        }
        send(e, .leftMouseUp, at: to)
        let end = e.model.state.annotations[0].span!.end
        XCTAssertEqual(end.x, -60, accuracy: 0.01)
        XCTAssertEqual(end.y, -40, accuracy: 0.01)
        settle()
        key(e, 7)
        let origin = e.model.visibleRect.origin
        drag(e, 0, 0, 100, 100)
        XCTAssertEqual(e.model.state.annotations[1].span!.start.x, origin.x, accuracy: 0.01)
        XCTAssertEqual(e.model.state.annotations[1].span!.start.y, origin.y, accuracy: 0.01)
    }

    func testCroppedOutAnnotationIsNotClickable() {
        let e = editor(framed())
        key(e, 7)
        drag(e, 80, 80, 95, 95)
        key(e, 9)
        drag(e, 100, 100, 400, 400)
        key(e, 36)
        XCTAssertNil(e.model.hit(CGPoint(x: 90, y: 90)))
    }

    func testFitIgnoresBusyBackground() throws {
        var bytes = [UInt8](repeating: 255, count: 100 * 100 * 4)
        for i in 0..<(100 * 100) { for c in 0..<3 { bytes[i * 4 + c] = UInt8((i * (37 + c * 50) + i / 100 * 91) % 256) } }
        let image = bytes.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 400,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        }
        XCTAssertNil(Renderer(base: image, scale: 1).fit(CGRect(x: 10, y: 10, width: 60, height: 60), state: EditState(), composite: false))
    }

    func testTransparentEdgeStaysTransparent() throws {
        let ctx = CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 20, y: 20, width: 60, height: 60))
        var state = EditState()
        state.annotations = [Annotation(.redact, Span(CGPoint(x: 90, y: 90), CGPoint(x: 150, y: 150)))]
        let out = try XCTUnwrap(Renderer(base: ctx.makeImage()!, scale: 1).export(state))
        XCTAssertEqual(pixel(out, 140, 10).alphaComponent, 0)
    }

    // MARK: 여러 개 선택

    private func threeBoxes() -> EditorWindowController {
        let e = editor()
        key(e, 7)
        for x in [50, 150, 250] as [CGFloat] { drag(e, x, 50, x + 40, 90) }
        key(e, 9)
        return e
    }

    func testMarqueeAndShiftClick() {
        let e = threeBoxes()
        let ids = e.model.state.annotations.map(\.id)
        drag(e, 30, 30, 170, 110, flags: .shift)
        XCTAssertEqual(e.model.selection, [ids[0], ids[1]])
        drag(e, 270, 70, 270, 70, flags: .shift)
        XCTAssertEqual(e.model.selection, Set(ids))
        drag(e, 70, 70, 70, 70, flags: .shift)
        XCTAssertEqual(e.model.selection, [ids[1], ids[2]])
        drag(e, 170, 70, 170, 70)
        XCTAssertEqual(e.model.selection, [ids[1]], "움직이지 않고 누르면 그것만 남는다")
        drag(e, 400, 200, 400, 200)
        XCTAssertTrue(e.model.selection.isEmpty)
    }

    func testGroupEditsAreOneUndoStep() {
        let e = threeBoxes()
        let before = e.model.state
        e.canvas.selectAllAnnotations(nil)
        XCTAssertEqual(e.model.selection.count, 3)
        drag(e, 70, 70, 80, 90)
        XCTAssertEqual(e.model.selection.count, 3)
        XCTAssertEqual(e.model.state.annotations.map(\.span!.start.x), [120, 320, 520])
        XCTAssertEqual(e.model.state.annotations.map(\.span!.start.y), [140, 140, 140])
        e.canvas.undo(nil)
        XCTAssertEqual(e.model.state, before)
        key(e, 21)
        XCTAssertEqual(Set(e.model.state.annotations.map(\.style.color)), [.green])
        e.canvas.undo(nil)
        XCTAssertEqual(e.model.state, before)
        key(e, 51)
        XCTAssertTrue(e.model.state.annotations.isEmpty)
        e.canvas.undo(nil)
        XCTAssertEqual(e.model.state, before)
    }

    func testMarqueeInsideHollowShapeDoesNotSelectIt() {
        let e = editor()
        key(e, 15)
        drag(e, 50, 50, 300, 300)
        key(e, 9)
        drag(e, 100, 100, 200, 200, flags: .shift)
        XCTAssertTrue(e.model.selection.isEmpty)
        drag(e, 30, 100, 60, 200, flags: .shift)
        XCTAssertEqual(e.model.selection.count, 1)
    }

    // MARK: 영역

    func testDraggingEmptySpaceSelectsRegion() {
        let e = threeBoxes()
        drag(e, 70, 70, 70, 70)
        XCTAssertEqual(e.model.selection.count, 1)
        drag(e, 30, 30, 170, 110)
        XCTAssertEqual(e.model.region, CGRect(x: 60, y: 60, width: 280, height: 160))
        XCTAssertTrue(e.model.selection.isEmpty, "영역과 주석은 동시에 선택되지 않는다")
        drag(e, 70, 70, 70, 70)
        XCTAssertNil(e.model.region)
        XCTAssertEqual(e.model.selection.count, 1)
        drag(e, 30, 30, 170, 110)
        key(e, 53)
        XCTAssertNil(e.model.region)
        XCTAssertEqual(e.model.state.annotations.count, 3)
    }

    func testRegionStaysInsideCanvas() {
        let e = editor()
        key(e, 9)
        drag(e, 550, 350, 700, 500)
        XCTAssertEqual(e.model.region, CGRect(x: 1100, y: 700, width: 100, height: 100))
    }

    func testCoveringRegionIsOneUndoStep() {
        for (code, kind) in [(11, .blur), (35, .pixelate), (7, .redact)] as [(UInt16, Annotation.Kind)] {
            let e = editor()
            key(e, 9)
            drag(e, 50, 50, 150, 100)
            key(e, code)
            XCTAssertEqual(e.model.state.annotations.map(\.kind), [kind])
            XCTAssertEqual(e.model.state.annotations[0].span?.rect, CGRect(x: 100, y: 100, width: 200, height: 100))
            XCTAssertNil(e.model.region)
            XCTAssertEqual(e.model.tool, .select)
            e.canvas.undo(nil)
            XCTAssertTrue(e.model.state.annotations.isEmpty)
            XCTAssertFalse(e.model.canUndo)
            key(e, code)
            XCTAssertEqual(e.model.tool, .draw(kind), "영역이 없으면 도구를 고른다")
        }
    }

    func testCommandBorrowsSelectTool() {
        let e = editor()
        drag(e, 50, 50, 150, 100, flags: .command)
        XCTAssertNotNil(e.model.region)
        XCTAssertTrue(e.model.state.annotations.isEmpty)
        XCTAssertEqual(e.model.tool, .draw(.arrow))
        drag(e, 200, 200, 300, 300)
        XCTAssertNil(e.model.region, "그리기를 시작하면 영역은 사라진다")
        XCTAssertEqual(e.model.state.annotations.count, 1)
    }

    func testKeysDependOnRegion() {
        XCTAssertEqual(KeyMap.command(for: 0), .choose(.draw(.arrow)))
        XCTAssertEqual(KeyMap.command(for: 0, KeyContext(hasRegion: true)), .fit)
        XCTAssertNil(KeyMap.command(for: 36))
        XCTAssertEqual(KeyMap.command(for: 36, KeyContext(hasRegion: true)), .crop)
        XCTAssertEqual(KeyMap.command(for: 8), .choose(.draw(.number)))
        // 도구 키가 다른 명령에 가려지지 않아야 한다.
        for tool in Tool.allCases { XCTAssertEqual(KeyMap.command(for: tool.key.code), .choose(tool)) }
    }

    func testRegionMovesAndResizes() {
        let e = threeBoxes()
        drag(e, 30, 30, 230, 130)
        XCTAssertEqual(e.model.region, CGRect(x: 60, y: 60, width: 400, height: 200))
        drag(e, 70, 70, 90, 60) // 안쪽. 주석 위에서 시작해도 영역을 옮긴다
        XCTAssertEqual(e.model.region, CGRect(x: 100, y: 40, width: 400, height: 200))
        XCTAssertEqual(e.model.state.annotations[0].span!.start, CGPoint(x: 100, y: 100))
        drag(e, 250, 60, 300, 90) // 오른쪽 변
        XCTAssertEqual(e.model.region, CGRect(x: 100, y: 40, width: 500, height: 200))
        drag(e, 50, 20, 40, 10) // 왼쪽 위 모서리
        XCTAssertEqual(e.model.region, CGRect(x: 80, y: 20, width: 520, height: 220))
        drag(e, 100, 60, -900, 60)
        XCTAssertEqual(e.model.region, CGRect(x: 0, y: 20, width: 520, height: 220), "밖으로 나가지 않고 크기를 지킨다")
        drag(e, 260, 60, 700, 60)
        XCTAssertEqual(e.model.region, CGRect(x: 0, y: 20, width: 1200, height: 220))
        drag(e, 400, 100, 400, 100)
        XCTAssertNil(e.model.region, "움직이지 않고 누르면 영역이 풀린다")
    }

    func testRegionKeys() {
        let e = editor()
        key(e, 9)
        drag(e, 50, 50, 150, 100)
        key(e, 124); key(e, 125, flags: .shift)
        XCTAssertEqual(e.model.region, CGRect(x: 101, y: 110, width: 200, height: 100))
        key(e, 124, flags: [.command, .shift]); key(e, 126, flags: .command)
        XCTAssertEqual(e.model.region, CGRect(x: 101, y: 110, width: 210, height: 99))
        key(e, 30); key(e, 33, flags: .shift)
        XCTAssertEqual(e.model.region, CGRect(x: 110, y: 119, width: 192, height: 81))
        key(e, 51)
        XCTAssertEqual(e.model.state.annotations.map(\.kind), [.erase])
    }

    // MARK: 지우기와 글자만

    private func maxDeviation(_ image: CGImage, _ r: CGRect, from c: CGFloat = 1) -> CGFloat {
        var worst: CGFloat = 0
        for y in Int(r.minY)..<Int(r.maxY) {
            for x in Int(r.minX)..<Int(r.maxX) {
                let p = pixel(image, x, y)
                worst = max(worst, abs(p.redComponent - c), abs(p.greenComponent - c), abs(p.blueComponent - c))
            }
        }
        return worst
    }

    /// "0 password=hunter2" 줄이 있는 범위
    private let line = CGRect(x: 100, y: 24, width: 300, height: 50)

    func testEraseLeavesNoTrace() throws {
        let renderer = Renderer(base: sample().image, scale: 2)
        XCTAssertGreaterThan(maxDeviation(sample().image, line), 0.9)
        for textOnly in [false, true] {
            var style = Style()
            style.textOnly = textOnly
            var state = EditState()
            state.annotations = [Annotation(.erase, Span(line), style: style)]
            let out = try XCTUnwrap(renderer.export(state))
            // 글자가 걸친 영역의 왼쪽과 오른쪽 변에서 글자색이 번져 들어와도 안 된다.
            XCTAssertLessThanOrEqual(maxDeviation(out, line), 8 / 255 + 0.001, "글자만: \(textOnly)")
            XCTAssertEqual(pixel(out, 60, 50), pixel(sample().image, 60, 50))
        }
    }

    /// 어두운 배경의 밝은 글자와 JPEG 잡음
    func testTextOnlyEraseOnDarkNoisyImage() throws {
        let ctx = CGContext(data: nil, width: 600, height: 120, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.12, green: 0.12, blue: 0.12, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 120))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSAttributedString(string: "token=abc123 비밀", attributes: [.font: NSFont.systemFont(ofSize: 36), .foregroundColor: NSColor.white])
            .draw(at: CGPoint(x: 60, y: 40))
        NSGraphicsContext.current = nil
        let jpeg = try XCTUnwrap(NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .jpeg, properties: [.compressionFactor: 0.6]))
        let image = try XCTUnwrap(NSBitmapImageRep(data: jpeg)?.cgImage)
        let box = CGRect(x: 40, y: 20, width: 500, height: 80)
        XCTAssertGreaterThan(maxDeviation(image, box, from: 0.12), 0.7)
        var style = Style()
        style.textOnly = true
        var state = EditState()
        state.annotations = [Annotation(.erase, Span(box), style: style)]
        let out = try XCTUnwrap(Renderer(base: image, scale: 2).export(state))
        XCTAssertLessThan(maxDeviation(out, box, from: 0.12), 0.08)
    }

    func testEraseContinuesGradient() throws {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let gradient = CGGradient(colorsSpace: space, colors: [CGColor(gray: 0.2, alpha: 1), CGColor(gray: 0.9, alpha: 1)] as CFArray, locations: nil)!
        ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 400, y: 0), options: [])
        let clean = ctx.makeImage()!
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 150, y: 80, width: 60, height: 40))
        for textOnly in [false, true] {
            var style = Style()
            style.textOnly = textOnly
            var state = EditState()
            state.annotations = [Annotation(.erase, Span(CGRect(x: 140, y: 70, width: 80, height: 60)), style: style)]
            let out = try XCTUnwrap(Renderer(base: ctx.makeImage()!, scale: 1).export(state))
            for x in stride(from: 140, to: 220, by: 5) {
                XCTAssertEqual(pixel(out, x, 100).redComponent, pixel(clean, x, 100).redComponent, accuracy: 0.1)
                XCTAssertEqual(pixel(out, x, 100).greenComponent, pixel(clean, x, 100).greenComponent, accuracy: 0.1)
            }
        }
    }

    /// 지운 자리에 블러를 겹쳐도 지운 내용이 되살아나면 안 된다.
    func testLaterEffectsDoNotReviveErasedContent() throws {
        let renderer = Renderer(base: sample().image, scale: 2)
        for kind in [Annotation.Kind.blur, .pixelate, .erase] {
            for textOnly in [false, true] {
                var style = Style()
                style.textOnly = textOnly
                var state = EditState()
                state.annotations = [Annotation(.erase, Span(line.insetBy(dx: -60, dy: -10))), Annotation(kind, Span(line.insetBy(dx: 20, dy: 5)), style: style)]
                let out = try XCTUnwrap(renderer.export(state))
                XCTAssertLessThan(maxDeviation(out, line), 0.02, "\(kind) 글자만: \(textOnly)")
            }
        }
    }

    func testTextOnlyBlurKeepsBackground() throws {
        let image = sample().image
        var style = Style()
        style.textOnly = true
        for kind in [Annotation.Kind.blur, .pixelate] {
            var state = EditState()
            // 글자 줄과 그 오른쪽의 빈 배경을 함께 고른다.
            state.annotations = [Annotation(kind, Span(CGRect(x: 600, y: 20, width: 560, height: 60)), style: style)]
            let out = try XCTUnwrap(Renderer(base: image, scale: 2).export(state))
            XCTAssertEqual(maxDeviation(out, CGRect(x: 1000, y: 20, width: 150, height: 60)), 0)
            var darkest: CGFloat = 1
            for x in 620..<900 { darkest = min(darkest, pixel(out, x, 50).redComponent) }
            XCTAssertGreaterThan(darkest, 0.2, "글자가 또렷하게 남지 않는다")
        }
    }

    // MARK: 재기와 색

    func testRulerMeasuresGap() throws {
        let e = editor(framed(scale: 2))
        key(e, 34)
        hover(e, 150, 150)
        drag(e, 150, 150, 150, 150)
        XCTAssertEqual(e.model.state.annotations.map(\.content), [
            .ruler(Span(CGPoint(x: 200, y: 300.5), CGPoint(x: 400, y: 300.5))),
            .ruler(Span(CGPoint(x: 300.5, y: 200), CGPoint(x: 300.5, y: 400))),
        ])
        e.canvas.undo(nil)
        XCTAssertTrue(e.model.state.annotations.isEmpty, "한 번에 취소된다")
        e.model.rulerAxis = .vertical
        drag(e, 20, 20, 90, 30)
        XCTAssertEqual(e.model.state.annotations.map(\.content), [.ruler(Span(CGPoint(x: 40, y: 40), CGPoint(x: 180, y: 40)))])
        // 끝을 끌어도 기울지 않는다.
        key(e, 9)
        e.model.selectAll()
        drag(e, 90, 20, 120, 60)
        XCTAssertEqual(e.model.state.annotations[0].content, .ruler(Span(CGPoint(x: 40, y: 40), CGPoint(x: 240, y: 40))))
    }

    func testHoldingKeysShowsAndStampsProbe() {
        let e = editor(framed())
        hover(e, 300, 300)
        key(e, 124)
        drag(e, 300, 300, 300, 300)
        e.canvas.keyUp(with: keyEvent(e, .keyUp, 124))
        XCTAssertEqual(e.model.state.annotations.map(\.content), [.ruler(Span(CGPoint(x: 200, y: 300.5), CGPoint(x: 400, y: 300.5)))])
        drag(e, 300, 300, 350, 350)
        XCTAssertEqual(e.model.state.annotations.last?.kind, .arrow, "키를 떼면 원래 도구로 돌아온다")
        key(e, 53)
        key(e, 1, flags: .option)
        drag(e, 100, 100, 100, 100)
        e.canvas.keyUp(with: keyEvent(e, .keyUp, 1))
        XCTAssertEqual(e.model.state.annotations.last?.content, .line(Span(CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 600))))
        XCTAssertEqual(e.model.visibleRect, e.model.renderer.fullRect, "가이드는 작업 영역을 넓히지 않는다")
    }

    func testHeldProbeDoesNotStick() {
        for release in [{ (e: EditorWindowController) in self.key(e, 53) },
                        { e in e.canvas.flagsChanged(with: self.keyEvent(e, .flagsChanged, 55, "", .command)) }] {
            let e = editor(framed())
            hover(e, 300, 300)
            key(e, 124)
            release(e)
            drag(e, 300, 300, 400, 400)
            XCTAssertEqual(e.model.state.annotations.map(\.kind), [.arrow])
        }
    }

    func testSelectingAdoptsOnlyRelevantStyle() {
        let e = editor()
        e.model.setStyle { $0.textOnly = true; $0.color = .blue }
        drag(e, 50, 50, 150, 100)
        key(e, 53)
        e.model.setStyle { $0.textOnly = false; $0.usesPixels = true; $0.color = .red }
        key(e, 9)
        drag(e, 75, 62.5, 75, 62.5)
        XCTAssertEqual(e.model.style.color, .blue)
        XCTAssertFalse(e.model.style.textOnly, "화살표를 골랐다고 다음 블러가 글자만 가리면 안 된다")
        XCTAssertTrue(e.model.style.usesPixels)
    }

    func testCopyingColorKeepsUnsavedWarning() {
        let e = editor(framed())
        drag(e, 450, 450, 550, 550)
        e.canvas.onCopy = { XCTFail("이미지를 복사한 것으로 처리하면 안 된다") }
        key(e, 53)
        hover(e, 100, 100)
        key(e, 48)
        XCTAssertEqual(e.canvas.pasteboard.string(forType: .string), "#0000FF")
        XCTAssertNotNil(e.model.notice)
        XCTAssertTrue(e.model.hasUnexportedEdits)
        key(e, 9)
        drag(e, 100, 250, 300, 350)
        key(e, 8)
        XCTAssertEqual(e.canvas.pasteboard.string(forType: .string), "#8080FF")
        XCTAssertTrue(e.model.hasUnexportedEdits)
    }

    /// 가리거나 잘라낸 곳에서는 원래 색을 읽을 수 없다.
    func testInspectorSeesOnlyVisibleContent() throws {
        let renderer = Renderer(base: framed().image, scale: 1)
        var state = EditState()
        XCTAssertEqual(renderer.inspector(for: state)?.color(at: CGPoint(x: 300, y: 300)), .white)
        state.annotations = [Annotation(.redact, Span(CGRect(x: 250, y: 250, width: 100, height: 100)), style: Style(color: InkColor(red: 1, green: 0, blue: 0)))]
        XCTAssertEqual(renderer.inspector(for: state)?.color(at: CGPoint(x: 300, y: 300)), InkColor(red: 1, green: 0, blue: 0))
        state.annotations = [Annotation(.erase, Span(CGRect(x: 180, y: 180, width: 240, height: 240)))]
        XCTAssertEqual(renderer.inspector(for: state)?.color(at: CGPoint(x: 300, y: 300)), InkColor(red: 0, green: 0, blue: 1))
        state.crop = CGRect(x: 0, y: 0, width: 100, height: 100)
        let cropped = try XCTUnwrap(renderer.inspector(for: state))
        XCTAssertNil(cropped.color(at: CGPoint(x: 300, y: 300)))
        XCTAssertNil(cropped.average(in: CGRect(x: 200, y: 200, width: 50, height: 50)))
        XCTAssertEqual(cropped.gap(at: CGPoint(x: 50, y: 50), vertical: false)?.length, 100)
    }

    func testContrastAndColorFormats() throws {
        let image = Renderer(base: sample().image, scale: 2)
        let contrast = try XCTUnwrap(image.inspector(for: EditState())?.contrast(in: CGRect(x: 30, y: 20, width: 400, height: 60)))
        XCTAssertEqual(contrast.ratio, 21, accuracy: 0.2)
        let gray = InkColor(red: 119 / 255, green: 119 / 255, blue: 119 / 255)
        XCTAssertEqual(gray.contrast(with: .white), 4.48, accuracy: 0.01)
        let red = InkColor(red: 1, green: 0, blue: 0)
        XCTAssertEqual(ColorFormat.allCases.map { $0.string(red) }, ["#FF0000", "FF0000", "rgb(255, 0, 0)", "oklch(62.8% 0.258 29.2)"])
        XCTAssertEqual(ColorFormat.oklch.string(.white), "oklch(100.0% 0.000 0.0)")
    }

    /// Display P3 이미지의 색은 sRGB 로 바꿔 적는다.
    func testColorIsConvertedToSRGB() throws {
        let ctx = CGContext(data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.displayP3)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.2, green: 0.6, blue: 0.4, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        let color = try XCTUnwrap(Renderer(base: ctx.makeImage()!, scale: 1).inspector(for: EditState())?.color(at: CGPoint(x: 5, y: 5)))
        XCTAssertEqual(color.red, 0.2, accuracy: 0.01)
        XCTAssertEqual(color.green, 0.6, accuracy: 0.01)
        XCTAssertEqual(color.blue, 0.4, accuracy: 0.01)
    }

    // MARK: 이미지, 돋보기, 병합

    /// 빨간 100×60 이미지를 클립보드에 넣는다.
    private func putRedImage(_ e: EditorWindowController, scale: CGFloat = 1) {
        let ctx = CGContext(data: nil, width: 100, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 60))
        LoadedImage(image: ctx.makeImage()!, scale: scale).write(to: e.canvas.pasteboard)
    }

    func testPastedImageSitsUnderShapes() throws {
        let e = editor(framed(scale: 2))
        drag(e, 140, 150, 160, 150) // 가운데를 지나는 화살표
        putRedImage(e)
        e.canvas.paste(nil)
        let image = try XCTUnwrap(e.model.selected)
        XCTAssertEqual(image.bounds(scale: 2), CGRect(x: 200, y: 240, width: 200, height: 120), "1배율 이미지는 두 배로 놓인다")
        let out = try XCTUnwrap(e.model.exportImage()).image
        XCTAssertEqual(pixel(out, 220, 260), NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        XCTAssertGreaterThan(pixel(out, 300, 300).redComponent, 0.9)
        XCTAssertLessThan(pixel(out, 300, 300).greenComponent, 0.4, "화살표가 이미지 위에 있다")
        key(e, 23)
        XCTAssertEqual(pixel(try XCTUnwrap(e.model.exportImage()).image, 220, 260).greenComponent, 0.5, accuracy: 0.02, "5 는 반투명")
        // 모서리는 비율을 지킨다.
        drag(e, 200, 180, 250, 180)
        XCTAssertEqual(e.model.selected!.bounds(scale: 2), CGRect(x: 200, y: 240, width: 300, height: 180))
        // 옆에 붙이면 작업 영역이 넓어진다.
        e.canvas.pasteBeside(nil)
        XCTAssertEqual(e.model.selected!.bounds(scale: 2).origin, CGPoint(x: 600, y: 0))
        XCTAssertEqual(e.model.visibleRect.maxX, 600 + 200 + 16)
        XCTAssertFalse(Tool.allCases.contains(.draw(.image)))
        // 원본과 같은 크기면 줄이지 않고 그대로 겹친다.
        LoadedImage(image: framed(scale: 2).image, scale: 2).write(to: e.canvas.pasteboard)
        e.canvas.paste(nil)
        XCTAssertEqual(e.model.selected!.bounds(scale: 2), CGRect(x: 0, y: 0, width: 600, height: 600))
        // 이 창에서 복사한 결과는 다시 얹지 않는다.
        e.canvas.copy(nil)
        let count = e.model.state.annotations.count
        e.canvas.paste(nil)
        XCTAssertEqual(e.model.state.annotations.count, count)
    }

    /// 돋보기는 자르고 가린 결과를 확대한다.
    func testMagnifierNeverRevealsHiddenContent() throws {
        let renderer = Renderer(base: sample().image, scale: 2)
        /// 확대한 원 가운데를 내보낸 그림의 좌표로
        func lensCenter(_ lens: Lens, _ state: EditState) -> CGRect {
            let o = renderer.canvasRect(for: state).origin
            return CGRect(x: lens.target.x - o.x - 50, y: lens.target.y - o.y - 20, width: 100, height: 40)
        }
        // 셋째 줄의 글자를 가리고 그 위를 확대한다.
        let lens = Lens(source: CGPoint(x: 250, y: 290), radius: 40)
        for cover in [Annotation.Kind.redact, .erase, .blur] {
            var state = EditState()
            state.annotations = [Annotation(cover, Span(CGRect(x: 100, y: 240, width: 400, height: 100)), style: Style(color: .white)),
                                 Annotation(.magnifier(lens))]
            let out = try XCTUnwrap(renderer.export(state))
            XCTAssertLessThan(maxDeviation(out, lensCenter(lens, state)), cover == .blur ? 0.35 : 0.02, "\(cover)")
            state.annotations.removeFirst()
            XCTAssertGreaterThan(maxDeviation(try XCTUnwrap(renderer.export(state)), lensCenter(lens, state)), 0.8, "가리지 않으면 글자가 보인다")
        }
        // 잘라낸 곳을 확대하면 비어 있다.
        var state = EditState()
        let cropped = Lens(source: CGPoint(x: 150, y: 450), radius: 40)
        state.crop = CGRect(x: 300, y: 0, width: 900, height: 800)
        state.annotations = [Annotation(.magnifier(cropped))]
        XCTAssertLessThan(maxDeviation(try XCTUnwrap(renderer.export(state)), lensCenter(cropped, state)), 0.02)
    }

    func testMagnifierHandles() {
        let e = editor()
        key(e, 46)
        drag(e, 100, 200, 120, 200)
        guard case .magnifier(let lens) = e.model.selected?.content else { return XCTFail() }
        XCTAssertEqual(lens.radius, 40)
        XCTAssertEqual(lens.zoom, 2)
        let zoomHandle = lens.target + CGPoint(x: lens.targetRadius, y: 0)
        drag(e, zoomHandle.x / 2, zoomHandle.y / 2, zoomHandle.x / 2 + 20, zoomHandle.y / 2)
        guard case .magnifier(let wider) = e.model.selected?.content else { return XCTFail() }
        XCTAssertEqual(wider.zoom, 3)
        drag(e, wider.target.x / 2, wider.target.y / 2, wider.target.x / 2 - 30, wider.target.y / 2)
        guard case .magnifier(let moved) = e.model.selected?.content else { return XCTFail() }
        XCTAssertEqual(moved.target.x, wider.target.x - 60)
        XCTAssertEqual(moved.source, wider.source)
    }

    func testRasterizeAndUndo() throws {
        let e = editor()
        key(e, 11); drag(e, 20, 20, 200, 60)
        key(e, 0); drag(e, 100, 100, 700, 300)
        let before = try XCTUnwrap(e.model.exportImage()).image
        e.canvas.rasterize(nil)
        XCTAssertTrue(e.model.state.annotations.isEmpty)
        let merged = try XCTUnwrap(e.model.exportImage()).image
        XCTAssertEqual([merged.width, merged.height], [before.width, before.height])
        XCTAssertEqual(maxDeviation(merged, CGRect(x: 0, y: 0, width: 1, height: 1), from: pixel(before, 0, 0).redComponent), 0)
        for (x, y) in [(100, 100), (1190, 590), (60, 70)] { XCTAssertEqual(pixel(merged, x, y), pixel(before, x, y)) }
        // 병합한 뒤의 블러는 화살표까지 흐린다.
        key(e, 9); drag(e, 300, 150, 400, 250); key(e, 11)
        // 화살표는 (200,200)에서 (1400,600)으로 가므로 x 700 에서 y 367 쯤을 지난다.
        XCTAssertNotEqual(pixel(try XCTUnwrap(e.model.exportImage()).image, 700, 367), pixel(before, 700, 367))
        e.canvas.undo(nil)
        e.canvas.undo(nil)
        let restored = try XCTUnwrap(e.model.exportImage()).image
        for (x, y) in [(100, 100), (1190, 590), (60, 70), (700, 367)] { XCTAssertEqual(pixel(restored, x, y), pixel(before, x, y)) }
        XCTAssertEqual(e.model.state.annotations.count, 2)
    }

    // MARK: 회전, 크기, 배경

    /// 여러 종류의 주석이 있는 상태
    private func richState() -> EditState {
        var state = EditState()
        state.crop = CGRect(x: 40, y: 30, width: 1000, height: 700)
        state.annotations = [
            Annotation(.arrow(Span(CGPoint(x: 100, y: 100), CGPoint(x: 600, y: 300)), bend: 0.3)),
            Annotation(.blur, Span(CGRect(x: 200, y: 20, width: 300, height: 100))),
            Annotation(.rectangle, Span(CGRect(x: 700, y: 400, width: 200, height: 150))),
            Annotation(.text("가로 글자", at: CGPoint(x: 120, y: 500))),
            Annotation(.number(3, at: CGPoint(x: 900, y: 150), tail: Annotation.Tail(tip: CGPoint(x: 1.5, y: 0)))),
            Annotation(.ruler, Span(CGPoint(x: 300, y: 650), CGPoint(x: 500, y: 650))),
            Annotation(.freehand([CGPoint(x: 50, y: 600), CGPoint(x: 90, y: 640), CGPoint(x: 130, y: 610)])),
        ]
        return state
    }

    func testFourTurnsRestoreEverything() throws {
        let renderer = Renderer(base: sample().image, scale: 2)
        let original = richState()
        var state = original
        for _ in 0..<4 { state.rotate(clockwise: true, size: renderer.imageSize(for: state), scale: 2) }
        XCTAssertEqual(state.turns, 0)
        let before = try XCTUnwrap(renderer.export(original)), after = try XCTUnwrap(renderer.export(state))
        XCTAssertEqual([after.width, after.height], [before.width, before.height])
        for (x, y) in [(100, 100), (400, 300), (700, 520), (150, 480), (880, 130)] { XCTAssertEqual(pixel(after, x, y), pixel(before, x, y)) }
        state.rotate(clockwise: true, size: renderer.imageSize(for: state), scale: 2)
        state.rotate(clockwise: false, size: renderer.imageSize(for: state), scale: 2)
        XCTAssertEqual(state.crop, original.crop)
        for (a, b) in zip(state.annotations, original.annotations) {
            let x = a.bounds(scale: 2), y = b.bounds(scale: 2)
            XCTAssertEqual(x.minX, y.minX, accuracy: 1e-9, "\(a.kind)")
            XCTAssertEqual(x.minY, y.minY, accuracy: 1e-9, "\(a.kind)")
            XCTAssertEqual(x.size, y.size)
        }
    }

    /// 돌린 결과는 결과를 돌린 것과 같다. 글자와 번호만 똑바로 선다.
    func testRotatedExportMatchesRotatedImage() throws {
        let renderer = Renderer(base: sample().image, scale: 2)
        var state = richState()
        state.annotations.removeAll { $0.kind == .text || $0.kind == .number || $0.kind == .ruler }
        // 왼쪽과 오른쪽이 다른 이미지를 얹어 방향을 확인한다.
        let overlay = CGContext(data: nil, width: 120, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        overlay.setFillColor(CGColor(srgbRed: 0, green: 0.8, blue: 0, alpha: 1))
        overlay.fill(CGRect(x: 0, y: 0, width: 120, height: 60))
        overlay.setFillColor(CGColor(srgbRed: 0.9, green: 0, blue: 0.9, alpha: 1))
        overlay.fill(CGRect(x: 0, y: 30, width: 40, height: 30)) // 왼쪽 위 (CoreGraphics 는 아래가 원점)
        state.annotations.append(Annotation(.image(renderer.add(overlay.makeImage()!), frame: CGRect(x: 600, y: 120, width: 240, height: 120), opacity: 1, turns: 0)))
        let before = try XCTUnwrap(renderer.export(state))
        for clockwise in [true, false] {
            var rotated = state
            rotated.rotate(clockwise: clockwise, size: renderer.imageSize(for: rotated), scale: 2)
            let after = try XCTUnwrap(renderer.export(rotated))
            XCTAssertEqual([after.width, after.height], [before.height, before.width])
            let a = NSBitmapImageRep(cgImage: before), b = NSBitmapImageRep(cgImage: after)
            var differing = 0
            for y in stride(from: 0, to: before.height, by: 2) {
                for x in stride(from: 0, to: before.width, by: 2) {
                    // 시계 방향: (x, y) 는 (높이 - 1 - y, x) 로, 반시계 방향: (y, 너비 - 1 - x) 로 간다.
                    let p = clockwise ? (before.height - 1 - y, x) : (y, before.width - 1 - x)
                    let c = a.colorAt(x: x, y: y)!, d = b.colorAt(x: p.0, y: p.1)!
                    let m = max(abs(c.redComponent - d.redComponent), abs(c.greenComponent - d.greenComponent), abs(c.blueComponent - d.blueComponent))
                    if m > 0.25 { differing += 1 }
                }
            }
            // 휜 화살표와 원의 가장자리는 돌리면 안티에일리어싱이 조금 달라지므로 눈에 띄는 차이만 센다.
            XCTAssertEqual(differing, 0, "시계 방향: \(clockwise)")
        }
        // 글자는 똑바로 서 있다.
        var text = EditState()
        text.annotations = [Annotation(.text("가로", at: CGPoint(x: 100, y: 100)))]
        let width = text.annotations[0].bounds(scale: 2).width
        text.rotate(clockwise: true, size: renderer.imageSize(for: text), scale: 2)
        XCTAssertEqual(text.annotations[0].bounds(scale: 2).width, width, accuracy: 0.001)
    }

    func testRotateIsOneUndoStepAndRefits() throws {
        let e = editor()
        drag(e, 50, 50, 200, 100)
        e.canvas.rotateClockwise(nil)
        XCTAssertEqual(e.model.visibleRect.size, CGSize(width: 800, height: 1200))
        settle()
        XCTAssertEqual(e.model.state.annotations[0].span, Span(CGPoint(x: 700, y: 100), CGPoint(x: 600, y: 400)))
        e.canvas.undo(nil)
        XCTAssertEqual(e.model.visibleRect.size, CGSize(width: 1200, height: 800))
        XCTAssertEqual(e.model.state.annotations[0].span, Span(CGPoint(x: 100, y: 100), CGPoint(x: 400, y: 200)))
    }

    func testOutputScale() throws {
        let e = editor()
        drag(e, 50, 50, 200, 100)
        e.model.setOutputScale(0.5)
        let out = try XCTUnwrap(e.model.exportImage())
        XCTAssertEqual([out.image.width, out.image.height], [600, 400])
        XCTAssertEqual(out.scale, 2, "DPI 는 그대로라 보이는 크기도 절반이다")
        XCTAssertEqual(e.model.outputSize, CGSize(width: 600, height: 400))
        XCTAssertTrue(e.model.hasUnexportedEdits)
        e.canvas.undo(nil)
        XCTAssertEqual(try XCTUnwrap(e.model.exportImage()).image.width, 1200)
    }

    func testBackdrop() throws {
        let e = editor(framed(scale: 2))
        key(e, 40)
        settle()
        let backdrop = try XCTUnwrap(e.model.state.backdrop)
        let pad = Int(backdrop.padding * 2)
        let out = try XCTUnwrap(e.model.exportImage()).image
        XCTAssertEqual([out.width, out.height], [600 + pad * 2, 600 + pad * 2])
        let corner = pixel(out, 2, 2), expected = Backdrop.fills[0].colors[0]
        XCTAssertEqual(corner.redComponent, expected.red, accuracy: 0.05)
        XCTAssertEqual(pixel(out, pad + 1, pad + 1).alphaComponent, 1)
        XCTAssertNotEqual(pixel(out, pad + 1, pad + 1), NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1), "모서리가 둥글게 깎인다")
        XCTAssertEqual(pixel(out, pad + 300, pad + 300), pixel(framed().image, 300, 300))
        // 배경을 켜도 마우스 좌표는 이미지 기준이다.
        // 테스트의 좌표는 화면에 보이는 범위(배경 포함)의 왼쪽 위가 기준이다.
        key(e, 7)
        let p = backdrop.padding
        drag(e, 50 + p, 50 + p, 100 + p, 100 + p)
        XCTAssertEqual(e.model.state.annotations[0].span, Span(CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 200)))
        // 병합해도 배경은 합치지 않는다.
        e.canvas.rasterize(nil)
        XCTAssertEqual(e.model.visibleRect.size, CGSize(width: 600, height: 600))
        XCTAssertNotNil(e.model.state.backdrop)
        key(e, 40)
        XCTAssertNil(e.model.state.backdrop)
        e.canvas.undo(nil)
        XCTAssertEqual(e.model.state.backdrop, backdrop)
    }

    // MARK: 손그림, 스냅

    func testSketchIsStableAndReshuffles() throws {
        let renderer = Renderer(base: framed().image, scale: 2)
        var style = Style(color: .red)
        style.isSketchy = true
        var state = EditState()
        state.annotations = [Annotation(.rectangle, Span(CGRect(x: 100, y: 100, width: 300, height: 200)), style: style)]
        let first = try XCTUnwrap(renderer.export(state)), again = try XCTUnwrap(renderer.export(state))
        func data(_ image: CGImage) -> Data { NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])! }
        XCTAssertEqual(data(first), data(again), "같은 씨앗이면 같은 모양")
        state.annotations[0].seed &+= 1
        XCTAssertNotEqual(data(try XCTUnwrap(renderer.export(state))), data(first))
        state.annotations[0].style.isSketchy = false
        XCTAssertNotEqual(data(try XCTUnwrap(renderer.export(state))), data(first))
        XCTAssertNotEqual(state.annotations[0].duplicated().seed, state.annotations[0].seed)
    }

    func testSketchyKoreanIsNotSerif() throws {
        var style = Style()
        style.isSketchy = true
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "손", attributes: [.font: style.font(scale: 1)]))
        let run = try XCTUnwrap((CTLineGetGlyphRuns(line) as? [CTRun])?.first)
        let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
        XCTAssertNotEqual(CTFontCopyPostScriptName(font) as String, "AppleMyungjo")
    }

    func testMovingSnapsToOtherAnnotations() {
        let e = editor(framed(), snapping: true)
        key(e, 15)
        drag(e, 100, 100, 200, 150)
        drag(e, 300, 300, 360, 340)
        key(e, 9)
        // 두 번째 상자의 왼쪽 변(300)을 첫 상자의 오른쪽 변(200) 가까이로
        drag(e, 330, 300, 234, 250)
        XCTAssertEqual(e.model.state.annotations[1].span?.rect.minX, 200, "4pt 차이는 붙는다")
        XCTAssertEqual(e.model.state.annotations[1].span?.rect.minY, 250, "세로로는 붙을 곳이 없다")
        // 손잡이를 피해 아래 변을 잡는다.
        drag(e, 215, 290, 235, 290)
        XCTAssertEqual(e.model.state.annotations[1].span?.rect.minX, 220, "멀면 붙지 않는다")
        // 끄면 붙지 않는다.
        UserDefaults.standard.set(false, forKey: Snapper.enabledKey)
        drag(e, 235, 290, 217, 290)
        XCTAssertEqual(e.model.state.annotations[1].span?.rect.minX, 202)
    }

    func testDrawingSnapsStartAndEnd() throws {
        let e = editor(framed(), snapping: true)
        key(e, 15)
        drag(e, 100, 100, 200, 150)
        // 새 사각형의 시작을 첫 상자의 오른쪽 아래 모서리 근처에서, 끝을 이미지 가운데 근처에서
        // 선택한 상자의 손잡이를 잡지 않도록 선택을 푼다.
        key(e, 53)
        let canvas = e.canvas
        mouse(e, .leftMouseDown, 204, 153)
        mouse(e, .leftMouseDragged, 297, 304)
        let guides = try XCTUnwrap(canvas.currentGuides)
        XCTAssertEqual(Set(guides.map(\.isCenter)), [true], "이미지 가운데는 가운데 선")
        mouse(e, .leftMouseUp, 297, 304)
        XCTAssertEqual(e.model.state.annotations[1].span, Span(CGPoint(x: 200, y: 150), CGPoint(x: 300, y: 300)))
        // 화살표의 시작과 끝도 붙는다. 대상: 첫 상자의 왼쪽 변(100), 이미지 아래 끝(600), 첫 상자의 오른쪽 아래(200, 150)
        key(e, 53)
        key(e, 0)
        drag(e, 103, 597, 198, 146)
        XCTAssertEqual(e.model.state.annotations[2].span, Span(CGPoint(x: 100, y: 600), CGPoint(x: 200, y: 150)))
        // 손잡이로 끝을 옮길 때도 붙는다. 이미지 가운데(300)와 둘째 상자의 아래(300)
        drag(e, 200, 150, 303, 297)
        XCTAssertEqual(e.model.state.annotations[2].span?.end, CGPoint(x: 300, y: 300))
        // ⇧ 로 각도를 맞추는 중에는 붙이지 않는다.
        drag(e, 300, 300, 103, 450, flags: .shift)
        let end = try XCTUnwrap(e.model.state.annotations[2].span?.end)
        XCTAssertEqual(end.x, 100, accuracy: 0.5, "세로선")
        XCTAssertNotEqual(end.y, 450, "세로 끝은 마우스와 다르게 각도를 따라 정해진다")
    }

    func testSnapshotGuides() throws {
        guard let dir = ProcessInfo.processInfo.environment["INKOVER_SNAPSHOT"] else { throw XCTSkip() }
        let e = editor(framed(scale: 2), snapping: true)
        key(e, 15)
        drag(e, 40, 40, 100, 80)
        key(e, 53)
        // 가운데(150)와 첫 상자의 오른쪽 변(100)에 붙인 채 멈춘다.
        mouse(e, .leftMouseDown, 152, 60)
        mouse(e, .leftMouseDragged, 102, 148)
        settle()
        let view = e.window!.contentView!
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent("guides.png"))
        mouse(e, .leftMouseUp, 102, 148)
    }

    func testControlTurnsSnappingOffWhileDragging() {
        let e = editor(framed(), snapping: true)
        key(e, 15)
        drag(e, 100, 100, 200, 150)
        key(e, 53)
        drag(e, 204, 153, 297, 304, flags: .control)
        XCTAssertEqual(e.model.state.annotations[1].span, Span(CGPoint(x: 204, y: 153), CGPoint(x: 297, y: 304)))
        key(e, 9)
        drag(e, 250, 153, 250, 156, flags: .control) // 위 변을 잡아 3pt 옮긴다
        XCTAssertEqual(e.model.state.annotations[1].span?.rect.minY, 156)
        drag(e, 250, 156, 250, 152)
        XCTAssertEqual(e.model.state.annotations[1].span?.rect.minY, 150, "⌃ 를 떼면 다시 붙는다")
    }

    /// 연한 회색 바탕에 흰 카드가 있는 화면
    private func cardScreen() -> LoadedImage {
        let ctx = CGContext(data: nil, width: 800, height: 500, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.94, green: 0.94, blue: 0.95, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 800, height: 500))
        ctx.setFillColor(.white)
        // 왼쪽 위 원점으로 (300, 120) 에서 300×200
        ctx.addPath(CGPath(roundedRect: CGRect(x: 300, y: 180, width: 300, height: 200), cornerWidth: 10, cornerHeight: 10, transform: nil))
        ctx.fillPath()
        ctx.setFillColor(CGColor(gray: 0.15, alpha: 1))
        for i in 0..<12 { ctx.fill(CGRect(x: 330 + i * 18, y: 320, width: 12, height: 14)) }
        return LoadedImage(image: ctx.makeImage()!, scale: 1)
    }

    func testSnapsToContentEdges() throws {
        let e = editor(cardScreen(), snapping: true)
        key(e, 15)
        // 카드 왼쪽 변(300) 근처에서 시작해 카드 위 변(120) 근처까지
        mouse(e, .leftMouseDown, 296, 260)
        mouse(e, .leftMouseDragged, 420, 123)
        let guides = try XCTUnwrap(e.canvas.currentGuides)
        XCTAssertTrue(guides.contains { $0.isContent && !$0.vertical && $0.position == 120 }, "\(guides)")
        mouse(e, .leftMouseUp, 420, 123)
        XCTAssertEqual(e.model.state.annotations[0].span, Span(CGPoint(x: 300, y: 260), CGPoint(x: 420, y: 120)))
        // 경우마다 새 창에서 카드 오른쪽 변(600)으로 시험한다. 앞서 그린 주석에 붙지 않게 한다.
        func startX(from x: CGFloat, y: CGFloat, content: Bool = true) -> CGFloat? {
            let f = editor(cardScreen(), snapping: true)
            UserDefaults.standard.set(content, forKey: Snapper.contentKey)
            key(f, 15)
            drag(f, x, y, x + 60, y + 40)
            return f.model.state.annotations.first?.span?.start.x
        }
        XCTAssertEqual(startX(from: 596, y: 200), 600)
        XCTAssertEqual(startX(from: 596, y: 450), 596, "카드가 걸쳐 있지 않은 높이에서는 붙지 않는다")
        XCTAssertEqual(startX(from: 596, y: 200, content: false), 596, "내용물 경계만 끌 수 있다")
    }

    func testUnfitAndSideClick() throws {
        // 카드는 왼쪽 위 원점으로 (300, 120) 에서 300×200
        let card = CGRect(x: 300, y: 120, width: 300, height: 200)
        let e = editor(cardScreen())
        key(e, 9)
        drag(e, 250, 80, 680, 400)
        let rough = try XCTUnwrap(e.model.region)
        key(e, 0)
        XCTAssertEqual(e.model.region, card)
        key(e, 0, flags: .shift)
        XCTAssertEqual(e.model.region, rough, "⇧A 는 맞추기 전으로")
        key(e, 0, flags: .shift)
        XCTAssertEqual(e.model.region, rough, "더 돌아갈 곳이 없으면 그대로")
        // 위·왼쪽·오른쪽은 카드에 맞고 아래만 남은 영역에서 아래 변을 누르면 아래 변만 맞는다.
        e.model.setRegion(CGRect(x: 300, y: 120, width: 300, height: 260))
        drag(e, 450, 380, 450, 380)
        XCTAssertEqual(e.model.region, card)
        drag(e, 450, 320, 450, 320, flags: .option)
        XCTAssertEqual(e.model.region, CGRect(x: 300, y: 120, width: 300, height: 260), "⌥ 와 함께 누르면 되돌린다")
    }

    func testSnapshotContentSnap() throws {
        guard let dir = ProcessInfo.processInfo.environment["INKOVER_SNAPSHOT"] else { throw XCTSkip() }
        let e = editor(cardScreen(), snapping: true)
        key(e, 15)
        drag(e, 120, 60, 260, 140)
        key(e, 53)
        // 카드 왼쪽 위 모서리에 화살표 끝을 붙이는 중
        key(e, 0)
        mouse(e, .leftMouseDown, 200, 250)
        mouse(e, .leftMouseDragged, 303, 123)
        settle()
        let view = e.window!.contentView!
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent("content-snap.png"))
        mouse(e, .leftMouseUp, 303, 123)
    }

    func testRegionCreationSnaps() {
        let e = editor(framed(), snapping: true)
        key(e, 15)
        drag(e, 100, 100, 200, 150)
        key(e, 9)
        key(e, 53)
        // 이미지 왼쪽 위(0, 0) 근처에서 첫 상자의 오른쪽 아래(200, 150) 근처까지
        drag(e, 4, 3, 197, 153)
        XCTAssertEqual(e.model.region, CGRect(x: 0, y: 0, width: 200, height: 150))
    }

    func testResizeAndRegionSnap() {
        let e = editor(framed(), snapping: true)
        key(e, 15)
        drag(e, 100, 100, 200, 150)
        drag(e, 300, 300, 360, 340)
        // 오른쪽 아래 손잡이를 이미지 가운데(300) 근처로
        drag(e, 360, 340, 355, 296)
        XCTAssertEqual(e.model.state.annotations[1].span?.rect.maxY, 300)
        key(e, 9)
        key(e, 53)
        drag(e, 20, 20, 80, 80)
        drag(e, 50, 50, 167, 50) // 영역을 옮겨 오른쪽 변을 첫 상자의 오른쪽 변(200) 근처로
        XCTAssertEqual(e.model.region?.maxX, 200)
    }

    // MARK: 최근 작업, GIF

    private func temporaryStore(limit: Int = 5) -> SessionStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("inkover-test-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return SessionStore(directory: dir, limit: limit)
    }

    func testEveryAnnotationSurvivesSaving() throws {
        var state = richState()
        var style = Style(color: InkColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 0.4), size: 2.5)
        style.fill = .translucent; style.isDashed = true; style.textOnly = true; style.usesPixels = true; style.isSketchy = true
        state.annotations += [
            Annotation(.spotlight, Span(CGRect(x: 1, y: 2, width: 3, height: 4)), style: style),
            Annotation(.magnifier(Lens(source: CGPoint(x: 5, y: 6), radius: 7, zoom: 3))),
            Annotation(.image(UUID(), frame: CGRect(x: 1, y: 1, width: 9, height: 9), opacity: 0.5, turns: 3)),
            Annotation(.number(9, at: .zero, tail: Annotation.Tail(tip: CGPoint(x: 4, y: 1), stretchesPin: true))),
            Annotation(.erase, Span(.zero, CGPoint(x: 9, y: 9))), Annotation(.pixelate, Span(.zero, CGPoint(x: 9, y: 9))),
            Annotation(.redact, Span(.zero, CGPoint(x: 9, y: 9))), Annotation(.highlight, Span(.zero, CGPoint(x: 9, y: 9))),
            Annotation(.line, Span(.zero, CGPoint(x: 9, y: 9))), Annotation(.ellipse, Span(.zero, CGPoint(x: 9, y: 9))),
        ]
        state.turns = 3; state.base = UUID(); state.outputScale = 0.5; state.spotlightDim = 7; state.backdrop = Backdrop()
        let decoded = try JSONDecoder().decode(EditState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded, state)
        XCTAssertEqual(Set(Annotation.Kind.allCases).subtracting(state.annotations.map(\.kind)), [], "모든 종류를 시험한다")
    }

    func testRecentWorkReopensEditable() throws {
        let store = temporaryStore()
        RecentWork.store = store
        XCTAssertFalse(RecentWork.isEnabled, "기본으로 꺼져 있다")
        UserDefaults.standard.set(true, forKey: RecentWork.enabledKey)
        addTeardownBlock { RecentWork.store = .standard; UserDefaults.standard.removeObject(forKey: RecentWork.enabledKey) }
        let e = editor()
        key(e, 11); drag(e, 20, 20, 200, 60)
        putRedImage(e); e.canvas.paste(nil)
        e.canvas.rasterize(nil)
        key(e, 0)
        drag(e, 100, 300, 300, 350)
        let before = try XCTUnwrap(e.model.exportImage()).image
        RecentWork.save(e)
        RecentWork.save(e)
        XCTAssertEqual(store.entries().count, 1, "한 번만 저장한다")
        let restored = try XCTUnwrap(store.load(store.entries()[0]))
        XCTAssertEqual(restored.title, "test")
        let r = EditorWindowController(image: restored.image, title: restored.title, restoring: restored)
        XCTAssertFalse(r.model.hasUnexportedEdits, "다시 연 것은 닫을 때 묻지 않는다")
        let after = try XCTUnwrap(r.model.exportImage()).image
        XCTAssertEqual([after.width, after.height], [before.width, before.height])
        for (x, y) in [(50, 50), (300, 700), (600, 400), (240, 620)] { XCTAssertEqual(pixel(after, x, y), pixel(before, x, y)) }
        // 계속 고칠 수 있고, 병합 전으로 되돌리지는 못한다 (실행 취소 기록은 저장하지 않는다).
        XCTAssertEqual(r.model.state.annotations.count, 1)
        XCTAssertFalse(r.model.canUndo)
        // 다시 열고 그대로 닫으면 저장하지 않고, 고쳐서 닫으면 원래 항목을 바꾼다.
        RecentWork.save(r)
        XCTAssertEqual(store.entries().count, 1)
        let r2 = EditorWindowController(image: restored.image, title: restored.title, restoring: restored)
        r2.model.edit { $0.annotations.removeAll() }
        RecentWork.save(r2)
        XCTAssertEqual(store.entries().count, 1)
        XCTAssertEqual(store.load(store.entries()[0])?.state.annotations.count, 0)
        // 아무것도 고치지 않은 창은 저장하지 않는다.
        RecentWork.save(editor())
        XCTAssertEqual(store.entries().count, 1)
    }

    func testRecentWorkKeepsOnlyNewestAndCanBeTurnedOff() throws {
        let store = temporaryStore(limit: 3)
        let renderer = Renderer(base: framed().image, scale: 1)
        // 형식이 바뀌어 읽을 수 없게 된 저장분
        let broken = store.directory.appendingPathComponent("broken")
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: broken.appendingPathComponent("session.json"))
        for i in 0..<5 { try store.save(renderer, state: EditState(), title: "\(i)", date: Date(timeIntervalSince1970: Double(i))) }
        XCTAssertEqual(store.entries().map(\.title), ["4", "3", "2"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: broken.path), "읽을 수 없는 저장분도 지운다")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.directory.path).count, 3)
        XCTAssertNotNil(NSImage(contentsOf: store.entries()[0].thumbnail))
        RecentWork.store = store
        addTeardownBlock { RecentWork.store = .standard; UserDefaults.standard.removeObject(forKey: RecentWork.enabledKey) }
        RecentWork.setEnabled(false)
        XCTAssertEqual(store.entries().count, 0, "끄면 지운다")
        let e = editor()
        drag(e, 10, 10, 100, 100)
        RecentWork.save(e)
        XCTAssertEqual(store.entries().count, 0)
    }

    func testBeforeAfterGIF() throws {
        let e = editor(framed(scale: 2))
        XCTAssertNil(e.model.renderer.beforeAfterGIF(e.model.state))
        putRedImage(e); e.canvas.paste(nil); key(e, 23)
        let data = try XCTUnwrap(e.model.renderer.beforeAfterGIF(e.model.state))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        XCTAssertEqual(CGImageSourceGetCount(source), 2)
        let first = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)), second = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 1, nil))
        XCTAssertEqual([first.width, first.height], [600, 600])
        XCTAssertEqual([second.width, second.height], [600, 600])
        XCTAssertGreaterThan(pixel(first, 300, 300).greenComponent, 0.9, "얹기 전")
        XCTAssertLessThan(pixel(second, 300, 300).greenComponent, 0.1, "얹은 뒤는 반투명이어도 불투명하게")
    }

    // MARK: 모양과 합성 순서

    func testSizeIsContinuous() {
        XCTAssertEqual((0...4).map { Style(size: CGFloat($0)).lineWidth(scale: 1) }, [2, 3, 4, 7, 11])
        XCTAssertEqual(Style(size: 2.5).lineWidth(scale: 2), 11)
        XCTAssertEqual(Style(size: 9).lineWidth(scale: 1), 11)
        let e = editor()
        e.model.setSize(-3)
        XCTAssertEqual(e.model.style.size, 0)
    }

    func testTextOnColorIsReadable() {
        XCTAssertEqual(InkColor.presets.filter { $0.color.contrasting == .black }.map(\.color), [.yellow, .white])
    }

    /// 나중에 추가한 블러도 다른 주석 아래에 놓인다.
    func testPixelEffectsStayBelowShapes() throws {
        let renderer = Renderer(base: sample().image, scale: 2)
        let span = Span(CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 200))
        let box = Annotation(.redact, span, style: Style(color: .black))
        for kind in [Annotation.Kind.blur, .pixelate] {
            var state = EditState()
            state.annotations = [box, Annotation(kind, span)]
            let out = try XCTUnwrap(renderer.export(state))
            for x in stride(from: 100, to: 300, by: 20) { XCTAssertLessThan(pixel(out, x, 150).redComponent, 0.15) }
        }
    }

    func testRedactIgnoresTransparency() throws {
        var state = EditState()
        state.annotations = [Annotation(.redact, Span(CGPoint(x: 20, y: 20), CGPoint(x: 500, y: 90)),
                                        style: Style(color: InkColor(red: 0, green: 0, blue: 0, alpha: 0.2)))]
        let out = try XCTUnwrap(Renderer(base: sample().image, scale: 2).export(state))
        for x in stride(from: 20, to: 500, by: 5) { XCTAssertEqual(pixel(out, x, 50).redComponent, 0, accuracy: 0.001) }
    }

    // MARK: 주석 도구

    func testFreehandFollowsMouseAndDots() throws {
        let e = editor()
        key(e, 2)
        mouse(e, .leftMouseDown, 100, 100)
        for (x, y) in [(110, 120), (110, 120), (140, 90), (180, 130)] as [(CGFloat, CGFloat)] { mouse(e, .leftMouseDragged, x, y) }
        mouse(e, .leftMouseUp, 180, 130)
        XCTAssertEqual(e.model.state.annotations[0].content, .freehand([CGPoint(x: 200, y: 200), CGPoint(x: 220, y: 240),
                                                                      CGPoint(x: 280, y: 180), CGPoint(x: 360, y: 260)]))
        XCTAssertTrue(e.model.selection.isEmpty)
        drag(e, 400, 50, 400, 50)
        XCTAssertEqual(e.model.state.annotations.count, 2)
        let out = try XCTUnwrap(e.model.exportImage()).image
        XCTAssertGreaterThan(pixel(out, 800, 100).redComponent, 0.8)
        XCTAssertLessThan(pixel(out, 800, 100).greenComponent, 0.4)
        XCTAssertNotNil(e.model.hit(CGPoint(x: 250, y: 210)))
        XCTAssertNil(e.model.hit(CGPoint(x: 340, y: 150)))
        e.canvas.undo(nil)
        e.canvas.undo(nil)
        XCTAssertFalse(e.model.canUndo)
    }

    func testSpotlightsDimOnceOutside() throws {
        let renderer = Renderer(base: framed().image, scale: 1)
        var state = EditState()
        state.annotations = [Annotation(.spotlight, Span(CGRect(x: 210, y: 210, width: 60, height: 60))),
                             Annotation(.spotlight, Span(CGRect(x: 250, y: 250, width: 60, height: 60)))]
        for dim in [1, 5, 9] {
            state.spotlightDim = dim
            let out = try XCTUnwrap(renderer.export(state))
            for (x, y) in [(220, 220), (260, 260), (300, 300)] { XCTAssertEqual(pixel(out, x, y).redComponent, 1, accuracy: 0.01) }
            XCTAssertEqual(pixel(out, 380, 380).redComponent, 1 - CGFloat(dim) / 10, accuracy: 0.01)
        }
        // 다른 주석은 어두워지지 않고, 스포트라이트는 작업 영역을 넓히지 않는다.
        state.annotations.insert(Annotation(.redact, Span(CGRect(x: 350, y: 350, width: 40, height: 40)), style: Style(color: .white)), at: 0)
        state.annotations.append(Annotation(.spotlight, Span(CGRect(x: -50, y: -50, width: 80, height: 80))))
        XCTAssertEqual(renderer.canvasRect(for: state), renderer.fullRect)
        XCTAssertEqual(pixel(try XCTUnwrap(renderer.export(state)), 370, 370).redComponent, 1, accuracy: 0.01)
    }

    func testCroppedOutSpotlightDoesNotDim() throws {
        let renderer = Renderer(base: framed().image, scale: 1)
        var state = EditState()
        state.crop = CGRect(x: 220, y: 220, width: 100, height: 100)
        state.annotations = [Annotation(.spotlight, Span(CGRect(x: 20, y: 20, width: 60, height: 60)))]
        XCTAssertEqual(pixel(try XCTUnwrap(renderer.export(state)), 50, 50).redComponent, 1, accuracy: 0.001)
    }

    func testDigitsChangeSelectedObjectFirst() {
        let e = editor()
        key(e, 8)
        drag(e, 50, 50, 50, 50)
        key(e, 18); key(e, 19) // 1 은 이미 1 이지만 이어 치면 12
        XCTAssertEqual(e.model.state.annotations[0].number, 12)
        e.canvas.undo(nil)
        XCTAssertEqual(e.model.state.annotations.map(\.number), [1], "번호 추가까지 취소되면 안 된다")
        e.canvas.redo(nil)
        drag(e, 100, 50, 100, 50)
        XCTAssertEqual(e.model.state.annotations[1].number, 13)
        XCTAssertEqual(e.model.style.color, .red)
        key(e, 1)
        drag(e, 200, 100, 300, 200)
        key(e, 28)
        XCTAssertEqual(e.model.state.spotlightDim, 8)
        key(e, 53)
        key(e, 21)
        XCTAssertEqual(e.model.style.color, .green, "선택이 없으면 색")
    }

    func testBendingArrow() throws {
        let e = editor()
        drag(e, 100, 200, 300, 200)
        drag(e, 200, 200, 200, 150) // 가운데 손잡이
        guard case .arrow(let span, let bend) = e.model.state.annotations[0].content else { return XCTFail() }
        XCTAssertEqual(span, Span(CGPoint(x: 200, y: 400), CGPoint(x: 600, y: 400)))
        XCTAssertEqual(bend, -0.25, accuracy: 0.001)
        XCTAssertNotNil(e.model.hit(CGPoint(x: 400, y: 300)))
        XCTAssertNil(e.model.hit(CGPoint(x: 400, y: 400)))
        // 끝을 옮겨도 휜 정도가 유지된다.
        drag(e, 300, 200, 500, 200)
        guard case .arrow(let moved, let kept) = e.model.state.annotations[0].content else { return XCTFail() }
        XCTAssertEqual(moved.end.x, 1000)
        XCTAssertEqual(kept, bend)
        drag(e, 300, 100, 300, 199)
        guard case .arrow(_, let flat) = e.model.state.annotations[0].content else { return XCTFail() }
        XCTAssertEqual(flat, 0, "거의 곧으면 편다")
    }

    /// 칠한 픽셀이 paintBounds 안에 있어야 선택 표시와 영역 확장이 맞는다.
    func testPaintStaysInsidePaintBounds() throws {
        let ctx = CGContext(data: nil, width: 600, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let renderer = Renderer(base: ctx.makeImage()!, scale: 1)
        let span = Span(CGPoint(x: 420, y: 380), CGPoint(x: 180, y: 250))
        for content in [.text("손글씨 Hand", at: span.end), .number(7, at: span.start, tail: nil), .number(7, at: span.start, tail: Annotation.Tail(tip: CGPoint(x: -2, y: 1))),
                        .number(7, at: span.start, tail: Annotation.Tail(tip: CGPoint(x: -1.2, y: 1), stretchesPin: true)),
                        .number(42, at: span.end, tail: Annotation.Content.defaultTail), .ruler(Span(CGPoint(x: 100, y: 300), CGPoint(x: 400, y: 300))), .ruler(Span(CGPoint(x: 300, y: 300), CGPoint(x: 300, y: 310))),
                        .arrow(span, bend: 0), .arrow(span, bend: 0.4), .arrow(span, bend: -1), .line(span), .rectangle(span), .ellipse(span),
                        .freehand([CGPoint(x: 200, y: 200), CGPoint(x: 300, y: 380), CGPoint(x: 400, y: 220)])] as [Annotation.Content] {
            for (size, sketchy) in [(0, false), (4, false), (0, true), (4, true)] as [(CGFloat, Bool)] {
                var style = Style(size: size)
                style.isSketchy = sketchy
                var state = EditState()
                state.annotations = [Annotation(content, style: style)]
                let out = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.export(state)))
                let box = state.annotations[0].paintBounds(scale: 1).insetBy(dx: -1.5, dy: -1.5)
                var painted = 0
                for y in stride(from: 0, to: 600, by: 2) {
                    for x in stride(from: 0, to: 600, by: 2) where out.colorAt(x: x, y: y)!.alphaComponent > 0 {
                        painted += 1
                        if !box.contains(CGPoint(x: x, y: y)) { return XCTFail("\(content) 크기 \(size): (\(x), \(y)) 가 \(box) 밖") }
                    }
                }
                XCTAssertGreaterThan(painted, 50)
            }
        }
    }

    func testEdgeHandlesResizeOneSide() {
        let e = editor()
        key(e, 15)
        drag(e, 50, 50, 250, 200)
        XCTAssertEqual(e.model.selected?.handles(scale: 2).count, 8)
        drag(e, 250, 125, 300, 300) // 오른쪽 변
        XCTAssertEqual(e.model.state.annotations[0].span?.rect, CGRect(x: 100, y: 100, width: 500, height: 300))
        drag(e, 175, 50, 10, 80) // 윗변
        XCTAssertEqual(e.model.state.annotations[0].span?.rect, CGRect(x: 100, y: 160, width: 500, height: 240))
        // 변이 짧으면 가운데 손잡이를 빼서 모서리를 잡을 수 있게 한다.
        key(e, 15)
        drag(e, 400, 50, 420, 70)
        XCTAssertEqual(visibleHandles(of: e.model.selected!, in: e.canvas).count, 4)
    }

    func testTextHandleChangesFontSize() {
        let e = editor()
        key(e, 17)
        mouse(e, .leftMouseDown, 100, 100)
        (e.window!.firstResponder as! NSTextView).insertText("글자 크기", replacementRange: NSRange(location: NSNotFound, length: 0))
        e.canvas.commitText()
        settle()
        let old = e.model.selected!, before = old.bounds(scale: 2)
        XCTAssertEqual(visibleHandles(of: old, in: e.canvas).count, 4)
        // 왼쪽 위 손잡이를 끌면 오른쪽 아래가 제자리에 있다.
        let h = visibleHandles(of: old, in: e.canvas)[0].position
        drag(e, h.x / 2, h.y / 2, h.x / 2 - before.width / 4, h.y / 2 - before.height / 4)
        let after = e.model.selected!.bounds(scale: 2)
        XCTAssertEqual(after.width / before.width, 1.5, accuracy: 0.05)
        XCTAssertEqual(after.maxX, before.maxX, accuracy: 0.01)
        XCTAssertEqual(after.maxY, before.maxY, accuracy: 0.01)
        XCTAssertEqual(e.model.style.size, e.model.selected!.style.size)
        XCTAssertEqual(e.model.selected!.text, "글자 크기")
        e.canvas.undo(nil)
        XCTAssertEqual(e.model.state.annotations, [old])
    }

    func testFreehandScalesAndSurvivesZeroWidth() {
        let points = [CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 300), CGPoint(x: 300, y: 200)]
        let e = editor()
        e.model.edit { $0.annotations = [Annotation(.freehand(points))] }
        e.model.tool = .select
        e.model.selectAll()
        let h = visibleHandles(of: e.model.selected!, in: e.canvas).first { $0.role == .box(x: .end, y: nil) }!.position
        mouse(e, .leftMouseDown, h.x / 2, h.y / 2)
        mouse(e, .leftMouseDragged, h.x / 2 - 100, h.y / 2) // 폭 0
        mouse(e, .leftMouseDragged, h.x / 2 + 100, h.y / 2) // 두 배
        mouse(e, .leftMouseUp, h.x / 2 + 100, h.y / 2)
        XCTAssertEqual(e.model.state.annotations[0].content, .freehand([CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 300), CGPoint(x: 500, y: 200)]))
        // 점과 곧은 선
        XCTAssertTrue(Annotation(.freehand([points[0]])).handles(scale: 1).isEmpty)
        XCTAssertEqual(Annotation(.freehand([points[0], CGPoint(x: 300, y: 100)])).handles(scale: 1).map(\.role),
                       [.box(x: .start, y: nil), .box(x: .end, y: nil)])
    }

    func testNumberTail() {
        let e = editor()
        key(e, 8)
        drag(e, 100, 100, 100, 100)
        XCTAssertEqual(e.model.state.annotations[0].tail, Annotation.Tail(tip: CGPoint(x: 0, y: 1.5)))
        let r = e.model.style.badgeRadius(scale: 1)
        func tail(_ i: Int = 0) -> Annotation.Tail? { e.model.state.annotations[i].tail }
        // 가까우면 방향만 바뀌고 길이는 늘 같다.
        drag(e, 100, 100 + r * 1.5, 100 + r * 2, 100)
        XCTAssertEqual(tail()!.tip.x, 1.5, accuracy: 0.001)
        XCTAssertEqual(tail()!.tip.y, 0, accuracy: 0.001)
        XCTAssertFalse(tail()!.hasLeader)
        // 멀면 지시선
        drag(e, 100 + r * 1.5, 100, 100 + r * 6, 100 + r * 3)
        XCTAssertEqual(tail(), Annotation.Tail(tip: CGPoint(x: 6, y: 3)))
        XCTAssertTrue(tail()!.hasLeader)
        XCTAssertNotNil(e.model.hit(CGPoint(x: (100 + r * 4) * 2, y: (100 + r * 2) * 2)), "지시선도 잡힌다")
        // ⌥ 는 핀을 늘이고, ⇧ 는 45° 단위로 맞춘다.
        drag(e, 100 + r * 6, 100 + r * 3, 100 + r * 3, 100 + r * 2.5, flags: .option)
        XCTAssertEqual(tail(), Annotation.Tail(tip: CGPoint(x: 3, y: 2.5), stretchesPin: true))
        drag(e, 100 + r * 3, 100 + r * 2.5, 100 + r * 3, 100 + r * 2.6, flags: .shift)
        XCTAssertEqual(tail()!.tip.x, tail()!.tip.y, accuracy: 0.001)
        key(e, 23)
        XCTAssertEqual(e.model.state.annotations[0].number, 5)
        XCTAssertNotNil(tail(), "번호를 바꿔도 삐침은 남는다")
        // 다음 번호는 방향만 따르고 길이는 기본 핀
        drag(e, 200, 200, 200, 200)
        XCTAssertEqual(tail(1)!.length, 1.5, accuracy: 0.001)
        XCTAssertEqual(tail(1)!.tip.x, tail(1)!.tip.y, accuracy: 0.001)
        drag(e, 200 + r * 1.06, 200 + r * 1.06, 200, 200)
        XCTAssertNil(tail(1), "원 안에 놓으면 없어진다")
        drag(e, 200, 200 + r * 1.5, 200, 200 + r * 2)
        XCTAssertNotNil(tail(1), "없어진 삐침도 다시 끌어낸다")
    }

    func testRulerShowsUnit() throws {
        var style = Style()
        let s = Span(CGPoint(x: 0, y: 10), CGPoint(x: 120, y: 10))
        XCTAssertEqual(RulerShape(s, style: style, scale: 2).text.string, "60pt")
        style.usesPixels = true
        XCTAssertEqual(RulerShape(s, style: style, scale: 2).text.string, "120px")
    }

    func testRulerLabelIsNotCutOff() {
        let renderer = Renderer(base: framed().image, scale: 2)
        var state = EditState()
        state.annotations = [Annotation(.ruler, Span(CGPoint(x: 20, y: 598), CGPoint(x: 60, y: 598)))]
        XCTAssertGreaterThan(renderer.canvasRect(for: state).maxY, 600)
    }

    func testCursorFollowsWhatAPressWouldDo() {
        let e = threeBoxes()
        func shape(_ x: CGFloat, _ y: CGFloat, _ flags: NSEvent.ModifierFlags = []) -> CursorShape {
            e.canvas.cursor(at: CGPoint(x: x * 2, y: y * 2), flags: flags)
        }
        XCTAssertEqual(shape(400, 300), .arrow)
        XCTAssertEqual(shape(70, 70), .grab)
        XCTAssertEqual(shape(70, 70, .option), .copy)
        XCTAssertEqual(shape(400, 300, .shift), .crosshair)
        drag(e, 70, 70, 70, 70)
        // 오른쪽에서 왼쪽으로 그린 것도 손잡이가 있는 쪽으로 정한다.
        e.model.edit { $0.annotations[0].span = Span(CGPoint(x: 180, y: 180), CGPoint(x: 100, y: 100)) }
        XCTAssertEqual(shape(50, 50), .resize(x: -1, y: -1))
        XCTAssertEqual(shape(90, 70), .resize(x: 1, y: 0))
        key(e, 0)
        XCTAssertEqual(shape(400, 300), .crosshair)
        XCTAssertEqual(shape(400, 300, .command), .arrow, "⌘ 는 선택 도구를 빌린다")
        key(e, 17)
        XCTAssertEqual(shape(400, 300), .text)
        key(e, 9)
        drag(e, 300, 200, 400, 300)
        XCTAssertEqual(shape(350, 250), .grab)
        XCTAssertEqual(shape(300, 250), .resize(x: -1, y: 0))
        XCTAssertEqual(shape(400, 300), .resize(x: 1, y: 1))
        XCTAssertEqual(CursorShape(.handle(UUID(), Annotation(.arrow, Span(.zero, CGPoint(x: 9, y: 9))).handles(scale: 1)[2]), tool: .select) { _ in .zero },
                       .crosshair)
    }

    func testZoomKeepsPointUnderMouse() {
        let e = editor()
        let scroll = e.canvas.enclosingScrollView!
        let window = windowPoint(e, 450, 120), before = e.canvas.convert(window, from: nil)
        let image = CGPoint(x: (before.x - e.canvas.contentOrigin.x) * 2, y: (before.y - e.canvas.contentOrigin.y) * 2)
        for factor in [1.7, 1.7, 0.4] as [CGFloat] {
            e.canvas.zoom(by: factor, at: e.canvas.convert(window, from: nil))
            let p = e.canvas.convert(window, from: nil)
            XCTAssertEqual((p.x - e.canvas.contentOrigin.x) * 2, image.x, accuracy: 2 / scroll.magnification)
            XCTAssertEqual((p.y - e.canvas.contentOrigin.y) * 2, image.y, accuracy: 2 / scroll.magnification)
        }
        XCTAssertEqual(scroll.magnification, 1.156, accuracy: 0.001)
        e.canvas.actualSize(nil)
        XCTAssertEqual(scroll.magnification, 1)
    }

    func testHandleInGroupChangesOnlyItsAnnotation() {
        let e = threeBoxes()
        e.canvas.selectAllAnnotations(nil)
        let before = e.model.state.annotations
        drag(e, 190, 90, 200, 120) // 두 번째 상자의 모서리
        XCTAssertEqual(e.model.state.annotations[1].span?.rect, CGRect(x: 300, y: 100, width: 100, height: 140))
        XCTAssertEqual(e.model.state.annotations[0], before[0])
        XCTAssertEqual(e.model.state.annotations[2], before[2])
        XCTAssertEqual(e.model.selection.count, 3)
    }

    func testCoversConvertIntoEachOther() {
        let e = editor()
        key(e, 11)
        drag(e, 50, 50, 150, 100)
        key(e, 7)
        XCTAssertEqual(e.model.state.annotations.map(\.kind), [.blur], "그리기 도구에서는 다음 도구를 고른다")
        XCTAssertEqual(e.model.tool, .draw(.redact))
        key(e, 9)
        drag(e, 70, 70, 70, 70)
        let before = e.model.state.annotations[0]
        for (code, kind) in [(7, .redact), (35, .pixelate), (11, .blur)] as [(UInt16, Annotation.Kind)] {
            key(e, code)
            let a = e.model.state.annotations[0]
            XCTAssertEqual(a.kind, kind)
            XCTAssertEqual([a.id], [before.id])
            XCTAssertEqual(a.span, before.span)
            XCTAssertEqual(e.model.tool, .select)
        }
        e.canvas.undo(nil)
        XCTAssertEqual(e.model.state.annotations[0].kind, .pixelate)
        // 속성 막대로 바꾸면 다음에 그릴 종류도 바뀐다.
        key(e, 53); key(e, 11)
        drag(e, 200, 50, 300, 100)
        e.canvas.chooseCover(.redact)
        XCTAssertEqual(e.model.state.annotations[1].kind, .redact)
        XCTAssertEqual(e.model.tool, .draw(.redact))
        // 화살표 도구를 쓰다가 ⌘ 로 고른 가리기를 바꿔도 도구는 그대로다.
        key(e, 0)
        drag(e, 250, 70, 250, 70, flags: .command)
        e.canvas.chooseCover(.pixelate)
        XCTAssertEqual(e.model.state.annotations[1].kind, .pixelate)
        XCTAssertEqual(e.model.tool, .draw(.arrow))
    }

    func testDuplicate() {
        let e = editor()
        key(e, 7)
        drag(e, 50, 50, 90, 90)
        key(e, 9)
        let original = e.model.state.annotations[0]
        drag(e, 70, 70, 170, 70, flags: .option)
        XCTAssertEqual(e.model.state.annotations.map { $0.span!.start }, [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100)])
        XCTAssertEqual(e.model.state.annotations[0], original)
        XCTAssertEqual(e.model.selection, [e.model.state.annotations[1].id])
        e.canvas.undo(nil)
        XCTAssertEqual(e.model.state.annotations, [original])
        drag(e, 70, 70, 70, 70, flags: .option)
        XCTAssertEqual(e.model.state.annotations.count, 1, "움직이지 않으면 복제하지 않는다")
        e.canvas.duplicate(nil)
        XCTAssertEqual(e.model.state.annotations.map { $0.span!.start }, [CGPoint(x: 100, y: 100), CGPoint(x: 120, y: 120)])
    }

    func testContinuousStyleChangeIsOneUndoStep() {
        let e = editor()
        key(e, 15)
        drag(e, 50, 50, 150, 120)
        let before = e.model.state
        for i in 0...10 { e.model.setSize(2 + CGFloat(i) / 10) }
        XCTAssertEqual(e.model.state.annotations[0].style.size, 3)
        e.model.setStyle { $0.fill = .solid }
        for i in 0...10 { e.model.setColor(InkColor(red: CGFloat(i) / 10, green: 0, blue: 1, alpha: 0.5)) }
        e.canvas.undo(nil)
        XCTAssertEqual(e.model.state.annotations[0].style.color, .red)
        XCTAssertEqual(e.model.state.annotations[0].style.fill, .solid)
        e.canvas.undo(nil)
        e.canvas.undo(nil)
        XCTAssertEqual(e.model.state, before)
    }

    func testFillOpacityAndHit() throws {
        let span = Span(CGRect(x: 100, y: 100, width: 200, height: 200))
        let renderer = Renderer(base: framed().image, scale: 1)
        for kind in [Annotation.Kind.rectangle, .ellipse] {
            var style = Style(color: InkColor(red: 1, green: 0, blue: 0, alpha: 0.5), size: 4)
            style.fill = .solid
            var state = EditState()
            state.annotations = [Annotation(kind, span, style: style)]
            let out = try XCTUnwrap(renderer.export(state))
            // 테두리 안쪽 절반은 채우기와 겹치지만 더 진해지지 않는다.
            XCTAssertEqual(pixel(out, 150, 180).redComponent, 0.5, accuracy: 0.02)
            XCTAssertEqual(pixel(out, 103, 200).redComponent, pixel(out, 150, 180).redComponent, accuracy: 0.02)
            XCTAssertTrue(state.annotations[0].hitTest(CGPoint(x: 200, y: 200), scale: 1))
            state.annotations[0].style.fill = .none
            XCTAssertFalse(state.annotations[0].hitTest(CGPoint(x: 200, y: 200), scale: 1))
        }
    }

    func testDashedLineHasGaps() throws {
        var style = Style(color: .red, size: 2)
        style.isDashed = true
        var state = EditState()
        state.annotations = [Annotation(.line, Span(CGPoint(x: 220, y: 300), CGPoint(x: 380, y: 300)), style: style)]
        let out = try XCTUnwrap(Renderer(base: framed().image, scale: 1).export(state))
        let green = (220..<380).map { pixel(out, $0, 300).greenComponent }
        XCTAssertGreaterThan(green.filter { $0 > 0.95 }.count, 20)
        XCTAssertGreaterThan(green.filter { $0 < 0.3 }.count, 60)
    }

    /// 이미지 밖에서 그리기를 시작해도 작업 영역이 유한해야 한다.
    func testStartingOutsideImage() {
        let e = editor()
        mouse(e, .leftMouseDown, 620, 420)
        XCTAssertFalse(e.model.visibleRect.isInfinite)
        XCTAssertLessThan(e.model.visibleRect.width, 1400)
        mouse(e, .leftMouseUp, 620, 420)
        XCTAssertEqual(e.model.visibleRect, e.model.renderer.fullRect)
    }

    func testSnapshotTools() throws {
        guard let dir = ProcessInfo.processInfo.environment["INKOVER_SNAPSHOT"] else { throw XCTSkip() }
        func snap(_ e: EditorWindowController, _ name: String) throws {
            settle()
            let view = e.window!.contentView!
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
        }
        let e = editor()
        key(e, 1); drag(e, 10, 85, 300, 130); drag(e, 330, 160, 560, 260)
        try snap(e, "tool-spotlight.png")
        key(e, 2)
        mouse(e, .leftMouseDown, 350, 240)
        for i in 1...60 { mouse(e, .leftMouseDragged, 350 + CGFloat(i) * 3, 240 + 15 * sin(CGFloat(i) / 4)) }
        mouse(e, .leftMouseUp, 530, 240)
        key(e, 0); drag(e, 100, 300, 320, 180); drag(e, 210, 240, 180, 190)
        key(e, 31); e.model.setStyle { $0.fill = .translucent; $0.isDashed = true }; drag(e, 400, 300, 560, 370)
        key(e, 15); e.model.setStyle { $0.fill = .solid; $0.isDashed = false; $0.color.alpha = 0.5 }; drag(e, 30, 320, 130, 380)
        key(e, 0); e.model.setStyle { $0.color = .blue; $0.isDashed = true }; drag(e, 200, 360, 380, 360)
        key(e, 15); e.model.setStyle { $0.fill = .none }; drag(e, 500, 20, 640, 60)
        try snap(e, "tool-shapes.png")
        key(e, 11); drag(e, 20, 10, 200, 40)
        try snap(e, "tool-cover.png")

        let n = editor()
        key(n, 8)
        for (i, tail) in [CGPoint(x: 0, y: 1.5), CGPoint(x: 1.5, y: 0), CGPoint(x: -2, y: -2), CGPoint(x: 4, y: 1)].enumerated() {
            drag(n, 80 + CGFloat(i) * 110, 120, 80 + CGFloat(i) * 110, 120)
            n.model.updateLive { $0.annotations[i].tail = Annotation.Tail(tip: tail, stretchesPin: i == 2) }
        }
        n.model.setSize(4)
        key(n, 0); drag(n, 60, 250, 250, 200)
        key(n, 2)
        mouse(n, .leftMouseDown, 300, 240)
        for i in 1...40 { mouse(n, .leftMouseDragged, 300 + CGFloat(i) * 4, 240 + 25 * sin(CGFloat(i) / 4)) }
        mouse(n, .leftMouseUp, 460, 240)
        key(n, 17); mouse(n, .leftMouseDown, 100, 320)
        (n.window!.firstResponder as! NSTextView).insertText("텍스트 손잡이", replacementRange: NSRange(location: NSNotFound, length: 0))
        n.canvas.commitText()
        n.canvas.selectAllAnnotations(nil)
        try snap(n, "handles.png")

        let m = editor()
        key(m, 9); drag(m, 20, 45, 330, 75); key(m, 51)
        m.model.setStyle { $0.textOnly = true }
        drag(m, 20, 90, 330, 120); key(m, 11)
        key(m, 53); drag(m, 20, 130, 330, 160); key(m, 35)
        key(m, 34); drag(m, 500, 200, 500, 200); drag(m, 20, 380, 60, 380)
        hover(m, 520, 60)
        try snap(m, "measure.png")
        key(m, 9); drag(m, 10, 165, 300, 200)
        try snap(m, "region.png")
        key(m, 53); key(m, 46); drag(m, 120, 60, 140, 60)
        putRedImage(m); m.canvas.paste(nil); key(m, 23)
        try snap(m, "lens.png")
        key(m, 53); key(m, 40)
        try snap(m, "backdrop.png")

        let k = editor()
        k.model.setStyle { $0.isSketchy = true }
        key(k, 0); drag(k, 40, 60, 240, 140)
        key(k, 15); drag(k, 300, 40, 500, 140)
        key(k, 31); k.model.setStyle { $0.fill = .translucent }; drag(k, 300, 200, 500, 300)
        key(k, 0); drag(k, 40, 300, 240, 220); drag(k, 140, 260, 160, 230)
        key(k, 17); mouse(k, .leftMouseDown, 60, 350)
        (k.window!.firstResponder as! NSTextView).insertText("Sketch 손그림", replacementRange: NSRange(location: NSNotFound, length: 0))
        k.canvas.commitText()
        try snap(k, "sketch.png")
    }

    // MARK: 내용에 맞춤

    func testFitShrinksButNeverGrows() {
        let renderer = Renderer(base: framed().image, scale: 1)
        // 넉넉하게 잡으면 흰 상자에 딱 맞는다.
        XCTAssertEqual(renderer.fit(CGRect(x: 150, y: 170, width: 300, height: 260), state: EditState(), composite: false),
                       CGRect(x: 200, y: 200, width: 200, height: 200))
        // 오른쪽이 흰 상자를 가로지르면 그 자리에 남는다.
        XCTAssertEqual(renderer.fit(CGRect(x: 150, y: 170, width: 230, height: 260), state: EditState(), composite: false),
                       CGRect(x: 200, y: 200, width: 180, height: 200))
        XCTAssertNil(renderer.fit(CGRect(x: 10, y: 10, width: 100, height: 100), state: EditState(), composite: false), "내용이 없다")
    }

    func testFitCropAndAnnotation() {
        let e = editor(framed())
        key(e, 7)
        drag(e, 150, 170, 450, 430)
        key(e, 3)
        XCTAssertEqual(e.model.state.annotations[0].span?.rect, CGRect(x: 198, y: 198, width: 204, height: 204), "가리기는 상자 변에서도 2px 여유")
        e.canvas.undo(nil)
        e.canvas.undo(nil)
        key(e, 9)
        drag(e, 150, 170, 450, 430)
        key(e, 0)
        XCTAssertEqual(e.model.region, CGRect(x: 200, y: 200, width: 200, height: 200), "영역은 상자에 딱 맞는다")
    }

    func testSnapshotNewFeatures() throws {
        guard let dir = ProcessInfo.processInfo.environment["INKOVER_SNAPSHOT"] else { throw XCTSkip() }
        func snap(_ e: EditorWindowController, _ name: String) throws {
            settle()
            let view = e.window!.contentView!
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
        }
        let e = editor()
        drag(e, 640, 250, 400, 180)
        settle()
        key(e, 15); drag(e, 20, 85, 300, 135); key(e, 3)
        key(e, 7); drag(e, 20, 170, 120, 200)
        e.canvas.selectAllAnnotations(nil)
        try snap(e, "expanded-multi.png")
        key(e, 53); key(e, 9); settle(); drag(e, 560, 160, 5, 5); key(e, 3)
        try snap(e, "fit-crop.png")
    }

    /// INKOVER_SNAPSHOT 에 폴더를 주면 눈으로 볼 결과 이미지를 남긴다.
    func testSnapshot() throws {
        guard let dir = ProcessInfo.processInfo.environment["INKOVER_SNAPSHOT"] else { throw XCTSkip() }
        let e = editor()
        drag(e, 420, 300, 300, 200)
        key(e, 37); drag(e, 20, 390, 300, 390)
        key(e, 15); drag(e, 20, 90, 200, 125)
        key(e, 31); drag(e, 220, 90, 330, 125)
        key(e, 18); key(e, 20)
        key(e, 4); drag(e, 60, 50, 250, 75)
        key(e, 35); drag(e, 40, 130, 200, 158)
        key(e, 11); drag(e, 40, 170, 200, 198)
        key(e, 22); key(e, 7); drag(e, 40, 210, 200, 238)
        key(e, 23); key(e, 8)
        for x in [450, 490, 530] as [CGFloat] { drag(e, x, 60, x, 60) }
        e.model.setColor(.red); key(e, 17)
        mouse(e, .leftMouseDown, 400, 320)
        (e.window!.firstResponder as! NSTextView).insertText("여기를 확인\n두 번째 줄", replacementRange: NSRange(location: NSNotFound, length: 0))
        settle()
        func snap(_ name: String) throws {
            let view = e.window!.contentView!
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
        }
        try snap("editing.png")
        e.canvas.commitText()
        settle()
        try snap("committed.png")
        // 삐침이 없던 때의 그림과 비교할 수 있게 뺀다.
        e.model.updateLive { for i in $0.annotations.indices { $0.annotations[i].tail = nil } }
        try e.model.exportImage()!.pngData!.write(to: URL(fileURLWithPath: dir).appendingPathComponent("export.png"))
    }
}
