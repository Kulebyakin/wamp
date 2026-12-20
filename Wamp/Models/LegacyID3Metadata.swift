import Foundation

enum LegacyID3Metadata {
    private nonisolated static let keys = [
        "TT2": "TIT2", "TP1": "TPE1", "TAL": "TALB", "TCO": "TCON",
        "TIT2": "TIT2", "TPE1": "TPE1", "TALB": "TALB", "TCON": "TCON"
    ]
    private nonisolated static let maximumTagSize = 16 * 1024 * 1024
    private nonisolated static let maximumTextSize = 64 * 1024
    private nonisolated static let minimumCyrillicLetters = 4

    nonisolated static func read(from url: URL) -> [String: String] {
        guard let file = try? FileHandle(forReadingFrom: url) else { return [:] }
        defer { try? file.close() }
        guard let fileSize = try? file.seekToEnd(),
              (try? file.seek(toOffset: 0)) != nil else { return [:] }
        var fields: [String: Data] = [:]
        var presentKeys = Set<String>()
        var canReadV1 = true

        if let header = try? file.read(upToCount: 10), header.starts(with: "ID3".utf8) {
            canReadV1 = false
            let bytes = Array(header)
            if bytes.count == 10, (2...4).contains(bytes[3]),
               let size = integer(bytes[6..<10], syncsafe: true),
               size <= maximumTagSize, UInt64(size) <= fileSize - 10 {
                let version = Int(bytes[3])
                let reader = TagReader(file: file, size: size, unsynchronised: version < 4 && bytes[5] & 0x80 != 0)
                canReadV1 = readFrames(reader, version: version, flags: bytes[5],
                                      fields: &fields, presentKeys: &presentKeys)
            }
        }

        if canReadV1, fileSize >= 128,
           (try? file.seek(toOffset: fileSize - 128)) != nil,
           let tag = try? file.read(upToCount: 128), tag.count == 128,
           tag.prefix(3) == Data("TAG".utf8) {
            for (key, start) in [("TIT2", 3), ("TPE1", 33), ("TALB", 63)] where !presentKeys.contains(key) {
                fields[key] = tag.subdata(in: start..<(start + 30))
            }
        }
        return decode(fields)
    }

    private nonisolated static func readFrames(
        _ reader: TagReader, version: Int, flags: UInt8,
        fields: inout [String: Data], presentKeys: inout Set<String>
    ) -> Bool {
        if version == 2 && flags & 0x40 != 0 { return false }
        if version >= 3 && flags & 0x40 != 0 {
            guard let header = reader.read(4),
                  let size = integer(Array(header)[...], syncsafe: version == 4) else { return false }
            let remainingSize = version == 3 ? size : size - 4
            guard remainingSize >= (version == 3 ? 6 : 2), reader.skip(remainingSize) else { return false }
        }

        let headerSize = version == 2 ? 6 : 10
        let keySize = version == 2 ? 3 : 4
        while reader.remaining > 0 {
            guard let firstByte = reader.read(1)?.first else { return reader.remaining == 0 }
            if firstByte == 0 { return reader.consumeZeroPadding() }
            guard let rest = reader.read(headerSize - 1) else { return false }
            let bytes = [firstByte] + Array(rest)
            let keyBytes = bytes[0..<keySize]
            guard keyBytes.allSatisfy({ (65...90).contains($0) || (48...57).contains($0) }),
                  let frameID = String(bytes: keyBytes, encoding: .ascii),
                  let size = integer(bytes[keySize..<(headerSize - (version == 2 ? 0 : 2))], syncsafe: version == 4),
                  size <= reader.remaining else { return false }
            if size == 0 { continue }
            let formatFlags = version == 2 ? 0 : bytes[9]
            let unsupported: UInt8 = version == 3 ? 0xC0 : 0x0C
            guard let key = keys[frameID], presentKeys.insert(key).inserted,
                  formatFlags & unsupported == 0, size <= maximumTextSize else {
                guard reader.skip(size) else { return false }
                continue
            }
            guard let data = reader.read(size) else { return false }
            var payload = Array(data)
            if version == 4 && (flags & 0x80 != 0 || formatFlags & 0x02 != 0) {
                payload = deunsynchronise(payload)
            }
            var prefix = 0
            if formatFlags & (version == 3 ? 0x20 : 0x40) != 0 { prefix += 1 }
            if version == 4 && formatFlags & 0x01 != 0 { prefix += 4 }
            guard payload.count > prefix, payload[prefix] == 0 else { continue }
            fields[key] = Data(payload.dropFirst(prefix + 1))
        }
        return reader.consumeZeroPadding()
    }

