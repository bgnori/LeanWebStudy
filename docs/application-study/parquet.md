# LeanからParquetを扱う方式の調査

[アプリStudy](./README.md) / [起動・使い方](../../README.md)

## 目的と前提

Parquetを使うサンプルの実装方式を比較し、最初はDuckDB CLIを利用しながら、
必要に応じてDuckDB C APIへ移行できる設計上の注意点をまとめる。

Parquetは列指向のファイル形式であり、SQLiteのようなデータベースではない。
このリポジトリにはSQLiteとMapleSQLの例があるが、Parquetの読み書き・集計例は
別の機能として扱う。特に、SQLite側の実装や型制約をParquet側へそのまま持ち込まない。

## 方式の比較

| 方式 | 長所 | 短所・考慮点 |
|---|---|---|
| **DuckDB CLIをLeanから起動** | FFIなしで導入しやすく、SQLでParquetの読み書きや集計を試せる。LeanとDuckDBの責務を分けやすい。 | CLIの別途インストールが必要。プロセス起動コストがあり、標準出力・標準エラー・終了コードの扱いが必要。高頻度・低遅延の処理には不向き。 |
| **DuckDB C APIをLeanのC FFIから利用** | CLIの起動を避けて同一プロセスで実行できる。DuckDBのSQL・Parquet機能を引き続き利用できる。 | ネイティブライブラリ、Lakeのビルド・リンク設定、Cの結果型とLeanの型の変換、資源寿命管理が増える。配布環境にもライブラリが必要。 |
| **Arrow／ParquetのC++ APIをFFIする** | Arrowのデータ表現との連携や、低レベルな制御をしやすい。SQLエンジンを含めずに済む場合がある。 | C++のABI、ビルド、オブジェクト寿命の連携が複雑。単純な学習用サンプルには実装・保守負担が大きい。 |
| **PythonのPyArrowやPolarsを補助プロセスにする** | Pythonのデータ処理エコシステムを使え、分析処理の選択肢が多い。 | Pythonと追加パッケージのセットアップが必要。Leanとのデータ交換、環境管理、エラー処理が増える。 |
| **Leanのライブラリを使う／Leanで実装する** | Leanだけで完結できれば外部ランタイムへの依存を抑えられる。Parquetの内部形式を学ぶ題材にもなる。 | 採用ライブラリの対応範囲・保守状況・互換性を確認する必要がある。独自実装では仕様、圧縮、エンコーディング、相互運用性の検証が大きな負担になる。 |
| **CSV等を経由して変換する** | 既存のCSV入出力と変換ツールがあれば、手元のデータで試しやすい。 | 型、NULL、日時、小数などの表現が曖昧になりやすく、変換工程も増える。Parquetの型付きデータの読み書きを示す例としては回り道になる。 |

DuckDBはSQLからParquetを読めるほか、クエリ結果をParquetへ書き出せる。
したがって、最初の題材には、合成データの書き出し・読み戻し・集計を一通り見せる例が適している。
なお、独自実装が自動的に最速になるわけではない。性能を重視する場合も、まず実データと
測定条件を決め、DuckDBやArrow等の既存実装と比較してから最適化対象を選ぶ。

## 当初のサンプル導入方針

以下はCLIから始めた当時の方針であり、現在はCLI版・C API版・Dataset版が存在する。
LeanからDuckDBへ型検証付きクエリを渡す今後の方向は[現行方針](./duckdb-query-builder.md)を参照する。

最初はDuckDB CLIを使う。セットアップが比較的簡単で、ParquetをSQLで操作する経験を
小さな実装から得られるためである。CLIの起動コストが問題になった場合は、
同じDuckDBを使うC APIへ移行する。独自のParquet実装は、仕様調査自体が目的の場合を除き、
最初のサンプルでは選ばない。

## C APIへ移りやすくする設計

### 1. Lean側に安定した型付きの境界を作る

WebページやルートからCLIを直接起動せず、Parquet用モジュールが処理を担当する。
アプリ側には、たとえば「入力ファイルを集計して、行数と合計を返す」といった用途に即した
`IO`関数とLeanの結果型だけを公開する。

```text
Web / ページ
    ↓ 型付きの操作
Parquetモジュール（Lean側の契約）
    ↓ 差し替え可能な実行方法
DuckDB CLI → 将来のDuckDB C API
```

この境界の外へ、CLI引数、出力モード、DuckDB固有の行表現などを漏らさない。
移行時はモジュール内部の実行方法と結果変換を置き換え、利用側の関数と型を維持する。

### 2. SQLとプロセス起動を分ける

SQLを作る処理はプロセス起動から分離する。CLIとC APIの両方で使えるSQLは共通化し、
プロセス起動とC API呼び出しはそれぞれのバックエンドに閉じ込める。

