# translate-mail-message

Mail.app で選択しているメッセージを、元の HTML レイアウトをなるべく保ったまま翻訳するためのツールです。

Mail.app から raw MIME source を読み取り、`text/html` パートを優先して、HTML のテキストノードだけを翻訳します。翻訳後は一時 HTML ファイルとして書き出し、ブラウザで表示できます。

## ビルド

```sh
swift build
```

## 保存済みメッセージで試す

```sh
swift run translate-mail-message --input sample.eml --dry-run --open
```

実際に翻訳するには、`--dry-run` を外して API キーを設定します。

```sh
export OPENAI_API_KEY="..."
swift run translate-mail-message --input sample.eml --target ja --open
```

Mail.app からメッセージを読む前、または翻訳を始める前に、選択された API に接続できるかを確認します。OpenAI を使う場合は、`OPENAI_API_KEY` が設定されていることと、`https://api.openai.com/v1/models` が応答することを確認します。確認に失敗した場合、コマンドは非ゼロステータスで終了し、明確なエラーを出力します。Automator / Quick Action から起動した場合は、その標準の失敗ダイアログにエラーが表示されます。

## Apple Foundation Models を使う

macOS 26 以降の Apple Intelligence 対応 Mac で、端末内のモデルを使えます。API キーや LM Studio は不要です。ビルドには FoundationModels を含む macOS 26 以降の SDK が必要です。

```sh
swift run translate-mail-message --from-mail --foundation-models --target ja --open
# 保存済みメールの場合
swift run translate-mail-message --input sample.eml --foundation-models --target ja --open
```

Mail.app の読み取り前に利用可否を確認します。非対応端末・地域、Apple Intelligence の無効化、モデルのダウンロード未完了などの場合は、理由と対処方法を表示して終了コード 1 で終了します。古い OS や FoundationModels を含めずにビルドしたバイナリでも、従来の翻訳方式は利用できます。

外部 API へ自動的には切り替えません。別の方式を使うには `--foundation-models` を `--oss` に置き換えるか、このオプションを外して OpenAI を選びます。`--oss`、`--model` との併用はエラーです。`OPENAI_MODEL` はこの方式に影響しません。

長文や大きい HTML テキストノードは最大 600 文字に分割し、各部分を新しいセッションで翻訳します。`--max-tokens` は各部分の出力上限として使用し、最大 2048 に制限します。`--timeout` は HTTP 専用で、この方式には適用されません。分割箇所では文脈が途切れることがあります。対応外言語、モデルの拒否、コンテキスト上限などの生成エラーは説明付きで終了し、不完全な翻訳結果を保存しません。`--dry-run` と `--dump-segments` はモデルを呼び出しません。

メール本文は JSON で引用した翻訳対象として渡します。通常の応答として返る代表的な英語・日本語の拒否文も検出し、訳文として保存せずエラーにします。ただし検出は文言に基づくため、すべての言語や表現を判定できるわけではありません。原文自体が拒否文の場合は、その翻訳を許可します。

利用条件は [Apple の SystemLanguageModel ドキュメント](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel) を参照してください。

## LM Studio またはローカル互換 API を使う

LM Studio の local server を起動し、チャットモデルを読み込んでから実行します。

```sh
swift run translate-mail-message --input sample.eml --oss --target ja --open
```

デフォルトでは、`--oss` は以下を呼び出します。

```text
http://localhost:1234/v1/chat/completions
```

Mail.app からメッセージを読む前、または翻訳を始める前に、`--oss` は互換 API の `/models` が応答することを確認します。LM Studio や他の互換サーバーが起動していない場合、コマンドは非ゼロステータスで終了し、明確なエラーを出力します。Automator / Quick Action から起動した場合は、その標準の失敗ダイアログにエラーが表示されます。

モデル名や base URL は上書きできます。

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

環境変数も利用できます。

```sh
export LM_STUDIO_MODEL="your-loaded-model"
export LM_STUDIO_BASE_URL="http://localhost:1234/v1"
```

