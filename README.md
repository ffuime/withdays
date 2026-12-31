# Pokéloot

ポケモンチャンピオンズのシングルバトルのための iOS アプリです。SwiftUI、iOS 26 対象。

| サービス | 内容 |
| --- | --- |
| PokéFire | ダメージ計算 |
| PokéStats | 使用率・ステータス |
| PokéData | ポケモン・わざ・とくせい・もちものの図鑑 |
| PokéBox | ポケモン・チームの管理 |

設定の「My Own Tools」に、英単語の THE 1900 があります。

## ビルド

`pokeloot` ブランチに push すると GitHub Actions が未署名の IPA を作り、`ipa-pokeloot` ブランチに `Pokeloot.ipa` を置きます。ビルドの結果は `ci-log-pokeloot` ブランチに入ります。

Mac では次のコマンドで `Pokeloot.xcodeproj` を作れます。

```bash
xcodegen generate
```
