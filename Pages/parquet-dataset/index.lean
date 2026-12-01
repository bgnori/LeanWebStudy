import LeanWebStudy.Page

open LeanWebStudy

def main : IO Unit :=
  Page.run fun context => do
    let rows := context.parquetTotals.map fun total =>
      s!"<tr><th scope=\"row\">{Page.escapeHtml total.city}</th>" ++
        s!"<td>{total.orders}</td><td>{total.revenue}</td></tr>"
    pure
      ("<!doctype html><html lang=\"ja\"><head><meta charset=\"utf-8\">" ++
        "<title>Lean DatasetとParquet分析 - LeanWebStudy</title></head><body>" ++
        "<p><a href=\"/\">LeanWebStudy</a></p>" ++
        "<h1>Lean DatasetでParquetを分析する</h1>" ++
        "<p>３方式が同じ <code>data/sales-analysis.parquet</code> を読みます。" ++
        "この方式はDuckDBで読み込み、LeanのDatasetで選択・抽出・集計・ソートを行います。</p>" ++
        "<p>都市または金額にNULLがあればエラー。金額1,000以上の行を対象に、" ++
        "都市別の件数と合計を計算し、合計降順・都市名昇順で上位10都市を表示します。" ++
        "合計がInt32範囲を超える場合はエラーです。</p>" ++
        "<p>読込結果はnullableとして扱い、対象列の欠損を明示的に検査します。" ++
        "全件をメモリーへ読み込むため、大容量データ向けの性能は保証しません。</p>" ++
        "<h2>都市別売上分析</h2>" ++
        "<table><thead><tr><th>都市</th><th>注文数</th><th>売上合計</th></tr></thead>" ++
        s!"<tbody>{String.join rows.toList}</tbody></table>" ++
        "<p><a href=\"/parquet/\">CLI版</a> / " ++
        "<a href=\"/parquet-ffi/\">C API版</a> / " ++
        "<a href=\"/\">習作一覧へ戻る</a></p></body></html>")
