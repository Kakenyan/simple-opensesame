# simple-opensesame

SESAME 5 と Sesame Bot 3 を CANDY HOUSE Web API（インターネット経由）で解錠する Flutter アプリ。

- 「オートロック」: Bot 3 のスクリプト実行（確認なし即実行）
- 「家の鍵」: SESAME 5 解錠
- 右の縦スライド（スライドで両方解錠）: Bot 3 → セサミ5 の順に解錠（2コール）
- ステータスカードをタップすると、そのデバイスだけ状態取得
- APIコール最小化（自動取得・ポーリング・自動リトライなし、1操作=1リクエスト）で Free プランの月1,000回枠に収める設計

## セットアップ

1. SESAME Biz の開発者ページで API キーを取得し、各デバイスの UUID / シークレットキーを確認する
2. アプリの設定画面に入力する（Hub 3 または Wi-Fiモジュール2 が必要）

## ホーム画面ウィジェット / 長押しショートカット

- ホーム画面のウィジェット一覧から「セサミ解錠」を追加すると、「オートロック」「家の鍵」の2ボタンを置ける
- アプリアイコンを長押しすると、同じ2操作のショートカットが表示される
- どちらもタップするとアプリが開き、確認なしで該当操作を1回だけ実行する（追加の状態取得・リトライはしない）
- 設定未完了時は実行せず設定画面を表示する。Bot未設定時はBot操作を実行しない

## バイナリファイルについて

以下のバイナリは別途配置が必要:

- `assets/fonts/NotoSansJP-Regular.otf` / `NotoSansJP-Bold.otf`（Noto Sans JP、SIL OFL 1.1。https://github.com/notofonts/noto-cjk の `Sans/SubsetOTF/JP/`）
- `android/app/src/main/res/mipmap-*/ic_launcher.png`（アプリアイコン）
- `android/gradle/wrapper/gradle-wrapper.jar`（`flutter create` / `gradle wrapper` で再生成可）
