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

## Use LM Studio or another local compatible API

Start the LM Studio local server, load a chat model, then run:

```sh
swift run translate-mail-message --input sample.eml --oss --target ja --open
```

By default `--oss` calls:

```text
http://localhost:1234/v1/chat/completions
```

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
