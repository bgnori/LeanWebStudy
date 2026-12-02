# LeanからDuckDBを使うクエリビルダーの初期仕様

[方針](./duckdb-query-builder.md) / [実装準備レビュー](./duckdb-query-builder-review.md)

## 位置付けと範囲

これは新方式の**初期仕様**であり、全て実装済みという意味ではない。Leanで型付きの分析を組み立て、DuckDBに実行させ、入力と結果を実行時に照合する。Ibisは遅延評価と表操作の参考、Kyselyは型付き列参照の参考とし、どちらの記法やAPIもそのまま再現しない。

初期対象は、単一のローカルParquetファイルを読む、読み取り専用の分析である。スキーマ宣言、列選択、filter、単一キーのgroupBy、count・sum、sort、limitと結果取得を対象とする。既存の売上分析を表せることを最初の受入例とする。これに加え、JOINを必要とする利用例のため、２入力の単一キーによる内部結合を実証する。外部結合、複数ファイルをまとめて一つの表として読む操作、書込、動的スキーマ、任意SQL、ストリーミングは対象外とする。

画面や既存APIの置換・追加、旧POSTの扱いはこの仕様では決めない。旧Dataset・分析サンプルの契約を新方式の互換性要件とはしない。既存コードと画面の挙動は、実装変更されるまでは変わらない。

## 現在の実証

