import LeanWebStudy.Page
import LeanWebStudy.Parquet

open LeanWebStudy

def main : IO Unit :=
  Page.run fun _ => do
    let totals ← Parquet.salesByCity
    let rows := totals.map fun total =>
      s!"<tr><th scope=\"row\">{Page.escapeHtml total.city}</th>" ++
        s!"<td>{total.orders}</td><td>{total.revenue}</td></tr>"
    pure
      ("<!doctype html><html lang=\"ja\"><head><meta charset=\"utf-8\">" ++
        "<title>DuckDBとParquet - LeanWebStudy</title></head><body>" ++
        "<p><a href=\"/\">LeanWebStudy</a></p>" ++
        "<h1>DuckDB CLIでParquetを読む</h1>" ++
        "<p>合成した売上データを一時Parquetファイルへ書き出し、" ++
        "DuckDB CLIで読み戻して都市ごとに集計します。書き出しと集計でCLIを2回起動します。</p>" ++
        "<p>結果はJSON出力として受け取り、Leanの型へ変換して表示しています。" ++
        "一時ファイルはリクエストごとに作成し、処理後に削除します。</p>" ++
        "<table><thead><tr><th>都市</th><th>注文数</th><th>売上合計</th></tr></thead>" ++
        s!"<tbody>{String.join rows.toList}</tbody></table>" ++
        "<p><a href=\"/\">習作一覧へ戻る</a></p></body></html>")
