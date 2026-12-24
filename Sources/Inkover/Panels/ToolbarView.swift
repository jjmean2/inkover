import InkoverCore
import SwiftUI

/// 위 줄은 도구와 명령, 아래 줄은 지금 도구나 선택한 주석의 속성
struct ToolbarView: View {
    @ObservedObject var model: EditorModel
    /// 모든 창이 함께 쓰는 스냅 설정. 메뉴로 바꿔도 바로 반영된다.
    @AppStorage(Snapper.enabledKey) private var snaps = true
    let choose: (Tool) -> Void
    let chooseCover: (Annotation.Kind) -> Void
    let copyAverageColor: () -> Void
    let crop: () -> Void
    let fit: () -> Void
    let save: () -> Void
    let saveGIF: () -> Void
    let copy: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                HStack(spacing: 2) { ForEach(tools, id: \.self, content: toolButton) }
                Divider().frame(height: 20)
                Button { snaps.toggle() } label: {
                    Image(systemName: "align.horizontal.center")
                        .frame(width: 28, height: 26)
                        .foregroundStyle(snaps ? Color.white : Color.primary)
                        .background(snaps ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .help(snaps ? "다른 주석에 맞추기 켜짐 (⌘;). 내용물 경계는 ⇧⌘; 로 따로 켜고 끈다. 끄는 동안 ⌃ 를 누르면 잠깐 꺼진다" : "다른 주석에 맞추기 꺼짐 (⌘;)")
                .accessibilityLabel("다른 주석에 맞추기")
                Spacer(minLength: 8)
                if model.region != nil {
                    Button("자르기", action: crop).buttonStyle(.bordered).help("영역만 남기기 (↩)")
                }
                if model.canFit {
                    Button("맞춤", action: fit).buttonStyle(.bordered).help("영역을 내용에 맞추기 (\(model.region == nil ? "F" : "A"))")
                }
                if model.state.annotations.contains(where: { $0.kind == .image }) {
                    Button("GIF", action: saveGIF).buttonStyle(.bordered).help("얹은 이미지를 얹기 전과 뒤로 번갈아 보여 주는 GIF 로 저장")
                }
                sizeMenu
                Button("저장", action: save).buttonStyle(.bordered).help("PNG 로 저장 (⌘S)")
                Button("복사", action: copy).buttonStyle(.borderedProminent).help("이미지 복사 (⌘C)")
            }
            PropertyBar(model: model, chooseCover: chooseCover, copyAverageColor: copyAverageColor).frame(height: 28)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.bar)
    }

    /// 결과 이미지의 크기와 배율
    private var sizeMenu: some View {
        let size = model.outputSize
        return Menu {
            ForEach([0.25, 0.5, 0.75, 1, 1.5, 2] as [CGFloat], id: \.self) { value in
                Button("\(Int(value * 100))%\(model.state.outputScale == value ? " ✓" : "")") { model.setOutputScale(value) }
            }
        } label: {
            // 천 단위 쉼표 없이 적는다.
            Text(verbatim: "\(Int(size.width))×\(Int(size.height))")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("복사하거나 저장할 이미지의 크기 (px)")
    }

    /// 가리기 세 종류는 버튼 하나로 묶고, 종류는 속성 막대에서 고른다.
    private var tools: [Tool] {
        Tool.allCases.filter {
            if case .draw(let kind) = $0, kind.isCover { return kind == model.cover }
            return true
        }
    }

    private func toolButton(_ tool: Tool) -> some View {
        var help = "\(tool.name) (\(tool.key.label))"
        if case .draw(let kind) = tool, kind.isCover {
            help = "가리기: " + Annotation.Kind.covers.map { "\(Tool.draw($0).name) (\(Tool.draw($0).key.label))" }.joined(separator: ", ")
        }
        return Button { choose(tool) } label: {
            Image(systemName: tool.symbol)
                .frame(width: 28, height: 26)
                .foregroundStyle(model.tool == tool ? Color.white : Color.primary)
                .background(model.tool == tool ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .help(help)
        .accessibilityLabel(tool.name)
    }
}

/// 지금 쓸 수 있는 속성만 보여 준다.
private struct PropertyBar: View {
    @ObservedObject var model: EditorModel
    let chooseCover: (Annotation.Kind) -> Void
    let copyAverageColor: () -> Void

    var body: some View {
        let kinds = model.activeKinds
        HStack(spacing: 14) {
            if let region = model.region { regionInfo(region) }
            if !kinds.isEmpty, kinds.allSatisfy(\.isCover), model.region == nil { coverPicker(kinds) }
            if model.region != nil || kinds.contains(where: \.canBeTextOnly) { textOnly }
            if kinds == [.ruler], model.selection.isEmpty { rulerOptions }
            if kinds.contains(.ruler) || model.region != nil { unit }
            if kinds.contains(where: \.usesColor) { colors }
            if kinds.contains(where: \.usesSize) { size }
            if kinds.contains(where: \.canFill) { fill }
            if kinds.contains(where: \.canDash) { dash }
            if kinds.contains(where: \.canSketch) { sketch }
            if kinds.contains(.spotlight) { dim }
            if kinds.isEmpty, let backdrop = model.state.backdrop {
                backdropOptions(backdrop)
            } else if kinds.isEmpty {
                Text("빈 곳을 끌면 영역 선택, ⇧ 와 함께 끌면 여러 주석 선택. K 는 배경").foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let notice = model.notice { Text(notice).fixedSize().foregroundStyle(.secondary) }
        }
        .font(.callout)
        .controlSize(.small)
    }

    private func coverPicker(_ kinds: Set<Annotation.Kind>) -> some View {
        Picker("가리기 종류", selection: Binding(get: { kinds.count == 1 ? kinds.first : nil },
                                             set: { if let kind = $0 { chooseCover(kind) } })) {
            ForEach(Annotation.Kind.covers, id: \.self) { kind in
                Text(Tool.draw(kind).name).tag(Annotation.Kind?.some(kind))
            }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .help("선택 도구에서는 B, P, E, X 키로도 바꿀 수 있습니다")
    }

    private func backdropOptions(_ backdrop: Backdrop) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) {
                ForEach(Array(Backdrop.fills.enumerated()), id: \.offset) { index, fill in
                    Button { model.setBackdrop { $0.fill = index } } label: {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(LinearGradient(colors: fill.colors.map { Color(nsColor: $0.nsColor) }, startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 18, height: 18)
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, lineWidth: backdrop.fill == index ? 2 : 0))
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.gray.opacity(0.4)))
                    }
                    .help(fill.name)
                    .accessibilityLabel(fill.name)
                }
            }
            HStack(spacing: 6) {
                Text("여백").foregroundStyle(.secondary)
                Slider(value: Binding(get: { backdrop.padding }, set: { new in model.setBackdrop(merging: "padding") { $0.padding = new.rounded() } }),
                       in: 0...160).frame(width: 90)
            }
            HStack(spacing: 6) {
                Text("모서리").foregroundStyle(.secondary)
                Slider(value: Binding(get: { backdrop.cornerRadius }, set: { new in model.setBackdrop(merging: "radius") { $0.cornerRadius = new.rounded() } }),
                       in: 0...40).frame(width: 70)
            }
            Toggle("그림자", isOn: Binding(get: { backdrop.hasShadow }, set: { new in model.setBackdrop { $0.hasShadow = new } }))
                .toggleStyle(.checkbox)
            Button("배경 끄기") { model.toggleBackdrop() }.buttonStyle(.bordered).help("K")
        }
    }

    private var textOnly: some View {
        Toggle("글자만", isOn: Binding(get: { model.style.textOnly }, set: { new in model.setStyle { $0.textOnly = new } }))
            .toggleStyle(.checkbox)
            .help("배경은 두고 글자만 블러·픽셀화·지우기")
    }

    @ViewBuilder
    private func regionInfo(_ region: CGRect) -> some View {
        if let inspector = model.inspector {
            // 한 가지 색뿐이면 비교할 글자가 없으므로 보이지 않는다.
            if let (ratio, text, background) = inspector.contrast(in: region), ratio >= 1.1 {
                Text("대비 \(String(format: "%.1f", (ratio * 10).rounded(.down) / 10)):1 \(ratio >= 7 ? "AAA" : ratio >= 4.5 ? "AA" : ratio >= 3 ? "큰 글자만 AA" : "미달")")
                    .fixedSize()
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .foregroundStyle(Color(nsColor: text.nsColor))
                    .background(Color(nsColor: background.nsColor), in: RoundedRectangle(cornerRadius: 4))
                    .help("가장 흔한 색(배경)과 그것에 가장 대비되는 색(글자)의 WCAG 명도 대비")
            }
            if let average = inspector.average(in: region) {
                Button(action: copyAverageColor) {
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 3).fill(Color(nsColor: average.nsColor)).frame(width: 14, height: 14)
                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.gray.opacity(0.5)))
                        Text("평균색")
                    }
                    .fixedSize()
                }
                .help("평균색 복사: \(model.colorFormat.string(average)) (C)")
            }
            Button("크기 남기기") { model.stampRegionSize() }.buttonStyle(.bordered).fixedSize().help("가로와 세로 길이를 자로 남기기")
        }
    }

    private var rulerOptions: some View {
        HStack(spacing: 14) {
            Picker("방향", selection: $model.rulerAxis) {
                Text("가로").tag(RulerAxis.horizontal)
                Text("세로").tag(RulerAxis.vertical)
                Text("둘 다").tag(RulerAxis.both)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help("누르면 그 자리의 간격을 남기고, 끌면 끈 만큼을 잽니다")
            Picker("색 형식", selection: $model.colorFormat) {
                Text("#FF0000").tag(ColorFormat.hex)
                Text("FF0000").tag(ColorFormat.plainHex)
                Text("rgb").tag(ColorFormat.rgb)
                Text("oklch").tag(ColorFormat.oklch)
            }
            .labelsHidden().fixedSize()
            .help("⇥ 로 색을 복사할 때의 형식")
        }
    }

    private var unit: some View {
        Picker("단위", selection: Binding(get: { model.style.usesPixels }, set: { new in model.setStyle { $0.usesPixels = new } })) {
            Text("pt").tag(false)
            Text("px").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .help("길이 단위")
    }

    private var colors: some View {
        HStack(spacing: 5) {
            ForEach(Array(InkColor.presets.enumerated()), id: \.offset) { index, preset in
                Button { model.setColor(preset.color) } label: {
                    Circle().fill(Color(nsColor: preset.color.nsColor))
                        .overlay(Circle().strokeBorder(.gray.opacity(0.5)))
                        .frame(width: 16, height: 16)
                        .padding(3)
                        .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: model.style.color == preset.color ? 2 : 0))
                }
                .help("\(preset.name) (\(index + 1))")
                .accessibilityLabel(preset.name)
            }
            ColorPicker("다른 색", selection: Binding(get: { Color(nsColor: model.style.color.nsColor) },
                                                    set: { if let color = InkColor($0) { model.setColor(color) } }))
                .labelsHidden()
                .help("다른 색과 투명도 고르기")
        }
    }

    private var size: some View {
        HStack(spacing: 6) {
            Text("크기").foregroundStyle(.secondary)
            Slider(value: Binding(get: { model.style.size }, set: { model.setSize($0) }), in: Style.sizes)
                .frame(width: 110)
                .accessibilityLabel("크기")
        }
        .help("크기 ([ 작게, ] 크게)")
    }

    private var fill: some View {
        Picker("채우기", selection: Binding(get: { model.style.fill }, set: { new in model.setStyle { $0.fill = new } })) {
            Text("테두리만").tag(Style.Fill.none)
            Text("반투명").tag(Style.Fill.translucent)
            Text("채움").tag(Style.Fill.solid)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .help("안쪽 채우기")
    }

    private var dash: some View {
        Toggle("점선", isOn: Binding(get: { model.style.isDashed }, set: { new in model.setStyle { $0.isDashed = new } }))
            .toggleStyle(.checkbox)
    }

    private var sketch: some View {
        HStack(spacing: 6) {
            Toggle("손그림", isOn: Binding(get: { model.style.isSketchy }, set: { new in model.setStyle { $0.isSketchy = new } }))
                .toggleStyle(.checkbox)
            if model.style.isSketchy, !model.selection.isEmpty {
                Button("다른 모양") { model.reshuffleSketch() }.buttonStyle(.bordered).fixedSize().help("손그림의 흔들림을 새로 뽑기")
            }
        }
    }

    private var dim: some View {
        HStack(spacing: 6) {
            Text("주변 어둡기").foregroundStyle(.secondary)
            Slider(value: Binding(get: { Double(model.state.spotlightDim) }, set: { model.setSpotlightDim(Int($0.rounded())) }),
                   in: 1...9, step: 1)
                .frame(width: 130)
                .accessibilityLabel("주변 어둡기")
        }
        .help("스포트라이트를 선택하고 1~9 를 눌러도 됩니다")
    }
}

private extension InkColor {
    init?(_ color: Color) {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        self.init(red: c.redComponent, green: c.greenComponent, blue: c.blueComponent, alpha: c.alphaComponent)
    }
}
