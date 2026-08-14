import Foundation

protocol Translator {
    func translate(_ segments: [String], targetLanguage: String) async throws -> [String]
}

struct DryRunTranslator: Translator {
    func translate(_ segments: [String], targetLanguage: String) async throws -> [String] {
        segments
    }
}

struct OpenAITranslator: Translator {
    let model: String
    let timeoutSeconds: TimeInterval
    let maxTokens: Int

    func translate(_ segments: [String], targetLanguage: String) async throws -> [String] {
        guard let apiKey = ProcessInfo.processInfo.environment["OPENAI_API_KEY"], !apiKey.isEmpty else {
            throw UsageError("OPENAI_API_KEY is not set. Use --dry-run to test extraction without translation.")
        }

        let prompt = """
        Translate each string in the JSON array to \(targetLanguage).
        Preserve meaning, tone, numbers, URLs, and product names.
        Do not explain. Do not include reasoning. Return only a JSON array of strings, in the same order and with the same count.

        \(try jsonString(segments))
        """

        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!)
        request.httpMethod = "POST"
        request.timeoutInterval = timeoutSeconds
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model,
            "max_output_tokens": maxTokens,
            "store": false,
            "input": prompt
        ])

        let (data, response) = try await HTTPClient.data(for: request, timeoutSeconds: timeoutSeconds)
        guard let http = response as? HTTPURLResponse else {
            throw UsageError("OpenAI API did not return an HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw UsageError("OpenAI API failed with HTTP \(http.statusCode): \(body)")
        }

        let output = try extractOutputText(from: data)
        let cleaned = stripCodeFence(output)
        guard let decoded = try JSONSerialization.jsonObject(with: Data(cleaned.utf8)) as? [String],
              decoded.count == segments.count else {
            throw UsageError("translation response was not a JSON array with \(segments.count) strings: \(output)")
        }
        return decoded
    }

    private func jsonString(_ value: [String]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted])
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    private func extractOutputText(from data: Data) throws -> String {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw UsageError("OpenAI API returned invalid JSON")
        }

        if let outputText = object["output_text"] as? String {
            return outputText
        }

        if let output = object["output"] as? [[String: Any]] {
            var pieces: [String] = []
            for item in output {
                guard let content = item["content"] as? [[String: Any]] else { continue }
                for part in content {
                    if let text = part["text"] as? String {
                        pieces.append(text)
                    }
                }
            }
            if !pieces.isEmpty {
                return pieces.joined(separator: "\n")
            }
        }

        throw UsageError("OpenAI API response did not include output text")
    }

    private func stripCodeFence(_ value: String) -> String {
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            text = text.replacingOccurrences(of: #"^```(?:json)?\s*"#, with: "", options: .regularExpression)
            text = text.replacingOccurrences(of: #"\s*```$"#, with: "", options: .regularExpression)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct OSSCompatibleTranslator: Translator {
    let baseURL: String
    let model: String
    let timeoutSeconds: TimeInterval
    let maxTokens: Int

    func translate(_ segments: [String], targetLanguage: String) async throws -> [String] {
        let data = try await performRequest(segments: segments, targetLanguage: targetLanguage, useResponseFormat: true)

        let output = try extractChatCompletionText(from: data, segments: segments)
        let cleaned = stripCodeFence(output)
        guard let decoded = try decodeTranslations(cleaned),
              decoded.count == segments.count else {
            throw UsageError("compatible API response was not a translation JSON value with \(segments.count) strings: \(output)")
        }
        return decoded
    }

    private func performRequest(segments: [String], targetLanguage: String, useResponseFormat: Bool) async throws -> Data {
        var request = URLRequest(url: try endpointURL())
        request.httpMethod = "POST"
        request.timeoutInterval = timeoutSeconds
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        if let apiKey = ProcessInfo.processInfo.environment["LM_STUDIO_API_KEY"], !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        var payload: [String: Any] = [
            "model": model,
            "temperature": 0.1,
            "max_tokens": maxTokens,
            "messages": [
                [
                    "role": "system",
                    "content": "You are a translation engine. Return only JSON in the assistant message content."
                ],
                [
                    "role": "user",
                    "content": """
                    Translate each string in the JSON array to \(targetLanguage).
                    Preserve meaning, tone, numbers, URLs, and product names.
                    Do not include analysis, markdown, bullets, or commentary.
                    Return exactly this JSON shape, with the same order and count:
                    {"translations":["..."]}

                    \(try jsonString(segments))
                    """
                ]
            ]
        ]

        if useResponseFormat {
            payload["response_format"] = jsonSchemaResponseFormat(expectedCount: segments.count)
        }

        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await HTTPClient.data(for: request, timeoutSeconds: timeoutSeconds)
        guard let http = response as? HTTPURLResponse else {
            throw UsageError("compatible API did not return an HTTP response")
        }
        if http.statusCode == 400, useResponseFormat {
            return try await performRequest(segments: segments, targetLanguage: targetLanguage, useResponseFormat: false)
        }

        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw UsageError("compatible API failed with HTTP \(http.statusCode): \(body)")
        }

        return data
    }

    private func endpointURL() throws -> URL {
        let trimmed = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(trimmed)/chat/completions") else {
            throw UsageError("invalid --oss-base-url: \(baseURL)")
        }
        return url
    }

    private func jsonString(_ value: [String]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted])
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    private func jsonSchemaResponseFormat(expectedCount: Int) -> [String: Any] {
        [
            "type": "json_schema",
            "json_schema": [
                "name": "translation_result",
                "schema": [
                    "type": "object",
                    "properties": [
                        "translations": [
                            "type": "array",
                            "items": ["type": "string"],
                            "minItems": expectedCount,
                            "maxItems": expectedCount
                        ]
                    ],
                    "required": ["translations"],
                    "additionalProperties": false
                ]
            ]
        ]
    }

    private func extractChatCompletionText(from data: Data, segments: [String]) throws -> String {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any] else {
            throw UsageError("compatible API response did not include choices[0].message.content")
        }

        let content = (message["content"] as? String) ?? ""
        if !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return content
        }

        if let reasoning = message["reasoning_content"] as? String,
           !reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let recovered = recoverTranslations(fromReasoning: reasoning, segments: segments) {
                return try jsonString(recovered)
            }
            throw UsageError("compatible API returned reasoning_content but no final JSON content, and no complete translation list could be recovered. Try a non-reasoning/instruct model, lower --max-tokens, or use a model that follows JSON-only replies.")
        }

        throw UsageError("compatible API returned empty message content")
    }

    private func decodeTranslations(_ value: String) throws -> [String]? {
        let object = try JSONSerialization.jsonObject(with: Data(value.utf8))
        if let array = object as? [String] {
            return array
        }
        if let dictionary = object as? [String: Any],
           let translations = dictionary["translations"] as? [String] {
            return translations
        }
        return nil
    }

    private func recoverTranslations(fromReasoning reasoning: String, segments: [String]) -> [String]? {
        if let decoded = try? decodeTranslations(stripCodeFence(reasoning)), decoded.count == segments.count {
            return decoded
        }

        if let recovered = recoverQuotedMappings(from: reasoning, segments: segments) {
            return recovered
        }

        if let recovered = recoverArrowMappings(from: reasoning, segments: segments) {
            return recovered
        }

        guard let regex = try? NSRegularExpression(pattern: #"(?m)^\s*\d+\.\s*"((?:[^"\\]|\\.)*)"\s*$"#) else {
            return nil
        }
        let nsRange = NSRange(reasoning.startIndex..<reasoning.endIndex, in: reasoning)
        let matches = regex.matches(in: reasoning, range: nsRange)
        let recovered = matches.compactMap { match -> String? in
            guard let range = Range(match.range(at: 1), in: reasoning) else { return nil }
            let json = "[\"\(reasoning[range])\"]"
            return (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String])?.first
        }

        guard recovered.count == segments.count else { return nil }
        return recovered
    }

    private func recoverQuotedMappings(from reasoning: String, segments: [String]) -> [String]? {
        let pattern = #"(?m)^\s*\*\s*"((?:[^"\\]|\\.)*)"\s*:\s*"((?:[^"\\]|\\.)*)""#
        return recoverMappings(from: reasoning, segments: segments, pattern: pattern)
    }

    private func recoverArrowMappings(from reasoning: String, segments: [String]) -> [String]? {
        let pattern = #"(?m)^\s*(?:\*\s*)?(?:\d+\.\s*)?"((?:[^"\\]|\\.)*)"\s*(?:->|:)\s*"((?:[^"\\]|\\.)*)""#
        return recoverMappings(from: reasoning, segments: segments, pattern: pattern)
    }

    private func recoverMappings(from reasoning: String, segments: [String], pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }

        var translationsBySource: [String: String] = [:]
        let nsRange = NSRange(reasoning.startIndex..<reasoning.endIndex, in: reasoning)
        for match in regex.matches(in: reasoning, range: nsRange) {
            guard let sourceRange = Range(match.range(at: 1), in: reasoning),
                  let translationRange = Range(match.range(at: 2), in: reasoning),
                  let source = decodeJSONStringLiteral(String(reasoning[sourceRange])),
                  let translation = decodeJSONStringLiteral(String(reasoning[translationRange])) else {
                continue
            }

            if segments.contains(source), translationsBySource[source] == nil {
                translationsBySource[source] = translation
            }
        }

        let recovered = segments.map { translationsBySource[$0] }
        guard recovered.allSatisfy({ $0 != nil }) else {
            return nil
        }
        return recovered.map { $0! }
    }

    private func decodeJSONStringLiteral(_ value: String) -> String? {
        (try? JSONSerialization.jsonObject(with: Data("[\"\(value)\"]".utf8)) as? [String])?.first
    }

    private func stripCodeFence(_ value: String) -> String {
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            text = text.replacingOccurrences(of: #"^```(?:json)?\s*"#, with: "", options: .regularExpression)
            text = text.replacingOccurrences(of: #"\s*```$"#, with: "", options: .regularExpression)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum HTTPClient {
    static func data(for request: URLRequest, timeoutSeconds: TimeInterval) async throws -> (Data, URLResponse) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeoutSeconds
        configuration.timeoutIntervalForResource = timeoutSeconds
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        return try await session.data(for: request)
    }
}
