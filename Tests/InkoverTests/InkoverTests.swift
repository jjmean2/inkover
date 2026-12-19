import AppKit
import InkoverCore
import XCTest
@testable import Inkover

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
        NSBitmapImageRep(cgImage: image).colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
    }

    private func editor(_ image: LoadedImage? = nil) -> EditorWindowController {
        _ = NSApplication.shared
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

    private func key(_ e: EditorWindowController, _ code: UInt16, _ chars: String = "") {
        e.window!.firstResponder!.keyDown(with: NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: e.window!.windowNumber,
            context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!)
    }

    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }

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
        drag(e, 120, 50, 130, 60) // 윗변을 잡아 옮기기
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
        XCTAssertEqual(renderer.canvasRect(for: state), CGRect(x: -100, y: -60, width: 1300, height: 860))
        let out = try XCTUnwrap(renderer.export(state))
        XCTAssertEqual([out.width, out.height], [1300, 860])
        for (x, y) in [(60, 40), (100, 50), (405, 133), (1199, 799)] {
            XCTAssertEqual(pixel(out, x + 100, y + 60), pixel(base.image, x, y), "원본 픽셀은 그대로 옮겨져야 한다")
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
        XCTAssertEqual([out.width, out.height], [400, 400])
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
        drag(e, 0, 0, 20, 20)
        XCTAssertEqual(e.model.state.annotations[1].span!.start, e.model.visibleRect.origin)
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
        drag(e, 0, 0, 100, 100)
        XCTAssertEqual(e.model.state.annotations[1].span!.start.x, e.model.visibleRect.minX, accuracy: 0.01)
        XCTAssertEqual(e.model.state.annotations[1].span!.start.y, e.model.visibleRect.minY, accuracy: 0.01)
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
        e.canvas.selectAll(nil)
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
        XCTAssertEqual(KeyMap.command(for: 0, shift: false, hasRegion: false), .choose(.draw(.arrow)))
        XCTAssertEqual(KeyMap.command(for: 0, shift: false, hasRegion: true), .fit)
        XCTAssertNil(KeyMap.command(for: 36, shift: false, hasRegion: false))
        XCTAssertEqual(KeyMap.command(for: 36, shift: false, hasRegion: true), .crop)
        XCTAssertEqual(KeyMap.command(for: 8, shift: false, hasRegion: false), .choose(.draw(.number)))
        // 도구 키가 다른 명령에 가려지지 않아야 한다.
        for tool in Tool.allCases { XCTAssertEqual(KeyMap.command(for: tool.key.code, shift: false, hasRegion: false), .choose(tool)) }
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

    // MARK: 내용에 맞춤

    func testFitShrinksAndGrowsToContent() {
        let renderer = Renderer(base: framed().image, scale: 1)
        let content = CGRect(x: 200, y: 200, width: 200, height: 200)
        for loose in [CGRect(x: 150, y: 170, width: 300, height: 260), // 넉넉하게
                      CGRect(x: 150, y: 170, width: 230, height: 260)] { // 오른쪽이 내용을 가로지름
            XCTAssertEqual(renderer.fit(loose, state: EditState(), composite: false), content)
        }
        XCTAssertNil(renderer.fit(CGRect(x: 10, y: 10, width: 100, height: 100), state: EditState(), composite: false))
    }

    func testFitDoesNotStopBetweenLetters() throws {
        let ctx = CGContext(data: nil, width: 600, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 200))
        ctx.setFillColor(.black)
        // 폭 10, 틈 2 인 "글자" 열 개와 틈 12 뒤의 다음 "단어"
        for i in 0..<10 { ctx.fill(CGRect(x: 200 + i * 12, y: 80, width: 10, height: 40)) }
        ctx.fill(CGRect(x: 330, y: 80, width: 100, height: 40))
        let renderer = Renderer(base: ctx.makeImage()!, scale: 1)
        for right in [295, 296, 299] { // 글자를 가로지르거나 틈에서 끝나는 경우
            let loose = CGRect(x: 180, y: 60, width: right - 180, height: 80)
            XCTAssertEqual(renderer.fit(loose, state: EditState(), composite: false), CGRect(x: 200, y: 80, width: 118, height: 40))
        }
        // 테두리를 그려도 12px 옆의 다음 단어를 덮지 않는다.
        let e = editor(LoadedImage(image: ctx.makeImage()!, scale: 1))
        key(e, 15)
        e.model.setSize(3)
        drag(e, 180, 60, 296, 140)
        key(e, 3)
        let painted = e.model.state.annotations[0].paintBounds(scale: 1)
        XCTAssertLessThanOrEqual(painted.maxX, 330)
        XCTAssertGreaterThanOrEqual(painted.maxX, 318)
        XCTAssertLessThan(painted.minX, 200)
    }

    func testFitCropAndAnnotation() {
        let e = editor(framed())
        key(e, 7)
        drag(e, 150, 170, 450, 430)
        key(e, 3)
        XCTAssertEqual(e.model.state.annotations[0].span?.rect, CGRect(x: 198, y: 198, width: 204, height: 204))
        e.canvas.undo(nil)
        XCTAssertEqual(e.model.state.annotations[0].span?.rect, CGRect(x: 150, y: 170, width: 300, height: 260))
        e.canvas.undo(nil)
        key(e, 9)
        drag(e, 150, 170, 450, 430)
        key(e, 0)
        XCTAssertEqual(e.model.region, CGRect(x: 192, y: 192, width: 216, height: 216))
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
        e.canvas.selectAll(nil)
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
        key(e, 18); key(e, 17)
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
        try e.model.exportImage()!.pngData!.write(to: URL(fileURLWithPath: dir).appendingPathComponent("export.png"))
    }
}
