import LeanWebStudy.Page

open LeanWebStudy

def main : IO Unit :=
  Page.run fun context => do
    let totalRows := context.parquetTotals.map fun total =>
      s!"<tr><th scope=\"row\">{Page.escapeHtml total.city}</th>" ++
        s!"<td>{total.orders}</td><td>{total.revenue}</td></tr>"
    let saleRows := context.parquetSales.map fun sale =>
      s!"<tr><td>{sale.id}</td><td>{Page.escapeHtml sale.city}</td>" ++
        s!"<td>{sale.amount}</td><td><form action=\"/parquet-ffi/update\" method=\"post\">" ++
        s!"<input type=\"hidden\" name=\"id\" value=\"{sale.id}\">" ++
        s!"<label>都市 <input name=\"city\" value=\"{Page.escapeHtml sale.city}\" maxlength=\"80\" required></label> " ++
        s!"<label>金額 <input type=\"number\" name=\"amount\" value=\"{sale.amount}\" min=\"0\" max=\"1000000000\" required></label> " ++
        "<button type=\"submit\">更新</button></form></td></tr>"
    pure
      ("<!doctype html><html lang=\"ja\"><head><meta charset=\"utf-8\">" ++
        "<title>DuckDB C APIとParquet - LeanWebStudy</title></head><body>" ++
        "<p><a href=\"/\">LeanWebStudy</a></p>" ++
        "<h1>DuckDB C APIでParquetを読み書きする</h1>" ++
        "<p><a href=\"/parquet/\">CLI版</a>と同じ <code>data/sales.parquet</code> を、" ++
        "サーバープロセス内のDuckDB C API（C FFI）で読み書きします。" ++
        "CLI版と異なりプロセスを起動せず、常駐する接続とプリペアドステートメントを使います。</p>" ++
        "<p>結果はJSONを経由せず、DuckDBの結果からLeanの型へ直接変換して" ++
        "サーバー側でページコンテキストに渡しています。" ++
        "更新時は新しいParquetファイルを作成してから置き換えます。</p>" ++
        "<h2>売上を追加</h2>" ++
        "<form action=\"/parquet-ffi/add\" method=\"post\">" ++
        "<label>都市 <input name=\"city\" maxlength=\"80\" required></label> " ++
        "<label>金額 <input type=\"number\" name=\"amount\" min=\"0\" max=\"1000000000\" required></label> " ++
        "<button type=\"submit\">追加</button></form>" ++
        "<h2>売上を更新</h2>" ++
        "<table><thead><tr><th>ID</th><th>都市</th><th>金額</th><th>編集</th></tr></thead>" ++
        s!"<tbody>{String.join saleRows.toList}</tbody></table>" ++
        "<h2>都市ごとの集計</h2>" ++
        "<table><thead><tr><th>都市</th><th>注文数</th><th>売上合計</th></tr></thead>" ++
        s!"<tbody>{String.join totalRows.toList}</tbody></table>" ++
        "<p><a href=\"/parquet/\">CLI版を見る</a> / " ++
        "<a href=\"/\">習作一覧へ戻る</a></p></body></html>")
