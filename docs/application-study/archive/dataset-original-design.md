# 【アーカイブ】Leanでtech.ml.dataset相当を実装する案

[アプリStudy](../README.md) / [現在のDuckDBクエリ方針](../duckdb-query-builder.md) / [Parquetの利用方式](../parquet.md)

> **過去の設計・検討記録。** 以下の推奨、工程、見積もり、契約は当時のものを残している。
> 現在の方針は[DuckDBクエリビルダーの方針](../duckdb-query-builder.md)を参照する。

範囲1を実装する場合の工程と完了条件は[Dataset汎用コアMVPの作業計画](./dataset-mvp-plan.md)を参照。

## 目的と前提

Clojureの[tech.ml.dataset (TMD)](https://github.com/techascent/tech.ml.dataset)は、
表形式データを列指向で扱い、読み込み、変換、絞り込み、集計などを行うライブラリーである。
ParquetはTMDが扱う複数の入出力形式の一つで、Parquet向けのAPIは
[`tech.v3.libs.parquet`](https://techascent.github.io/tech.ml.dataset/tech.v3.libs.parquet.html)
として提供される。Leanで同種の機能を作る場合、Parquetの読み書きだけでなく、
メモリー上のDataset表現とデータ操作の範囲を決める必要がある。

このリポジトリにはDuckDB CLI版とC API版のParquetサンプルがある。
[ParquetFFI.lean](../../../LeanWebStudy/ParquetFFI.lean) はDuckDBでSQLを実行し、
結果をLeanの行配列へ変換する既存の足場になるが、現状の値型は文字列と整数に限られる。
これ自体をTMD相当の汎用Dataset APIと見なすことはできない。

## 範囲1 MVPの実装

[Dataset.lean](../../../LeanWebStudy/Dataset.lean) は順序付きSchema、Field、Bool/Int32/Int64/Stringの列、
NULL可否、行数を持つDatasetを定義し、構築時に列名・型・範囲・列長・NULL制約を検証する。
列選択・rename・drop、makeNullable・requireNonNull・dropMissing、二値filter、算術派生列、
sort/limit、明示的なNULL方針を持つcount/sum/min/max、列名で整列する行追加を提供する。
整数演算・sumは対象型の各段階でoverflowを検出する。グループキーは非nullable列に限定し、
sortではNULLを方向によらず末尾に置く。

[Dataset/DuckDB.lean](../../../LeanWebStudy/Dataset/DuckDB.lean) と
[native/duckdb.c](https://github.com/bgnori/duckdb-typed-query/blob/main/native/duckdb.c) は、既存ParquetFFI APIを変更せずDataset用の型付きFFIを追加する。
結果名・型・NULL値をLeanへ返し、値の入力はBool/Int32/Int64/String/NULLのバインドを使う。
Parquetの対応型はBOOLEAN、INTEGER、BIGINT、VARCHARに限定し、DATEや浮動小数等は明示的に拒否する。
DuckDB C APIのこの結果経路はParquet列のNULL可否を公開しないため、読込時は全列をnullableとして扱う。
ファイル書戻しは型付き値を別ファイルへ書いてから置換する。全件をLeanへ読み込むため大容量向けではない。

[Dataset/Sales.lean](../../../LeanWebStudy/Dataset/Sales.lean) は売上用の固定列スキーマを宣言し、
汎用Datasetとの境界で列名・型・NULL可否・余分な列を照合する。入力列の順序は名前で対応し、
型付き表から戻すときも元の列順を保持する。現在の
[`/parquet-dataset/`](../../../Pages/parquet-dataset/index.lean) は分析用途を評価するため、
CLI版・C API版と同じ `data/sales-analysis.parquet` を読み、cityとamountの選択・欠損検査、
金額1000以上のfilter、都市別count/sum、合計降順・都市名昇順の上位10件をLean Datasetで処理する。
両列のNULLとInt32 sumのoverflowはエラーとする。旧追加・更新APIは互換性のため残し、
別の `data/sales-dataset.parquet` を使うが、分析画面からは操作しない。
TMD API互換を目標とせず、別実装との相互運用比較もこのMVPでは未実施である。

## 実装後に見えた検討論点

分析サンプルの実装を踏まえ、今後の検討対象を整理する。これは論点と優先順位の**仮置き**であり、
APIや実装方式の変更を決定するものではない。以下の従来の方式比較・MVP契約と区別して、
目的と対象データを確認したうえで見直す。

| 論点 | 定義 | 現時点で見えていること |
|---|---|---|
| **1. 目的・対象用途** | Datasetで何を実現するか。学習・仕様検証、小規模分析、大規模分析など。 | 1件の追加・更新よりも、分析を題材にした方がDatasetの評価に適していた。 |
| **2. 対象データ** | 想定する行数・列数・型・欠損・グループ数など。 | 現在の分析サンプルは小さく、対応型も限定されている。 |
| **3. 操作の意味** | 同じ入力に対して、何を結果とし、何をエラーにするか。 | NULL、型、整数overflow、順序についてLean側の契約がある。SQLやTMDとの一致は別に確認する必要がある。 |
| **4. 安全性の保証** | 不正なスキーマ・値・操作を、いつ、どの程度防げるか。 | コンパイル時の保証と実行時検証は別。`Dataset.create`は検証するが、公開された`Dataset`構造体は直接構築できるため、不変条件は型だけでは守られていない。 |
| **5. 記述のしやすさ** | 利用者が分析の意図を読み書きできるか。 | 分析処理では`let`が操作の段階を表す一方、列名や結果の型は実行時に照合する。 |
| **6. データの取得範囲** | ファイルから、どの列・行・部分を取得するか。 | 現在のDataset版は[全列を読み込んでから列選択](../../../LeanWebStudy/Dataset/DuckDB.lean)する。 |
| **7. 実体化と保持** | データをいつメモリー上の値にし、何を同時に保持し、いつ解放するか。 | 読込時や操作時に中間表が生じる。ファイルサイズと最大メモリー量は同じではない。 |
| **8. 実行資源と規模** | 時間、最大メモリー、I/O、ディスク使用量などをどの範囲で許容するか。 | 大容量向け性能は未評価。[groupBy](../../../LeanWebStudy/Dataset.lean)はグループを線形探索する。 |
| **9. 外部方式との関係** | DuckDBやTMDに何を任せ、どの互換性を求めるか。 | TMDの列指定は列の解析・構築を抑えられるが、物理I/O削減まで同じ意味とは限らない。 |

特に6・7・8は関連するが、同じではない。「必要な列だけを結果に含める」「不要な列を物理的に読まない」
「最大メモリー量を抑える」は、それぞれ別に確認する。TMDの
[Parquet API](https://techascent.github.io/tech.ml.dataset/tech.v3.libs.parquet.html)は読込時の列指定と
row-group単位のDataset列を提供するが、列指定が物理I/Oをどの程度減らすかは別途確認する必要がある。

### 論点の関係

```text
目的・用途 ──→ 対象データ・必要な操作
                    │
                    ├──→ 操作の意味 ──→ 安全性の保証
                    │         │
                    │         └──→ 許される実行方法
                    │
                    └──→ 必要な資源の範囲
                              │
                              └──→ 取得・実体化・保持のあり方

これらを利用者にどう見せるか ──→ APIの記述しやすさ
```

例えば「条件に合う行だけ取得する」ことは取得範囲の話だが、現在の分析は条件に合わない行も含め、
filterの前にcityとamountのNULLを検査する。条件を先に読込側へ移すと、除外された行のNULLを見逃し、
エラーになる入力が成功してしまう可能性がある。取得範囲の変更と操作の意味は切り離して決められない。

また、記述を短くすることと、安全性・資源効率は独立している。短いAPIでも内部で全件を読み込むことはある。

### 優先順位の仮置き

1. **目的・対象データ・必要な操作**: 「十分な安全性」や「扱える規模」を決める前提とする。
2. **操作の意味と必要な資源の範囲**: 両方とも成立条件とする。正しい結果を返しても必要な規模で
   完了しなければ用途を満たさず、速く完了しても意味が変われば比較できない。
3. **保証の置き方とAPI**: 何をコンパイル時に防ぎ、何を実行時に検証し、利用者に何を明示させるかを考える。
4. **具体的な実装方式と測定**: 列指定、バッチ化、DuckDBへの委譲などを、上記の条件を満たすかで比較する。

この順位も確定ではない。特に「学習・仕様検証が主目的」か「一定規模の分析に使うことが主目的」かで、
資源上の要求の厳しさが変わる。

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

「限定的な相互運用」は、たとえば整数・文字列・NULLのフラットな表を、
既存ツールで作ったParquetファイルから読み、書き戻したファイルも既存ツールで読めることを指す。
浮動小数、日付時刻、Decimal、辞書エンコード、圧縮、ネスト構造等を加えるほど、独自実装とFFIの
見積もりは上がる。TMDの全API・全データ型との互換性を求める場合は、いずれの最初の範囲にも含まれない。

## A案でどこまでTMDを参考にするか

TMDはParquet専用ではない。公式の[Getting Started](https://techascent.github.io/tech.ml.dataset/000-getting-started.html)
だけでも、複数形式の入出力、列の選択・フィルター、派生列、グループ化、Datasetの連結・結合、
日時や多様な数値型が紹介されている。TMDの関数を名前ごと移植するのではなく、Lean側で必要な
利用場面を決め、その範囲の**データ型・操作の意味・ファイル相互運用**を参考にするべきである。

特に次の二つは別の目標として扱う。

- **TMD風の利用体験**: Leanらしい型とAPIで、列指向データを扱う共通操作を提供する。
- **TMD互換**: TMDと同じ入力、型変換、欠損値、各操作の細部まで同じ結果を保証する。

前者は段階的に実装できる。後者はClojureの動的な値やTMD固有の欠損・推論規則まで再現する必要があり、
API名を似せるだけでは達成できない。本提案では完全互換を目標にしない。

### サポート範囲の選択肢

| 範囲 | データ型・I/O | 操作 | メリット | トレードオフ・非対象 | 概算 |
|---|---|---|---|---|---:|
| **1. Parquetの汎用コア（最初のMVP）** | 順序付きスキーマと列。Bool、Int32、Int64、Stringを基本型とし、各列のNULL可否を記録する。Parquetのみ。 | Datasetの構築、列選択・名前変更・削除、型付き条件式によるfilter、派生列、group-byのcount/sum/min/max、sort/limit。 | 現在の売上専用処理を越え、別のフラットなParquet表にも使える。ParquetとDuckDBの既存機能を使い、範囲を明確に保てる。 | Floatとmean、join、一般的な行連結、CSV等の他形式、型推論、統計分析ライブラリー、ネスト列は対象外。全件をLeanへ取り込む方式なら大きなデータに不向き。**TMD全般の代替ではなく、Parquet向けの小さな表操作API**である。 | **2–4週** |
| **2. 日常分析のコア（推奨する中期目標）** | 範囲1に加え、Float、Date/Timestamp、Decimalなど実データで必要な型を明示して追加。ParquetとCSVを対象にする。型推論は対象列・失敗時動作を制限して提供する。 | 範囲1に加え、mean、行方向のconcat、inner/left join、明示的な型変換、null-aware集計、表計算向けの基本統計。列選択・条件のParquet読み込み時のpushdownと、バッチ処理を含める。 | TMDの基本的な表操作のうち、実務で頻出する部分をカバーする。Parquet以外からの取り込みや複数表の結合ができ、サンプルから再利用ライブラリーへ進みやすい。 | 対応型・演算子を増やすたびにDuckDBとの型対応、Leanへの変換、overflow・NULL規則、相互運用テストが増える。任意Lean関数を列演算に渡すAPIはDuckDBへpushdownできないため、式DSLに限定する必要がある。 | **合計6–10週程度** |
| **3. TMDの広い機能群を追う** | CSV/TSV/JSON/Arrow等の複数形式、より広い数値・日時・UUID・カテゴリ型、パース失敗や欠損の詳細な扱いを継続的に拡張する。 | 広いjoin・reshape・統計・列変換API、ファイル形式ごとのオプション、ストリーミングや大規模データ処理などを順次追加する。 | 対象を限定した分析アプリ群では、TMDに近い利便性を得られる可能性がある。利用者の具体的な要望を取り込みやすい。 | TMDの機能・仕様変更への追随と、形式・型・操作の組み合わせテストが継続コストになる。Lean APIとClojure APIの意味差も残るため、「TMD互換」と呼べる保証にはならない。全機能の完了条件が曖昧になりやすい。 | **数人月以上。全互換は上限を見積もりにくい** |

概算は1人が既存のDuckDB FFIを利用する場合の目安で、範囲1から範囲2へ進む場合の累計を示す。
Float除外とInt32追加の前の概算であり、スコープ変更後の再見積もりは行っていない。
テストデータ、対象形式、配布要件、DuckDBの型変換範囲によって変わる。範囲3は「TMD全体を移植する」
見積もりではなく、使う機能を継続的に選び取る場合の規模感である。

### 推奨する境界

まず **範囲1をMVPとして実装し、実データの要求が確認できてから範囲2へ拡張する**。
ただし、MVPの時点で次の契約を固定しておく。

- Datasetは列順・列名・型・NULL可否・行数が検査された値とする。動的なスキーマを扱うので、
  すべての列名や列型がコンパイル時に分かるという意味の静的型安全性は約束しない。
- 列データはBool、符号付きInt32、符号付きInt64、Stringから始め、NULLは値の代替値で表さず明示する。
  Int32とInt64は別の型としてParquetと読み書きし、暗黙に型幅を変えない。
  Float、Date/Timestamp、Decimal、Binary、List/Struct等は要件が出た時点で個別に追加する。
  Parquetは物理型だけでなく論理型も考慮して意味上の型を対応付ける。
  FloatやDATEを含む未対応型の列は、暗黙に変換・除外せずエラーとする。
- MVPの演算は小規模データ上でLeanが評価する。比較・論理演算・算術・集約は限定的な式型で表現し、
  任意のLean関数やSQL式pushdownは含めない。将来のpushdownは実データ量を測ってから検討する。
  対応する演算子と型の組合せは[作業計画](./dataset-mvp-plan.md#演算子と型の対応)を参照。
- filterは二値の条件式とし、NULL可列の比較前に欠損行の除外またはNULLがないことの検証を明示する。
  欠損は元データに保持し、暗黙にfalseへ変換しない。詳細は[作業計画](./dataset-mvp-plan.md#比較前の欠損処理)を参照。
- sum・min・maxは集計ごとにNULLを無視するか拒否するかを明示する。行全体の除外とは区別する。
  詳細は[作業計画](./dataset-mvp-plan.md#集計の欠損方針)を参照。
- group-byのキーにはNULL不可列を使い、NULL可列は事前に欠損を処理する。
  詳細は[作業計画](./dataset-mvp-plan.md#group-byのキーと欠損)を参照。
- group-byの出力順とsortの同値行の相対順は保証しない。sortではNULLを昇順・降順とも末尾に置く。
- 売上サンプルに必要な行追加は、列名・型・NULL可否の一致を要求し、列順が異なっても列名で対応付けて
  追加先の列順を保つ。型昇格を伴う一般的なconcatは対象外とする。
- count（全行か非NULL行か）、sumの空入力、整数overflow、型変換失敗の規則を決める。
  SQL、TMD、Leanの暗黙の規則に任せない。meanはFloatとともにMVPの対象外とする。
- 初期の入出力はParquetに限定し、対応する論理型・圧縮・ネストの範囲をテストで定義する。
  CSVやJSONの拡張子自動判別、TMDのparser-fn相当、全形式共通の推論は含めない。
- DuckDBのParquet I/OとLeanのDataset契約・操作を別モジュールに分ける。
  DuckDBの読み書き時の型変換・NULL変換は外部実装との適合テストで契約を守る。

この段階分けなら、範囲1だけでもParquet上の基本的な表操作を再利用できる一方、
TMDの広い機能群を最初から抱え込まずに済む。ライブラリーとして複数の業務データを扱う計画が
確定している場合は、範囲2を初期目標にする選択肢もある。

## 推奨する進め方

範囲1を進める場合は、次の順で実装する。

1. **契約と値型を定義する。** スキーマ検査、NULL、overflow、型変換エラーの規則をテストする。
2. **Parquet I/OをDataset型に接続する。** DuckDBの結果型を検査して変換し、未対応型は失敗として返す。
3. **式型と基本操作を加える。** select/filter/derived column/group-byを実装し、SQL文字列とDuckDB固有の
   行型を公開APIへ漏らさない。
4. **相互運用テストを作る。** 型・NULL・列順・空表・不正入力を確認し、対応範囲のParquetを
   DuckDBとTMD（tech.ml.dataset）等で相互に読み書きして値とスキーマを比較する。
5. **範囲2への要望を測る。** join、CSV、日付等を実際の利用要件に基づいて追加し、各機能の工数を再見積もりする。

初期APIの概念例:

```text
Dataset.readParquet : FilePath → IO Dataset
Dataset.select      : Dataset → Array ColumnName → Except Error Dataset
Dataset.filter      : Dataset → Predicate → Except Error Dataset
Dataset.withColumn  : Dataset → ColumnName → Expr → Except Error Dataset
Dataset.groupBy     : Dataset → Array ColumnName → Array Aggregate → Except Error Dataset
Dataset.writeParquet: Dataset → FilePath → IO Unit
```

この例は固定したAPI仕様ではない。MVPではParquet I/Oだけが外部実行を伴い、表操作は実体化済みDatasetに対する
Leanの計算とする。SQL pushdownや遅延実行はこの範囲に含めない。

## 判断

このリポジトリの現状ではDuckDB C APIがすでにParquetを読み書きできるため、
LeanでParquet仕様全体を再実装するより、Lean側に限定した型付きDataset APIを設け、
I/Oと大規模処理はDuckDBへ委譲する方が費用対効果が高い。TMDそのものをLeanへ移植するのではなく、
必要な表操作の範囲と型の契約を明確にする。

純Lean完結が必須なら、まず既存Lean実装を評価し、十分なものがない場合でもParquet全仕様の実装を
前提にせず、対象型・圧縮・ネスト等を明記した限定サブセットから始める。Parquet実装方式の比較は
[Parquetの利用方式](../parquet.md)、現在のDuckDB C API実装は
[ParquetFFI.lean](../../../LeanWebStudy/ParquetFFI.lean) を参照。

## 参考資料

- [tech.ml.dataset: Getting Started](https://techascent.github.io/tech.ml.dataset/000-getting-started.html) — Datasetの列指向表現、読み書き、フィルター、派生列、group-by、concat、join、型の概観。
- [tech.ml.dataset: Parquet API](https://techascent.github.io/tech.ml.dataset/tech.v3.libs.parquet.html) — Parquet読書きAPIとドキュメント上のサポート型。
- [techascent/tech.parquet](https://github.com/techascent/tech.parquet) — TMD向けParquetバインディングと、バッチ単位の書き出し例。
- [Apache Arrow C Data Interface](https://arrow.apache.org/docs/format/CDataInterface.html) — ArrowデータのC ABI連携仕様。ParquetファイルI/O実装そのものではない。
- [arrow-lean](https://github.com/mocusez/arrow-lean) — LeanでArrow／Parquetに取り組む既存プロジェクト。採用判断前に実装状況を確認する。
