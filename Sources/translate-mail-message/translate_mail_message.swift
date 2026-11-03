import Darwin
import Foundation

@main
struct TranslateMailMessage {
    static func main() async {
        if CommandLine.arguments.contains("--help") || CommandLine.arguments.contains("-h") {
            print(Options.usage)
            return
        }

        do {
            let options = try Options.parse(CommandLine.arguments)
            if options.shouldCheckAPIAvailability {
                try await APIPreflight.check(options: options)
            }
            let source = try MailSourceLoader.load(options: options)
            let message = MIMEMessage.parse(source)
            if let dumpSegmentsPath = options.dumpSegmentsPath {
                try SegmentDumper.dump(message: message, to: dumpSegmentsPath)
                return
            }
            let rendered = try await Renderer(options: options).render(message: message)
            try OutputWriter.write(rendered, options: options)
        } catch let error as UsageError {
            fputs("\(error.message)\n\n\(Options.usage)\n", stderr)
            Foundation.exit(2)
        } catch let error as RuntimeError {
            fputs("error: \(error.message)\n", stderr)
            Foundation.exit(1)
        } catch {
            fputs("error: \(error.localizedDescription)\n", stderr)
            Foundation.exit(1)
        }
    }
}

struct Options {
    var inputPath: String?
    var outputPath: String?
    var targetLanguage = "ja"
    var model = ProcessInfo.processInfo.environment["OPENAI_MODEL"] ?? "gpt-5"
    var modelWasProvided = false
    var openOutput = false
    var fromMail = false
    var dryRun = false
    var oss = false
    var foundationModels = false
    var ossBaseURL = ProcessInfo.processInfo.environment["LM_STUDIO_BASE_URL"] ?? "http://localhost:1234/v1"
    var timeoutSeconds: TimeInterval = 900
    var mailTimeoutSeconds: TimeInterval = 30
    var maxTokens = 4096
    var dumpSegmentsPath: String?

    var shouldCheckAPIAvailability: Bool {
        !dryRun && dumpSegmentsPath == nil
    }

    static let usage = """
    Usage:
      translate-mail-message --from-mail [--output translated.html] [--target ja] [--open]
      translate-mail-message --input message.eml [--output translated.html] [--target ja] [--open]

    Options:
      --from-mail       Read the currently selected message from Mail.app.
      --input PATH      Read a saved .eml/raw message source.
      --output PATH     Write translated HTML to PATH. Defaults to a temp file.
      --target LANG     Target language name or code. Defaults to ja.
      --model MODEL     OpenAI model. Defaults to OPENAI_MODEL or gpt-5.
      --foundation-models
                        Use Apple’s on-device Foundation Models (macOS 26+).
      --oss             Use an OpenAI-compatible local API, such as LM Studio.
      --oss-base-url URL
                        Local compatible API base URL. Defaults to LM_STUDIO_BASE_URL or http://localhost:1234/v1.
      --timeout SECONDS
                        HTTP timeout in seconds. Defaults to 900.
      --mail-timeout SECONDS
                        Mail.app AppleScript timeout in seconds. Defaults to 30.
      --max-tokens N    Maximum output tokens for the translation request. Defaults to 4096.
      --dump-segments PATH
                        Write extracted translatable text segments as JSON and exit.
      --open            Open the output HTML after writing it.
      --dry-run         Preserve layout but do not call the translation API.
      --help            Show this help.
    """

    static func parse(_ arguments: [String]) throws -> Options {
        var options = Options()
        var index = 1

        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--help", "-h":
                break
            case "--from-mail":
                options.fromMail = true
            case "--input", "-i":
                index += 1
                guard index < arguments.count else { throw UsageError("missing value for \(arg)") }
                options.inputPath = arguments[index]
            case "--output", "-o":
                index += 1
                guard index < arguments.count else { throw UsageError("missing value for \(arg)") }
                options.outputPath = arguments[index]
            case "--target", "-t":
                index += 1
                guard index < arguments.count else { throw UsageError("missing value for \(arg)") }
                options.targetLanguage = arguments[index]
            case "--model":
                index += 1
                guard index < arguments.count else { throw UsageError("missing value for \(arg)") }
                options.model = arguments[index]
                options.modelWasProvided = true
            case "--foundation-models":
                options.foundationModels = true
            case "--oss":
                options.oss = true
            case "--oss-base-url":
                index += 1
                guard index < arguments.count else { throw UsageError("missing value for \(arg)") }
                options.ossBaseURL = arguments[index]
            case "--timeout":
                index += 1
                guard index < arguments.count else { throw UsageError("missing value for \(arg)") }
                guard let seconds = TimeInterval(arguments[index]), seconds > 0 else {
                    throw UsageError("--timeout must be a positive number of seconds")
                }
                options.timeoutSeconds = seconds
            case "--mail-timeout":
                index += 1
                guard index < arguments.count else { throw UsageError("missing value for \(arg)") }
                guard let seconds = TimeInterval(arguments[index]), seconds > 0 else {
                    throw UsageError("--mail-timeout must be a positive number of seconds")
                }
                options.mailTimeoutSeconds = seconds
            case "--max-tokens":
                index += 1
                guard index < arguments.count else { throw UsageError("missing value for \(arg)") }
                guard let maxTokens = Int(arguments[index]), maxTokens > 0 else {
                    throw UsageError("--max-tokens must be a positive integer")
                }
                options.maxTokens = maxTokens
            case "--dump-segments":
                index += 1
                guard index < arguments.count else { throw UsageError("missing value for \(arg)") }
                options.dumpSegmentsPath = arguments[index]
            case "--open":
                options.openOutput = true
            case "--dry-run":
                options.dryRun = true
            default:
                throw UsageError("unknown option: \(arg)")
            }
            index += 1
        }

        if options.fromMail == (options.inputPath != nil) {
            throw UsageError("choose exactly one of --from-mail or --input")
        }

        if options.foundationModels && options.oss {
            throw UsageError("--foundation-models and --oss cannot be used together")
        }
        if options.foundationModels && options.modelWasProvided {
            throw UsageError("--model cannot be used with --foundation-models; Apple selects the on-device model")
        }
        return options
    }
}

