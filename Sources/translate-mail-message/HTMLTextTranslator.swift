import Foundation

struct HTMLTextTranslator {
    let translator: Translator
    let targetLanguage: String

    func translateHTML(_ html: String) async throws -> String {
        let tokens = HTML.tokenize(html)
        let entries = HTML.translatableTextEntries(in: tokens)

        guard !entries.isEmpty else { return html }

        var translatedByTokenIndex: [Int: String] = [:]
        for batch in entries.batched(maxItems: 12, maxCharacters: 4_000) {
            let translations = try await translator.translate(batch.map(\.text), targetLanguage: targetLanguage)
            guard translations.count == batch.count else {
                throw UsageError("translation response count mismatch: expected \(batch.count), got \(translations.count)")
            }
            for (entry, translation) in zip(batch, translations) {
                translatedByTokenIndex[entry.tokenIndex] = translation
            }
        }

        var output = ""

        for (index, token) in tokens.enumerated() {
            switch token {
            case let .tag(value):
                output += value
            case let .text(value):
                if let translated = translatedByTokenIndex[index] {
                    output += HTML.escape(translated)
                } else {
                    output += value
                }
            }
        }

        return output
    }
}

enum HTMLToken {
    case tag(String)
    case text(String)
}

struct HTMLTextEntry {
    let tokenIndex: Int
    let text: String
    let context: [String]
}

enum HTML {
    static func tokenize(_ html: String) -> [HTMLToken] {
        var tokens: [HTMLToken] = []
        var buffer = ""
        var inTag = false
        var index = html.startIndex

        while index < html.endIndex {
            let char = html[index]
            if char == "<" {
                if !buffer.isEmpty {
                    tokens.append(inTag ? .tag(buffer) : .text(buffer))
                    buffer.removeAll()
                }
                inTag = true
                buffer.append(char)
            } else if char == ">", inTag {
                buffer.append(char)
                tokens.append(.tag(buffer))
                buffer.removeAll()
                inTag = false
            } else {
                buffer.append(char)
            }
            index = html.index(after: index)
        }

        if !buffer.isEmpty {
            tokens.append(inTag ? .tag(buffer) : .text(buffer))
        }
        return tokens
    }

    static func translatableTextEntries(in tokens: [HTMLToken]) -> [HTMLTextEntry] {
        var entries: [HTMLTextEntry] = []
        var skippedElements: [String] = []
        var elementStack: [String] = []

        for (index, token) in tokens.enumerated() {
            switch token {
            case let .tag(value):
                updateSkippedElements(value, skippedElements: &skippedElements)
                updateElementStack(value, elementStack: &elementStack)
            case let .text(value):
                guard skippedElements.isEmpty else { continue }
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, shouldTranslate(trimmed) else { continue }
                entries.append(HTMLTextEntry(tokenIndex: index, text: unescape(value), context: elementStack))
            }
        }

        return entries
    }

    private static func updateSkippedElements(_ tag: String, skippedElements: inout [String]) {
        let lowered = tag.lowercased()
        for name in ["style", "script", "noscript"] {
            if lowered.range(of: #"^<\s*\#(name)(\s|>|/)"#, options: .regularExpression) != nil,
               !lowered.contains("/>") {
                skippedElements.append(name)
                return
            }

            if lowered.range(of: #"^<\s*/\s*\#(name)\s*>"#, options: .regularExpression) != nil,
               let lastIndex = skippedElements.lastIndex(of: name) {
                skippedElements.remove(at: lastIndex)
                return
            }
        }
    }

    private static func updateElementStack(_ tag: String, elementStack: inout [String]) {
        guard let parsed = parseTag(tag), parsed.name.hasPrefix("!") == false, parsed.name.hasPrefix("?") == false else {
            return
        }

        if parsed.isClosing {
            if let index = elementStack.lastIndex(of: parsed.name) {
                elementStack.removeSubrange(index..<elementStack.endIndex)
            }
            return
        }

        guard parsed.isSelfClosing == false else { return }
        elementStack.append(parsed.name)
    }

    private static func parseTag(_ tag: String) -> (name: String, isClosing: Bool, isSelfClosing: Bool)? {
        guard tag.hasPrefix("<"), tag.hasSuffix(">") else { return nil }
        var body = tag.dropFirst().dropLast().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }

        let isClosing = body.hasPrefix("/")
        if isClosing {
            body = body.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let name = body.prefix { character in
            character.isLetter || character.isNumber || character == "-" || character == "!" || character == "?"
        }.lowercased()
        guard !name.isEmpty else { return nil }

        return (String(name), isClosing, tag.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("/>"))
    }

    private static func shouldTranslate(_ text: String) -> Bool {
        if text.count <= 1 { return false }
        if text.range(of: #"[A-Za-z\u{3040}-\u{30ff}\u{3130}-\u{318f}\u{3400}-\u{9fff}\u{ac00}-\u{d7af}]"#, options: .regularExpression) == nil {
            return false
        }
        if looksLikeCSS(text) || looksLikeURLOnly(text) {
            return false
        }
        return true
    }

    private static func looksLikeCSS(_ text: String) -> Bool {
        let lowered = text.lowercased()
        if lowered.contains("{") && lowered.contains("}") { return true }
        if lowered.contains("@media") || lowered.contains("@import") { return true }
        let cssHints = ["border-collapse", "font-family", "padding:", "margin:", "display:", "mso-", "!important"]
        return cssHints.contains { lowered.contains($0) }
    }

    private static func looksLikeURLOnly(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") || trimmed.hasPrefix("mailto:")
    }

    static func escape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func unescape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}

extension Array where Element == HTMLTextEntry {
    func batched(maxItems: Int, maxCharacters: Int) -> [[HTMLTextEntry]] {
        var batches: [[HTMLTextEntry]] = []
        var current: [HTMLTextEntry] = []
        var currentCharacters = 0

        for entry in self {
            let wouldOverflowItems = current.count >= maxItems
            let wouldOverflowCharacters = !current.isEmpty && currentCharacters + entry.text.count > maxCharacters
            if wouldOverflowItems || wouldOverflowCharacters {
                batches.append(current)
                current = []
                currentCharacters = 0
            }

            current.append(entry)
            currentCharacters += entry.text.count
        }

        if !current.isEmpty {
            batches.append(current)
        }
        return batches
    }
}
