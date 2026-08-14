import Foundation

struct MIMEMessage {
    var headers: [String: String]
    var parts: [MIMEMessage]
    var rawBody: Data

    var subject: String? { headers["subject"] }
    var from: String? { headers["from"] }
    var date: String? { headers["date"] }

    static func parse(_ source: String) -> MIMEMessage {
        parse(Data(source.utf8))
    }

    static func parse(_ data: Data) -> MIMEMessage {
        let (headerData, bodyData) = splitHeaderAndBody(data)
        let headers = parseHeaders(String(data: headerData, encoding: .utf8) ?? "")
        let contentType = ContentType(headers["content-type"] ?? "text/plain")

        if contentType.mediaType.hasPrefix("multipart/"), let boundary = contentType.parameters["boundary"] {
            return MIMEMessage(headers: headers, parts: splitMultipart(bodyData, boundary: boundary).map(parse), rawBody: bodyData)
        }

        return MIMEMessage(headers: headers, parts: [], rawBody: decodeBody(bodyData, transferEncoding: headers["content-transfer-encoding"]))
    }

    func bestBody() -> MailBody {
        if let html = firstPart(mediaType: "text/html") {
            return MailBody(text: html.decodedText(), isHTML: true)
        }
        if let plain = firstPart(mediaType: "text/plain") {
            return MailBody(text: plain.decodedText(), isHTML: false)
        }
        return MailBody(text: decodedText(), isHTML: false)
    }

    private func firstPart(mediaType: String) -> MIMEMessage? {
        let ownType = ContentType(headers["content-type"] ?? "text/plain").mediaType
        if ownType == mediaType {
            return self
        }

        for part in parts {
            if let match = part.firstPart(mediaType: mediaType) {
                return match
            }
        }
        return nil
    }

    private func decodedText() -> String {
        let charset = ContentType(headers["content-type"] ?? "text/plain").parameters["charset"] ?? "utf-8"
        return String.decode(rawBody, charset: charset) ?? String(data: rawBody, encoding: .utf8) ?? ""
    }

    private static func splitHeaderAndBody(_ data: Data) -> (Data, Data) {
        let bytes = [UInt8](data)
        for index in 0..<max(0, bytes.count - 3) where bytes[index...index + 3] == [13, 10, 13, 10] {
            return (Data(bytes[0..<index]), Data(bytes[(index + 4)..<bytes.count]))
        }
        for index in 0..<max(0, bytes.count - 1) where bytes[index...index + 1] == [10, 10] {
            return (Data(bytes[0..<index]), Data(bytes[(index + 2)..<bytes.count]))
        }
        return (data, Data())
    }

    private static func parseHeaders(_ text: String) -> [String: String] {
        var unfolded: [String] = []
        for line in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix(" ") || line.hasPrefix("\t"), let last = unfolded.popLast() {
                unfolded.append(last + " " + line.trimmingCharacters(in: .whitespaces))
            } else {
                unfolded.append(String(line))
            }
        }

        var headers: [String: String] = [:]
        for line in unfolded {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = decodeHeaderValue(value)
        }
        return headers
    }

    private static func decodeHeaderValue(_ value: String) -> String {
        let pattern = #"=\?([^?]+)\?([bBqQ])\?([^?]+)\?="#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return value }
        let nsRange = NSRange(value.startIndex..<value.endIndex, in: value)
        var result = value
        for match in regex.matches(in: value, range: nsRange).reversed() {
            guard match.numberOfRanges == 4,
                  let full = Range(match.range(at: 0), in: value),
                  let charsetRange = Range(match.range(at: 1), in: value),
                  let encodingRange = Range(match.range(at: 2), in: value),
                  let payloadRange = Range(match.range(at: 3), in: value) else { continue }
            let charset = String(value[charsetRange])
            let encoding = String(value[encodingRange]).lowercased()
            let payload = String(value[payloadRange])
            let data: Data?
            if encoding == "b" {
                data = Data(base64Encoded: payload, options: .ignoreUnknownCharacters)
            } else {
                data = decodeQuotedPrintable(Data(payload.replacingOccurrences(of: "_", with: " ").utf8))
            }
            if let data, let decoded = String.decode(data, charset: charset) {
                result.replaceSubrange(full, with: decoded)
            }
        }
        return result
    }

    private static func splitMultipart(_ body: Data, boundary: String) -> [Data] {
        guard let text = String(data: body, encoding: .isoLatin1) else { return [] }
        let marker = "--\(boundary)"
        var parts: [Data] = []
        let chunks = text.components(separatedBy: marker)
        for chunk in chunks.dropFirst() {
            if chunk.hasPrefix("--") { break }
            let trimmed = chunk.trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
            if !trimmed.isEmpty, let data = trimmed.data(using: .isoLatin1) {
                parts.append(data)
            }
        }
        return parts
    }

    private static func decodeBody(_ data: Data, transferEncoding: String?) -> Data {
        switch transferEncoding?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
        case "base64":
            let text = String(data: data, encoding: .ascii) ?? ""
            return Data(base64Encoded: text, options: .ignoreUnknownCharacters) ?? data
        case "quoted-printable":
            return decodeQuotedPrintable(data)
        default:
            return data
        }
    }

    private static func decodeQuotedPrintable(_ data: Data) -> Data {
        let bytes = [UInt8](data)
        var output: [UInt8] = []
        var index = 0

        while index < bytes.count {
            if bytes[index] == 61, index + 2 < bytes.count {
                if bytes[index + 1] == 13, bytes[index + 2] == 10 {
                    index += 3
                    continue
                }
                if bytes[index + 1] == 10 {
                    index += 2
                    continue
                }
                let hex = String(bytes: bytes[index + 1...index + 2], encoding: .ascii) ?? ""
                if let value = UInt8(hex, radix: 16) {
                    output.append(value)
                    index += 3
                    continue
                }
            }
            output.append(bytes[index])
            index += 1
        }

        return Data(output)
    }
}

struct MailBody {
    let text: String
    let isHTML: Bool
}

struct ContentType {
    let mediaType: String
    let parameters: [String: String]

    init(_ value: String) {
        let pieces = value.split(separator: ";", omittingEmptySubsequences: false)
        mediaType = pieces.first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "text/plain"

        var params: [String: String] = [:]
        for piece in pieces.dropFirst() {
            guard let equals = piece.firstIndex(of: "=") else { continue }
            let key = piece[..<equals].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            var value = piece[piece.index(after: equals)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if value.hasPrefix("\""), value.hasSuffix("\"") {
                value.removeFirst()
                value.removeLast()
            }
            params[key] = value
        }
        parameters = params
    }
}

extension String {
    static func decode(_ data: Data, charset: String) -> String? {
        let normalized = charset.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized == "utf-8" || normalized == "utf8" {
            return String(data: data, encoding: .utf8)
        }
        if normalized == "us-ascii" || normalized == "ascii" {
            return String(data: data, encoding: .ascii)
        }
        if normalized == "iso-8859-1" || normalized == "latin1" {
            return String(data: data, encoding: .isoLatin1)
        }

        let cfEncoding = CFStringConvertIANACharSetNameToEncoding(normalized as CFString)
        guard cfEncoding != kCFStringEncodingInvalidId else { return nil }
        let nsEncoding = CFStringConvertEncodingToNSStringEncoding(cfEncoding)
        return String(data: data, encoding: String.Encoding(rawValue: nsEncoding))
    }
}
