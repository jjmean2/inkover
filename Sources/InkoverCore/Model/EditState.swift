import CoreGraphics

/// 실행 취소의 단위가 되는 편집 상태
public struct EditState: Equatable {
    public var annotations: [Annotation] = []
    public var crop: CGRect?
    public init() {}

    public subscript(id: Annotation.ID) -> Annotation? { annotations.first { $0.id == id } }
}
