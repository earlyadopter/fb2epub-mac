import Foundation

struct DecodedXML {
    /// The document as text, with its XML declaration rewritten to say UTF-8.
    let text: String
    /// Name of the encoding actually used to decode the bytes.
    let encoding: String
    /// True when the declared encoding was wrong and another one was used instead.
    let guessed: Bool
    /// Invalid UTF-8 byte sequences replaced with U+FFFD (damaged or truncated files).
    var replaced = 0

    var data: Data { Data(text.utf8) }
}

/// Turns raw FB2 bytes into UTF-8 XML.
///
/// Older Russian FB2 files are often windows-1251 (sometimes KOI8-R or CP866). Instead of
/// relying on the XML parser's encoding support, the bytes are decoded here with an explicit
/// encoding: BOM → `encoding=` in the XML declaration → UTF-8, with a windows-1251 fallback.
enum XMLDecoding {
    static func decode(_ raw: Data) throws -> DecodedXML {
        var body = raw
        var encoding: String.Encoding = .utf8
        var name = "UTF-8"
        var declaredSingleByte = false

        if raw.starts(with: [0xEF, 0xBB, 0xBF]) {
            body = Data(raw.dropFirst(3))
        } else if raw.starts(with: [0xFF, 0xFE]) {
            encoding = .utf16LittleEndian; name = "UTF-16LE"; body = Data(raw.dropFirst(2))
        } else if raw.starts(with: [0xFE, 0xFF]) {
            encoding = .utf16BigEndian; name = "UTF-16BE"; body = Data(raw.dropFirst(2))
        } else if raw.starts(with: [0x3C, 0x00, 0x3F, 0x00]) {
            encoding = .utf16LittleEndian; name = "UTF-16LE"
        } else if raw.starts(with: [0x00, 0x3C, 0x00, 0x3F]) {
            encoding = .utf16BigEndian; name = "UTF-16BE"
        } else if let declared = declaredEncoding(raw) {
            let cfEncoding = CFStringConvertIANACharSetNameToEncoding(declared as CFString)
            guard cfEncoding != kCFStringEncodingInvalidId else {
                throw ConversionError.unsupportedEncoding(declared)
            }
            encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
            name = declared
            declaredSingleByte = ![.utf8, .utf16, .utf16LittleEndian, .utf16BigEndian].contains(encoding)
        }

        var guessed = false
        var text: String?
        // A file re-saved as UTF-8 that still declares windows-1251 would otherwise turn into
        // mojibake. Real single-byte Cyrillic text is never valid multi-byte UTF-8.
        if declaredSingleByte, body.contains(where: { $0 >= 0x80 }), let utf8 = String(data: body, encoding: .utf8) {
            text = utf8; name = "UTF-8"; guessed = true
        } else {
            text = String(data: body, encoding: encoding)
        }
        var replaced = 0
        if text == nil, encoding != .utf8 {
            if let utf8 = String(data: body, encoding: .utf8) { text = utf8; name = "UTF-8"; guessed = true }
        }
        if text == nil {
            // Mostly-valid UTF-8 with a few damaged bytes (e.g. a truncated download) stays
            // UTF-8; only text that clearly is not UTF-8 is treated as windows-1251.
            let lossy = String(decoding: body, as: UTF8.self)
            var bad = 0, nonASCII = 0
            for scalar in lossy.unicodeScalars where scalar.value > 0x7F {
                if scalar == "\u{FFFD}" { bad += 1 } else { nonASCII += 1 }
            }
            if bad * 20 < nonASCII {
                text = lossy; replaced = bad
                if encoding != .utf8 { name = "UTF-8"; guessed = true }
            } else if let cp1251 = String(data: body, encoding: .windowsCP1251) {
                text = cp1251; name = "windows-1251"; guessed = true
            } else {
                text = lossy; replaced = bad
            }
        }
        guard var result = text else { throw ConversionError.undecodable(name) }
        if result.hasPrefix("\u{FEFF}") { result.removeFirst() }
        return DecodedXML(text: rewriteDeclaration(result), encoding: name, guessed: guessed, replaced: replaced)
    }

    static func declaredEncoding(_ raw: Data) -> String? {
        let head = String(decoding: raw.prefix(256), as: UTF8.self)
        guard head.hasPrefix("<?xml"), let end = head.range(of: "?>") else { return nil }
        let declaration = head[..<end.lowerBound]
        guard let match = declaration.firstMatch(of: #/encoding\s*=\s*["']([A-Za-z0-9._:\-]+)["']/#) else {
            return nil
        }
        return String(match.1)
    }

    static func rewriteDeclaration(_ text: String) -> String {
        guard text.hasPrefix("<?xml"), let end = text.range(of: "?>") else { return text }
        return "<?xml version=\"1.0\" encoding=\"UTF-8\"?>" + text[end.upperBound...]
    }

    /// Best-effort repair for the two most common FB2 defects: a bare `&` and HTML-only
    /// entities such as `&nbsp;`. Used only after a strict parse has failed.
    static func repair(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.utf8.count + 64)
        var index = text.startIndex
        while let amp = text[index...].firstIndex(of: "&") {
            out += text[index..<amp]
            let rest = text[text.index(after: amp)...]
            if let match = rest.prefixMatch(of: #/([A-Za-z][A-Za-z0-9]{0,31});/#) {
                let name = String(match.1)
                if ["amp", "lt", "gt", "quot", "apos"].contains(name) {
                    out += "&\(name);"
                } else if let code = htmlEntities[name] {
                    out += "&#\(code);"
                } else {
                    out += "&amp;\(name);"
                }
                index = match.range.upperBound
            } else if let match = rest.prefixMatch(of: #/#(?:[0-9]{1,7}|[xX][0-9A-Fa-f]{1,6});/#) {
                out += "&" + rest[match.range]
                index = match.range.upperBound
            } else {
                out += "&amp;"
                index = text.index(after: amp)
            }
        }
        out += text[index...]
        return out
    }

    static let htmlEntities: [String: UInt32] = [
        "nbsp": 160, "iexcl": 161, "cent": 162, "pound": 163, "sect": 167, "copy": 169, "laquo": 171,
        "shy": 173, "reg": 174, "deg": 176, "plusmn": 177, "para": 182, "middot": 183, "raquo": 187,
        "frac14": 188, "frac12": 189, "frac34": 190, "times": 215, "divide": 247,
        "ensp": 8194, "emsp": 8195, "thinsp": 8201, "ndash": 8211, "mdash": 8212,
        "lsquo": 8216, "rsquo": 8217, "sbquo": 8218, "ldquo": 8220, "rdquo": 8221, "bdquo": 8222,
        "dagger": 8224, "Dagger": 8225, "bull": 8226, "hellip": 8230, "permil": 8240, "prime": 8242,
        "lsaquo": 8249, "rsaquo": 8250, "euro": 8364, "trade": 8482, "minus": 8722, "numero": 8470,
    ]
}