ローカルモデルは、LM Studio 上ではトークンが生成され続けているように見えても、HTTP レスポンスが完了するまで時間がかかることがあります。HTTP timeout のデフォルトは 900 秒です。遅いモデルでは `--timeout 1800` など、より大きい値を指定してください。

一部の reasoning 系ローカルモデルは、必要な JSON 応答ではなく reasoning を生成し続けることがあります。このツールは CSS / style の内容を翻訳対象から外し、テキストを小さいバッチに分け、互換 API が対応している場合は構造化 JSON を要求し、`--max-tokens` で各補完の長さを制限して、そのリスクを下げています。それでも LM Studio が `reasoning_content` だけを返す場合は、完全な番号付き翻訳リストをそこから復元しようとします。復元できない場合は、non-reasoning / instruct 系モデルを試すか、`--max-tokens` を下げてください。

### LM Studio のモデル選択

このツールでは、深く推論するモデルよりも、JSON-only の指示に安定して従うモデルのほうが重要です。non-reasoning の chat / instruct 系モデルを推奨します。ローカルでの確認では、`gemma-3-12b` は `google/gemma-4-12b-qat` よりかなり良好に動作しました。`google/gemma-4-12b-qat` は出力の多くを `reasoning_content` に使い、最終的な `content` が空になることがありました。

この用途では、大きいモデルより小さいモデルのほうがうまく動くこともあります。深い推論よりも、厳密な JSON 出力と、セグメント単位の素直な翻訳が必要だからです。ローカルでの確認では、`gemma-3-4b` は `gemma-3-12b` が翻訳し残した韓国語の table 内テキストを翻訳できたことがありました。ただし、結果はメッセージやモデル設定によって変わります。

モデル名として良い兆候:

- `instruct`
- `it`
- `chat`

注意したいモデル:

- `reasoning`
- `thinking`
- `R1`
- `QwQ`
- reasoning content を出す QAT モデル

まず試すなら以下がおすすめです。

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

翻訳抜けがある場合は、まず元テキストが抽出されているかを確認します。

```sh
swift run translate-mail-message --from-mail --dump-segments /tmp/mail-segments.json
```

dump にテキストが含まれているのに翻訳されない場合は、別の instruct モデルを試すか、`--max-tokens` を増やしてください。dump にテキストが含まれていない場合は、HTML 抽出ルールの調整が必要です。

## Mail.app から使う

Mail.app でメッセージを 1 件選択してから実行します。

```sh
swift run translate-mail-message --from-mail --target ja --open
```

LM Studio を使う場合:

```sh
swift run translate-mail-message --from-mail --oss --target ja --open
```

Mail.app や AppleScript が選択中メッセージの読み取りで詰まることがある場合は、Mail.app からの取り出し timeout を長くしてください。

```sh
swift run translate-mail-message --from-mail --mail-timeout 120 --oss --target ja --open
```

Mail.app の自動操作には macOS の Automation 権限が必要です。サンドボックス内で `osascript` が失敗しても、通常の Terminal では成功する場合があります。その場合は、AppleScript の不具合ではなく実行環境の制約として扱ってください。

Mail.app からの取り出しでは、raw message source 全体を `osascript` の標準出力で返すのではなく、一時 `.eml` ファイルに書き出してから Swift 側で読みます。これにより、大きめの HTML メッセージで pipe が詰まる問題を避けています。

## 補足

- HTML タグと属性は保持されます。英語、日本語、韓国語、CJK 文字を含む visible text node は、table 内のテキストも含めて翻訳対象になります。
- `style` 内の CSS、`script` 内の JavaScript などの制御用コンテンツは翻訳しません。
- `text/html` は `text/plain` より優先されます。
- 元の Mail メッセージは変更しません。
- `--dry-run` は、翻訳 API を呼ばずに MIME 抽出とレイアウトを確認するのに便利です。
