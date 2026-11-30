import Lean

namespace LeanWebStudy.Parquet

structure SalesTotal where
  city : String
  orders : Nat
  revenue : Nat
  deriving Lean.FromJson, BEq, Repr

def decodeSalesTotals (output : String) : Except String (Array SalesTotal) :=
  Lean.Json.parse output >>= Lean.fromJson?

private def sqlStringLiteral (value : String) : String :=
  "'" ++ value.replace "'" "''" ++ "'"

private def runDuckDB (sql : String) : IO String := do
  let result ← IO.Process.output {
    cmd := "duckdb"
    args := #["-json", "-c", sql]
  }
  if result.exitCode != 0 then
    throw (IO.userError
      s!"DuckDB CLI failed with exit code {result.exitCode}:\n{result.stderr}{result.stdout}")
  unless result.stderr.isEmpty do IO.eprint result.stderr
  return result.stdout

def salesByCity : IO (Array SalesTotal) := do
  let directory ← IO.FS.createTempDir
  try
    let parquetFile := directory / "sales.parquet"
    let fileLiteral := sqlStringLiteral parquetFile.toString
    let writeSql := s!"COPY (SELECT * FROM (VALUES
      ('東京', 1200),
      ('京都', 800),
      ('東京', 1500),
      ('大阪', 950)
    ) AS sales(city, amount)) TO {fileLiteral} (FORMAT PARQUET)"
    let _ ← runDuckDB writeSql
    let querySql := s!"SELECT city, count(*) AS orders, sum(amount) AS revenue
      FROM read_parquet({fileLiteral})
      GROUP BY city
      ORDER BY city"
    let output ← runDuckDB querySql
    match decodeSalesTotals output with
    | .ok totals => return totals
    | .error error =>
      throw (IO.userError s!"Could not decode DuckDB JSON output: {error}")
  finally
    IO.FS.removeDirAll directory

end LeanWebStudy.Parquet
