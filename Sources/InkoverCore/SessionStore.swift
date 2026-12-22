import AppKit

/// 닫은 편집을 다시 열 수 있게 최근 몇 개를 저장한다. 스크린샷이 디스크에 남으므로 개수를 제한하고 끌 수 있게 한다.
public struct SessionStore {
    public let directory: URL
    public let limit: Int

    public init(directory: URL, limit: Int = 5) {
        self.directory = directory
        self.limit = limit
    }

    /// 앱의 샌드박스 안 Application Support
    public static var standard: SessionStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return SessionStore(directory: base.appendingPathComponent("Inkover/Recent", isDirectory: true))
    }

    /// 저장 형식이 바뀌면 올린다.
    static let version = 1

    private struct Record: Codable {
        var version: Int
        var title: String
        var savedAt: Date
        var scale: CGFloat
        var state: EditState
    }

    public struct Entry: Equatable {
        public let url: URL
        public let title: String
        public let savedAt: Date
        public var thumbnail: URL { url.appendingPathComponent("thumbnail.png") }
    }

    public struct Restored {
        public let image: LoadedImage
        public let assets: [UUID: CGImage]
        public let state: EditState
        public let title: String
        /// 다시 연 항목
        public let entry: Entry
    }

    // MARK: 저장

    public func save(_ renderer: Renderer, state: EditState, title: String, date: Date = Date()) throws {
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("assets"), withIntermediateDirectories: true)
        try write(renderer.originalImage, renderer.scale, to: folder.appendingPathComponent("original.png"))
        for (id, image) in renderer.assets(for: state) {
            try write(image, renderer.scale, to: folder.appendingPathComponent("assets/\(id.uuidString).png"))
        }
        if let preview = renderer.export(state).flatMap({ Self.thumbnail($0, side: 64) }) {
            try write(preview, 1, to: folder.appendingPathComponent("thumbnail.png"))
        }
        let record = Record(version: Self.version, title: title, savedAt: date, scale: renderer.scale, state: state)
        // 목록에 보일 때는 다 쓰인 뒤라야 하므로 기록은 마지막에 쓴다.
        try JSONEncoder().encode(record).write(to: folder.appendingPathComponent("session.json"), options: .atomic)
        try prune()
    }

    private func write(_ image: CGImage, _ scale: CGFloat, to url: URL) throws {
        guard let data = LoadedImage(image: image, scale: scale).pngData else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: url, options: .atomic)
    }

    private static func thumbnail(_ image: CGImage, side: CGFloat) -> CGImage? {
        let k = side / CGFloat(max(image.width, image.height))
        let w = max(Int(CGFloat(image.width) * k), 1), h = max(Int(CGFloat(image.height) * k), 1)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// 오래된 것부터 지워 `limit` 개만 남긴다. 읽을 수 없는 폴더(쓰다 멈췄거나 형식이 바뀐 것)는 목록에 안 보이므로 함께 지운다.
    func prune() throws {
        let valid = entries()
        let keep = Set(valid.prefix(limit).map(\.url.standardizedFileURL))
        let folders = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for folder in folders where !keep.contains(folder.standardizedFileURL) { try? FileManager.default.removeItem(at: folder) }
    }

    public func remove(_ entry: Entry) { try? FileManager.default.removeItem(at: entry.url) }

    // MARK: 읽기

    /// 새것부터
    public func entries() -> [Entry] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { folder in
            guard let record = record(in: folder) else { return nil }
            return Entry(url: folder, title: record.title, savedAt: record.savedAt)
        }
        .sorted { $0.savedAt > $1.savedAt }
    }

    private func record(in folder: URL) -> Record? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("session.json")),
              let record = try? JSONDecoder().decode(Record.self, from: data), record.version == Self.version else { return nil }
        return record
    }

    public func load(_ entry: Entry) -> Restored? {
        guard let record = record(in: entry.url),
              let data = try? Data(contentsOf: entry.url.appendingPathComponent("original.png")),
              let original = LoadedImage(data: data) else { return nil }
        var assets: [UUID: CGImage] = [:]
        let files = (try? FileManager.default.contentsOfDirectory(at: entry.url.appendingPathComponent("assets"), includingPropertiesForKeys: nil)) ?? []
        for file in files {
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                  let data = try? Data(contentsOf: file), let image = LoadedImage(data: data) else { continue }
            assets[id] = image.image
        }
        return Restored(image: LoadedImage(image: original.image, scale: record.scale), assets: assets, state: record.state, title: record.title, entry: entry)
    }

    public func removeAll() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }
}