struct UsageError: LocalizedError {
    let message: String
    var errorDescription: String? { message }

    init(_ message: String) {
        self.message = message
    }
}

struct RuntimeError: LocalizedError {
    let message: String
    var errorDescription: String? { message }

    init(_ message: String) {
        self.message = message
    }
}

enum APIPreflight {
    static func check(options: Options) async throws {
        if options.foundationModels {
            try AppleFoundationTranslator.checkAvailability()
        } else if options.oss {
            try await checkCompatibleAPI(baseURL: options.ossBaseURL)
        } else {
            try await checkOpenAIAPI()
        }
    }

    private static func checkCompatibleAPI(baseURL: String) async throws {
        do {
            let modelCount = try await models(url: modelsEndpoint(baseURL: baseURL), apiKey: ProcessInfo.processInfo.environment["LM_STUDIO_API_KEY"])
            if modelCount == 0 {
                throw RuntimeError("""
                LM Studio compatible API is reachable, but no models were reported.

                Open LM Studio, load a chat model, and try again.
                """)
            }
        } catch let error as RuntimeError {
            throw error
        } catch {
            let message = """
            LM Studio compatible API is not available.

            Start LM Studio, enable the local server, and make sure this URL is reachable:
            \(modelsEndpoint(baseURL: baseURL).absoluteString)

            Details: \(error.localizedDescription)
            """
            throw RuntimeError(message)
        }
    }

    private static func checkOpenAIAPI() async throws {
        guard let apiKey = ProcessInfo.processInfo.environment["OPENAI_API_KEY"], !apiKey.isEmpty else {
            let message = """
            OpenAI API is not available.

            Set OPENAI_API_KEY before running translate-mail-message, or use --oss with a local compatible API.
            """
            throw RuntimeError(message)
        }

        do {
            _ = try await models(url: URL(string: "https://api.openai.com/v1/models")!, apiKey: apiKey)
        } catch let error as RuntimeError {
            throw error
        } catch {
            let message = """
            OpenAI API is not available.

            Check your network connection and OPENAI_API_KEY, or use --oss with a local compatible API.

            Details: \(error.localizedDescription)
            """
            throw RuntimeError(message)
        }
    }

    private static func models(url: URL, apiKey: String?) async throws -> Int {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 3
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await HTTPClient.data(for: request, timeoutSeconds: 3)
        guard let http = response as? HTTPURLResponse else {
            throw RuntimeError("API check did not return an HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw RuntimeError("API check failed with HTTP \(http.statusCode): \(body)")
        }

        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = object["data"] as? [Any] else {
            throw RuntimeError("API responded, but /models did not return the expected JSON shape.")
        }

        return models.count
    }

    private static func modelsEndpoint(baseURL: String) -> URL {
        let trimmed = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return URL(string: "\(trimmed)/models")!
    }

}

enum MailSourceLoader {
    static func load(options: Options) throws -> String {
        if options.fromMail {
            return try selectedMailSource(timeoutSeconds: options.mailTimeoutSeconds)
        }

        guard let inputPath = options.inputPath else {
            throw UsageError("missing input")
        }
        return try String(contentsOfFile: inputPath, encoding: .utf8)
    }

    private static func selectedMailSource(timeoutSeconds: TimeInterval) throws -> String {
        let tempURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("translate-mail-message-\(UUID().uuidString).eml")

        let script = """
        on run argv
            set outPath to item 1 of argv
            tell application "Mail"
                set selectedMessages to selection
                if selectedMessages is {} then error "No message selected in Mail."
                set rawSource to source of item 1 of selectedMessages
            end tell

            set outFile to open for access POSIX file outPath with write permission
            try
                set eof of outFile to 0
                write rawSource to outFile as «class utf8»
                close access outFile
            on error errMsg number errNum
                try
                    close access outFile
                end try
                error errMsg number errNum
            end try
            return "OK"
        end run
        """

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script, tempURL.path]

        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            finished.signal()
        }

