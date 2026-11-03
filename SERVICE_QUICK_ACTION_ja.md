# Mail.app のサービスメニューから使う

このメモは、`translate-mail-message` を macOS の Quick Action として登録し、Mail.app の `Mail` > `サービス` メニューから実行するための手順です。

## 1. release binary を用意する

まず release build を作成します。

```sh
swift build -c release
```

次に、Quick Action から絶対パスで呼び出せる場所へコピーします。例:

```sh
mkdir -p "$HOME/bin"
cp .build/release/translate-mail-message "$HOME/bin/translate-mail-message"
```

Automator / Quick Action から起動したシェルは、通常の Terminal と `PATH` が違うことがあります。Quick Action では `translate-mail-message` だけで呼ばず、`"$HOME/bin/translate-mail-message"` のように明示的なパスで呼ぶのが安全です。

## 2. Automator で Quick Action を作る

1. `Automator.app` を開く。
2. 新規書類で `クイックアクション` を選ぶ。
3. ワークフロー上部を次のように設定する。
   - `ワークフローが受け取る現在の項目`: `入力なし`
   - `検索対象`: `Mail`
4. 左側のアクション一覧から `シェルスクリプトを実行` を追加する。
5. Shell は `/bin/zsh` を選ぶ。
6. 入力の渡し方は `stdinへ` のままでよい。
7. 下の例のようなスクリプトを入力する。
8. `選択メールを翻訳` などの名前で保存する。

保存後、Mail.app のメニュー `Mail` > `サービス` に Quick Action が表示されます。

## 3. LM Studio を使う例

LM Studio の local server を起動し、モデルを読み込んでから実行します。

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

LM Studio の server URL を変更している場合:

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

`--oss` では、Mail.app からメッセージを読む前に `/models` へ接続確認をします。LM Studio の server が無効な場合、コマンドは非ゼロ終了し、Automator の標準エラーダイアログに理由が表示されます。

## 4. OpenAI API を使う例

Automator から起動されるシェルは、Terminal の環境変数を引き継がないことがあります。Quick Action 内で `OPENAI_API_KEY` を明示的に設定してください。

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

OpenAI API を使う場合も、Mail.app からメッセージを読む前に `OPENAI_API_KEY` と `https://api.openai.com/v1/models` への接続を確認します。失敗した場合は非ゼロ終了し、Automator の標準エラーダイアログに理由が表示されます。

## 5. 使い方

1. LM Studio または OpenAI API が使える状態にしておく。
2. Mail.app で翻訳したいメッセージを 1 件選択する。
3. メニューから `Mail` > `サービス` > `選択メールを翻訳` を実行する。
4. 翻訳済み HTML がブラウザで開く。

## 6. キーボードショートカットを割り当てる

必要なら、macOS のシステム設定からショートカットを割り当てられます。

1. `システム設定` を開く。
2. `キーボード` > `キーボードショートカット` を開く。
3. `サービス` を選ぶ。
4. 作成した Quick Action を探す。
5. ショートカットを割り当てる。

## 7. 権限について

初回実行時に、Automator や `osascript` から Mail.app を操作する許可を求められることがあります。許可してください。

権限を確認する場所:

- `システム設定` > `プライバシーとセキュリティ` > `オートメーション`
- `システム設定` > `プライバシーとセキュリティ` > `アクセシビリティ`

通常は Automation 権限が重要です。アクセシビリティ権限は環境によって不要な場合もあります。

## 8. トラブルシュート

### サービスメニューに表示されない

Automator の Quick Action 設定で、`検索対象` が `Mail` になっているか確認してください。表示されない場合は Mail.app を再起動します。

### コマンドが見つからない

Quick Action 内では絶対パスを使ってください。

```sh
"$HOME/bin/translate-mail-message" --help
```

### LM Studio が無効というエラーが出る

LM Studio の local server が有効か、モデルが読み込まれているかを確認してください。

```text
http://localhost:1234/v1/models
```

### Mail.app からメッセージを読めない

Mail.app でメッセージが 1 件選択されていることを確認してください。初回実行時は Automation 権限の許可も必要です。

読み取りに時間がかかる場合は、`--mail-timeout` を長くします。

```sh
--mail-timeout 120
```

### 翻訳抜けがある

まず、抽出対象に入っているかを確認します。

```sh
"$HOME/bin/translate-mail-message" --from-mail --dump-segments /tmp/mail-segments.json
```

`/tmp/mail-segments.json` にテキストがあるのに翻訳されない場合は、モデルを変えるか `--max-tokens` を増やします。テキストがない場合は、HTML 抽出ルールの調整が必要です。

## Apple Foundation Models

release binary を再ビルドして上記の配置先へコピーし、Quick Action のコマンドを次に変更します。利用できない場合は理由がエラー表示されます。API キーは不要です。

```sh
"$HOME/bin/translate-mail-message" --from-mail --foundation-models --target ja --mail-timeout 120 --open
```
