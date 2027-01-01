# コンパイラの API

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: [決定] 後回し** (オーナー、2027-01-01、kernel の設計のセッションで: 「APIはあとまわし」)。**中身は全部提案で、何も作っていない。** 再開するときは、7 節の 1 (誰のための API か) から決める。オーナーの言葉 (kernel の設計のセッションで直接): 「snakeheadコンパイラのAPIを提供したい」。相手と範囲は聞いていない。ここでは、広く読んだ案を置く。例のコードは動かしていない。行数は推測。

## 1. 結論

1. **入口は三つ。** 道具を作る人には `snakehead.compiler` (Python)、ほかの言語のコンパイラを作る人には MIR の API、Python のない所には C の API。
2. **最初は `snakehead` を別プロセスで動かし、JSON でやり取りする。** 今の OCaml 版のままで作れる。コンパイラが Python になったら、同じ API の中身を直接の呼び出しに替える。
3. **約束するのは API の形だけ。** 中の木 (HIR) は約束しない。
4. **kernel だけは、プログラムの実行中にも作れるようにする。** 普通のコードの実行中のコンパイルは含めない。製品にコンパイラを入れないという決定 (SPEC.md 1) があるため。

## 2. 今あるもの

| | 何 | 足りないこと |
|---|---|---|
| `snakehead check`、`build`、`run` | 命令 | 結果が人の読む文。道具は文を読み解くことになる |
| `snakehead.toml` | 作り方を書くプロジェクトファイル | 命令が読むもので、外から呼べない |
| [hir-json.md](hir-json.md) (`snakehead emit hir`) | 型付きの木を全部 | コンパイラと一緒に変わる |
| [plugins.md](plugins.md) | 検査と書き換えを足す。検査は `claude/05-check-plugins` で実装済み | コンパイラが利用者のコードを呼ぶ、逆の向き |
| `backend.md` の B (`claude/exp-mir`) | MIR を文、C、Python の API で受ける計画 (B1、B3) | 文とコマンドの試作だけがある |
| `embedded-repl.md` の R1 **[決定]** (`claude/05-embed-repl-design`) | フロントエンドは別プロセスの `snakehead` | REPL のためだけのやり取り |

### プラグインと HIR の JSON との関係

三つは置き換えではなく、向きと約束が違う。

| | 誰が誰を呼ぶか | 見えるもの | 約束 |
|---|---|---|---|
| **検査プラグイン** (`snakehead.plugin`) | コンパイラが、プロジェクトのコードを呼ぶ | モジュール一つの木と型 | 木に版がある (今は 1) |
| **コンパイラの API** (この文書) | プログラムが、コンパイラを呼ぶ | 診断、型、作ったもの、同じ木 | API に版を付ける |
| **HIR の JSON** | 外の道具が、文を読む | 検査した後のプログラム全部 | 版は一つの番号で、どんな変更でも上がる。コンパイラが読むのは自分の版だけ |

- **木は新しく作らない。** `s.tree("app.py")` は、プラグインの `plugin.Module` と同じものを返す。名前は CPython の `ast` と同じ。検査プラグインとして書いた関数を、API の側からもそのまま呼べる。**弱点**: 今の木は、プログラムが検査を通った後にだけ作られる。編集中の、間違いのあるファイルで `tree()` や `type_at()` が何を返せるかは、まだ決めていない (A2 で要る)。
- **診断も一つの形にする。** プラグインの報告 (場所、文、タグ) は、`check()` の `diagnostics` に、コンパイラ自身のものと並んで入る。`# snakehead: ignore[...]` も同じに効く。
- **プラグインは、`Session` に名前を渡したときだけ動く** (`Session(plugins=[...])`)。プラグインは利用者の権限で動くプログラムなので、ソースのコメントからは動き出さない、という今の規則のまま。
- **HIR は API の型にしない。** `emit("hir")` は、`snakehead emit hir` と同じ文をそのまま渡すだけ。木で足りないもの (外の後段、解析の結果) が要る道具のためで、版を自分で確かめてもらう。外から HIR を入れること (`-X from-hir`) は API に入れない。型の合わない木が GC を壊しうるため ([dialects-plan.md](dialects-plan.md) 6 節)。
- **プロセスとのやり取り**: プラグインは「コンパイラが親で、プラグインが子」、`snakehead server` は「道具が親で、コンパイラが子」。同じ JSON の書き方と木の形を使い、二つ目の書式は作らない。

## 3. `snakehead.compiler` (Python)

```python
from snakehead import compiler

with compiler.Session(mode="snakehead") as s:
    s.add("app.py")
    s.add("rules.py", text=edited)                 # 保存していない編集中の文
    result = s.check()
    for d in result.diagnostics:
        print(d.path, d.line, d.column, d.severity, d.tag, d.message)
    print(s.type_at("app.py", line=12, column=8))  # "list[int]"

    built = s.build(release=True, output="app")    # 命令の build と同じ指定
    if built.ok:
        print(built.executable)
```

