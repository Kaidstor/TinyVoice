import Foundation

func vocabularyEntries(_ terms: String) -> [String] {
    let pattern = #/"[^"\r\n]+"|«[^»\r\n]+»|“[^”\r\n]+”|\S+/#
    let delimiters = CharacterSet(charactersIn: "\"«»“”").union(.whitespaces)
    return terms.matches(of: pattern)
        .map { terms[$0.range].trimmingCharacters(in: delimiters) }
        .filter { !$0.isEmpty }
}

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

actor Engine {
    private var model: OpaquePointer?
    deinit { if let model { tinyasr_free(model) } }

    func compare(_ samples: [Float], terms: String, weight: Float, both: Bool = true) throws -> [String] {
        var err = [CChar](repeating: 0, count: 512)
        if model == nil {
            guard let asr = Bundle.main.path(forResource: "en-ru-uk", ofType: "tzf"),
                  let vad = Bundle.main.path(forResource: "silero_vad", ofType: "onnx") else {
                throw Failure("Файлы модели не найдены")
            }
            model = tinyasr_load_file(asr, vad, &err, 512)
        }
        guard let model else { throw Failure(String(cString: err)) }
        return try (both ? [true, false] : [true]).map { hinted in
            guard let file = tinyasr_file_new(model, "ru", 4, &err, 512) else { throw Failure(String(cString: err)) }
            defer { tinyasr_file_free(file) }
            let entries = hinted ? vocabularyEntries(terms) : []
            if !entries.isEmpty {
                let phrases = entries.map { $0.hasPrefix("@") ? String($0.dropFirst()) : $0 }
                tinyasr_file_set_phrases(file, phrases.joined(separator: "\n"), weight)
            }
            struct Word: Decodable { let text: String }
            var words = [String]()
            func drain() throws {
                while let ptr = tinyasr_file_next(file) {
                    let data = Data(String(cString: ptr).utf8)
                    words += try JSONDecoder().decode([Word].self, from: data).map(\.text)
                }
            }
            try samples.withUnsafeBufferPointer { pcm in
                for i in stride(from: 0, to: pcm.count, by: 16000) {
                    tinyasr_file_push(file, pcm.baseAddress! + i, min(16000, pcm.count - i))
                    try drain()
                }
            }
            tinyasr_file_finish(file)
            try drain()
            var result = words.joined(separator: " ")
            // The Russian token set cannot encode @ in scoped package names.
            for entry in entries where entry.hasPrefix("@") && entry.contains("/") {
                let name = NSRegularExpression.escapedPattern(for: String(entry.dropFirst()))
                let pattern = #"(?i)(?<![\p{L}\p{N}_@./-])"# + name + #"(?![\p{L}\p{N}_/-])"#
                result = result.replacingOccurrences(of: pattern, with: NSRegularExpression.escapedTemplate(for: entry), options: .regularExpression)
            }
            return result
        }
    }
}
