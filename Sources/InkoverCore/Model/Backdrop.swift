import CoreGraphics

/// 이미지 둘레에 까는 배경. 길이는 포인트 단위다.
public struct Backdrop: Equatable, Codable {
    public var fill = 0
    public var padding: CGFloat = 48
    public var cornerRadius: CGFloat = 12
    public var hasShadow = true

    public init() {}

    /// 고를 수 있는 배경. 색이 하나면 단색, 둘이면 왼쪽 위에서 오른쪽 아래로 가는 그라디언트다.
    public static let fills: [(name: String, colors: [InkColor])] = [
        ("보라", [InkColor(red: 0.42, green: 0.36, blue: 0.95), InkColor(red: 0.93, green: 0.42, blue: 0.78)]),
        ("바다", [InkColor(red: 0.13, green: 0.55, blue: 0.95), InkColor(red: 0.30, green: 0.86, blue: 0.78)]),
        ("노을", [InkColor(red: 0.99, green: 0.55, blue: 0.33), InkColor(red: 0.96, green: 0.33, blue: 0.47)]),
        ("숲", [InkColor(red: 0.20, green: 0.62, blue: 0.40), InkColor(red: 0.76, green: 0.88, blue: 0.40)]),
        ("밤", [InkColor(red: 0.10, green: 0.12, blue: 0.24), InkColor(red: 0.30, green: 0.22, blue: 0.48)]),
        ("흰색", [.white]),
        ("회색", [InkColor(red: 0.92, green: 0.92, blue: 0.93)]),
        ("검정", [InkColor(red: 0.11, green: 0.11, blue: 0.12)]),
    ]
}