| 名前 | すること | 使う人 |
|---|---|---|
| `Session` | ソースと検査の結果を持ち続ける。変わったファイルの分だけやり直す | 編集ツール、言語サーバー |
| `check()` | 診断の一覧。位置、種類、タグ、直し方 | 編集ツール、CI |
| `build()` | 実行ファイル、VM のイメージ、ライブラリ | ビルドの道具 |
| `type_at()`、`definition_of()` | 型と定義の場所 | 言語サーバー |
| `tree(path)` | 型の付いた構文木。検査プラグインと同じもの | 調べる道具、変換の道具 |
| `emit("cpp" \| "hir" \| "mir")` | 中の形を文で出す。**中身は約束しない** | 調べる道具、外の後段 |

- **ソースの間違いは例外にしない。** `diagnostics` に入れて返す。例外は、ファイルがない、コンパイラが壊れた、など。
- CPython からも、Snakehead で作ったプログラムからも使える。どちらも、その機械に `snakehead` があることが要る。
- **人から送られたファイルを `check` しても、何も動かない。** プロジェクトファイルは TOML なので、読んでもコードは動かない。中で名指しされた検査プラグインはコードなので、`Session` に許すと書いたときだけ動かす ([plugins.md](plugins.md) 3 節と同じ考え方)。
- 一つの `Session` は一つのスレッドから使う。並べたいときは `Session` を増やす。
- `snakehead server` がプロセスの側になる。言語サーバー (LSP) はこの上の薄い層として作れる。

## 4. MIR の API

[kernel.md](kernel.md) 6 節の「MIR から使う」の入口で、`backend.md` の B3 を前に進めるもの。

```python
from snakehead import mir

m = mir.parse(text)                                # または Builder で組み立てる
m.verify()
m.write("opencl")                                  # "ispc"、"cuda"、"glsl"、"c"
```

- Snakehead のフロントエンドは要らない。C や Luau のような、ほかの言語のコンパイラが使う。
- **C の API** は同じものを関数と番号で出す。Rust や Go から使える。コンパイラを共有ライブラリにできてから。
- `backend.md` の方針どおり、MIR の文の形は 1.0 から互換を約束する。その前は版の番号だけ。

## 5. 実行中に kernel を作る

```python
program = gpu.compile(mir_text)                    # OpenCL C を作り、ドライバーに渡す
program.run("blur", (h, w), source, target)
```

- 数式を受け取って計算するような道具、ノード式の編集ツール、ほかの言語の JIT のため。
- **要るのは MIR の読み手と検証と書き出しだけ**で、フロントエンドも clang も要らない。製品に入れられる大きさに収まる見込み (測っていない)。「製品にコンパイラを入れない」という決定の例外になるので、`[build]` に `kernels-at-run-time = true` と書いたときだけ入れる。
- CPU では、MIR を普通のループとして動かす。速さが要るなら、機械に clang か ispc があるときだけ使う。
- 受け取った MIR は必ず検証する。番号の範囲の検査は外せない。**それでも、終わらないループや、装置を使い尽くすことは防げない。** 知らない人の kernel を動かす安全な箱ではない。

## 6. 段階

| | すること | 行 (推測) | 待つもの |
|---|---|---|---|
| **A1** | `snakehead server`、診断を構造で返す、`Session.check` と `build` | 700 から 1,200 | なし。0.5 の置き換えの後にすれば一度で済む |
| **A2** | `type_at`、`definition_of`、言語サーバー | 800 から 1,500 | A1 |
| **A3** | `snakehead.mir` (Python) | 300 から 600 | [kernel.md](kernel.md) の段階 1a |
| **A4** | 実行中の kernel | 300 から 600 | 同じ文書の段階 3 |
| **A5** | 中身を直接の呼び出しに替える | 200 から 400 | コンパイラが Python になること |
| **A6** | C の API | 600 から 1,200 | A3 と、共有ライブラリにできること |

## 7. 決めること

| | 問い | 選択肢 | 推奨 |
|---|---|---|---|
| **1** | 誰のための API か。最初に作る順を決める | (a) 編集ツールとビルドの道具 (A1、A2)、(b) kernel と MIR を使う人 (A3、A4)、(c) ほかの言語から (A6) | **(a) と (b) を別々に進める。** 互いに待たない。一つなら (a) の A1。使う人がいちばん多い |
| **2** | 最初は別プロセスか | (a) はい、(b) コンパイラが Python になるのを待つ | **(a)**。API の形は同じで、後から替えられる |
| **3** | 製品の中で使えるか | (a) kernel だけ、書いたときに、(b) 全部、(c) 使えない | **(a)** |
| **4** | 互換の約束 | (a) 1.0 までは変わってよい。版の番号を付ける、(b) 最初から約束 | **(a)**。[dialects-plan.md](dialects-plan.md) の H1 と同じ |
| **5** | 版 | (a) A1 を 0.7 か後、ほかは kernel と一緒、(b) 0.6 | **(a)**。0.6 は一杯。版の計画 (`claude/05-language-modes`) の担当と合わせてから決める |

## 8. 確かめていないこと

- OCaml 版のコンパイラを起動したまま使い続けて、メモリや状態が残らないか。REPL は起動したまま動いているが、`check` と `build` では試していない。
- 診断が、中で位置とタグを構造で持っているか、文にしてから持っているか。コードを読んでいない。
- MIR の部品だけを製品に入れたときの大きさ。
