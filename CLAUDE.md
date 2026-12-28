# CLAUDE.md

この repo で作業するための指針。**今日** 成り立っている制約と作業手順だけを書く。設計の経緯は
[docs/architecture.md](docs/architecture.md)、計画中の failsafe の層は
[docs/safety-roadmap.md](docs/safety-roadmap.md)、用語は [docs/glossary.md](docs/glossary.md)、UI を sill に
移すときに減らしてはならない機能の一覧は [docs/capabilities.md](docs/capabilities.md) にある。
それらの中身をここに貼り戻さない。

## 用語

UI と設定の用語は、すべて [`docs/glossary.md`](docs/glossary.md) に従う。正式な名前を使い、`Don't call it:` に
挙がっている同義語は **使わない**。正式な名前は、**cast**、**tome**、assist card、badge、trail、fire burst、
fire decal、line-pet、non-activating panel、child panel、tome entry、tome layout、dynamic submenu、
AX target、external trigger、excludes、… である。用語の追加と改名は、コードの変更と同じ PR に入れる。

CLI の verb と TOML の table 名も、同じように足並みを揃える。文章と help には、今使われている形
（`wand <domain> --<verb>`、`[[cast.cursor.rule]]` / `[[cast.focused.rule]]` / `[[tome.cursor.item]]`）を使う。
廃止した flag 式の CLI と、廃止した `[[cast.rule]]` / `[[tome.item]]` の header は、決して書かない。

## これは何か

`wand` は、**カーソルの位置を起点にしたマウス自動化** のための macOS の daemon。1 つの daemon の上に 2 系統の
trigger が同居し、それに加えて、イベント駆動の daemon が同じ tome の UI を共有するための外部の入口がある。

- **cast**（右ボタン + ドラッグ。元からある「stroke」機能）: 図形を描くと、認識器がそれを `LURD` の文字列に変え、
  rule が action を起動する。
- **tome**（中クリック。`[tome].enabled` で有効にする）: カーソルの近くに出る、`[[tome.cursor.item]]` の行を並べた
  **non-activating な NSPanel**。action の語彙は cast と共通。キーボードのフォーカスは決して奪わない。
- **`wand tome --open`**（external trigger の CLI）: 上流の trigger が item・座標・選択テキストを DNC で送ると、daemon が
  最前面のアプリを対象に同じ panel を出す。**spine の例外** で、button-down の瞬間が無い。

