# Dataset汎用コアMVPの作業計画

[アプリStudy](./README.md) / [Dataset実装案](./dataset.md)

## 目的

[範囲1「Parquetの汎用コア」](./dataset.md#サポート範囲の選択肢)を実装し、
新しい売上サンプルを汎用Dataset APIの利用例として追加する。Parquet仕様やTMD全体を実装するのではなく、
既存のDuckDB C APIをファイル入出力に使う小規模データ向けのMVPを完成させる。
あわせて、アプリ側で既知のスキーマをコンパイル時に活用すると、汎用Datasetだけの場合より安全で使いやすくなるかを検証する。

## 対象と前提

- **新しいサンプル名**: `/parquet-dataset/` とする。
  Parquetを扱うDataset APIの例と分かり、既存の`/parquet/`・`/parquet-ffi/`とも区別できる。
- **既存サンプルを保持**: C API版 [`/parquet-ffi/`](../../Pages/parquet-ffi/index.lean) と
  DuckDB CLI版 [`/parquet/`](../../Pages/parquet/index.lean) は変更しない。
  `/parquet-ffi/`は現在の実装をそのまま比較基準として残す。
- **独立したデータファイル**: 新ページは`data/sales-dataset.parquet`を使い、既存ページの
  `data/sales.parquet`を共有・変更しない。初期行は既存サンプルと同じにして、操作結果を比較できるようにする。
- **追加・更新ルート**: `/parquet-dataset/add` と `/parquet-dataset/update` を新設する。
- **対象型**: Bool、符号付きInt64、Float64、String。各列のNULL可否をスキーマで表す。
- **既知スキーマのコンパイル時活用**: 汎用Datasetの実行時スキーマは維持したまま、売上サンプル用の型付きスキーマをLeanコードで定義する。
  Parquet読込後に実行時スキーマを照合して型付き表へ変換し、売上固有の処理で利用する。
  任意スキーマを型レベルで表す汎用エンジンやコード生成はMVPに含めない。
- **Datasetの実行モデル**: Parquet読込時にLeanの列配列へ全件を実体化し、MVPの表操作はLeanで実行する。
  DuckDBはParquetの読書きと型変換に使う。SQL式のpushdown、バッチ／ストリーミング、大容量データの
  性能保証は対象外とする。
- **サンプル移行に必要な範囲追加**: 範囲1では行連結を一般機能に含めないが、売上の追加・更新を
  Dataset経由にするため、同一スキーマの行を末尾へ追加する最小操作を加える。
  型推論・列の自動追加・型昇格を伴う一般的なconcatは実装しない。
- **概算**: LeanとCの既存コードを扱える1人で約5–7エンジニア週。既存のDuckDB導入・ビルド環境が
  使える前提で、リリース運用や大容量データの最適化は含めない。

## フェーズ

| Phase | 作業 | 成果物・完了条件 | 目安 | 依存 |
|---|---|---|---:|---|
| 0. 契約確定 | 型、NULL、列順、行順、filter・集計の意味、非対象を決める。 | 下記の案を比較し、推奨契約と境界値テストをPhase 1の前提として固定する。未決事項を実装中に暗黙決定しない。 | 0.5–1日 | なし |
| 1. Datasetコア | Schema、Field、ColumnData、Datasetと不変条件を定義する。売上用の型付きスキーマと検証付き変換も試作する。 | 列名の一意性、列長一致、型と値の一致、NULL可否を検証する。Bool/Int64/Float64/Stringの列を構築でき、既知スキーマの列をLeanの型で扱える。 | 3–4日 | 0 |
| 2. DuckDB FFIの型拡張 | 新しい型付きFFI入口を追加し、バインド・結果取得を拡張する。 | Bool、Int64、Float64、String、NULLを往復できる。結果列名・型・値のNULL情報をLean側へ返し、スキーマのNULL可否は取得可能か確認する。未対応型は明示的なエラーになる。既存FFIのLean APIとCシンボルは変更しない。 | 4–6日 | 0 |
| 3. Parquetアダプター | 汎用 `readParquet` / `writeParquet` とDataset変換を実装する。 | 対象の列名・列順・型と値を読み書きし、NULL可否は取得できない場合の規則を適用する。既知のNULL可否の往復も検証し、保持できない条件を記録する。書込み時は一時ファイルから置換し、失敗時に元ファイルを壊さない。 | 3–5日 | 1, 2 |
| 4. 表操作 | Dataset構築、列選択・名前変更・削除、NULL可否の明示的変換、欠損の明示的処理、NaN判定、filter、派生列、group-by集計、sort/limit、同一スキーマの行追加を実装する。 | 二値の条件式と欠損処理、型不一致・未知列・NULL・整数overflowを定義したエラー／結果として扱い、純粋なLeanテストで確認する。 | 4–6日 | 1 |
| 5. Datasetサンプル追加 | 新しい`/parquet-dataset/`画面とルートを作り、一覧、都市別集計、追加、更新をDataset API経由にする。売上固有の処理では型付きスキーマも利用する。 | 新ページは専用ファイルだけを更新し、既存2ページは変更されない。更新対象なしのエラー、入力検証、再起動後の永続化を確認する。 | 4–6日 | 3, 4 |
| 6. 統合・相互運用確認 | ビルド、テスト、Parquet往復、3ページ、既知スキーマ変換の確認、対応範囲の記録を行う。 | 全検査が成功し、既存ページが従来どおり動作する。未対応型・NULL規則・大容量制限とスキーマ不一致時の挙動が利用者に分かる。 | 3–5日 | 2–5 |

フェーズは基本的に順番に進める。Phase 1の型モデルとPhase 2のFFI変更は並行着手できるが、
Phase 3のParquet変換は両方の契約が固まるまで開始しない。合計の目安は約21–33営業日であり、
テスト失敗やLean/C境界の修正に備えて5–7週間を計画枠とする。

## Phase 0: 契約案とTMDとの対応

Phase 0ではTMDのAPI名をそのまま移植するのではなく、Lean側の表現・操作・エラーの意味を決める。
選択肢を次の3案に整理する。**推奨はA**。既存計画の「Leanで小規模表を操作し、DuckDBはParquet I/Oに使う」
という境界を維持し、TMDは機能の参考と相互運用テストの相手として扱う。

| 案 | 契約の置き方 | 利点 | トレードオフ |
|---|---|---|---|
| **A. Lean定義の小規模Dataset（推奨）** | スキーマ・NULL・filter・集計・順序をLeanの契約として明記する。DuckDBはParquetの読書きと型変換に限定し、表操作はLeanで行う。 | DuckDBやTMDの暗黙規則に左右されず、純粋なテストで境界を検証できる。現行のPhase 1–5の構成をほぼ変えない。 | TMD/SQLと結果が異なる場合がある。対応差を文書化し、Parquet相互運用テストでファイル上の値と型を確認する必要がある。 |
| **B. DuckDB/SQL意味論** | filterや集計をDuckDBに寄せ、SQLのNULL・集計・変換・実行規則をAPI契約にする。 | Parquetとの統合や式のpushdownが自然で、大きなデータにも拡張しやすい。SQL利用者には予測しやすい。 | 現行の「全件をLeanへ実体化し、操作はLeanで実行」という計画を変更する。APIがDuckDBに結びつき、SQLとLeanの型・エラー差も境界契約になる。TMD互換性も別途必要。 |
| **C. TMD互換サブセット** | 対象バージョンのTMDの値表現・missing値・各操作の結果を調査し、その一部を同じ挙動にする。 | TMD利用者には最も理解しやすく、差分テストで期待値を共有しやすい。 | 「互換」の検証対象が型・NULL・順序・coercionまで広がる。Clojureの動的値とLeanの型付きAPIの差を埋める費用があり、機能名が似ているだけでは互換を保証できない。MVPの範囲と工数を大きくする。 |

### 追加の検証軸: 既知スキーマのコンパイル時活用

これは上記A/B/Cのバックエンド・意味契約の選択とは独立した仮説であり、MVPで検証する。
仮説は、アプリが既知のスキーマをLeanの型として宣言し、汎用Datasetから検証付きで変換できれば、
列名のtypo、列型の取り違え、NULLの扱いをアプリ処理の前に減らせる、というもの。
同時に、汎用DatasetだけのAPIと比べて、実装や利用が過度に複雑にならないかを確認する。

| 方式 | できること | トレードオフ |
|---|---|---|
| **A. 行レコード型** | 各行を固定フィールドの構造体として扱う。既存の売上レコードに近く、実装しやすい。 | 行指向のAPIになりやすく、列指向Datasetの操作を型で扱えるかの検証が弱くなる。 |
| **B. 型付き列スキーマ（推奨）** | 売上の列をLeanのフィールドとして宣言し、各列の値型・nullable性を型に反映する。汎用Datasetからスキーマを照合して変換した後、売上操作で利用する。 | 列の型はコンパイル時に分かるが、Parquet列との対応付け・欠落列・型違い・NULL可否は実行時に照合する必要がある。各列長の一致や値とスキーマの整合性も別途保証する。 |
| **C. 型レベルの汎用スキーマ** | `Dataset Schema`のように任意のスキーマを型パラメーターとして表し、汎用操作にも静的な列情報を伝える。 | 型レベル表現、列選択後の型計算、ファイルからの動的スキーマとの接続が複雑になる。MVPでは過剰な設計リスクがある。 |

MVPでは**Bを一つの売上スキーマで試す**。汎用`Dataset`は実行時スキーマを持つまま残し、
Parquetから読んだ検証済みDatasetを型付き売上表へ変換する境界でスキーマを照合する。
売上の一覧・集計・更新で型付き表を使い、汎用Datasetとの比較から型付き層の効果を評価する。
少なくとも必須列の欠落、型の不一致、両方向のNULL可否の不一致を変換エラーとして確認する。
nullable列があるテスト用スキーマでは、NULL値を`Option`相当で扱えることも確認する。
**型付き売上表への変換では想定外の列をエラーとして拒否する**。汎用Datasetへの読込自体は妨げない。
これにより、更新・書戻し時に型付き表で扱わない列を意図せず失うことを防ぐ。
**型付き表への照合は列名で対応付け、型とNULL可否を検査し、列順の違いだけでは拒否しない**。
型付きスキーマの宣言順と入力の列順が異なっていても、型付き表への変換と汎用Datasetへの復帰で入力の列順を保持する。
そのため型付き層は列順の情報を保持する。列構成を変える操作を行わない場合、Parquetへの書戻しでも
読み込んだ列順を保持し、明示的に列選択・並べ替えを行った場合はその結果の列順で書き出す。
これは列順の契約であり、ファイルのバイト単位の再現や取得できなかったNULL可否の復元を保証するものではない。
**スキーマ照合と、データを走査する変換は別操作とする**。型付き表の期待する列がNULL不可で、
入力スキーマがNULL可なら、実際にNULLがなくても照合時に拒否する。空表でも同じとする。
実値を検査してNULL不可へ変えたい場合は、利用者が明示的に`requireNonNull`を呼び、その結果を照合する。
`requireNonNull`は列の全行を検査し得る操作であり、暗黙に実行しない。元Datasetとファイルは変更しない。
逆に、期待する列がNULL可で入力がNULL不可の場合も、照合時には拒否する。
NULL可へ変えたい場合は、利用者が明示的な変換（仮に`makeNullable`）を呼び、その結果を照合する。
これはデータの欠損を作らずに列のNULL可否を広げる操作で、対象外の列、行数、列順、行順と各値を保持し、
元Datasetとファイルを変更しない。空表にも適用でき、未知列はエラーとする。
表現によってはコピー等のコストが発生し得るため、照合中に暗黙に実行しない。
一方、汎用Datasetは構築時に値・列長とスキーマの整合性を保証する。
型付き表への照合ではNULLの有無を改めて全行走査しないが、照合前のParquet読込はMVPでは全件実体化であり、
構築時の検証もコストを伴う。照合がデータ変換やコピーを一切伴わないという性能保証ではない。
ParquetのNULL可否をDuckDB経由で取得できるかは未確認であり、取得方法は別途調査する。
**NULL可否を取得できない列は、値を走査して推測せず、汎用DatasetではNULL可として読み込む**。
これは「元ファイルがNULL可だった」と断定するものではない。元のNULL可否を取得できなかった場合、
書戻し時に元のNULL可否を復元できる保証はない。
情報が取得できないことと、I/O・ファイル破損・未対応型等のエラーは区別し、後者をNULL可として成功扱いしない。
NULL可として読み込んだ列は、NULL不可の型付き列との照合では拒否され、必要なら明示的な`requireNonNull`で検査する。
有効性の確認では、売上固有の処理が文字列列名による検索や重複した型検査に頼らず、型付き表のフィールドを使ってコンパイルできることを確認する。
ファイルとの不一致は型システムで隠さず、型付き表への変換時に検出する。

### 推奨する意味契約（案A）

以下をPhase 0の推奨ベースラインとし、境界値テストと一緒に確定する。

| 項目 | 推奨契約 | 代替案とトレードオフ |
|---|---|---|
| **スキーマと列** | Datasetは順序付きスキーマを持ち、列名は一意。列長・列型・NULL可否に反する値はエラー。0行でもスキーマを保持する。 | TMDのDatasetは列名から列データを引く表として説明される。Leanの列順を明示的な契約にすると表示・Parquet往復を安定させやすいが、TMDの内部表現や列順との同一性は主張しない。 |
| **NULL** | NULLは値の代替値（0、空文字、false等）にせず、各セルの欠損状態として表す。NULL不可列へのNULLは構築時にエラー。欠損判定は専用の二値の式で行う。 | TMDはmissing値を扱う機能を持つが、LeanのNULLと内部表現・変換規則が同一とは限らない。TMDのmissing値規則を再現する案Cは、型ごとの規則とParquet変換まで調査が必要。 |
| **欠損の明示的処理** | 比較前に対象列を`dropMissing`で行除外するか、`requireNonNull`で欠損がないことを検証する。どちらも成功後の対象列をNULL不可とし、元Datasetは変更しない。 | 利用者は欠損行の扱いを意識する必要があるが、NULLを暗黙にfalseへ変換しない。欠損の補完は別の明示的操作として検討し、MVPでは自動補完しない。 |
| **filter・比較** | 述語は必ず二値のBoolで、NOT/AND/ORも通常の二値論理とする。比較の対象はNULL不可の値に限定し、NULL可列は比較前に明示的に処理する。欠損判定の専用式はNULL可列から直接Boolを返せる。filterは入力の相対行順を維持する。 | SQLの３値論理は採用しない。`isNull`等による欠損の明示的な選択は可能だが、比較時にNULLをfalseへ暗黙変換しない。TMDの述語関数やmissingを含む操作とは同一規則を保証しない。 |
| **集計** | sum/min/max/meanは集計ごとにNULLを無視するか、NULLがあればエラーにするかを明示する。無視を選んで非NULL値がない場合と空入力はNULL。行数countと非NULL値countは別操作とする。meanはFloat64。Int64 sumのoverflowはエラー。group-byのキーはNULL不可の列に限定する。検証済みの0行のgroup-byはグループなし（ただし出力スキーマは保持）とする。 | DuckDBの一般的な数値集計はNULLを暗黙に無視する。Lean MVPでは欠損の扱いを呼出しごとに明示し、SQLやTMDとの同一規則を保証しない。 |
| **行順・sort** | filterと行追加は順序を保つ。group-by出力の順序は保証せず、画面で必要な場合は明示的にsortする。sortは安定とし、同値行は元の相対順を保ち、NULLは昇順・降順のどちらでも末尾に置く。 | group-by順を初出順やキー順に固定する方法もあるが、並べ替えコストや実装依存を増やす。表示順は利用側で明示する。 |
| **Float64の特殊値** | 汎用DatasetのFloat64はLeanの`Float`で保持し、NaNと正負Infinityも値として受け入れる。NULLとは区別する。NaNを使う比較・演算・集計やNaNをキーに含むgroup-by・sortはエラーとし、演算や集計でNaNが生じた場合もエラーとする。Infinityをキーに含むgroup-by、Infinityを入力に使う、または結果に生じる算術演算、Infinityを含むsum・min・max・mean、集計中にInfinityが生じる場合もエラーとする。 | LeanとDuckDBのNaN比較規則はいずれもそのまま採用しない。特殊値を含むParquet往復を検証し、集計の計算方法によるオーバーフローの違いを明確にする。 |
| **行追加・売上更新** | 汎用の行追加は同一スキーマに限定し、既存行の末尾へ追加する。売上追加は既存IDの最大値+1。更新はIDで対象を特定し、該当なしはエラー。既存のcity/amount入力検証を維持する。 | TMDの`concat`は行方向の結合に対応するが、このMVPは列追加や型推論・型昇格を伴う一般的なconcatを実装しない。異なるスキーマの結合は対象外。 |
| **エラー** | 未知列、型不一致、NULL制約違反、列長不一致、overflow、更新対象なし、未対応Parquet型は、成功値に置き換えず明示的なエラーにする。 | TMDの動的値・変換失敗とLeanの型付きエラーは設計が異なる。Clojure側の例外やcoercion規則の再現は互換目標に含めない。 |
| **実行モデル** | Parquet読込時に対象データをLeanの列へ全件実体化し、MVPの表操作はLeanで実行する。 | TMDは大きなデータ向けのrow-group/batch処理も提供する。Lean側での全件実体化は実装を小さく保つ一方、メモリーと規模に制限がある。pushdown・streamingは別フェーズ。 |

Leanの[`Float`](https://lean-lang.org/doc/api/Init/Data/Float/Float.html)はIEEE 754のbinary64で、
Parquetの[`DOUBLE`](https://parquet.apache.org/docs/file-format/types/)に対応する。
NaNはNULLではなくFloat64の値であり、NULL不可列にも含められる。
Leanの実行時比較では`NaN == NaN`はfalseだが、[DuckDB 1.4](https://duckdb.org/docs/1.4/sql/data_types/numeric.html#floating-point-types)では
NaN同士は等しく、NaNは他の浮動小数点値より大きい。
MVPではいずれの比較規則も使わず、NaNを使う計算やNaNを生じる計算を明示的なエラーにする。

- 比較・算術演算・sum/min/max/meanで対象の値がNaNならエラーとする。NaNが演算・集計の中間値や結果として
  生じた場合もエラーとし、途中までの結果を成功値として返さない。
- group-by・sortは対象キーにNaNがあれば、1行だけの場合もエラーとする。
  NaNをNULLやfalseに変換したり、暗黙に除外したりしない。
- Datasetの構築、Parquet読書き、計算対象でない列の保持はNaNを理由に拒否しない。
  行数countと非NULL値countは値の有無を数える操作とし、NaNは非NULLとして数える。
- `isNaN`相当の明示的な判定は、NULL不可のFloat64列を対象にNaNならtrue、それ以外の有限値・正負Infinityなら
  falseを返す二値の式とする。NaNを比較・演算に使う操作ではなく、検出するための例外である。
  NULL可列は`dropMissing`または`requireNonNull`で先に欠損を処理する。
  汎用Datasetでは行の評価前に型とNULL可否を検査し、空表でも不正な入力はエラーとする。
  型付き層でもNULL可列やFloat64以外の列を渡せないようにする。
  利用者はこの判定をfilterで使ってNaNの行を確認したり、明示的に除外したりできる。
  判定やfilter自体は元Datasetを変更せず、除外後の表でも他の列と残った行の相対順を保持する。
- NaNを対象に含むかを調べるため、操作によっては対象データの走査が必要になる。
- 正負Infinityと有限値の比較は受け入れ、`-Infinity < 有限値 < +Infinity`とする。
  等値比較ではInfinityと有限値は等しくない。比較は従来どおりNULL不可の値を対象とする。
  Infinity同士の比較も受け入れ、同符号のInfinityは等しく、`-Infinity < +Infinity`とする。
- Infinityを含む列のsortは、上記の比較順に従い、昇順は`-Infinity → 有限値 → +Infinity → NULL`、
  降順は`+Infinity → 有限値 → -Infinity → NULL`とする。NULLは両方向とも末尾に置き、
  同値行の相対順を保持する。NaNをソートキーに含む場合は上記のとおりエラーとする。
- group-byは、対象キーに正負どちらかのInfinityがあれば、1行だけの場合もエラーとする。
  比較やsortではInfinityを受け入れるが、group-byではグループを作らない。
  キー以外の列にInfinityがあること自体はgroup-byのエラーにしない。
- 算術演算は、入力に正負どちらかのInfinityを使う場合はエラーとし、途中までの結果を成功値として返さない。
  有限値の演算でも、オーバーフローやゼロ除算などで結果や中間値に正負Infinityが生じた場合はエラーとする。
  比較とsortはこの制限の対象ではない。
- sum・min・max・meanは、対象に正負どちらかのInfinityを1つでも含む場合はエラーとし、
  途中までの結果を成功値として返さない。
  行数countと非NULL値countはこの制限の対象ではなく、Infinityは非NULLとして数える。
  有限値の集計でも、中間値や結果に正負Infinityが生じた場合はエラーとする。
- Float64のsumは集計の欠損方針に従った対象値を入力の行順に加算する。最初の対象値を累計の初期値とし、
  以後の加算ごとに中間値を検査する。group-byでは各グループ内の入力行順に従う。
  浮動小数点の丸めやオーバーフローは行順に依存する。
- Int64のsumも集計の欠損方針に従った対象値を入力の行順に加算し、最初の対象値を累計の初期値とする。
  各加算でInt64の範囲を超えた場合は、後の値で範囲内に戻り得てもエラーとし、途中結果を成功値として返さない。
  group-byでは各グループ内の入力行順に従う。
- Float64のmeanは同じ欠損方針と行順を適用したsumを対象値の数で割る。対象値がなければNULLとする。
  sumの中間値がInfinityになる場合は、数学的な平均が有限であってもエラーとする。
- Int64のmeanは同じ欠損方針を適用したInt64のsumを使い、合計と対象値の数をFloat64に変換して割る。
  対象値がなければNULLとし、Int64のsumがoverflowした場合は平均がFloat64の範囲内でもエラーとする。
  整数をFloat64に変換する際は精度が失われる場合がある。

### 集計の欠損方針

sum・min・max・meanでは、集計ごとに次のいずれかを明示する。API名・構文は未確定であり、
NULL不可列を対象とする場合も方針を指定する。方針を省略して暗黙にNULLを無視しない。

- **NULLを無視**: その集計では対象列の非NULL値だけを使う。全値がNULLまたは入力が空なら集計結果はNULL。
- **NULLを拒否**: 対象にNULLがあれば集計全体をエラーにする。NULLがなければNULL可列も集計でき、
  空入力ではNULLを返す。これは値の検査であり、入力スキーマのNULL可否を変更しない。

いずれも元Datasetを変更せず、`dropMissing`のように行全体を除外しない。group-byでは各グループを残し、
各集計が対象列に指定された方針を適用する。例えば集計対象列が全てNULLのグループも、無視を指定すれば
結果NULLのグループとして残る。複数列を集計する場合も、ある集計のNULLが別の集計や行数countの対象行を除外しない。
拒否を指定した集計でいずれかのグループにNULLがあれば、途中結果を成功値として返さない。
行数countと非NULL値countは、それぞれ数える対象が名前で明示される別操作とする。
NULLの検査は集計対象を走査する操作であり、スキーマ照合とは別である。
NaN・Infinityのエラー規則は、どちらの欠損方針を選んでも変わらない。

DuckDBの[数値集計](https://duckdb.org/docs/1.4/sql/functions/aggregates.html#handling-null-values)は
一般にNULLを暗黙に無視するが、Lean MVPでは集計ごとに方針を選ぶ。
Parquetは[NULLを保存する形式](https://parquet.apache.org/docs/file-format/nulls/)であり、集計方針は定めない。

### group-byのキーと欠損

group-byのキーはすべてNULL不可の列とする。汎用Datasetでは行の評価前にスキーマを検査し、
NULL可のキー列が1つでもあれば、実際の値にNULLがない場合や空表でもエラーとする。
型付き層でもNULL可列をキーとして渡せないようにする。NULLを含む行を暗黙に除外したり、
NULLキーを1つのグループにまとめたりしない。

必要なら利用者が事前に`requireNonNull`でキー列にNULLがないことを検証するか、
`dropMissing`でその列の欠損行を明示的に除外する。複数キーの場合はそれぞれ処理する。
欠損行を別に確認したい場合は`isNull`で選択できる。これらの操作は元Datasetを変更しない。
キーのスキーマ検査は実値を走査しないが、`requireNonNull`や`dropMissing`は対象データを走査し得る。
NaN・Infinityをキーに含む場合のエラー規則は別途適用する。

### 比較前の欠損処理

操作名とコードは利用イメージであり、APIの構文は未確定。以下の契約は汎用Datasetと型付き層の両方に適用する。

- `dropMissing`は指定列がNULLの行だけを除き、残った行の相対順と全列の値・列順を保つ。
  対象列のNULL可否だけを不可に変更し、他列のNULL可否は変更しない。0行になってもスキーマを保持する。
- `requireNonNull`は対象列の全行を検査し得る明示的な操作で、NULLがあればエラー、なければ行・値・順序を変えず、
  対象列のNULL可否を不可にする。空列は検査成功とする。どちらの操作も未知列はエラーとする。
- 比較式には非nullableな列・値・式だけを渡す。NULL可列の直接比較やNULL可Boolをfilter述語にすることは許さない。
  汎用Datasetでは行の評価前にスキーマ・式全体を検査してエラーとする（空表や短絡する式でも同じ）。
  `isNotNull`とのANDでガードしても、その式の中で自動的に型を絞り込まない。
  型付き層ではnullableな列を比較に使えないよう型で表す。欠損処理後の非nullable列を安全に使えることをMVPで検証する。
- `isNull`/`isNotNull`相当の専用式はnullable列を受け取り、欠損位置を判定して必ずBoolを返す。
  これは欠損をfalseへ暗黙変換した比較ではなく、欠損の有無を明示的に問う操作である。
  集計におけるNULLの扱いは上表の集計契約に従い、二値のfilterとは別に考える。

```lean
-- 仮のAPI。amountはNULL可のInt64列。
let present ← dataset.dropMissing "amount"
let result ← present.filter (.ge (.column "amount") (.int64 1000))

-- 欠損行を除外せず、欠損があればエラーにする別の方針
let complete ← dataset.requireNonNull "amount"
let result ← complete.filter (.ge (.column "amount") (.int64 1000))

-- 欠損している行だけを明示的に選ぶ
let missing ← dataset.filter (.isNull (.column "amount"))
```

`amount`が`[1200, NULL, 800]`なら、最初のfilterは`1200`の行だけを残し、
`requireNonNull`はエラー、`isNull`はNULLの行だけを選ぶ。`dropMissing`後に比較を否定すると
`800`の行が残り、NULLの行は既に除外されている。元Datasetはどの操作でも変更しない。
複数列を使う条件では、どの列の欠損行を除くかを利用者がそれぞれ決める。特にORの前に行を除外すると、
別の条件に合う行も失う可能性があるため、欠損行も残す必要があれば欠損行と非欠損行を明示的に別処理する。
TMDの[欠損位置のAPI](https://techascent.github.io/tech.ml.dataset/tech.v3.dataset.column.html)や
[missingに関する演算時の注意](https://techascent.github.io/tech.ml.dataset/200-quick-reference.html)を参考にするが、
この二値の比較契約はLean MVP独自のものである。

### TMD機能との対応表

対応は**概念・利用目的の対応**であって、API互換や同一の結果規則を意味しない。TMDのAPI名・機能は
[Getting Started](https://techascent.github.io/tech.ml.dataset/000-getting-started.html) と
[Parquet API](https://techascent.github.io/tech.ml.dataset/tech.v3.libs.parquet.html) を参照。

| Lean MVPの要素 | TMD側の対応概念・API | 対応の種類と差 |
|---|---|---|
| 既知スキーマのコンパイル時活用 | TMDの実行時Dataset・列型情報 | **直接対応なし**。TMDは実行時の列操作を提供する。Lean MVPではアプリ固有の型付きスキーマを別層に置き、TMD互換ではない型安全性の仮説を試す。 |
| 順序付きスキーマ、列データ、列選択・削除・rename | 列名から列を扱うDataset、`select-columns`、`select`、`dissoc` | **概念対応**。TMDの`select-columns`も列順を後続の表示・直列化に反映する。Leanはさらに型・NULL可否を明示的なスキーマ契約にする。 |
| NULLを含む列 | TMDのmissing値・missing-indexの仕組み | **値の意味は非互換**。Parquet上のNULLをLeanの明示的NULLへ変換する境界をテストする。TMD固有のmissing-index表現をLean側へ持ち込まない。 |
| 欠損処理・filter | `missing`、`drop-missing`、`filter-column`、`filter` | **目的対応**。TMDもmissing位置の取得・除去と述語によるfilterを提供する。Leanは比較前の欠損処理と二値の述語を契約とし、TMD各操作のmissing値規則や任意Clojure関数は再現しない。 |
| 派生列 | `row-map`、列追加・更新 | **目的対応**。Leanは型検査可能な限定式を評価し、任意のLean関数やClojure関数は列式として受け取らない。 |
| group-by / 集計 | `group-by`、`group-by->indexes`、`group-by-column-agg`、`descriptive-stats` | **機能の一部対応**。LeanはMVPでcount/sum/min/max/meanに限定し、NULL・空入力・overflow・戻り型を独自に固定する。TMDの統計機能全般は対象外。 |
| sort / limit | `sort-by-column` / `sort-by`、`select-rows` | **目的対応**。安定性、NULL位置、同値行順はLean契約で決め、TMDとの同一順序は保証しない。 |
| 同一スキーマの行追加 | `concat` | **限定対応**。TMDの`concat`も同じ列集合を要求するが列型をwidening castする。Lean MVPは列名・型・NULL可否がすべて一致する表に限定し、型昇格を含めない。 |
| Parquet読書き | `parquet->ds` / `ds->parquet` | **ファイル相互運用**。LeanではDuckDBを介し、対応するBool/Int64/Float64/StringとNULLを往復する。TMDのParquet APIが記載する数値・文字列・日付時刻・UUID等の全型をサポートする意味ではない。Boolを含め、実際の型マッピングは相互運用テストで確認する。 |
| 全件実体化 | TMDのDataset読込、`parquet->ds-seq`等のrow-group/batch API | **実行モデルの差**。MVPは単一のLean Datasetへ実体化し、TMDのバッチ・ストリーム処理を移植しない。 |

従って、この成果物の呼称は「TMD互換」ではなく、**TMDの列指向表操作を参考にした、Parquet向けLean Dataset MVP**とする。
TMDとの比較は、対象型・NULLを含むParquetファイルを相互に読めるかの検証に限定する。
TMDと各操作の値が一致することを合格条件にする場合は、案Cとして対象バージョンと各関数の規則を別途固定する。

### Phase 0の完了条件

- 上記の推奨契約を採用するか、代替案を採るかを記録する。Float64はLeanの`Float`で特殊値も保持し、
  NaNを使う計算やNaNを生じる計算をエラーにする方針、およびNULL不可のFloat64列に対する二値の`isNaN`判定を採用済みとする。
  Infinityと有限値およびInfinity同士の比較と、Infinityを含むsortを受け入れる方針も採用済みとし、
  Infinityをgroup-byのキーに含む場合、算術演算の入力に使う場合、算術演算で生じる場合、
  sum・min・max・meanの対象に含む場合、および集計の中間値や結果に生じる場合はエラーとする。
  Float64のsumは入力行順に加算し、meanはそのsumを対象値の数で割る方針を採用済みとする。
  Int64のsumも入力行順に加算して各段階でoverflowを検出し、meanはそのsumと対象値の数から求める方針を採用済みとする。
- sum・min・max・meanの欠損方針は集計ごとに明示し、NULLを無視するか拒否するかを選ぶ方針を採用済みとする。
- group-byはNULL可のキー列を値や行数にかかわらず拒否し、必要な欠損処理を事前に明示する方針を採用済みとする。
- 既知スキーマを型付き列スキーマで表す方針と、残る汎用Datasetからの変換規則を決める。
  型付き売上表への変換時は想定外の追加列と両方向のNULL可否の不一致を拒否し、NULL可否の変換は別の明示的操作とする方針を採用済みとする。
  列は名前で照合し、列順の違いは受け入れる。型付き表を経由しても入力列順を保持し、
  列構成を変える操作を行わない場合は書戻し時にも保持する方針を採用済みとする。
- ParquetのNULL可否をDuckDB経由で取得できるかを確認する。取得できない列は値の走査による推測をせず、
  NULL可として読み込む方針を採用済みとする。
- 空Dataset、欠損処理と二値filter、全NULL集計、行数countと非NULL count、Int64 overflow、NULL可のgroup-byキーの拒否、
  安定sort、スキーマ不一致の行追加を境界値テストとして列挙する。
- Parquet読書きについて対象型とNULLの相互運用確認範囲を固定する。TMDのAPI互換を示唆する表現は使わない。
- 完了した契約をPhase 1のSchema/Field/ColumnData不変条件と、Phase 4の純Leanテストへそのまま引き継ぐ。

## 想定する実装配置

- `LeanWebStudy/Dataset.lean`: スキーマ、列データ、Dataset検証、純粋な表操作。
- `LeanWebStudy/Dataset/Sales.lean`（仮）: 売上の型付き列スキーマと、汎用Datasetとの検証付き変換。
- `LeanWebStudy/Dataset/DuckDB.lean`（仮）: DuckDB接続、型変換、Parquet読書き。
- `native/duckdb.c`: Dataset用の新しいFFIシンボルを追加し、型・列情報・NULLをLean側へ変換する。
- `LeanWebStudy/ParquetFFI.lean`: 既存のまま保持する。既存Cシンボルも置き換えない。
- 新しいParquet用Leanモジュール（仮）と`Pages/parquet-dataset/index.lean`:
  売上固有の入力検証・ID規則をDataset APIに接続する。
- `LeanWebStudy.lean`、`Pages/index.lean`、`README.md`: 新しい画面・POSTルート・一覧へのリンクを追加する。
- `LeanWebStudyTests.lean`: Dataset不変条件・操作の純粋テストとDuckDB FFI／Parquet統合テストを追加する。

既存の [`ParquetFFI.lean`](../../LeanWebStudy/ParquetFFI.lean) は行配列を返し、文字列・整数以外とNULLを
拒否する。Phase 2ではこれを変更・置換せず、Dataset用の新しいFFI入口から列名・型・値のNULL状態を返す。
C側でDataset全体のロジックを実装せず、CはDuckDB値の取得・バインドに限定し、スキーマ検証と表操作はLeanに置く。

## 検証計画

1. **Dataset単体**: 空表、列長不一致、重複列名、型不一致、NULL制約、列選択、rename/drop、
   filter順序、派生列、group-by、sort/limit、行追加を確認する。
2. **既知スキーマ**: 型付き売上表への変換と売上操作がコンパイル・実行できること、必須列欠落・想定外の追加列・型違い・両方向のNULL可否不一致を変換エラーにすること、nullable列のNULLを型付きで扱えることを確認する。
   例えば`id`・`city`・`amount`に`note`が追加されたDatasetは汎用Datasetとして読み込めるが、型付き売上表への変換は失敗し、ファイルは書き換えられない。
   宣言順が`id, city, amount`で入力順が`city, id, amount`の場合、名前で照合して成功し、
   型付き表から汎用Datasetへ戻しても列順と各列の値が保たれることを確認する。空表でも列順を保持する。
   NULL可列にNULLがない場合や空表でも、そのままNULL不可の型付き列へ変換できず、明示的な`requireNonNull`の成功後には照合できることを確認する。NULLがある場合は同操作がエラーになる。
   NULL不可列からNULL可の型付き列への照合も拒否し、明示的な`makeNullable`後には値・行順・列順・他列と元Datasetを保持して照合できることを確認する。空表と未知列も確認する。
3. **欠損とfilter**: `[1200, NULL, 800]`を使い、`dropMissing`後の行順・比較・否定、`requireNonNull`のエラー、
   `isNull`による欠損行の選択と元Datasetの保持を確認する。対象外の列のNULLとスキーマは保持する。
   欠損のない列と空表では`requireNonNull`が成功し、NULL可列の直接比較・NULL可Bool述語は空表でもエラーにする。
   型付き層ではNULL可列の直接比較を型検査で拒否し、処理後の比較が使えることを確認する。
4. **意味の境界**: 全NULL集計、空表集計、Int64上下限とoverflow、未知列、
   未対応DuckDB型をテストする。NaNを使う比較・算術演算・sum/min/max/mean、NaNを生じる演算・集計、
   NaNをキーに含むgroup-by・sortがエラーになることを確認する。1行のNaNキーも確認する。
   集計ごとのNULL無視と拒否をそれぞれ確認する。NULL可列でも欠損がなければ拒否方針で成功し、
   欠損があればエラーとする。無視方針では集計対象列が全NULLのグループをNULLの結果として残し、別の集計と行数countは影響を受けない。
   複数集計に異なる方針を指定でき、方針を省略できないこと、空入力と全NULLの違い、
   複数グループの一部に欠損がある拒否方針のエラーも確認する。
   group-byはNULL可キー列を、実値にNULLがある場合・ない場合・空表のいずれも拒否し、
   複数キー中の1列がNULL可の場合も拒否することを確認する。NULLがある場合の`requireNonNull`はエラーとし、
   `requireNonNull`の成功後または`dropMissing`の後はNULL不可のキーでgroup-byでき、処理前のDatasetは変化しないことを確認する。
   型付き層ではNULL可キーの指定を型検査で拒否する。
   NaNを含む列の保持と非NULL値countは成功し、操作対象外の列のNaNではエラーにならないことも確認する。
   `isNaN`がNaNだけをtrueとし、有限値と正負Infinityにfalseを返すこと、
   filterでNaN行の選択と明示的な除外ができ、他の列・残った行順・元Datasetを保持することを確認する。
   NULL可列とFloat64以外の列は空表でも拒否し、欠損処理後のNULL不可列では利用できることを確認する。
   正負Infinityと有限値の比較について、両方の左右順で大小・等値の結果が上記規則に従うことを確認する。
   Infinity同士の比較について、同符号で等しく、異符号では`-Infinity < +Infinity`となることを確認する。
   正負Infinity・有限値・NULLを含む列の昇順と降順のsortが上記順序となり、同符号のInfinityを含む同値行の相対順を保持することを確認する。
   正負Infinityをgroup-byのキーに含むとエラーになり、1行の場合も同じこと、キー以外の列にInfinityがあること自体ではエラーにならないことを確認する。
   正負Infinityを算術演算の左右いずれかの入力に使うと、有限値を返す演算も含めてエラーになることを確認する。
   有限値の演算でオーバーフローやゼロ除算により正負Infinityが結果や中間値に生じた場合もエラーになることを確認する。
   正負Infinityを1つでも含む列のsum・min・max・meanは、有限値が結果になり得る場合もエラーになり、
   非NULL値countはInfinityを数えることを確認する。
   有限値の集計でInfinityが中間値または結果に生じるケースはエラーとなり、途中までの結果を返さないことを確認する。
   Float64のsumは`[1e308, 1e308, -1e308]`で中間のオーバーフローによりエラーとなり、
   `[1e308, -1e308, 1e308]`では成功することを確認する。group-byでも各グループの入力行順を確認する。
   Float64のmeanは`[1.0, NULL, 3.0]`でNULL無視なら`2.0`、NULL拒否ならエラーとなり、
   `[1e308, 1e308]`ではsumの中間オーバーフローによりエラーとなることを確認する。
   Int64のmeanは`[1, NULL, 3]`でNULL無視なら`2.0`、NULL拒否ならエラーとなり、
   `[Int64最大値, Int64最大値]`では平均がFloat64の範囲内でもsumのoverflowによりエラーとなることを確認する。
   Float64に正確に表現できない大きな整数の変換と空入力も確認する。
   Int64のsumは`[Int64最大値, 1, -1]`で中間overflowによりエラーとなり、
   `[Int64最大値, -1, 1]`では成功することを確認する。下限側とgroup-by内の入力行順も確認する。
5. **FFI**: Bool/Int64/Float64/String/NULLの入力・出力、行列数、結果型と列名、SQLエラー後の接続再利用を確認する。
6. **Parquet往復**: 各対象型、NULL可列、空表をDuckDBで書いて読み戻す。列名・列順・型・値と、
   取得可能なNULL可否の保持を確認する。NULL可否が不明な場合はNULL可として読まれ、
   値や空表が保たれ、型付きNULL不可列との照合は拒否されることを確認する。I/Oエラー等は明示的に返す。
   Float64の有限値、NaN、正負InfinityとNULLを含む列も往復し、NaNは通常の等値比較ではなく
   `Float.isNaN`等で確認し、Infinityの符号とNULLを区別して保持できることを確認する。
   NaNのペイロードなどビット単位の再現は保証しない。
   型付きスキーマの宣言順と異なる列順で読み込み、型付き表を経由して書き戻しても元の列順と各列の値が
   保たれることを確認する。明示的に列を並べ替えた場合は、書戻し後にその結果の列順を確認する。
   書戻し後に元のNULL可否を復元できない場合は記録する。可能な環境では
   tech.ml.dataset等の別実装でも同じファイルを読み書きし、値と取得可能なスキーマ情報を比較する。
7. **サンプル回帰**: `lake test` と `lake build` を実行し、新しい`/parquet-dataset/`で初期表示、
   集計、追加、更新、更新対象なし、再起動後の永続化を確認する。
   `/parquet-dataset/`の操作が`data/sales-dataset.parquet`だけを変更すること、
   `/parquet-ffi/`と`/parquet/`が従来どおり動作することを確認する。

## 完了判定と明示的な非目標

この計画の完了は、範囲1の型・操作だけで売上ページが動き、上記の検証が通ることを意味する。
既知スキーマの型付き層が汎用Datasetの上で機能し、その有効性と実行時スキーマ検証の境界を評価できること、
既存の`/parquet-ffi/`を変更せず、新しい`/parquet-dataset/`で実装差を確認できることも完了条件とする。
TMDの関数/API互換、CSV/JSON、Date/Timestamp/Decimal、nested型、型推論、join、
型昇格concat、任意スキーマの型レベル表現・コード生成、SQL pushdown、streaming、ゼロコピー、大容量性能は完了条件に含めない。
これらの要望が出た場合は、範囲2として別途優先順位と工数を決める。