    nonisolated static func decode(_ fields: [String: Data]) -> [String: String] {
        var result: [String: String] = [:]
        var legacyFields: [String: Data] = [:]
        for (key, data) in fields {
            let bytes = Data(data.prefix { $0 != 0 })
            guard bytes.contains(where: { $0 >= 128 }) else { continue }
            if let text = String(data: bytes, encoding: .utf8) {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { result[key] = trimmed }
            } else {
                let letters = bytes.filter { isCyrillicLetterByte($0) }.count
                let latinLetters = bytes.filter { (65...90).contains($0) || (97...122).contains($0) }.count
                guard letters > latinLetters else { continue }
                // Very short fields need context; longer fields must also agree individually.
                if letters >= minimumCyrillicLetters {
                    guard TextEncodingDetector.decode(bytes, candidates: [.windowsCP1251, .windowsCP1252])?.encoding == .windowsCP1251 else {
                        continue
                    }
                }
                legacyFields[key] = bytes
            }
        }

        var sample = Data()
        for key in legacyFields.keys.sorted() {
            sample.append(legacyFields[key]!)
            sample.append(10)
        }
        let highBytes = sample.filter { $0 >= 128 }.count
        let letters = sample.filter { isCyrillicLetterByte($0) }.count
        guard letters >= minimumCyrillicLetters, Double(letters) >= Double(highBytes) * 0.8,
              let detected = TextEncodingDetector.decode(sample, candidates: [.windowsCP1251, .windowsCP1252]),
              detected.encoding == .windowsCP1251 else { return result }
        for (key, bytes) in legacyFields {
            guard let text = String(data: bytes, encoding: .windowsCP1251) else { continue }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { result[key] = trimmed }
        }
        return result
    }

    private nonisolated static func isCyrillicLetterByte(_ byte: UInt8) -> Bool {
        byte >= 0xC0 || byte == 0xA8 || byte == 0xB8
    }

    private nonisolated static func integer(_ bytes: ArraySlice<UInt8>, syncsafe: Bool) -> Int? {
        if syncsafe && bytes.contains(where: { $0 >= 128 }) { return nil }
        return bytes.reduce(0) { ($0 << (syncsafe ? 7 : 8)) | Int($1) }
    }

    private nonisolated static func deunsynchronise(_ bytes: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            result.append(byte)
            index += 1
            if byte == 0xFF && index < bytes.count && bytes[index] == 0 { index += 1 }
        }
        return result
    }

    private nonisolated final class TagReader {
        private let file: FileHandle
        private(set) var remaining: Int
        private let unsynchronised: Bool
        private var buffer = Data()
        private var bufferIndex = 0
        private var previousWasFF = false

        init(file: FileHandle, size: Int, unsynchronised: Bool) {
            self.file = file
            remaining = size
            self.unsynchronised = unsynchronised
        }

        func read(_ count: Int) -> Data? {
            guard count >= 0, count <= remaining else { return nil }
            if !unsynchronised {
                guard let bytes = try? file.read(upToCount: count) else { return nil }
                remaining -= bytes.count
                return bytes.count == count ? bytes : nil
            }
            var result = Data()
            result.reserveCapacity(count)
            while result.count < count {
                if bufferIndex == buffer.count {
                    guard let bytes = try? file.read(upToCount: min(4096, remaining)), !bytes.isEmpty else { return nil }
                    buffer = bytes
                    bufferIndex = 0
                }
                let byte = buffer[bufferIndex]
                bufferIndex += 1
                remaining -= 1
                if previousWasFF && byte == 0 {
                    previousWasFF = false
                    continue
                }
                previousWasFF = byte == 0xFF
                result.append(byte)
            }
            return result
        }

        func skip(_ count: Int) -> Bool {
            guard count >= 0, count <= remaining else { return false }
            if !unsynchronised {
                guard let offset = try? file.offset(),
                      (try? file.seek(toOffset: offset + UInt64(count))) != nil else { return false }
                remaining -= count
                return true
            }
            var left = count
            while left > 0 {
                let chunk = min(left, 4096)
                guard read(chunk) != nil else { return false }
                left -= chunk
            }
            return true
        }

        func consumeZeroPadding() -> Bool {
            guard buffer.dropFirst(bufferIndex).allSatisfy({ $0 == 0 }) else { return false }
            remaining -= buffer.count - bufferIndex
            buffer = Data()
            bufferIndex = 0
            while remaining > 0 {
                guard let bytes = try? file.read(upToCount: min(4096, remaining)),
                      !bytes.isEmpty, bytes.allSatisfy({ $0 == 0 }) else { return false }
                remaining -= bytes.count
            }
            return true
        }
    }
}