ネイティブの trigger は 2 つとも、**ただ 1 つの不変条件** を共有する。action の送り先は、**button-down の時点で**
カーソルが載っていたウィンドウであり、action が走る時点でフォーカスを持つウィンドウでは決してない。その理由と
action ごとの仕組みは、[docs/architecture.md](docs/architecture.md#the-cursor-anchored-spine) にある。

名前:
- repo + binary + bundle + ブランド: `wand`、`com.wand.wand`、`Wand.app`
- 設定: `~/.config/wand/config.toml`
- log / status: `/tmp/wand.{log,status}`
- DNC の channel: `com.wand.app.control`
- shell action の環境変数: `WAND_*`（`WAND_TARGET_*`、`WAND_SELECTION`、…）
- Swift の module: `WandCore` / `WandAdapterMacOS` / `WandAdapterTest` / `WandApp`

ドメイン用語の「stroke」（描いた gesture）は、`minStrokePx`、`onStrokeEnd`、「stroke recognition」のような識別子や
表現に残っている。これは概念の名前であって、プロジェクトの名前ではない。改名しない。

アーキテクチャの上では、[facet](https://github.com/akira-toriyama/facet) と
[focusfx](https://github.com/akira-toriyama/focusfx) の兄弟にあたる: Swift 6、macOS 26+、3 層の hexagonal な分割。

## ビルドと実行

```sh
swift build                  # compile
swift test                   # tests
.build/debug/wand --help   # smoke test
.build/debug/wand config --validate
./setup-signing-cert.sh      # once — persistent self-signed cert so the TCC grant survives rebuilds
./run.sh                     # ./package.sh + open Wand.app (sets WAND_DEBUG)
./run.sh --dev               # → Wand-dev.app / com.wand.wand.dev, co-exists with a brew install
./stop.sh                    # kill everything wand
```

commit の前に、`swift build` と `swift test` の両方を手元で通す。どの toolchain で動くかと、`no such module 'XCTest'`
で落ちたときの直し方は、hub の [docs/swift-toolchain.md](https://github.com/akira-toriyama/.github/blob/main/docs/swift-toolchain.md) にある。

`@main enum WandApp` は [Sources/WandApp/Main.swift](Sources/WandApp/Main.swift) に置く（`main.swift` のトップレベルの
コードには **しない**）。CLI のテストが入ったときに、XCTest による executable target の `@testable import` が動き続ける
ようにするため。**`main.swift` というファイルを復活させない**。facet / ws-tabs と同じ罠である。

## 自明でない制約 — 編集する前に読む

### 層の規則（プロジェクトの背骨）

- **3 つの層は譲れない**: `WandCore` は純粋なロジック（CoreGraphics は可。AppKit・CGEvent・AX は **不可**）。
  `WandAdapterMacOS` は OS（CGEventTap、AX、CGEvent の post、NSRunningApplication）を包み、それらの型が現れる
  *唯一の* 場所である。`WandAdapterTest` は、認識を端から端までテストするための、合成入力による対応物。層をまたぎたく
  なったら、それは必ず protocol が欠けているということ。
- **`MouseSource` が継ぎ目である**: [Sources/WandCore/MouseSource.swift](Sources/WandCore/MouseSource.swift) が
  protocol を宣言し、Controller が見るのは `MouseSource` だけ。本物か合成かは、アプリの起動時に選ぶ。マウス入力の
  新しい方式を足すときは、Adapter の module に `MouseSource` に準拠する型を新しく作る。Core に `#if` を足すことは
  決してしない。
- **tome の trigger には専用の継ぎ目がある**: `WandCore` の `TomeSource` protocol と、`WandAdapterMacOS` の
  `MacOSTomeSource`（[Sources/WandAdapterMacOS/TomeTap.swift](Sources/WandAdapterMacOS/TomeTap.swift)）。これは
  `MacOSMouseSource` とは別の `CGEventTap` である。右ボタンのドラッグ用の mask が中クリックまで抱えずに済むように、
  2 つの tap は分けておく。AX に対応しない面の上では、tap はメニューを抑止せず、番兵の値
  `Target(bundleID: "", pid: 0, …)` を代わりに使う。これを `nil` や早期 return に変えない。デスクトップの経路が
  これに依存している（[architecture.md → Tome panel](docs/architecture.md#tome-panel)）。
- **`TomePanel` も `WandAdapterMacOS` に置く**
  （[Sources/WandAdapterMacOS/TomePanel.swift](Sources/WandAdapterMacOS/TomePanel.swift)）。別の module に昇格させない。
  理由は `CastOverlay` と同じ。panel の窓は、どの段も sill の `makeWindowShell` で、key mode は `.never` の
  ままにする。ネイティブの NSMenu が持つ、カーソルの斜め移動への許容は、意図して再現 **しない**。tree、アイコン、
  dynamic item、チェックマークの状態の作り方は、[architecture.md → Tome panel](docs/architecture.md#tome-panel) にある。
- **tome の panel の中では、wand が前面のアプリになることは無い**（`LSUIElement` で、panel は non-activating）。アプリが
  前面のときだけ働く仕組みは、何も言わずに働かない: `.activeInActiveApp` の `NSTrackingArea`、既定の tooltip、pointer の形。
  hover は SwiftUI の `onHover`（sill の `ThemedListView` と `TomeToolBar`）で受け、tooltip は panel の
  `allowsToolTipsWhenApplicationIsInactive` で出す。unit test では分からない。capsule の `wand` の profile が、
  フォルダの行を hover で開いて確かめる（クリックはしない。フォルダの行のクリックは何もしない）。
- **dynamic item は hover の時点で展開する。panel を開いた時点では決して展開せず、決して cache しない**。shell は、
  ユーザーが実際に submenu を開いたときにだけ走り、開き直すたびに走り直す。`{line}` は信頼できない入力で、
  `WAND_TARGET_TITLE` と同じ注意が要る。どの形のエラーも placeholder の行にまとまるので、ユーザーには必ず何かが
  見える。
- **`BoundedShell` は、timeout 付きで同期的に shell を実行する共用の runner である**
  （[Sources/WandAdapterMacOS/BoundedShell.swift](Sources/WandAdapterMacOS/BoundedShell.swift)）。`PanelLayout` の状態の
  resolver と、Controller が `Matcher` につなぐ `filter-shell` の評価器が使う。返すのは
  `.exited(stdout, exitCode)` / `.timeout` / `.spawnFailed`。main thread の呼び出し元は、どれも、遅さを感じさせない
  だけの短い持ち時間を渡す。
- **`Matcher.passesFilter` の filter の連鎖** — 述語は 3 つで、軽いものから順に並ぶ: `apps` の glob →
  `filter-title` の glob → `filter-shell` の述語。shell の述語は App 層から注入する
  （`Controller.shellEvaluator(for:)`）ので、`Matcher` は Core に留まる（AppKit にも Foundation の Process にも依存
  しない）。`Matcher.candidates()` だけは、title と shell を丸ごと飛ばす。overlay の assist の hint のために sample ごとに
  走るので、余分な仕事をするとフレームの持ち時間を超えるからである。その結果、cast の trail が「到達できる」と描いた
  rule が、button-up で却下されることがある。これは意図したトレードオフで、呼び出し箇所に書いてある。
- **cast の overlay は `WandAdapterMacOS` に置き**、別の module にはしない。event tap の sample を受けて描くだけで、
  ほかに使う側が無いからである。SwiftUI で描き、画面ごとに 1 枚の sill の `OverlayShell` に載せる。macOS は 1 枚の
  window を 1 つの画面にしか描かないので、全画面の和集合に 1 枚を張る形には戻さない。5 つのファイルからなる:
  [CastOverlay.swift](Sources/WandAdapterMacOS/CastOverlay.swift)（`CastOverlay` の facade。window と時計を持つ）、
  [CastLook.swift](Sources/WandAdapterMacOS/CastLook.swift)（`[cast.overlay]` と theme を、色と数にする）、
  [CastScene.swift](Sources/WandAdapterMacOS/CastScene.swift)（画面に何がいつまで出ているか。値型で、時刻を引数で受け取る）、
  [CastTrailView.swift](Sources/WandAdapterMacOS/CastTrailView.swift)（trail と no-match banner）、
  [CastCardView.swift](Sources/WandAdapterMacOS/CastCardView.swift)（card、badge、armed の装飾、card の退場）。
  view は状態も時計も持たず、`CastScene` に時刻を渡して絵を決める。新しい状態は `CastScene` に足し、
  `CastSceneTests` で固める。退場する card は、自分の色と seed を持ったまま残る。次の stroke の値で塗り直さない。
  **位置と時間の計算は、描画のファイルに書かず `WandCore` に置き**、値を `WandCoreTests` で固める:
  [CastTrail.swift](Sources/WandCore/CastTrail.swift)（stroke の path、style ごとの印の位置）と
  [CastHUD.swift](Sources/WandCore/CastHUD.swift)（card / badge / banner の位置、card の列、動き）。どちらも座標は
  CG の global（Y が下向き）で、各画面の view が自分の原点を引く。
  線に沿って印を並べる計算、角の丸め、card の退場の動き（`resolveExit`）は sill の `Effects` にある。
  `Effects` は AppKit を link するので Core からは呼ばず、adapter が呼ぶ。Core には UI を入れない。
  overlay に入力を渡す hook は `MacOSMouseSource.onSample` / `onStrokeEnd`（`@Sendable` ではなく、main thread 専用）である。
  Sendable でない overlay を capture できるように、protocol の `@Sendable` な wand の `handler` とは意図して分けてある。
  描画と event tap は同じ main thread で動く。main が 1 秒ほど止まると macOS が tap を切るので、最初の描画
  （shader の compile と material の読み込み）は、起動時に `CastOverlay.warmUp()` が見えない window で済ませる。
- **adapter の共用 helper** は、目的を 1 つずつ持つ 3 つのファイルにある。それぞれの裏にある不変条件は、重複させると
  簡単に壊れる。実装し直さずに、これらを使う:
  - [Sources/WandAdapterMacOS/CGTrigger.swift](Sources/WandAdapterMacOS/CGTrigger.swift) —
    `Trigger.Button` から CGEvent の mask / type / ボタン番号への変換と、両方の tap が使う、修飾キーの厳密な一致判定の
    ための `CGModifier.flags`。
  - [Sources/WandAdapterMacOS/PrimaryScreen.swift](Sources/WandAdapterMacOS/PrimaryScreen.swift) —
    `NSScreen.primaryHeight`。CG（Y が下向き）と AppKit（Y が上向き）の相互変換は、sill の `ScreenCoords` の関数に、
    この高さを渡して行う。primary の画面の高さを基準にした反転は、**すべての** display で正しい。
    **`NSScreen.main.frame.height` を渡さない**。カーソルが primary の外にある、複数 display の構成で壊れる。
  - [Sources/WandAdapterMacOS/AppIconCache.swift](Sources/WandAdapterMacOS/AppIconCache.swift) —
    `(bundleID) → (localizedName, resized NSImage)` の対応を持つ cache。
    `NSRunningApplication.runningApplications(withBundleIdentifier:)` は、忙しいマシンでは 1 回の呼び出しに 5–20 ms
    かかる。cache は `NSWorkspace.didTerminateApplicationNotification` で無効になる。

### cursor-anchored spine — ここを後退させない

設計の経緯（なぜ button-down なのか、各種の action がどう target に届くか）は、
[docs/architecture.md → The cursor-anchored spine](docs/architecture.md#the-cursor-anchored-spine) の 1 か所にだけ書いて
ある。ここや README で説明し直さない。この節は、それを真に保つ制約だけを並べる:

- target を捕捉するのは **button-down の時点** であり、button-up の時点でも、dispatch の時点でも **ない**。解決する場所は
  `AXTarget.resolveAt(point:)` ただ 1 つ。2 つ目を足さない。
- **`Target` は値型である**（[Sources/WandCore/Models.swift](Sources/WandCore/Models.swift)）。中に `AXUIElement` を
  入れない。Core には Application Services の型を入れてはならない。生きた AX の handle は、adapter が `(pid, windowID)` を
  key にした別表に持ち、dispatch の時点で引く。Core を流れるのは、直列化された `Target` である。
- `.key(...)` は、キー入力を post する前に、**特定のウィンドウ** を前面に出さなければならない
  （`Dispatch.raiseSpecificWindow`）。アプリだけを前面に出したり、先に post したりすると、キーは最後にフォーカスを
  持っていたウィンドウに届く。spine が避けようとしている失敗そのものを、dispatch の中で再現することになる。
- `.ax(...)` は、前面に出す処理を丸ごと飛ばす。close / minimize / zoom には、こちらを優先する。
- **環境変数の契約（wand#137）**: 契約は [docs/glossary.md → env-var contract](docs/glossary.md#env-var-contract) で定義する。
  ユーザーが読む変数の一覧は、[config.toml](config.toml) の rule の table の上にあるコメントである。
  `Dispatch.execute(extraEnv:)` が `WAND_` の prefix を強制する（合わない key は、log に残して落とす）。新しい trigger の
  系統は、それぞれ変数を 1 つ足す（bolt の `$WAND_SHELF_FILES` / `$WAND_SHELF_COUNT`。`$WAND_CLIPBOARD` / `$WAND_URL` は
  予約済み）。
- **`wand tome --open` は、文書化された spine の例外である**。button-down の瞬間が存在しないので、
  `Controller.handleShowMenu`（[Sources/WandApp/Controller.swift](Sources/WandApp/Controller.swift)）が
  `NSWorkspace.frontmostApplication` で target を解決する。例外はそこに留める。ネイティブの trigger の系統（cast と、
  中クリックの tome）は、決してその経路を通らない。この経路が足す環境変数は `$WAND_SELECTION` だけ。`WAND_TARGET_*` も、
  最前面のアプリから取った値で埋まる。

### 安全の不変条件（Safety invariants） — ここを後退させない

wand は CGEventTap で低レベルのマウス入力を掴む。バグ、クラッシュ、飲み込まれたイベントは、そのまま **「ユーザーの PC が
もう使えない」** につながる。「マウスの強化」を掲げるツールにとって、考えうる最悪の結果である。次の 3 つの失敗は、
wand の存在理由に反する:

- 左クリックを離せない（ドラッグの途中で固まる）
- 右クリックを離せない（stroke の途中で固まる）
- DnD を離せない（合成した mouseUp が失われる、または tap がドラッグの流れを掴んだままになる）

**`[failsafe]` は必須の設定 block である。** block が無いファイルでは、wand は起動せず、reload もせず、
`wand config --validate` は失敗する。TOML として読めないファイルも同じ（下の「設定」）。既定値にクランプする
規則を意図して逆にしているのは、ここだけ。理由は
[config.toml](config.toml) の `[failsafe]` の block のコメントの 1 か所にだけ書く。そこに置いたままにし、README とこの
ファイルは、それを指すだけにする。

**今日出荷しているもの** は `FailsafeMonitor`
（[Sources/WandAdapterMacOS/FailsafeMonitor.swift](Sources/WandAdapterMacOS/FailsafeMonitor.swift)）である。中身は、ボタンの
押しっぱなしの timeout（`mouse-hold-timeout-seconds`）と、緊急解放キー（`emergency-release-key`）。trigger の tap を
入れる入口は daemon と `wand cast --record` の 2 つで、どちらもこれを動かす。緊急解放キーは受動的な
`NSEvent` の global monitor で、解放の手順は冪等であり、実際に何かを解放したときだけ log を書く。log が空なら健全である。
cast の trigger のボタンだけは、mouseUp を post せず、tap に stroke を終わらせる（`MacOSMouseSource.abandonStroke`）。tap が
down を飲み込んだので、system は押されたことを知らず、合成した mouseUp は wand 自身の tap に戻って rule を発火させる。
それぞれの設定の振る舞いは、config.toml の key のところに書いてある。

**roadmap に関係なく、今成り立っている規則:**

- daemon が mouse event を post する場所は、次の 2 つだけである。
  - `MacOSMouseSource.replayClick`: 動きの無い trigger のクリックを、down と up の組でアプリに返す。元の down は tap が
    飲み込んでいるので、これが無いと、普通の右クリックがアプリに届かない。mouseDown を post してよいのは、ここだけ。
    down と up の両方を作ってから、続けて post する。up を後のイベントに任せることは、決してしない。その間に daemon が
    落ちると、ボタンが押されたままになる。
  - `FailsafeMonitor.postMouseUp`: 押されたままのボタンの mouseUp を post する。その直前に、system がそのボタンを
    押されていると見ていることを、`CGEventSource.buttonState` で確かめる。
- cast と tome の tap は、自分が down を飲み込んだ mouseUp のほかは、mouseUp を決して飲み込んではならない。エラーの経路、
  trigger に合わなかったクリックの up、`FailsafeMonitor` が post した up は、どれもアプリに通す。daemon のクラッシュからは
  回復できる（OS が tap を外す）が、止められた mouseUp からは回復できない。tome の判定は
  [`ButtonSwallow`](Sources/WandCore/ButtonSwallow.swift) が持つ。
- trigger の系統（bolt、scry、今後のどれでも）を足すときは、[docs/safety-roadmap.md](docs/safety-roadmap.md) の
  checklist を通す。そこには、PLANNED のもの（`--release-all`、tap の watchdog、mouseUp を post した後の確認）も記録してある。
  PLANNED のものを、使えるものとして挙げることは決してしない。

### 設定

- **repo の root の `config.toml` が、正本となるテンプレートである**。ユーザーはそれを `curl` で
  `~/.config/wand/config.toml` に置く（[README.md](README.md) の Configuration の節を見る）。**アプリは読むだけである**。
  決して書き込まず、例を自動生成せず、実行時の上書きを保存しない。facet と同じ方針で、wand が何をするかを知るために
  ユーザーが見るものは、このファイルだけでよい。
- **設定の GUI は無い**。設計としてそうしている。NSPanel による環境設定を足す提案をしない。ユーザーは、すべての選択肢を
  すでに 1 つの TOML ファイルで見られる。メモリ: facet の `config-default-behavior` のパターン。
- **TOML の key は、範囲外の値や未知の値を、どれも拒否せずに既定値にクランプする**。typo が cast の認識を壊すことは決して
  ない。typo のある rule は、理由を言って落ち、残りは読み込まれる。明示的に検証する手段は `wand config --validate` で、
  使われない値が 1 つでもあれば exit 1 になる。
- **TOML として読めないファイルと、`[failsafe]` の block が無いファイルは、全体を拒む。** `WandConfig.load()` の
  `config` が nil になる。daemon は起動せず、動いている daemon は前の設定を使い続け、log と `daemon --show` の
  `last-reload` に理由を出す。壊れた行だけを飛ばして残りを読むことはしない。
- **reload で効かない設定は、`Controller.pendingRestart` に足す。** log と `daemon --show` の `pending-restart` の両方が
  そこから出る。`[failsafe]` もその 1 つである。ボタンが押されている間に、それを離す役の `FailsafeMonitor` を
  入れ替えないため。
- **機能を足したり形を変えたりするときは、schema の破壊的変更をしてよい。** wand は config.toml で動き、テンプレートの
  `curl` の行を実行した人のほかにユーザーはいない。廃止した key の形を、shim や移行の警告で残さない。その場で改名し、
  古い形を捨て、同梱の `config.toml` を同じ PR で更新する。
- **値の慣習を守る。** 値の 3 つの形（無効にした enum の `"off"`、theme から継ぐ文字列の `""`、空の配列の `[]`）は、
  [config.toml](config.toml) の header の「Value conventions」の 1 か所で定義している。field を足すときは、合う形を選ぶ。
  並行する `"none"` を持ち込んだり、4 つ目の慣習を紛れ込ませたりしない。
- **入れ子の sub-block の形を優先する**。1 つの設定機能が、同じ領域の設定項目をいくつも持つときの話である。key は、それを
  持つ sub-block の中に置く（`[foo].color` + `[bar].color`）。sub-block の間でいくつかの key が重複しても、最上位の 1 つの
  key が両方に影響するよりよい。これは *want / better* であって、*must* ではない。例外は、本当に両方の sub-block に
  またがり、重複させるとずれを招く設定である。`[cast].intensity`（`[cast.overlay.cards]` と `[cast.fire.burst]` の両方の
  倍率を変える）と `[exclude].apps`（cast の rule と tome の entry の両方に効く）は、意図して上の scope に置いてある。
  理由は、呼び出し箇所のコメントが説明している。既定では入れ子の形にし、key を上に引き上げるときは、コメントで理由を
  示す。
- **同じ規律は CLI にも当てはまる**。verb の破壊的変更はしてよく、はっきり拒否する方針が、CLI における「既定値への
  クランプ」の対応物である。どちらも、下の「CLI の表面」の節に詳しく書いてある。

### TOML の parser と action の語彙

- **config.toml を読むのは sill の `ConfigFile`**（中は swift-toml-edit）。wand は
  [Sources/WandCore/Config.swift](Sources/WandCore/Config.swift) の `WandConfig.load()` で呼ぶ。parser を二度と
  手書きしない。dotted-key 式の action の書き方（`action-type` + `action-keys` / `action-verb` / `action-cmd` /
  `action-url`）は慣習であって、parser の制限ではない。
- **table と key の宣言は `WandConfig.configSpec` の 1 つだけ**（sill の `ConfigSchema.Spec`。書き方は sill の
  [`docs/config-schema.md`](https://github.com/akira-toriyama/sill/blob/main/docs/config-schema.md)）。decode、
  `config --validate`、`config --emit-schema` は、どれもそこから出る。key は model の property に直接入る。既定値は
  model に 1 度だけ書き、宣言の `default:` はそれを引く。
  - `[[cast.cursor.rule]]` / `[[cast.focused.rule]]` / `[[tome.cursor.item]]` の行も `.rows` で宣言し、宣言だけでは
    言えない判断（action の組み合わせ）は `finish` に置く。行を落とすときは、`Entry.drop` で理由を言う。
  - 2 つ以上の key にまたがる判断（theme から継ぐ色、cast と tome の trigger の衝突、効かない設定）は、decode の後の
    `LoadedConfig` に置く。
  - decode の結果は、`Tests/WandCoreTests/DecodedConfigs/` の見本の横に文字で置いてある。変えたつもりの無い差が
    そこに出たら、誤りである。
- **action の語彙**: `key`（`raise` の後のキー入力）、`ax`（`Action.axVerbs` の verb。フォーカスを切り替えない）、
  `shell`（環境変数が target を運ぶ）、`url`（`NSWorkspace.shared.open`。`https://`、`file://` と、インストール済みの
  アプリが公開する任意の独自 scheme を扱う）。新しい variant を足すときに要るもの:
  [Sources/WandCore/Models.swift](Sources/WandCore/Models.swift) の `Action` の case、
  [Sources/WandCore/Config.swift](Sources/WandCore/Config.swift) の `ActionRow` の key と分岐、
  [Sources/WandAdapterMacOS/Dispatch.swift](Sources/WandAdapterMacOS/Dispatch.swift) の dispatch の分岐、
  `actionDescription`（[Sources/WandApp/Commands+Cast.swift](Sources/WandApp/Commands+Cast.swift) にある、
  `cast --test` の formatter）の文字列。忘れた箇所は、compiler の網羅的 switch のエラーが示す。

### 認識のアルゴリズム

認識器は sill の `Gesture` module である。アルゴリズム（優勢な軸での量子化、`L U R D` のアルファベット、連続した同じ
方向の統合）は sill の
[`Recognition.swift`](https://github.com/akira-toriyama/sill/blob/main/Sources/Gesture/Recognition.swift) に、wand が
決める分（しきい値、時間、Y の向き）は [docs/architecture.md → Recognition](docs/architecture.md#recognition) にある。
制約:

- **Y 軸は上に向かって増える**。`dy > 0` ⇒ `.up`。これを反転させない。sill の `testFourCardinalDirections` と、wand の
  `PipelineTests` が、この慣習を固定している。adapter の sample は `CGEvent.location`（CG の global 座標、Y が下向き）から来ており、
  [Sources/WandAdapterMacOS/EventTap.swift](Sources/WandAdapterMacOS/EventTap.swift) の `flipY` で符号を反転させている。
  **`NSEvent.mouseLocation` に切り替えて「単純化」しない**。tap がドラッグのイベントを飲み込むと、AppKit はそれを処理
  しない。そのため `NSEvent.mouseLocation` の元になるカーソルの cache は button-down の位置で固まり、どの sample も同じ
  座標を返す。M2 の初回の実行で学んだ（samples=600, max|dx|=0）。
- **config.toml の `[cast.recognition].min-stroke-px` で調整できる**。4..200 にクランプする。

### log

- **logger は sill の `LogKit` である**。プロセス全体で 1 つの `log = Log(app: "wand")` を
  [Sources/WandCore/Logging.swift](Sources/WandCore/Logging.swift) に置くので、Adapter と App の module は、層の規則を破らずに
  使える。`log.line` は常に `/tmp/wand.log` に書く。`log.debug` が書くのは、起動時の環境に `WAND_DEBUG` があるときだけ
  （有無が合図になる。run.sh はこれを設定し、brew や直接の起動では設定されず、静かなままになる。`--debug` という flag は
  無い）。`WAND_DEBUG` があると、両方の level が stderr にも写るので、foreground で動かすユーザーはイベントをその場で
  見られる。2 つ目の logger や stderr への写しを、ここに書かない。足りない能力は、sill の LogKit に足す。
- **設定について言うことは `LoadedConfig.messages` に入れ**、決して `log.line` を直接呼ばない。daemon はそれを
  `config: …` という log の行にし、`config --validate` は stderr に出す。items ファイルの `LoadedItems.messages` も同じ。
- EventTap と dispatch の hot path では、**`log.debug` を惜しまず使う**。無効のときのコストは bool の判定 1 回である
  （メッセージは組み立てられない）。sample ごとの log は書かない（mouse-moved は、判定があっても頻度が高すぎる）。

### debug — 動いている daemon を Claude Code が観察する方法

wand は **headless** である（`LSUIElement`、Dock のアイコンもウィンドウも無い）。agent は「画面を見て」動きを知ることが
できない。そこで daemon は、terminal だけですべて debug できるように作ってある。手順:

1. **`WAND_DEBUG=1` を付けて foreground で動かし**、イベントをその場で流す: `WAND_DEBUG=1 .build/debug/wand`。これで
   `log.debug` が有効になり、log のすべての行が `/tmp/wand.log` に加えて stderr にも写る。（`.app` の起動では、run.sh が
   `WAND_DEBUG` を自動で設定する。）
2. 2 つ目の shell から **log を tail する**: `tail -f /tmp/wand.log`。観察の情報源はこれだけで、ほかに調べるものは無い。
3. **trace を読む。** 端から端まで通った cast は、次の順に log を残す:
   ```
   event-tap: down at (x, y) → com.google.Chrome (pid …, wid …)
   event-tap: up — samples=512, pattern=DR
   controller: recognised DR on com.google.Chrome
   controller: → rule "close tab"
   dispatch.key: cmd+w → com.google.Chrome (pid …, wid …)
   ```
   欠けている行が、失敗した段を 1 つに絞る（捕捉 → 認識 → match → dispatch）。
4. 「no stroke recognised」の行（`samples=N, max|dx|=…, max|dy|=…, threshold=…`）の **診断の値を読み解く**:
   - `samples=1` → ドラッグが一度も流れてこなかった。ユーザーが動かさずにクリックしたか、**または** 仮想 HID の層が
     `.rightMouseDragged` を食べている（下を見る）。
   - `max|dx|`/`max|dy|` が両方とも `< threshold` → 動きは本物だが小さすぎる。感度を上げるか、大きく描く。
   - `target=nil`（パターンは認識されている） → カーソルが AX に対応しない面（Dock、メニューバー、デスクトップ）の上に
     あった。cast は意図して捨てられる。
5. `wand cast --record` で **認識だけを切り離す**。stroke ごとに `pattern=… samples=… max|dx|=… target=…` を stdout に流し、
   **action は起動しない** ので、捕捉と認識の半分を副作用なしで確かめられる。（daemon がすでに動いていれば拒否する。
   両者が tap を奪い合うため。）
6. `wand config --validate` で **設定を確かめる**（exit 0 と、rule の数と警告の数。config.toml が parse できない、schema に
   反する、`[failsafe]` の block が無い、のどれかなら 1）。クランプ / 脱落 / typo は、どれも stderr の `wand: …` の行に、
   行と桁の番号を付けて出る。daemon は同じことを `/tmp/wand.log` に書く。

**最初に疑うべき、既知の外部の干渉:** 仮想 HID の remapper（Karabiner-Elements、Logitech Options、一部の KVM）は、ボタンを
押したままの動きを `.rightMouseDragged` ではなく `.mouseMoved` として届けたり、ドラッグを丸ごと飲み込んだりすることがある。
典型的な症状は、どの stroke でも `samples=1` になること。wand はこれに耐えるために `.mouseMoved` を mask に入れている。
「sample が無い」という報告が新しく来たら、tap のコードに触る前に、何が HID の流れを横取りしているかを調べる。

**rebuild 後の AX の許可:** `swift build` は binary を ad-hoc で署名し直すので、アクセシビリティの許可が落ちることがある。
症状は、log に `event-tap: tapCreate failed` が出て、イベントが一切来ないこと。システム設定で許可し直すか、永続する証明書
（`setup-signing-cert.sh`）を使って許可が残るようにする。`wand config --doctor`（Daemon の行が、`/tmp/wand.lock` を持つ pid を
示す）で何が動いているかを見て、起動し直す前に `./stop.sh` で残ったプロセスを片付ける。

### bundle と署名

- **bundle id は `com.wand.wand`**（[Info.plist](Info.plist) で設定）。アクセシビリティの許可が署名の identity に結び付く
  理由と、永続する自己署名証明書が rebuild と `brew upgrade` をまたいで許可を保つ仕組みは、
  [setup-signing-cert.sh](setup-signing-cert.sh) のコメントの 1 か所で説明している（証明書が
  `find-identity -v -p codesigning` に決して現れない理由も含む）。[package.sh](package.sh) の header は、`--dev` 版
  （`Wand-dev.app` / `com.wand.wand.dev`。Homebrew で入れたものと並ぶ、別の TCC の項目）を説明している。
  言い直さずに、それらを指す。
- **`package.sh` と `setup-signing-cert.sh` は、fleet-sync が配る正本の写しである**。直すときは、
  `akira-toriyama/.github` の `fleet/` にある同じ名前の file を変える。wand の値は [app.vars](app.vars) に書く。
- **`LSUIElement = true`** — Dock のアイコンも、メニューバーの項目も無い。daemon は意図して見えないようにしてある。

### CLI の表面

- **domain と verb による形（yabai 式）。** wand は `wand <domain> --<verb> [--<modifier> VALUE …]` の形で呼び出す。
  引数なしの `wand` は server mode。verb の破壊的変更はしてよい（依存している第三者のツールは無い）。詳しい log は、flag では
  なく環境変数 `WAND_DEBUG` で出す。`--debug` は無い（渡すと `2` で終わる）。
- **文法は 1 つの表 `WandApp.grammar` である**（[Sources/WandApp/Main.swift](Sources/WandApp/Main.swift)）。sill の
  `CLIKit.Grammar` で書く。ほかはすべて CLIKit がそこから導く: argv の解決、どの handler が走るか、`--help`（全体と domain
  ごと）、`--version`、すべての使い方のエラー（exit `2`。答えになる help で終わる `wand: …` の 1 行）、EXIT CODES の表。
  規則（1 回の呼び出しで domain に渡す verb は 1 つ、modifier はそれを挙げている verb でだけ使える、`requires`、引数の
  数、値としての負の数、did-you-mean）は sill のもので、`Sources/CLIKit/CLIKit.swift` と導入の手引き
  [`docs/clikit.md`](https://github.com/akira-toriyama/sill/blob/main/docs/clikit.md) にある。wand が持つのは、語彙、要約、値の
  **意味**（`--at` は 2 つの有限な数でなければならず、`cast --test` の PATTERN は認識器が作れるものでなければならない。
  どちらも違えば exit `2`）、それぞれの handler である。
  **verb や flag を足すときは、文法に足し**、`CLITests` の route の表にも足す。`if argv.contains(...)` や手書きの help の行は、
  決して使わない。README と docs/architecture.md は、`wand --help` を写さずに指している。そのままにする。
- **exit code は family の最低限の決まりに従う**: `0` は成功、`1` はコマンドの失敗（無効な設定、`--doctor` の check の失敗、
  使えない items ファイル、`--resign` が署名できなかった）、`2` は使い方の誤り、`3` は daemon が動いていないこと。`3` には
  wand だけの用法がもう 1 つあり、daemon が *動いている* ときの `cast --record` でも返す（tap の衝突）。help の EXIT CODES の
  表も同じことを書いている。
- **`exit()` を呼ぶ場所は `CLIKit.finish` の 1 つだけ。** handler は `CLIKit.Outcome`（`.ok(text)` / `.fail(code, "wand: …")` /
  handler がすでに出力したときの `.code(n)`）を返す。`main` は `CLIKit.dispatch` を呼び、その outcome を `CLIKit.finish` に
  渡す。`CLITests`（WandAppTests）は、終了せずに argv を dispatch する。`runServer` の `exit()` は意図したもの
  （ほかの daemon が lock を持つときと、設定が起動を許さないとき（`refuseToStart`）の `1`、app loop の終わり）。handler の
  あちこちに `exit()` を散らさ **ない**。
- **`wand config --doctor`** は、sill の CLIKit の `DoctorReport` である（family で 1 つの layout と `--json` の形）。`✓` / `✗` の
  判定が付くのは、Accessibility（`AXTarget.isTrusted()`）、Config（`config --validate` と同じ判断）、cast の event tap、
  `[tome].enabled` のときは tome の tap（`canInstallTap()`。listen-only の tap を作って、すぐ壊す）。`·` の事実として出るのは、
  daemon（DaemonKit の `doctorCheck`: 動いていればその pid、または動いていないこと。読めない lock ファイルは失敗になる）、
  調整値、rule。判定が 1 つでも失敗すれば exit 1。
  **`wand cast --test PATTERN [APP]`** は、設定に対して `Matcher` を dry-run する（event tap には触れない）。
- **daemon とその CLI は `WandApp.link` で出会う**。sill の `DaemonKit.DaemonLink` である
  （[Sources/WandApp/Control.swift](Sources/WandApp/Control.swift)、sill の `docs/daemon-link.md`）。生死の判定は lock で行い、
  決してプロセスの検索では行わない。`runServer` は、ほかの何よりも先に `/tmp/wand.lock` を取る（`flock`。プロセスがどう終わる
  にせよ、終わるまで持つ）。2 つ目の daemon は、lock を持つ pid を示して `1` で終わる（formula の `keep_alive` があると、
  launchd が 10 秒ごとに再試行し、理由は log に出る）。client の verb は、まず lock に尋ねる。`cast --record` は、誰かが lock を
  持っている間と、lock を読めないときに拒否する。答えは、daemon の起動のしかた（brew の symlink、bundle、SwiftPM のビルド）に
  左右されない。`pgrep` を復活させない。
- **`daemon --reload` / `daemon --quit` / `tome --open` は、動いている daemon と Distributed Notification Center で話す**
  （`com.wand.app.control`、凍結済み）。送るのは link の `send` で、受けるのは `Controller.installCLIControl`。後者は link でただ
  1 つの `observe` であり、`ControlCommand` で分岐する。facet と同じパターンである。別の IPC を発明しない。
  `tome --open` は `show-menu` の command（通信上の定数で、CLI の flag ではない）を post し、userInfo として
  `TomeOpenRequest`（`items`/`x`/`y`/`selection`/`title`、凍結済みの key）を運ぶ。daemon が動いていなければ、どれも `3` で
  終わる。`tome --open` は、先に items ファイルを読んで確かめる（読めない、または行が 1 つも得られないときは exit `1`）。
  そのため、悪いファイルは CLI が報告し、daemon が黙って捨てることはない。`daemon --resign` には、動いている daemon は
  要らない。インストール済みの bundle を永続する identity で署名し直し、daemon を（再）起動する。`brew install` や upgrade で
  TCC の許可が落ちた後の、1 回で済む復旧手段である。行うのは sill の `DaemonLink.resign` で、wand は bundle と identity の
  名前を渡すだけ（sill の
  [docs/daemon-link.md](https://github.com/akira-toriyama/sill/blob/main/docs/daemon-link.md#signing-the-installed-app)）。
- **`daemon --show` は、逆向きの一方通行である**。DNC は返信できないので、daemon が、起動・reload・cast の認識のたびに、小さな
  status ファイル（`/tmp/wand.status`、link の `statusPath`）を書き直し、`daemon --show` がそれを表示する（rule の数、trigger、
  最近の gesture、counter、最後の reload）。表示するのは、daemon が lock を持っている間だけ。ファイルは daemon が終わった後も
  残るからである。request/response の IPC に手を伸ばさない。ファイルで足りる。
- **設定の自動 reload**: sill の `FileWatcher`（FileWatch）を、`runServer`
  （[Sources/WandApp/Commands+Server.swift](Sources/WandApp/Commands+Server.swift)）で、最初の読み込みより **前に** 仕掛ける。
  保存 1 回につき 1 回、`controller.reload(cause: "file-change")` を呼ぶ。path を追いかけ（その場での書き込み、atomic な保存、
  削除 + 作り直し）、`config.toml` や `~/.config/wand/` が無ければ、どちらも作らずに現れるのを待つ。同じディレクトリに書かれた
  隣のファイル（schema の sidecar）は、変更とみなさない。状態の変化は `config-watch: …` として log に出る。
  `daemon --reload` は、同じ `reload` を手で起動するもの。
- **ログイン時の自動起動**: Homebrew の formula の `service do` の block（`brew services start wand`）が、bundle の実行ファイルを
  launchd で動かす。`keep_alive` は安全である。許可の無い起動でもクラッシュしない（app loop は動き続ける）からである。

## 慣習

- **commit メッセージ**: 文法の正本は、この repo の [glyph.toml](glyph.toml)。文章の規則は、fleet の
  [CONTRIBUTING.md](https://github.com/akira-toriyama/.github/blob/main/CONTRIBUTING.md)。shortcode は `glyph emoji` の
  一覧から選ぶ。手元の hook は、clone ごとに一度入れる: `glyph hook install`。
- **docs は英語だけで書き、コードを第一にする**。fleet の
  [doc-consistency policy](https://github.com/akira-toriyama/.github/blob/main/docs/doc-consistency-policy.md) に従う（翻訳は
  保存しない。日本語で読む人は、英語の docs をその場で訳す。真実はコードと CLI にあり、docs はそれを指す）。
- **release と formula**: 手順の正本は、hub の
  [docs/app-release.md](https://github.com/akira-toriyama/.github/blob/main/docs/app-release.md)。wand の formula は
  [packaging/homebrew/wand.rb](packaging/homebrew/wand.rb) で直す。tap の `Formula/wand.rb` はその写し。
- ソースを編集したら、turn を終える前に **`swift build` が通らなければならない**。

## 参考資料

アーキテクチャの裏にある外部の資料（AX / CGEventTap / CGWindowList の API、TOML の仕様、先行例の MGLAHK）は、確認した日付と
ともに [docs/architecture.md → References](docs/architecture.md#references) に、それが影響した決定と並べて挙げてある。
commit の慣習の参考資料は、fleet の [CONTRIBUTING.md](https://github.com/akira-toriyama/.github/blob/main/CONTRIBUTING.md)。

## 共有ライブラリ（atelier）

このアプリは、swift app family の共有ライブラリの上に載っている（計画:
[atelier](https://github.com/akira-toriyama/atelier)）。共有ライブラリが受け持つ責務は、**ライブラリの側で拡張し、ここでは
決して実装し直さない**（目指すところ: 「facet の theme を真似て」と二度と言わない）。module → target の正確な配線は、
[Package.swift](Package.swift) が正本である。

- **[sill](https://github.com/akira-toriyama/sill)** — theme と CLI の共有の土台。設計 →
  [`docs/DESIGN.md`](https://github.com/akira-toriyama/sill/blob/main/docs/DESIGN.md)。wand が使うもの: `Palette` /
  `Effects`（line-pet、border） / `ThemeKit` と `ThemeKitUI`（窓、list、menu、背景、fire の効果） /
  `ListCore`（list の drag の値） / `CLIKit`（CLI の文法） / `ConfigSchema`（設定の宣言: decode、検証、taplo の schema） / `LogKit`（logger） /
  `FileWatch`（設定の hot reload） / `DaemonKit`（daemon とその CLI をつなぐ link: lock、DNC の post、status ファイル） /
  `Gesture`（stroke の認識） / `Glob`（bundle id と title の `*` / `?` の照合） /
  `ScreenCoords`（CG と AppKit の座標の変換）。
- **[swift-toml-edit](https://github.com/akira-toriyama/swift-toml-edit)** — family で唯一の TOML の実装（`Toml` module。
  toml_edit の Swift への移植）。wand は直接は使わず、sill の `ConfigFile` が config.toml を読むのに使う。

**自分だけで完結させない — 共有の候補は、PR として sill に出す**: アプリ側で実装する前に、「これは 2 つ以上のアプリで重複する
ことになるか」と問う。なるなら、sill への PR を検討する（一般化のしすぎもしない。負債ゼロは、すべてを共有することでは
ない）。

## Roadmap board（GitHub Projects）

issue の扱い（集約 Project「roadmap」#5、既定の lane としての Inbox、Status の流れ、`Closes #N`）は、family 全体の方針である。
正本の文書 → https://github.com/akira-toriyama/atelier/blob/main/docs/roadmap-board.md