アプリ全体に任意SQLを受け取る汎用APIを広げるのではなく、まずはサンプルが必要とする
操作に絞る。CLIではSQLパラメーターを扱う方法がC APIと異なるため、汎用的なSQL・
パラメーター境界を先に作ると、移行コストをかえって増やす可能性がある。

### 3. 機械可読な結果と型の契約を決める

CLIの人間向けテーブル表示を解析しない。JSONなどの機械可読な出力とLean側のデコード型を
決め、列名、数値、NULL、日時などの表現をテストする。C APIへ移行した場合も、
DuckDBの結果型を同じLeanの結果型へ変換する。

大きな結果を全件メモリへ読み込むかどうかは、サンプルのデータ量と用途に合わせて決める。
C APIでは全件を実体化するAPIだけでなく、ストリーミング等の選択肢もあるため、
必要になった時点で測定して選ぶ。

### 4. CLI起動・ファイル・エラーを明示的に扱う

- シェル文字列を組み立てて起動せず、実行ファイルと引数を分けてプロセスを起動する。
- CLIの終了コード、標準エラー、標準出力を別々に扱い、失敗を空データとして隠さない。
- ファイルパスをSQL文字列に埋め込む場合、シェル引数とは別にSQLリテラルとして安全に扱う。
- 一時ファイルを使う場合は、並列リクエスト間で衝突しない場所を使い、成功・失敗時の後始末を決める。
- CLIと将来のC APIでDuckDBのバージョン差が出ないよう、必要バージョンと導入手順を記録する。

CLIをリクエストごとに起動する構成は学習用・低頻度の処理には簡潔だが、
高頻度のWebリクエストや低遅延が必要な用途では起動コストが不利になる。
その場合は実測をもとにC APIへ移行する。

## このリポジトリへの適用

既存のSQLiteはLeanから独自のCブリッジを呼び出す構成である（[Database.lean](../../LeanWebStudy/Database.lean)、[native/sqlite.c](../../native/sqlite.c)）。
Parquetの例はそのSQLiteブリッジに統合せず、独立したParquetモジュールに置く。
CLI実行、出力の解析、DuckDBのエラーをそのモジュールに集約すれば、
後からC APIを試す際の変更範囲を限定できる。

[`/parquet/`](../../Pages/parquet/index.lean)、
[`/parquet-ffi/`](../../Pages/parquet-ffi/index.lean)、
[`/parquet-dataset/`](../../Pages/parquet-dataset/index.lean) は、共通の分析用スナップショット
`data/sales-analysis.parquet` を読み取る。存在しない場合は初回起動時に架空のデータを作る。
３方式とも都市・金額のNULLを拒否し、金額1000以上の売上を都市別にcount/sumして、
合計降順・都市名昇順の上位10件を表示する。合計のInt32 overflowはエラーとする。
既存の追加・更新APIは互換性のため残し、従来の別ファイルを使用する。
DuckDB CLIが `PATH` にない場合、初期化やCLIページの実行はエラーになる。

同じデータ・同じ画面に対するC API版を [`/parquet-ffi/`](../../Pages/parquet-ffi/index.lean) に実装した
（チャットが同じ画面を複数の通信方式で提供しているのと同じ構成）。
バックエンドは [ParquetFFI.lean](../../LeanWebStudy/ParquetFFI.lean) と
[native/duckdb.c](https://github.com/bgnori/duckdb-typed-query/blob/main/native/duckdb.c) で、SQLiteブリッジと同じ
`lean_register_external_class` 方式の独立したCブリッジである。
CLI版との違いは次のとおり。

- プロセスを起動せず、サーバー常駐のインメモリDuckDB接続を使い回す。
- ユーザー入力はSQL文字列へ埋め込まず、プリペアドステートメントにバインドする
  （ファイルパスのみ、COPY先をバインドできないためSQLリテラルとして埋め込む）。
- 結果はJSONを経由せず、DuckDBの結果値をLeanの型へ直接変換する。
- ページ（別プロセスのワーカー）はFFIを呼ばず、サーバーが読んだデータを
  ページコンテキスト経由で受け取る。

分析画面はスナップショットを変更しない。旧更新APIの操作は同じ `Std.Mutex` で直列化される。
C API版には `/usr/local/lib/libduckdb.so` と `/usr/local/include/duckdb.h` が必要で、
Dev Containerはどちらも導入済みである。

## 参考資料

- [DuckDB: Reading and Writing Parquet Files](https://duckdb.org/docs/stable/data/parquet/overview)
- [DuckDB: C API](https://duckdb.org/docs/stable/clients/c/api)
- [arrow-lean](https://github.com/mocusez/arrow-lean) — LeanでArrow／Parquetを扱う実装例。採用前に現状の対応範囲・保守状況を別途確認する。
