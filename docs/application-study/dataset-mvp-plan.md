# Dataset汎用コアMVPの作業計画

[アプリStudy](./README.md) / [Dataset実装案](./dataset.md)

## 目的

[範囲1「Parquetの汎用コア」](./dataset.md#サポート範囲の選択肢)を実装し、
新しい売上サンプルを汎用Dataset APIの利用例として追加する。Parquet仕様やTMD全体を実装するのではなく、
既存のDuckDB C APIをファイル入出力に使う小規模データ向けのMVPを完成させる。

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
- **Datasetの実行モデル**: Parquet読込時にLeanの列配列へ全件を実体化し、MVPの表操作はLeanで実行する。
  DuckDBはParquetの読書きと型変換に使う。SQL式のpushdown、バッチ／ストリーミング、大容量データの
  性能保証は対象外とする。
- **サンプル移行に必要な範囲追加**: 範囲1では行連結を一般機能に含めないが、売上の追加・更新を
  Dataset経由にするため、同一スキーマの行を末尾へ追加する最小操作を加える。
  型推論・列の自動追加・型昇格を伴う一般的なconcatは実装しない。
- **概算**: LeanとCの既存コードを扱える1人で約4–6エンジニア週。既存のDuckDB導入・ビルド環境が
  使える前提で、リリース運用や大容量データの最適化は含めない。

## フェーズ

| Phase | 作業 | 成果物・完了条件 | 目安 | 依存 |
|---|---|---|---:|---|
| 0. 契約確定 | 型、NULL、列順、行順、filter・集計の意味、非対象を決める。 | この文書の範囲を固定し、未決事項を実装中に暗黙決定しない。 | 0.5–1日 | なし |
| 1. Datasetコア | Schema、Field、ColumnData、Datasetと不変条件を定義する。 | 列名の一意性、列長一致、型と値の一致、NULL可否を検証する。Bool/Int64/Float64/Stringの列を構築できる。 | 2–3日 | 0 |
| 2. DuckDB FFIの型拡張 | 新しい型付きFFI入口を追加し、バインド・結果取得を拡張する。 | Bool、Int64、Float64、String、NULLを往復できる。結果列名・型・NULL情報をLean側へ返し、未対応型は明示的なエラーになる。既存FFIのLean APIとCシンボルは変更しない。 | 4–6日 | 0 |
| 3. Parquetアダプター | 汎用 `readParquet` / `writeParquet` とDataset変換を実装する。 | 対象型のスキーマと値が読み書きで保たれる。書込み時は一時ファイルから置換し、失敗時に元ファイルを壊さない。 | 3–5日 | 1, 2 |
| 4. 表操作 | Dataset構築、列選択・名前変更・削除、filter、派生列、group-by集計、sort/limit、同一スキーマの行追加を実装する。 | 型不一致・未知列・NULL・整数overflowを定義したエラー／結果として扱い、純粋なLeanテストで確認する。 | 4–6日 | 1 |
| 5. Datasetサンプル追加 | 新しい`/parquet-dataset/`画面とルートを作り、一覧、都市別集計、追加、更新をDataset API経由にする。 | 新ページは専用ファイルだけを更新し、既存2ページは変更されない。更新対象なしのエラー、入力検証、再起動後の永続化を確認する。 | 3–5日 | 3, 4 |
| 6. 統合・相互運用確認 | ビルド、テスト、Parquet往復、3ページの確認、対応範囲の記録を行う。 | 全検査が成功し、既存ページが従来どおり動作する。未対応型・NULL規則・大容量制限が利用者に分かる。 | 2–4日 | 2–5 |

フェーズは基本的に順番に進める。Phase 1の型モデルとPhase 2のFFI変更は並行着手できるが、
Phase 3のParquet変換は両方の契約が固まるまで開始しない。合計の目安は約19–30営業日であり、
テスト失敗やLean/C境界の修正に備えて4–6週間を計画枠とする。

## Phase 0で確定する意味規則

- **列とNULL**: Datasetは列順を保持し、列名は一意とする。NULL不可列へのNULL、列長不一致、
  型不一致はエラー。空Datasetでもスキーマを保持する。
- **filter**: 比較結果がNULL（unknown）の行は残さない。NULL判定は専用の式で行う。
- **集計**: 行数countと非NULL値countを区別する。非NULL値がないsum/min/max/meanはNULL結果とする。
  meanの出力はFloat64。整数sumの符号付き64-bit overflowはエラーとし、黙ってwrapしない。
- **順序**: filterは入力の相対順を維持する。group-byの結果順は保証せず、サンプル表示はcityで明示的にsortする。
- **売上の追加・更新**: 追加時は既存IDの最大値+1を使う。更新はIDで対象を特定し、
  対象がない場合はエラー。既存のcity/amount入力検証を維持する。

## 想定する実装配置

- `LeanWebStudy/Dataset.lean`: スキーマ、列データ、Dataset検証、純粋な表操作。
- `LeanWebStudy/Dataset/DuckDB.lean`（仮）: DuckDB接続、型変換、Parquet読書き。
- `native/duckdb.c`: Dataset用の新しいFFIシンボルを追加し、型・列情報・NULLをLean側へ変換する。
- `LeanWebStudy/ParquetFFI.lean`: 既存のまま保持する。既存Cシンボルも置き換えない。
- 新しいParquet用Leanモジュール（仮）と`Pages/parquet-dataset/index.lean`:
  売上固有の入力検証・ID規則をDataset APIに接続する。
- `LeanWebStudy.lean`、`Pages/index.lean`、`README.md`: 新しい画面・POSTルート・一覧へのリンクを追加する。
- `LeanWebStudyTests.lean`: Dataset不変条件・操作の純粋テストとDuckDB FFI／Parquet統合テストを追加する。

既存の [`ParquetFFI.lean`](../../LeanWebStudy/ParquetFFI.lean) は行配列を返し、文字列・整数以外とNULLを
拒否する。Phase 2ではこれを変更・置換せず、Dataset用の新しいFFI入口から列名・型・NULL状態を返す。
C側でDataset全体のロジックを実装せず、CはDuckDB値の取得・バインドに限定し、スキーマ検証と表操作はLeanに置く。

## 検証計画

1. **Dataset単体**: 空表、列長不一致、重複列名、型不一致、NULL制約、列選択、rename/drop、
   filter順序、派生列、group-by、sort/limit、行追加を確認する。
2. **意味の境界**: NULL filter、全NULL集計、空表集計、Int64上下限とoverflow、未知列、
   未対応DuckDB型をテストする。
3. **FFI**: Bool/Int64/Float64/String/NULLの入力・出力、行列数、結果型と列名、SQLエラー後の接続再利用を確認する。
4. **Parquet往復**: 各対象型、NULL可列、空表をDuckDBで書いて読み戻す。可能な環境では
   tech.ml.dataset等の別実装でも同じファイルを読み書きし、値とスキーマを比較する。
5. **サンプル回帰**: `lake test` と `lake build` を実行し、新しい`/parquet-dataset/`で初期表示、
   集計、追加、更新、更新対象なし、再起動後の永続化を確認する。
   `/parquet-dataset/`の操作が`data/sales-dataset.parquet`だけを変更すること、
   `/parquet-ffi/`と`/parquet/`が従来どおり動作することを確認する。

## 完了判定と明示的な非目標

この計画の完了は、範囲1の型・操作だけで売上ページが動き、上記の検証が通ることを意味する。
既存の`/parquet-ffi/`を変更せず、新しい`/parquet-dataset/`で実装差を確認できることも完了条件とする。
TMDの関数/API互換、CSV/JSON、Date/Timestamp/Decimal、nested型、型推論、join、
型昇格concat、SQL pushdown、streaming、ゼロコピー、大容量性能は完了条件に含めない。
これらの要望が出た場合は、範囲2として別途優先順位と工数を決める。
