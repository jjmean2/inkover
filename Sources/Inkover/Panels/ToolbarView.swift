import InkoverCore
import SwiftUI

/// 위 줄은 도구와 명령, 아래 줄은 지금 도구나 선택한 주석의 속성
struct ToolbarView: View {
    @ObservedObject var model: EditorModel
    let choose: (Tool) -> Void
    let chooseCover: (Annotation.Kind) -> Void
    let crop: () -> Void
    let fit: () -> Void
    let save: () -> Void
    let copy: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                HStack(spacing: 2) { ForEach(tools, id: \.self, content: toolButton) }
                Spacer(minLength: 8)
                if model.region != nil {
                    Button("자르기", action: crop).buttonStyle(.bordered).help("영역만 남기기 (↩)")
                }
                if model.canFit {
                    Button("맞춤", action: fit).buttonStyle(.bordered).help("영역을 내용에 맞추기 (\(model.region == nil ? "F" : "A"))")
                }
                Button("저장", action: save).buttonStyle(.bordered).help("PNG 로 저장 (⌘S)")
                Button("복사", action: copy).buttonStyle(.borderedProminent).help("이미지 복사 (⌘C)")
            }
            PropertyBar(model: model, chooseCover: chooseCover).frame(height: 28)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.bar)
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

    var body: some View {
        let kinds = model.activeKinds
        HStack(spacing: 14) {
            if !kinds.isEmpty, kinds.allSatisfy(\.isCover), model.region == nil { coverPicker(kinds) }
            if kinds.contains(where: \.usesColor) { colors }
            if kinds.contains(where: \.usesSize) { size }
            if kinds.contains(where: \.canFill) { fill }
            if kinds.contains(where: \.canDash) { dash }
            if kinds.contains(.spotlight) { dim }
            if kinds.isEmpty {
                Text("빈 곳을 끌면 영역 선택, ⇧ 와 함께 끌면 여러 주석 선택").foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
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
        .help("선택 도구에서는 B, P, X 키로도 바꿀 수 있습니다")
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
