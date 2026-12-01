# Leanでtech.ml.dataset相当を実装する案

[アプリStudy](./README.md) / [Parquetの利用方式](./parquet.md)

## 目的と前提

Clojureの[tech.ml.dataset (TMD)](https://github.com/techascent/tech.ml.dataset)は、
表形式データを列指向で扱い、読み込み、変換、絞り込み、集計などを行うライブラリーである。
ParquetはTMDが扱う複数の入出力形式の一つで、Parquet向けのAPIは
[`tech.v3.libs.parquet`](https://techascent.github.io/tech.ml.dataset/tech.v3.libs.parquet.html)
として提供される。Leanで同種の機能を作る場合、Parquetの読み書きだけでなく、
メモリー上のDataset表現とデータ操作の範囲を決める必要がある。

MapleSQLはSQL文を組み立てるライブラリーであり、表データのメモリー表現や
DataFrame操作を提供するものではない。したがって、MapleSQLを拡張するより、
Dataset APIとParquetバックエンドを分離して設計するのが自然である。

このリポジトリにはDuckDB CLI版とC API版のParquetサンプルがある。
[ParquetFFI.lean](../../LeanWebStudy/ParquetFFI.lean) はDuckDBでSQLを実行し、
結果をLeanの行配列へ変換する既存の足場になるが、現状の値型は文字列と整数に限られる。
これ自体をTMD相当の汎用Dataset APIと見なすことはできない。

## 実装案

| 案 | 概要 | メリット | デメリット・リスク |
|---|---|---|---|
| **A. LeanのDataset API + DuckDBバックエンド（推奨）** | Leanに列名・型・NULL情報・列データを表すDataset型と、`select`・`filter`・`groupBy`などの用途を絞ったAPIを作る。Parquetの読み書きや大きな集計はDuckDBへ委譲する。 | 現在のDuckDB C API資産を再利用でき、Parquetの仕様や圧縮形式を自前で実装しない。Lean利用側に型付きAPIを提供し、後からバックエンドを置き換えられる。必要な機能から始められる。 | DuckDBのネイティブライブラリーが実行環境に必要。DuckDB結果をLeanの列へコピーする場合はメモリー使用量が増える。TMD全機能の互換実装ではなく、SQLとDataset操作の意味・遅延評価等の差を設計する必要がある。 |
| **B. Leanで列指向DatasetとParquetを一から実装** | Leanの列データ構造、変換演算、Parquetのメタデータ・ページ・エンコード・圧縮を実装する。 | Leanのみで完結できればランタイム依存を抑えられる。型、API、証明可能性を全面的に制御でき、Parquet仕様を学ぶ題材にもなる。 | Parquetは単純な行配列のシリアライズではない。NULL、論理型、ネスト、ページ分割、辞書・ビットパック等のエンコード、圧縮、スキーマ進化、異なる実装との互換性まで検証が必要。性能・ストリーミング・仕様追随も自前で担う。 |
| **C. Apache Arrow / ParquetのネイティブAPIをFFI** | LeanのDataset APIからArrowの列データ形式とParquet C++ライブラリーを呼ぶ。Arrow C Data Interfaceを使う場合も、Parquetファイルの読み書きには対応する実装ライブラリーが別途必要。 | 列指向のメモリー表現や型付きデータを活用できる。DuckDBを使わずにParquetに特化した処理を構成でき、対応範囲を選びやすい。 | C++のビルド・リンク・オブジェクト寿命管理とLeanへの型変換が必要。ゼロコピーを実現するにはメモリー所有権やバッファー寿命の設計も必要。DuckDBを外す利点が要件として明確でなければ、既存FFIより複雑さが増える。 |
| **D. Clojureのtech.ml.datasetを別プロセスで利用** | Leanから常駐Clojure/JVMプロセスへデータ処理を依頼し、JSON等のプロトコルで要求・結果を交換する。 | TMDのAPIや既存実装を直接利用でき、Clojure側のデータ処理機能との距離が最も近い。Parquetの対応データ型やストリーム書き出し等を再実装しなくてよい。 | LeanアプリにJVM・Clojure・依存JARを追加する。プロセス管理、プロトコル、障害処理、データ複製が必要で、Leanライブラリーとして自然に使えるAPIにはならない。TMDがJVM上で動くため、単純なC FFI呼び出しとして扱う案ではない。 |
| **E. 既存Lean実装を評価して採用・拡張** | [arrow-lean](https://github.com/mocusez/arrow-lean)等を候補に、現在のParquet対応範囲・相互運用性・保守状態を調べる。 | 既存コードが要件を満たせば、独自実装の初期コストを減らせる。Leanネイティブのデータ表現に近い可能性がある。 | 名前やサンプルだけでTMD相当の機能・本番利用可能性を判断できない。対象データ型、NULL、圧縮、ストリーミング、外部実装との往復試験と、プロジェクトの更新状況を採用前に確認する必要がある。 |

## 概算コスト

以下は、Parquetを扱うLean/Cの既存サンプルを理解している1人が作業する場合の
**エンジニア週**の目安である。仕様調査、実装、テストは含むが、長期保守、性能チューニング、
幅広い本番運用要件、TMD API互換性の保証は含まない。対象型・ファイルサイズ・互換性要件で
大きく変わるため、確定見積もりではなく方式選定用の幅として扱う。

| 案 | 最小の実証・調査 | 利用可能な最初の範囲 | 概算の主な要因 |
|---|---:|---:|---|
| **A. Lean API + DuckDB** | 1–2週 | 2–4週 | 型とNULLの契約、列選択・フィルター・集計の最小API、DuckDB結果の型変換、Parquetの読み書きと相互運用テスト。現状の`Value`を汎用スキーマへ拡張する範囲で変動する。 |
| **B. 全面独自実装** | 2–4週（固定スキーマ・単純型の読み書き実験） | 6–12週以上（限定的な相互運用を目指す場合） | フッター・スキーマ、ページ読み書き、エンコード、圧縮、NULLと型の扱い、適合性テスト。実用的なParquet全般の実装はこの幅を超え、複数人月以上になり得る。 |
| **C. Arrow / Parquet FFI** | 1–3週 | 3–6週 | ネイティブ依存のビルド・配布、C/C++境界、所有権管理、Lean型変換、読み書きテスト。 |
| **D. Clojure/JVMブリッジ** | 1–2週 | 3–6週 | 常駐プロセスとプロトコル、JVM/Clojure配布、型変換、障害・再起動処理。交換データ量や双方向ストリーム要件で増える。 |
| **E. 既存Lean実装の評価** | 1–2週 | 追加実装は評価後に見積もり | サポート機能・ライセンス・更新状況の確認、既知ファイルとの読書き・外部ライブラリーとの往復テスト。 |

「限定的な相互運用」は、たとえば整数・浮動小数・文字列・NULLのフラットな表を、
既存ツールで作ったParquetファイルから読み、書き戻したファイルも既存ツールで読めることを指す。
日付時刻、Decimal、辞書エンコード、圧縮、ネスト構造等を加えるほど、独自実装とFFIの
見積もりは上がる。TMDの全API・全データ型との互換性を求める場合は、いずれの最初の範囲にも含まれない。

## 推奨する進め方

まず **A. Lean API + DuckDB** で、TMDと同じ「列単位で扱う」利用感を持つ小さなAPIを作る。
最初からTMDのAPIを模倣せず、サンプルで必要な機能に絞る。

1. **Datasetの契約を決める。** 列名・列順・型・NULL・行数を表すスキーマとデータを定義する。
   列長の不一致や型変換失敗を暗黙に埋めず、エラーとして返す。
2. **小さな操作集合を実装する。** Parquetからの読み込み、列選択、条件フィルター、グループ集計、
   Parquetへの書き出しを例にする。APIはSQL文字列やDuckDBの生の結果型を外へ漏らさない。
3. **データ量の境界を明示する。** 小規模サンプルはLeanの配列へ読み込んでよいが、
   大きなファイルでは全件コピーが制約になる。必要になったらバッチ／ストリームAPIや
   DuckDB内での射影・フィルター・集計を追加し、実測で判断する。
4. **外部実装との往復テストを行う。** DuckDBで作成・読込したファイルを他のParquet実装でも確認し、
   型・NULL・列順・空表・エラーケースを検証する。対応範囲はテスト済みのものとして明記する。
5. **バックエンド差し替えの必要性を再評価する。** DuckDB依存をなくす要件、ゼロコピー要件、
   特定の列形式への低レベル制御が具体化した場合に、Arrow FFIまたはLeanネイティブ実装を比較する。

初期APIの概念例:

```text
Dataset.readParquet : FilePath → IO Dataset
Dataset.select      : Dataset → Array ColumnName → Except Error Dataset
Dataset.filter      : Dataset → ColumnName → Predicate → Except Error Dataset
Dataset.groupBy     : Dataset → Array ColumnName → Array Aggregate → IO Dataset
Dataset.writeParquet: Dataset → FilePath → IO Unit
```

この例は固定したAPI仕様ではない。純粋なメモリー変換と、I/OまたはDuckDB実行を伴う操作を
実際の評価コストに合わせて分ける。SQLが最適な処理を隠れて実行する場合には、それをAPI契約に明記する。

## 判断

このリポジトリの現状ではDuckDB C APIがすでにParquetを読み書きできるため、
LeanでParquet仕様全体を再実装するより、Lean側に限定した型付きDataset APIを設け、
I/Oと大規模処理はDuckDBへ委譲する方が費用対効果が高い。TMDそのものをLeanへ移植するのではなく、
必要な表操作の範囲と型の契約を明確にする。

純Lean完結が必須なら、まず既存Lean実装を評価し、十分なものがない場合でもParquet全仕様の実装を
前提にせず、対象型・圧縮・ネスト等を明記した限定サブセットから始める。Parquet実装方式の比較は
[Parquetの利用方式](./parquet.md)、現在のDuckDB C API実装は
[ParquetFFI.lean](../../LeanWebStudy/ParquetFFI.lean) を参照。

## 参考資料

- [tech.ml.dataset: Getting Started](https://techascent.github.io/tech.ml.dataset/000-getting-started.html) — Datasetの列指向表現、読み書き、フィルター、集計の概観。
- [tech.ml.dataset: Parquet API](https://techascent.github.io/tech.ml.dataset/tech.v3.libs.parquet.html) — Parquet読書きAPIとドキュメント上のサポート型。
- [techascent/tech.parquet](https://github.com/techascent/tech.parquet) — TMD向けParquetバインディングと、バッチ単位の書き出し例。
- [Apache Arrow C Data Interface](https://arrow.apache.org/docs/format/CDataInterface.html) — ArrowデータのC ABI連携仕様。ParquetファイルI/O実装そのものではない。
- [arrow-lean](https://github.com/mocusez/arrow-lean) — LeanでArrow／Parquetに取り組む既存プロジェクト。採用判断前に実装状況を確認する。
