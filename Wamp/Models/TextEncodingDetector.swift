import Foundation

enum TextEncodingDetector {
    struct Result {
        let text: String
        let encoding: String.Encoding
        let usedLossyConversion: Bool
    }

    nonisolated static func decode(
        _ data: Data, candidates: [String.Encoding], allowLossyConversion: Bool = false
    ) -> Result? {
        if let text = String(data: data, encoding: .utf8) {
            return Result(text: text, encoding: .utf8, usedLossyConversion: false)
        }

        var options: [StringEncodingDetectionOptionsKey: Any] = [
            .suggestedEncodingsKey: candidates.map { NSNumber(value: $0.rawValue) },
            .useOnlySuggestedEncodingsKey: true
        ]
        if !allowLossyConversion { options[.allowLossyKey] = false }
        var converted: NSString?
        var lossy: ObjCBool = false
        let encoding = NSString.stringEncoding(
            for: data, encodingOptions: options,
            convertedString: &converted, usedLossyConversion: &lossy
        )
        guard encoding != 0, let text = converted as String? else { return nil }
        return Result(text: text, encoding: String.Encoding(rawValue: encoding), usedLossyConversion: lossy.boolValue)
    }
}
