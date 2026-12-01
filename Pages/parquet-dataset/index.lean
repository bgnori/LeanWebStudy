import LeanWebStudy.Page

open LeanWebStudy

def main : IO Unit :=
  Page.run fun context => do
    let totalRows := context.parquetTotals.map fun total =>
      s!"<tr><th scope=\"row\">{Page.escapeHtml total.city}</th>" ++
        s!"<td>{total.orders}</td><td>{total.revenue}</td></tr>"
    let saleRows := context.parquetSales.map fun sale =>
      s!"<tr><td>{sale.id}</td><td>{Page.escapeHtml sale.city}</td>" ++
        s!"<td>{sale.amount}</td><td><form action=\"/parquet-dataset/update\" method=\"post\">" ++
        s!"<input type=\"hidden\" name=\"id\" value=\"{sale.id}\">" ++
        s!"<label>都市 <input name=\"city\" value=\"{Page.escapeHtml sale.city}\" maxlength=\"80\" required></label> " ++
        s!"<label>金額 <input type=\"number\" name=\"amount\" value=\"{sale.amount}\" min=\"0\" max=\"1000000000\" required></label> " ++
        "<button type=\"submit\">更新</button></form></td></tr>"
    pure
      ("<!doctype html><html lang=\"ja\"><head><meta charset=\"utf-8\">" ++
        "<title>Lean DatasetとParquet - LeanWebStudy</title></head><body>" ++
        "<p><a href=\"/\">LeanWebStudy</a></p>" ++
        "<h1>Lean DatasetでParquetを読み書きする</h1>" ++
        "<p>このページは専用の <code>data/sales-dataset.parquet</code> を使い、" ++
        "既存のCLI版・C API版とはデータを共有しません。DuckDB C APIはParquetの入出力と" ++
        "型変換に使い、読み込んだ列はLeanのDatasetとして全件実体化して操作します。</p>" ++
        "<p>汎用DatasetはBool、Int32、Int64、StringとNULLに対応します。" ++
        "この売上ページでは型付き列スキーマ（id: Int32、city: String、amount: Int32）を" ++
        "実行時に照合します。DuckDB C APIから列のNULL可否を取得できないため、" ++
        "読込結果はnullableとして扱い、売上処理は各列に明示的なrequireNonNullを行ってから" ++
        "型付き表へ変換します。未対応型は読み飛ばさずエラーにします。</p>" ++
        "<h2>売上を追加</h2>" ++
        "<form action=\"/parquet-dataset/add\" method=\"post\">" ++
        "<label>都市 <input name=\"city\" maxlength=\"80\" required></label> " ++
        "<label>金額 <input type=\"number\" name=\"amount\" min=\"0\" max=\"1000000000\" required></label> " ++
        "<button type=\"submit\">追加</button></form>" ++
        "<h2>売上一覧と更新</h2>" ++
        "<table><thead><tr><th>ID</th><th>都市</th><th>金額</th><th>編集</th></tr></thead>" ++
        s!"<tbody>{String.join saleRows.toList}</tbody></table>" ++
        "<h2>都市ごとの集計（Lean Dataset group-by）</h2>" ++
        "<table><thead><tr><th>都市</th><th>注文数</th><th>売上合計</th></tr></thead>" ++
        s!"<tbody>{String.join totalRows.toList}</tbody></table>" ++
        "<p>更新は新しいParquetファイルへ書き出してから置換します。" ++
        "データはサーバー再起動後も保持されます。Dataset操作は全件をメモリーへ読み込むため、" ++
        "大容量データ向けの性能は保証しません。</p>" ++
        "<p><a href=\"/parquet/\">DuckDB CLI版</a> / " ++
        "<a href=\"/parquet-ffi/\">C API版</a> / " ++
        "<a href=\"/\">習作一覧へ戻る</a></p></body></html>")
