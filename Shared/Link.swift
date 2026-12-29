import Foundation

struct Link: Codable {
    var id: String
    var state: String
    var text = ""
    var session: UUID?
    var time = Date()
    static let draftLifetime: TimeInterval = 30
    var expired: Bool {
        let lifetime: TimeInterval = state == "draft" ? Self.draftLifetime : (state == "interrupted" ? 3600 : 3)
        return abs(time.timeIntervalSinceNow) >= lifetime
    }
    static func url(_ key: String) -> URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "TinyVoiceGroup") as? String else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appendingPathComponent(key)
    }
    static func read(_ key: String) -> Link? {
        guard let url = url(key), let data = try? Data(contentsOf: url),
              let value = try? JSONDecoder().decode(Self.self, from: data),
              !value.expired else { return nil }
        return value
    }
    func send(_ key: String) {
        guard let url = Self.url(key) else { return }
        try? JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
    static func clear(_ key: String) {
        if let url = url(key) { try? FileManager.default.removeItem(at: url) }
    }
}
