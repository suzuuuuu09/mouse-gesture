# mouse-gesture

macOS のブラウザーで、右ボタンでドラッグするマウスジェスチャーを実現するツールです。対象アプリ上で右ドラッグすると軌跡と対応する操作名が表示され、右ボタンを離すとその操作が実行されます。Option キーを押しながら右クリックすると、ジェスチャーとして扱わず通常の右クリックとして渡します。

## nix-darwin での導入方法

flake の入力に追加し、nix-darwin の設定で `darwinModules.default` を取り込みます。`inputs.nixpkgs.follows` で nixpkgs を共有します。

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    mouse-gesture = {
      url = "github:suzuuuuu09/mouse-gesture";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };
}

```

```nix
{
  imports = [ inputs.mouse-gesture.darwinModules.default ];

  # 必須です。バイナリの配置先と launchd サービスの対象ユーザーになります
  system.primaryUser = "yourUsername";
}

```

## アクセシビリティ権限

イベントタップを使うため、macOS の「アクセシビリティ」権限が必要です。バイナリが更新されると署名も変わるため、権限を再度付与してください。

## 設定

設定ファイルのパスは `~/.config/mouse-gesture/config.json` です。既定値の一覧は [`config.example.json`](https://www.google.com/search?q=config.example.json) にあります。

```json
{
  "gestures": {
    "L": { "action": "back", "label": "戻る" }
  },
  "targetApps": {
    "darwin": ["app.zen-browser.zen"],
    "linux": []
  }
}

```

`gestures` はジェスチャー文字列から「操作とラベル」への対応です。`targetApps.darwin` はジェスチャーを有効にするアプリの bundle ID の一覧で、`linux` は macOS 版では無視されます。

使える `action` は次のとおりです。

| action | 意味 | 既定のジェスチャー |
| --- | --- | --- |
| `back` | 戻る | `L` |
| `forward` | 進む | `R` |
| `openLinkInNewTab` | リンクを新タブで開く | `U` |
| `newTab` | 新規タブ | `D` |
| `closeTab` | タブを閉じる | `DR` |
| `searchSelectedText` | 選択テキストを検索 | `RD` |
| `reopenClosedTab` | 閉じたタブを復元 | `RL` |
| `reload` | 再読み込み | `UD` |
| `previousTab` | 前のタブ | `UL` |
| `nextTab` | 次のタブ | `UR` |

ジェスチャー文字列の規則は次のとおりです。

* `L` / `R` / `U` / `D` のみで構成される
* 長さは 1〜8 文字
* 同じ方向が連続しない（例: `LL` は不正）

`gestures` と `targetApps.darwin` は書かれていれば既定値とマージせず丸ごと置き換えます。たとえば `gestures` に `L` だけ書くと、その他の既定ジェスチャーは使えなくなります。逆に `gestures` が無い場合は既定値で補われます。同様に、`targetApps` 自体が無い場合や `targetApps.darwin` が無い場合は既定の bundle ID 一覧が使われます。

設定ファイルが存在しない場合は、そのまま既定値で起動します。次のエラーがある場合も、クラッシュや終了はせず、理由をログに出力して全体を既定値に戻します。

* 読み取れない
* JSON として壊れている
* 型が違う
* 未知の `action` がある
* ジェスチャー文字列が不正である

`--check-config` で起動前に設定を検証できます。結果ごとの終了コードは次のとおりです。

* 終了コード 0: 正常な場合。メッセージを出力します。
* 終了コード 1: 不正な場合やファイルが存在しない場合。理由を標準エラーに出力します。
* 終了コード 2: パスが無い場合。使用方法を表示します。

```sh
mouse-gesture --check-config ~/.config/mouse-gesture/config.json

```

設定は起動時だけ読み込まれます。変更後はサービスを再起動してください。

```sh
launchctl kickstart -k "gui/$(id -u)/com.suzuuuuu09.mouse-gesture"

```

ログは `~/Library/Logs/mouse-gesture.log` に出力されます。
