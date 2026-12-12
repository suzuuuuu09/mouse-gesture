# mouse-gesture

macOS のブラウザーで、右ボタンでドラッグするマウスジェスチャーを実現するツールです。対象アプリ上で右ドラッグすると軌跡と対応する操作名が表示され、右ボタンを離すとその操作が実行されます。Option キーを押しながら右クリックすると、ジェスチャーとして扱わず通常の右クリックとして渡します。

## 導入方法（nix-darwin）

flake の入力に追加し（`inputs.nixpkgs.follows` で nixpkgs を共有します）、nix-darwin の設定で `darwinModules.default` を取り込みます。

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

設定ファイルのパスは `~/.config/mouse-gesture/config.json` です。既定値の一覧は [`config.example.json`](config.example.json) にあります。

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

- `L` / `R` / `U` / `D` のみで構成される
- 長さは 1〜8 文字
- 同じ方向が連続しない（例: `LL` は不正）

`gestures` と `targetApps.darwin` は、書かれていれば既定値を丸ごと置き換えます（マージされません）。たとえば `gestures` に `L` だけ書くと、その他の既定ジェスチャーは使えなくなります。逆に、`gestures` が無い場合、その部分は既定値で補われます。同様に `targetApps` 自体が無い場合や `targetApps.darwin` が無い場合は、既定の bundle ID 一覧が使われます。

設定ファイルが存在しない場合は、そのまま既定値で起動します。読み取れない、JSON として壊れている、型が違う、未知の `action` がある、ジェスチャー文字列が不正である、といったエラーがある場合は、理由をログに出力して全体を既定値に戻します（クラッシュや終了はしません）。

`--check-config` で起動前に設定を検証できます。正常なら終了コード 0 でメッセージを出力し、不正な場合やファイルが存在しない場合は理由を標準エラーに出力して終了コード 1 で終了します。パスが無い場合は使用方法を表示して終了コード 2 で終了します。

```sh
mouse-gesture --check-config ~/.config/mouse-gesture/config.json
```

設定は起動時だけ読み込まれます。変更後はサービスを再起動してください。

```sh
launchctl kickstart -k "gui/$(id -u)/com.suzuuuuu09.mouse-gesture"
```

ログは `~/Library/Logs/mouse-gesture.log` に出力されます。
