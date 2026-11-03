# Use from Mail.app's Services Menu

This guide explains how to register `translate-mail-message` as a macOS Quick Action and run it from Mail.app's `Mail` > `Services` menu.

## 1. Prepare the release binary

Build the release binary:

```sh
swift build -c release
```

Copy it somewhere the Quick Action can call by absolute path. Example:

```sh
mkdir -p "$HOME/bin"
cp .build/release/translate-mail-message "$HOME/bin/translate-mail-message"
```

Shells launched by Automator / Quick Action may not have the same `PATH` as your normal Terminal. In the Quick Action, prefer an explicit path such as `"$HOME/bin/translate-mail-message"` instead of just `translate-mail-message`.

## 2. Create the Quick Action in Automator

1. Open `Automator.app`.
2. Create a new document and choose `Quick Action`.
3. Configure the top of the workflow:
   - `Workflow receives current`: `no input`
   - `in`: `Mail`
4. Add the `Run Shell Script` action.
5. Choose `/bin/zsh` as the shell.
6. Leave input handling as `to stdin`.
7. Paste one of the script examples below.
8. Save the Quick Action with a name such as `Translate Selected Mail`.

After saving, the Quick Action should appear in Mail.app under `Mail` > `Services`.

## 3. Example for LM Studio

Start LM Studio's local server, load a model, then run:

```sh
"$HOME/bin/translate-mail-message" \
  --from-mail \
  --oss \
  --model "gemma-3-4b" \
  --max-tokens 2048 \
  --timeout 1800 \
  --mail-timeout 120 \
  --target ja \
  --open
```

If your LM Studio server URL is different:

```sh
"$HOME/bin/translate-mail-message" \
  --from-mail \
  --oss \
  --oss-base-url "http://localhost:1234/v1" \
  --model "gemma-3-4b" \
  --max-tokens 2048 \
  --timeout 1800 \
  --mail-timeout 120 \
  --target ja \
  --open
```

With `--oss`, the tool checks `/models` before reading from Mail.app. If the LM Studio server is not available, the command exits with a non-zero status and Automator shows the reason in its standard error dialog.

## 4. Example for the OpenAI API

Shells launched by Automator may not inherit environment variables from your Terminal. Set `OPENAI_API_KEY` explicitly in the Quick Action.

```sh
export OPENAI_API_KEY="sk-..."

"$HOME/bin/translate-mail-message" \
  --from-mail \
  --model "gpt-5" \
  --max-tokens 4096 \
  --timeout 900 \
  --mail-timeout 120 \
  --target ja \
  --open
```

When using the OpenAI API, the tool checks `OPENAI_API_KEY` and verifies that `https://api.openai.com/v1/models` responds before reading from Mail.app. If the check fails, the command exits with a non-zero status and Automator shows the reason in its standard error dialog.

## 5. Usage

1. Make sure LM Studio or the OpenAI API is available.
2. Select one message in Mail.app.
3. Run `Mail` > `Services` > `Translate Selected Mail`.
4. The translated HTML opens in your browser.

## 6. Add a keyboard shortcut

You can assign a keyboard shortcut from macOS System Settings:

1. Open `System Settings`.
2. Open `Keyboard` > `Keyboard Shortcuts`.
3. Select `Services`.
4. Find the Quick Action you created.
5. Assign a shortcut.

## 7. Permissions

On first run, macOS may ask for permission for Automator or `osascript` to control Mail.app. Allow it.

Check permissions here:

- `System Settings` > `Privacy & Security` > `Automation`
- `System Settings` > `Privacy & Security` > `Accessibility`

Automation permission is usually the important one. Accessibility permission may not be required depending on your environment.

## 8. Troubleshooting

### The service does not appear in Mail.app

Make sure the Quick Action is configured with `in: Mail`. If it still does not appear, restart Mail.app.

### The command is not found

Use an absolute path in the Quick Action:

```sh
"$HOME/bin/translate-mail-message" --help
```

### LM Studio is reported as unavailable

Make sure LM Studio's local server is enabled and a model is loaded.

```text
http://localhost:1234/v1/models
```

### Mail.app message reading fails

Make sure exactly one message is selected in Mail.app. On first run, macOS Automation permission may also be required.

If reading takes too long, increase `--mail-timeout`.

```sh
--mail-timeout 120
```

### Some text is not translated

First check whether the source text is being extracted:

```sh
"$HOME/bin/translate-mail-message" --from-mail --dump-segments /tmp/mail-segments.json
```

If the text is present in `/tmp/mail-segments.json` but is not translated, try another model or increase `--max-tokens`. If the text is missing, the HTML extraction rules need adjustment.

## Apple Foundation Models

Rebuild and copy the release binary as above, then use this Quick Action command. Unavailability is reported as an error; no API key is needed.

```sh
"$HOME/bin/translate-mail-message" --from-mail --foundation-models --target ja --mail-timeout 120 --open
```