[QueryBuilder.lean](https://github.com/bgnori/duckdb-typed-query/blob/main/DuckDBTypedQuery/QueryBuilder.lean)と[Sales.lean](https://github.com/bgnori/duckdb-typed-query/blob/main/DuckDBTypedQuery/QueryBuilder/Sales.lean)は独立リポジトリに切り出され、このアプリからはLake依存として利用する。`Sales.topCities file`は、スキーマに属する列の証拠を使い、filter・都市別count/sum・sort・limitを組み立てる。`execute connection`は入力の論理スキーマ、結果の列情報と各値を照合し、スキーマに対応した型付き`Row`配列を返す。NULLは型付き`Cell.null`で表す。下の擬似コードのrecord風のクエリ構文や、結果のrecordへの自動変換を実装したものではない。

`col amount`は、宣言済みの`Field`を使って、文脈から得られるスキーマ内の列を参照する。名前だけでなく型とNULL可否も一致する必要がある。実際の売上クエリでは、位置や列名文字列を重ねて書かずに次のように書ける。

```lean
let filtered := input.filterInt32Ge (col amount) 1000
let grouped : Query Output :=
  (filtered.groupBy (col city)).aggregate [
    countRows.as orders,
    (sum (col amount)).castInt64.as revenue]
let ordered := grouped.orderBy [SortKey.descColumn (col revenue), SortKey.ascColumn (col city)]
```

列とスキーマがLeanの型検査時に計算できる場合、存在しない列や名前が同じでも型・NULL可否が異なる列は拒否される。名前は大文字・小文字を区別し、select後は別名を持つ`Field`を参照する。スキーマ内での列の並び替えに依存しない。`Column.named "amount"`による名前からの参照や`SortKey.asc`・`SortKey.desc`も引き続き使えるが、動的な文字列名をそのまま型安全な参照にするAPIではない。空名や重複名は従来どおり実行前に検査し、実ファイル・結果の照合も引き続き必要である。

`aggregate`には`countRows`と`sum`のcastをそれぞれ任意の順序・個数で指定でき、出力はキーの後に指定順で並ぶ。集計項目が空ならキーだけのグループを返す。`as`には結果の型とNULL可否が一致する`Field`を渡す。キーの名前を変更する場合は`aggregateAs "newName" [...]`を使う。互換用の`groupSum`も残している。

`Sales.citiesByMinimumRevenue file 5000`は、入力をfilterせずに都市別の件数と売上合計を計算し、合計が5000以上の都市名と売上合計だけを返す。集計後の絞り込みと選択は次のように書く。

```lean
let grouped : Query Output :=
  (input.groupBy (col city)).aggregate [
    countRows.as orders,
    (sum (col amount)).castInt64.as revenue]
let filtered := grouped.filterInt64Ge (col revenue) 5000
filtered.selectColumns [keep (col city), keep (col revenue)]
```

`filterInt64Ge`はnullable・非nullableの`BIGINT`列を比較し、NULLはSQLの比較に従って除外されるが、結果スキーマのNULL可否は変更しない。比較値は符号付き64ビットの範囲外なら実行前にエラーとなる。`selectColumns`は指定した列の名前・型・NULL可否と順序を維持する。空の選択や重複名は実行前に拒否する。別名を付ける場合は従来の`Projection`を使う。このサンプルはソートしないため、結果の行順は保証しない。

`Sales.salesInCity file "A" 1000`は、都市が`"A"`かつ金額が1000以上の行を返す。型付き条件式を次のように合成する。

```lean
input.filter ((Predicate.stringEq (col city) "A").and
  (Predicate.int32Ge (col amount) 1000))
```

`Predicate.stringEq`・`Predicate.int64Eq`はそれぞれ`VARCHAR`・`BIGINT`の等値比較、`Predicate.int32Ge`・`Predicate.int64Ge`は各整数型の`>=`を表し、`and`で入れ子にできる。型や現在のスキーマに合わない列・値は型検査時に拒否される。比較値はパラメーターとして渡し、整数の範囲外は実行前に拒否する。DuckDBのSQL三値論理に従ってANDを評価し、真となる行のみを残す。比較やANDがNULLを含んでも、filter前に入力全体のNULLを拒否したり、結果スキーマのNULL可否を絞り込んだりしない。

### 検索したレコードをLeanで処理する実証

[TextRecords.lean](https://github.com/bgnori/duckdb-typed-query/blob/main/DuckDBTypedQuery/QueryBuilder/TextRecords.lean)は、`record_id : BIGINT`で複数のテキスト行を検索し、結果をLeanの構造体に変換してから処理する例である。`record_id`は一意とは限らない関連キーとして扱う。

再現用データは、空の一時ディレクトリでDuckDBから次のSQLを実行すると作れる。`COPY`先には既存ファイルを指定しないこと。

```sql
COPY (SELECT * FROM (VALUES
  (9007199254740993::BIGINT, 'abc'),
  (9007199254740993::BIGINT, '東京'),
  (9007199254740993::BIGINT, NULL::VARCHAR),
  (9007199254740992::BIGINT, 'other'),
  (NULL::BIGINT, 'unmatched')
) AS texts(record_id, text)) TO 'text-records.parquet' (FORMAT PARQUET);
```

```lean
import DuckDBTypedQuery.QueryBuilder.TextRecords
open LeanWebStudy.QueryBuilder

def runTextExample (connection : LeanWebStudy.ParquetFFI.Connection) :
    IO TextRecords.Summary := do
  let records ← TextRecords.fetch connection "text-records.parquet" 9007199254740993
  pure (TextRecords.summarize records)
```

`fetch`はDuckDBで等値検索した後、型付き`Row`配列を`TextRecord`配列に`map`する。`summarize`は通常のLeanの`foldl`で行数、NULLテキスト数、NULL以外のテキストの長さの合計を計算する。上の例の結果はそれぞれ3、1、5である。長さは処理例であり、取得後のレコードには別のLean処理も適用できる。該当０件なら空配列と全項目０の結果になる。NULLの`record_id`は等値比較に一致しない。結果の行順は保証しない。

検索だけがDuckDBで実行され、Leanの任意の関数はSQLに変換されない。現在は結果を全件配列に保持するため、大量の一致行に対するストリーミングやメモリー上限は保証しない。検索値は符号付き64ビット範囲内でなければエラーになり、ファイル・スキーマ・結果のエラーも呼出側に伝わる。

### JOINの実証

`Sales.salesWithRegion salesFile citiesFile`は、売上`[city, amount]`と都市マスタ`[city, region]`の２つのParquetを`city`で内部結合する。

```lean
sales.innerJoin cities (col city) (col city) [
  JoinColumn.keepLeft (col city),
  JoinColumn.keepLeft (col amount),
  JoinColumn.keepRight (col region)]
```

両方の`city`はそれぞれの入力スキーマ上で参照する。結合キーのDuckDB型は一致する必要があり、NULL可否が異なるキーは使用できる。`=`による結合のためNULL同士は一致せず、キーの重複は対応する行の組み合わせを返す。結合後のNULL可否は入力から絞り込まない。

出力列はJOIN時に左右を指定して選ぶ。両方の同名列が必要なら`.left (col city) "sales_city"`・`.right (col city) "master_city"`のように別名を付ける。空の選択と重複・空の出力名は実行前に拒否する。結合後のfilter・groupByや、別の入力との内部結合も可能である。各入力の宣言スキーマをそれぞれ実行前に照合し、どのファイルで失敗したかをエラーに含める。

再現用データは、空の一時ディレクトリでDuckDBから次のSQLを実行すると作れる。`COPY`先には既存ファイルを指定しないこと。

```sql
COPY (SELECT * FROM (VALUES
  ('A', 1000::INTEGER), ('A', 1500::INTEGER),
  ('B', 2000::INTEGER), (NULL::VARCHAR, 999::INTEGER)
) AS sales(city, amount)) TO 'sales-join.parquet' (FORMAT PARQUET);

COPY (SELECT * FROM (VALUES
  ('A', 'East'), ('A', 'West'), (NULL::VARCHAR, 'Unknown')
) AS cities(city, region)) TO 'cities-join.parquet' (FORMAT PARQUET);
```

同じディレクトリから、接続を渡して実行できる。

```lean
import DuckDBTypedQuery.QueryBuilder.Sales
open LeanWebStudy.QueryBuilder

def runJoin (connection : LeanWebStudy.ParquetFFI.Connection) :
    IO (Array (Row Sales.SalesWithRegion)) :=
  (Sales.salesWithRegion "sales-join.parquet" "cities-join.parquet").execute connection
```

結果はAの２つの売上と２つの地域の組み合わせ４行である。BとNULLの都市は一致しない。行順は保証しない。

実証の呼出例は次のとおり。`topCities`は型付き`Row`配列を返す。

```lean
import DuckDBTypedQuery.QueryBuilder.Sales

def runExample (connection : LeanWebStudy.ParquetFFI.Connection)
    (file : System.FilePath) :
    IO (Array (LeanWebStudy.QueryBuilder.Row LeanWebStudy.QueryBuilder.Sales.Output)) :=
  (LeanWebStudy.QueryBuilder.Sales.topCities file).execute connection
```

`Sales.fetchCitiesByMinimumRevenue connection file 5000`は実行結果を`CityRevenue`構造体の配列に変換する。呼出側では`entry.city : Option String`と`entry.revenue : Option Int`として扱える。filterでNULLの売上は除外されるが、静的なNULL可否は絞り込まないため`revenue`は`Option`のままである。エラーはそのまま呼出側へ伝わる。

`CityRevenue.ofRow`は、クエリと同じ`col`を使って行の値を取得する。

```lean
{ city := row.get (col Sales.city),
  revenue := row.get (col Sales.revenue) }
```

`row.get`は型付き`Column`が指す値を返す。nullable列は`Option`、非nullable列は値そのもので、整数は`INTEGER`・`BIGINT`ともにLeanの`Int`となる。値の型・NULL可否と名前が宣言に一致しない列や、選択後に存在しない列は、スキーマが型検査時に計算できれば拒否される。列の並び替え後も同じ参照が使える。別名を付けた場合は別名の`Field`を使う。`row.getCell`では元の型付き`Cell`を取得できる。

構造体への変換自体は明示的に書く必要がある。また、Leanの型クラス推論が`row.get`の戻り型を自動で展開できず、比較などでは`let value : Option String := row.get (col Sales.city)`のような型注釈が必要な場合がある。

[テスト](../../LeanWebStudyTests.lean)は、名前・型の違う列参照とselect後の旧名の拒否、列順変更、集計の選択と順序、条件式の合成、内部結合と各入力の照合、集計後のfilter・select、名前による結果値の取得と構造体への変換、NULL、空結果、型幅の不一致、余分な列、引用符を含むパス・識別子、結果照合を検証する。既存画面はこの実証を使用しない。

この実証が実装するfilterは`VARCHAR`・`BIGINT`列の等値比較、`INTEGER`・`BIGINT`列の`>=`とそれらのANDに限る。集計対象は単一キーと`countRows`・nullableな`INTEGER`列の`sum`に限り、`sum`は`BIGINT`へのcastが必須である。他の集計・比較演算やrecord風の構文は未実装である。スキーマと出力名の空・重複等は実行前に検査し、Leanの型検査だけで全てを保証するものではない。結果は全件配列に保持する。以下の仕様全体が完成したことを意味しない。

## 利用イメージ

以下は**Lean風の擬似コード**で、構文・名前・型推論の実装方法は確定していない。`schema`、列参照、record風の選択は、必要な操作と型の流れを示している。

```lean
schema Sales where
  city   : nullable string
  amount : nullable int32

def sales := Query.readParquet Sales "data/sales-analysis.parquet"

def expensiveSales :=
  sales
    |>.filter (fun s => s.amount >= 1000)
    |>.select (fun s => {
      city := s.city
      amount := s.amount
    })
    |>.limit 100

def topCities :=
  sales
    |>.filter (fun s => s.amount >= 1000)
    |>.groupBy (fun s => s.city)
    |>.select (fun group => {
      city := group.key
      orders := group.countRows
      revenue := group.sum (fun s => s.amount) |>.castInt64
    })
    |>.orderBy (fun row => [
      desc row.revenue,
      asc row.city
    ])
    |>.limit 10

def runAnalysis (connection : Connection) := do
  let rows ← topCities.execute connection
  return rows
```

`topCities`の結果は順に `city : Option String`、`orders : Int`、`revenue : Option Int` を持つ行の配列を想定する。`orders`と`revenue`はそれぞれDuckDBの符号付き64ビット型に対応し、Leanの`Int`への変換時に型・範囲を検査する。`sum`は入力が全てNULLのグループでも使えるため、その結果は保守的にnullableとする。この具体例ではfilterを通過した行のamountはNULLではないが、初期仕様ではfilterによる型の絞り込みは行わない。

この例と等価な分析SQLの形は次のとおり。実際の生成SQLの文字列・入れ子の形は限定しない。

```sql
SELECT city, count(*) AS orders, CAST(sum(amount) AS BIGINT) AS revenue
FROM read_parquet('data/sales-analysis.parquet')
WHERE amount >= 1000
GROUP BY city
ORDER BY revenue DESC NULLS LAST, city ASC NULLS LAST
LIMIT 10
```

`sum(INTEGER)`はDuckDB 1.4では`HUGEINT`、`count(*)`は`BIGINT`となる。上の明示的なcastで`BIGINT`へ収まらない場合はDuckDBのエラーとし、切り詰めない。castなしの`HUGEINT`をLeanの結果として取得することは初期対象外である。

## クエリの型と操作

### 型の境界

- スキーマとクエリは値を読み込まない**遅延した表現**であり、`execute`で分析を実行する。SQLのコンパイルやスキーマ取得がいつ行われるかという内部実装は限定しない。
- 静的に宣言したスキーマ上の列のみを参照する。存在しない列、文字列と整数の比較、選択後に存在しない列の参照などはLeanの型検査時に拒否する。選択・別名・集計に応じた結果の列と型を追跡する。
- 型検査済みAPIから任意のSQL文字列を式として挿入する入口は初期対象外とする。外部データが宣言と一致することやDuckDBの結果が正しいことは、Leanの型検査だけでは保証しない。
- 宣言する入力型は最初はnullableな`BOOLEAN`、`INTEGER`、`BIGINT`、`VARCHAR`のみとする。非nullableな入力宣言、他の型、暗黙の入力型変換は対象外。NULL可否を絞り込む静的推論も行わない。
- 結果型は対応する非NULL値をLeanの`Bool`・`Int`・`String`、nullable値を`Option`として表す。`INTEGER`・`BIGINT`は幅をクエリの型情報で区別し、返す値の範囲も照合する。`count(*)`は非nullable `BIGINT`、`sum(INTEGER)`はnullable `HUGEINT`、その`BIGINT`へのcastはnullable `BIGINT`とする。

### 操作の意味

各段階は直前の結果に適用する。例えば`limit`後の`groupBy`は、groupBy後の`limit`とは異なる。生成時に必要なサブクエリを用い、DuckDBの最適化に処理を委ねつつ、この論理的な意味を保つ。

| 操作 | 初期仕様 |
|---|---|
| `select` | 現在の表の列を選択し、出力名を付ける。集計後はキーと集計式を選択できる。出力名は空・重複不可。 |
| `filter` | 同型の整数・文字列・真偽値の等値比較、および同型の整数・文字列の順序比較を使用できる。条件はSQLの三値論理に従い、trueの行のみ残す。nullable列も比較可能。 |
| `groupBy` | 1列をキーとする。NULLは一つのグループになる。キーと`countRows`・`sum`を選択できる。 |
| `countRows` | `count(*)`に対応し、NULLを含む行も数える。 |
| `sum` | 初期版は`INTEGER`列を対象とし、NULLを無視する。全値がNULLのグループはNULL。DuckDBの`HUGEINT`の合計を得る。 |
| `castInt64` | `sum`結果をDuckDBの`BIGINT`に明示的にcastする。NULLはNULL、範囲外はエラー。 |
| `orderBy` | 選択後の列を複数指定し、各列の昇順・降順とNULL末尾を明示する。文字列はDuckDBのバイナリUTF-8順とする。 |
| `limit` | 非負の件数を上限とする。`limit 0`は空結果。ソートしていない行順、またソートキーが全て等しい行同士の順序は保証しない。 |

入力の全行に対するfilter前のNULL拒否は行わない。必要に応じた非NULL検査・NULL除外の専用操作は初期対象外であり、この仕様から追加の検査を暗黙に導入しない。

## 実行時照合とエラー

1. **入力:** DuckDBがParquet読込時に見せる論理スキーマを、宣言された全列について照合する。列名は完全一致、型は宣言されたDuckDB型と完全一致とし、不足・不一致はエラー。列順は問わず、宣言外の列は対応外型を含めて許容し、Leanに取得しない。DuckDBが提示する名前が曖昧で安全に参照できない場合もエラーとする。物理Parquetの元の型・元の列名まで確認したという保証ではない。
2. **NULL:** 入力宣言はnullableのみなので、入力のNULL有無を全行走査して確認しない。DuckDBの結果メタデータでNULL可否を判定できない場合も、nullableな結果は各値を`Option`に変換する。非nullableな結果にNULLが現れたらエラー。空結果の値検査から入力の非NULL制約は推論しない。
3. **結果:** 0行でも列数・列名・順序・DuckDB型を期待する結果スキーマと照合し、各値のNULLと整数範囲を確認する。型情報を取得できない・型が違う・変換できない場合はエラー。正常な0行は空配列として返す。
4. **失敗:** ファイル・入力スキーマ・DuckDBの準備／実行・結果スキーマ・値変換の失敗を区別できるエラーとして返す。失敗を空配列や既定値に変換せず、部分結果も返さない。具体的なLeanのエラー型や画面での表示は実装時に決める。

スキーマ照合と分析を別々に行う場合を含め、**呼出側が実行中の各入力ファイルを変更しないことを前提とする**。外部ファイルの同一スナップショット確保・変更検出は初期対象外であり、前提に違反した場合の結果は保証しない。複数回読込をトランザクションだけで固定できるとは仮定しない。

値はパラメーターとして渡し、列名・別名は識別子として適切に引用する。パスもパラメーターとして渡せる場所ではバインドし、そうでなければSQLリテラルとして安全に扱う。NULを含むSQL・識別子・パスは拒否する。値と識別子を同じ引用規則で扱わない。

## 受入例

次は新方式の期待値であり、現行の3方式が既に満たすという主張ではない。

| 入力・操作 | 期待結果 |
|---|---|
| `(A, 1000), (A, 1500), (B, NULL), (NULL, 2000), (C, 999)` に上記`topCities` | `(A, 2, 2500), (NULL, 1, 2000)`。`B`と`C`はfilterで除外。 |
| 空の入力、またはfilterで全行除外 | 型・列名が正しい空配列。 |
| 同じ都市でamountが全てNULLのグループを、filterなしでsum | sumはNULL。countRowsはNULL行も数える。 |
| `INTEGER`の合計を`BIGINT`へcastして範囲外 | エラー。成功値や部分結果を返さない。 |
| 未知の列参照、文字列と整数の比較、選択後に消えた列の参照 | Leanの型検査時に拒否。 |
| 必須列欠落・型幅違い | 入力照合エラー。 |
| 列順変更、未使用の対応外型の列追加 | 宣言された列が一致すれば成功。 |
| 0行の結果でも列名・型が期待と異なる | 結果照合エラー。 |
| 引用符を含むパス・列名・文字列値 | それぞれ正しく扱い、値をSQLの構文として解釈しない。 |

NULLを含むキーの順序、同順位の第2キー、`limit 0`、SQLエラー、ファイル読込エラーもテストする。DuckDBの結果との比較には固定された入力・期待値を使い、旧Dataset版との一致を合格条件にしない。

## 実装前に残る判断

- 上の型保証をLeanで実現する最終的なAPI・構文、および実証で未対応の比較・集計。
- Web画面・既存APIへの適用対象、移行時の表示・テスト更新。
- 型付きFFIの再利用・拡張方法。実証は既存FFIを使い、SQLで`HUGEINT`の合計を`BIGINT`にcastする。現行のFFIは`HUGEINT`をLeanに取得できず、結果を全件配列に保持する。
- 入力規模・結果件数の上限、メモリー・I/O・時間の目標、同時実行とキャンセル。初期版の結果は全件配列として返すが、無制限の資源使用を安全と保証するものではない。
- 将来の非nullable入力、動的スキーマ、複数ファイルを一つの表として読む場合や外部ファイル変更を許す場合の照合・一貫性。