        try process.run()
        if finished.wait(timeout: deadline(after: timeoutSeconds)) == .timedOut {
            process.terminate()
            if finished.wait(timeout: deadline(after: 2)) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                _ = finished.wait(timeout: deadline(after: 2))
            }
            throw UsageError("Mail.app source read timed out after \(Int(timeoutSeconds)) seconds. Try selecting the message again, opening Mail.app first, or increasing --mail-timeout.")
        }

        let stdout = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let stderr = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""

        guard process.terminationStatus == 0 else {
            throw UsageError("Mail.app source read failed: \(stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        guard stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "OK" else {
            throw UsageError("Mail.app source read returned unexpected output: \(stdout)")
        }

        defer { try? FileManager.default.removeItem(at: tempURL) }
        return try String(contentsOf: tempURL, encoding: .utf8)
    }

    private static func deadline(after seconds: TimeInterval) -> DispatchTime {
        .now() + .milliseconds(Int(seconds * 1_000))
    }
}

struct Renderer {
    let options: Options

    func render(message: MIMEMessage) async throws -> String {
        let body = message.bestBody()
        let translator = makeTranslator()

        let translatedBody: String
        if body.isHTML {
            translatedBody = try await HTMLTextTranslator(translator: translator, targetLanguage: options.targetLanguage).translateHTML(body.text)
        } else {
            let translated = try await translator.translate([body.text], targetLanguage: options.targetLanguage)
            translatedBody = "<pre>\(HTML.escape(translated.first ?? body.text))</pre>"
        }

        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <title>\(HTML.escape(message.subject ?? "Translated Mail"))</title>
        <style>
        body { margin: 24px; font-family: -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif; }
        .tmm-header { border-bottom: 1px solid #ddd; color: #444; font-size: 13px; margin-bottom: 20px; padding-bottom: 12px; }
        .tmm-header div { margin: 2px 0; }
        .tmm-label { color: #777; display: inline-block; min-width: 56px; }
        </style>
        </head>
        <body>
        <div class="tmm-header">
          <div><span class="tmm-label">From</span>\(HTML.escape(message.from ?? ""))</div>
          <div><span class="tmm-label">Subject</span>\(HTML.escape(message.subject ?? ""))</div>
          <div><span class="tmm-label">Date</span>\(HTML.escape(message.date ?? ""))</div>
        </div>
        \(translatedBody)
        </body>
        </html>
        """
    }

    private func makeTranslator() -> Translator {
        if options.dryRun {
            return DryRunTranslator()
        }

        if options.foundationModels {
            return AppleFoundationTranslator(maxTokens: options.maxTokens)
        }

        if options.oss {
            let model = options.modelWasProvided ? options.model : (ProcessInfo.processInfo.environment["LM_STUDIO_MODEL"] ?? "local-model")
            return OSSCompatibleTranslator(baseURL: options.ossBaseURL, model: model, timeoutSeconds: options.timeoutSeconds, maxTokens: options.maxTokens)
        }

        return OpenAITranslator(model: options.model, timeoutSeconds: options.timeoutSeconds, maxTokens: options.maxTokens)
    }
}

enum SegmentDumper {
    static func dump(message: MIMEMessage, to path: String) throws {
        let body = message.bestBody()
        if body.isHTML {
            try dumpHTMLSegments(body.text, to: path)
        } else {
            try dumpPlainTextSegment(body.text, to: path)
        }
    }

    static func dumpHTMLSegments(_ html: String, to path: String) throws {
        let entries = HTML.translatableTextEntries(in: HTML.tokenize(html))
        let payload = entries.enumerated().map { offset, entry in
            [
                "index": offset,
                "tokenIndex": entry.tokenIndex,
                "context": entry.context.joined(separator: "/"),
                "text": entry.text
            ] as [String: Any]
        }
        try writeJSON(payload, to: path)
    }

    static func dumpPlainTextSegment(_ text: String, to path: String) throws {
        try writeJSON([["index": 0, "context": "text/plain", "text": text]], to: path)
    }

    private static func writeJSON(_ payload: Any, to path: String) throws {
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        print(path)
    }
}

enum OutputWriter {
    static func write(_ html: String, options: Options) throws {
        let path = options.outputPath ?? defaultOutputPath()
        try html.write(toFile: path, atomically: true, encoding: .utf8)
        print(path)

        if options.openOutput {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = [path]
            try process.run()
            process.waitUntilExit()
        }
    }

    private static func defaultOutputPath() -> String {
        let filename = "translated-mail-\(Int(Date().timeIntervalSince1970)).html"
        return URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(filename).path
    }
}
