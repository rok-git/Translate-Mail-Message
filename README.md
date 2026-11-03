# translate-mail-message

Translate the message selected in Mail.app while preserving as much of the original HTML layout as possible.

The tool reads the raw MIME source from Mail.app, prefers the `text/html` part, translates text nodes only, and writes a temporary translated HTML file for browser viewing.

## Build

```sh
swift build
```

## Try with a saved message

```sh
swift run translate-mail-message --input sample.eml --dry-run --open
```

Remove `--dry-run` and set an API key to translate:

```sh
export OPENAI_API_KEY="..."
swift run translate-mail-message --input sample.eml --target ja --open
```

Before reading from Mail.app or translating, the tool checks that the selected API is reachable. For OpenAI, it verifies that `OPENAI_API_KEY` is set and that `https://api.openai.com/v1/models` responds. If the check fails, the command exits with a non-zero status and prints a clear error; Automator/Quick Action will show that error in its standard failure dialog.

## Use Apple Foundation Models

Use the on-device model on an Apple Intelligence-capable Mac running macOS 26 or later. No API key or LM Studio server is required. Build with a macOS 26+ SDK containing FoundationModels.

```sh
swift run translate-mail-message --from-mail --foundation-models --target ja --open
swift run translate-mail-message --input sample.eml --foundation-models --target ja --open
```

Availability is checked before reading Mail. Unsupported devices/regions, disabled Apple Intelligence, and a model that is not ready produce actionable errors and exit status 1. Older OS versions and builds without the framework can still use the existing providers.

There is no automatic fallback to an external API. Replace `--foundation-models` with `--oss`, or omit it to use OpenAI. Combining it with `--oss` or `--model` is an error; `OPENAI_MODEL` is ignored for this provider.

Long plain text and HTML nodes are split into at most 600 characters and translated in fresh sessions. `--max-tokens` limits each response, capped at 2048. `--timeout` applies only to HTTP, not this provider. Splitting can lose surrounding context and cause inconsistent terminology, including across HTML text nodes. Reported generation errors and detected refusals stop the command without saving partial output. `--dry-run` and `--dump-segments` do not require the model.

Email text is passed as JSON-quoted translation data. Common English and Japanese refusal responses are detected and stop the command without saving them as translations. This wording-based check cannot recognize every language or refusal phrasing; sources that are themselves refusal messages are allowed to be translated.

Keep these limitations in mind:

- Fluent output is not necessarily accurate. Testing produced changed product names and even reversed meaning (`unlock` translated as `lock`). Refusal detection does not catch mistranslations; check instructions, negation, names, amounts, and dates against the original.
- The model may mistake quoted email text for a request and answer or refuse instead of translating. The prompt and refusal checks reduce this risk but cannot eliminate it.
- OS updates can change the model’s behavior. Recheck representative emails, especially previously failing examples, after updating macOS.
- On-device inference does not prevent local copies: the generated HTML contains email content. Handle saved output with the same care as the original message.

See [Apple’s SystemLanguageModel documentation](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel) for availability requirements.

## Use LM Studio or another local compatible API

Start the LM Studio local server, load a chat model, then run:

```sh
swift run translate-mail-message --input sample.eml --oss --target ja --open
```

By default `--oss` calls:

```text
http://localhost:1234/v1/chat/completions
```

Before reading from Mail.app or translating, `--oss` checks that the compatible API responds at `/models`. If LM Studio or another compatible server is not running, the command exits with a non-zero status and prints a clear error; Automator/Quick Action will show that error in its standard failure dialog.

You can override the model or base URL:

```sh
swift run translate-mail-message \
  --input sample.eml \
  --oss \
  --model "your-loaded-model" \
  --oss-base-url "http://localhost:1234/v1" \
  --timeout 1800 \
  --max-tokens 4096 \
  --target ja \
  --open
```

Environment variables are also supported:

```sh
export LM_STUDIO_MODEL="your-loaded-model"
export LM_STUDIO_BASE_URL="http://localhost:1234/v1"
```

Local models can take a while to finish a response even when tokens are streaming in LM Studio. The default HTTP timeout is 900 seconds; use `--timeout 1800` or a larger value for slower models.

Some local reasoning models may keep generating reasoning instead of the required JSON reply. The tool skips CSS/style content, sends text in smaller batches, asks compatible APIs for structured JSON when supported, and limits each completion with `--max-tokens` to reduce that risk. If LM Studio still returns only `reasoning_content`, the tool tries to recover a complete numbered translation list from it; if recovery fails, try a non-reasoning/instruct model or lower `--max-tokens`.

### Choosing an LM Studio model

For this tool, a model that reliably follows a JSON-only instruction is more important than a model that reasons deeply. Prefer non-reasoning chat/instruct models. In local testing, `gemma-3-12b` behaved much better than `google/gemma-4-12b-qat`, which spent most of its output budget in `reasoning_content` and sometimes returned an empty final `content`.

Smaller models can sometimes work better than larger models for this task. The tool needs strict JSON output and literal segment-by-segment translation more than deep reasoning. In local testing, `gemma-3-4b` translated some Korean table text that `gemma-3-12b` left untranslated, though results may vary by message and model settings.

Good signs in a model name:

- `instruct`
- `it`
- `chat`

Be careful with models that emphasize:

- `reasoning`
- `thinking`
- `R1`
- `QwQ`
- QAT models that emit reasoning content

Suggested starting point:

```sh
swift run translate-mail-message \
  --from-mail \
  --oss \
  --model "gemma-3-4b" \
  --max-tokens 2048 \
  --timeout 1800 \
  --target ja \
  --open
```

If translations are incomplete, first check whether the source text is being extracted:

```sh
swift run translate-mail-message --from-mail --dump-segments /tmp/mail-segments.json
```

If the text is present in the dump but not translated, try a different instruct model or increase `--max-tokens`. If the text is missing from the dump, the HTML extraction rules need adjustment.

## Use with Mail.app

Select one message in Mail.app, then run:

```sh
swift run translate-mail-message --from-mail --target ja --open
```

With LM Studio:

```sh
swift run translate-mail-message --from-mail --oss --target ja --open
```

If Mail.app or AppleScript occasionally stalls while reading the selected message, increase the Mail.app extraction timeout:

```sh
swift run translate-mail-message --from-mail --mail-timeout 120 --oss --target ja --open
```

Mail.app automation requires macOS Automation permission. If `osascript` fails inside a sandbox but works from a normal Terminal, treat that as an execution-environment limitation rather than proof that the AppleScript is invalid.

Mail extraction writes the raw message source to a temporary `.eml` file instead of returning the whole message through `osascript` standard output. This avoids pipe stalls on larger HTML messages.

## Notes

- HTML tags and attributes are preserved; visible text nodes, including English, Japanese, Korean, and CJK text inside tables, are translated.
- CSS inside `style`, JavaScript inside `script`, and similar control content are not translated.
- `text/html` is preferred over `text/plain`.
- The original Mail message is never modified.
- `--dry-run` is useful for checking MIME extraction and layout without calling the translation API.
