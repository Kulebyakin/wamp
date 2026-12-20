import Foundation

enum CueDecoder {
    struct Result {
        let text: String
        let encoding: String.Encoding
    }

    static func decode(_ data: Data) throws -> Result {
        // BOM detection
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            let body = data.dropFirst(3)
            guard let s = String(data: body, encoding: .utf8) else { throw CueParseError.encoding }
            return Result(text: s, encoding: .utf8)
        }
        if data.starts(with: [0xFF, 0xFE]) {
            let body = data.dropFirst(2)
            guard let s = String(data: body, encoding: .utf16LittleEndian) else { throw CueParseError.encoding }
            return Result(text: s, encoding: .utf16LittleEndian)
        }
        if data.starts(with: [0xFE, 0xFF]) {
            let body = data.dropFirst(2)
            guard let s = String(data: body, encoding: .utf16BigEndian) else { throw CueParseError.encoding }
            return Result(text: s, encoding: .utf16BigEndian)
        }

        if let result = TextEncodingDetector.decode(
            data, candidates: [.shiftJIS, .windowsCP1251, .windowsCP1252, .isoLatin1],
            allowLossyConversion: true
        ) {
            #if DEBUG
            if result.usedLossyConversion {
                debugLog("⚠️ lossy conversion using \(result.encoding)")
            }
            #endif
            return Result(text: result.text, encoding: result.encoding)
        }

        // Last-resort lossy CP-1252.
        if let s = String(data: data, encoding: .windowsCP1252) {
            #if DEBUG
            debugLog("⚠️ last-resort CP-1252 fallback")
            #endif
            return Result(text: s, encoding: .windowsCP1252)
        }
        throw CueParseError.encoding
    }
}
