import LeanWebStudy.Page
import LeanWebStudy.Parquet

open LeanWebStudy

def main : IO Unit :=
  Page.run fun _ => do
    let sales ← Parquet.allSales
    let totals ← Parquet.salesByCity
    let totalRows := totals.map fun total =>
      s!"<tr><th scope=\"row\">{Page.escapeHtml total.city}</th>" ++
        s!"<td>{total.orders}</td><td>{total.revenue}</td></tr>"
    let saleRows := sales.map fun sale =>
      s!"<tr><td>{sale.id}</td><td>{Page.escapeHtml sale.city}</td>" ++
        s!"<td>{sale.amount}</td><td><form action=\"/parquet/update\" method=\"post\">" ++
        s!"<input type=\"hidden\" name=\"id\" value=\"{sale.id}\">" ++
        s!"<label>都市 <input name=\"city\" value=\"{Page.escapeHtml sale.city}\" maxlength=\"80\" required></label> " ++
        s!"<label>金額 <input type=\"number\" name=\"amount\" value=\"{sale.amount}\" min=\"0\" max=\"1000000000\" required></label> " ++
        "<button type=\"submit\">更新</button></form></td></tr>"
    pure
      ("<!doctype html><html lang=\"ja\"><head><meta charset=\"utf-8\">" ++
        "<title>DuckDBとParquet - LeanWebStudy</title></head><body>" ++
        "<p><a href=\"/\">LeanWebStudy</a></p>" ++
        "<h1>DuckDB CLIでParquetを読み書きする</h1>" ++
        "<p>売上データをParquetファイルに保存し、追加・更新した内容はサーバー再起動後も残ります。" ++
        "DuckDB CLIで読み書きし、都市ごとの集計も表示します。</p>" ++
        "<p>結果はJSON出力として受け取り、Leanの型へ変換して表示しています。" ++
        "更新時は新しいParquetファイルを作成してから置き換えます。</p>" ++
        "<h2>売上を追加</h2>" ++
        "<form action=\"/parquet/add\" method=\"post\">" ++
        "<label>都市 <input name=\"city\" maxlength=\"80\" required></label> " ++
        "<label>金額 <input type=\"number\" name=\"amount\" min=\"0\" max=\"1000000000\" required></label> " ++
        "<button type=\"submit\">追加</button></form>" ++
        "<h2>売上を更新</h2>" ++
        "<table><thead><tr><th>ID</th><th>都市</th><th>金額</th><th>編集</th></tr></thead>" ++
        s!"<tbody>{String.join saleRows.toList}</tbody></table>" ++
        "<h2>都市ごとの集計</h2>" ++
        "<table><thead><tr><th>都市</th><th>注文数</th><th>売上合計</th></tr></thead>" ++
        s!"<tbody>{String.join totalRows.toList}</tbody></table>" ++
        "<p><a href=\"/parquet-ffi/\">C API版（C FFI）を見る</a> / " ++
        "<a href=\"/\">習作一覧へ戻る</a></p></body></html>")
