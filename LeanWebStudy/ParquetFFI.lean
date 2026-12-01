import LeanWebStudy.Parquet

/-!
DuckDB C API backend for the Parquet sample. It serves the same
`data/sales.parquet` file as the CLI backend in `LeanWebStudy.Parquet`,
but keeps one in-process DuckDB connection instead of spawning the
`duckdb` executable, and binds user values as statement parameters
instead of building SQL literals.
-/

namespace LeanWebStudy.ParquetFFI

inductive Value where
  | text (value : String)
  | integer (value : Int)
  deriving BEq, Repr

private opaque ConnectionImpl : NonemptyType

def Connection : Type := ConnectionImpl.type

instance : Nonempty Connection := ConnectionImpl.property

@[extern "leanwebstudy_duckdb_open_memory"]
opaque Connection.openMemory : IO Connection

@[extern "leanwebstudy_duckdb_execute"]
private opaque Connection.executeNative (connection : @& Connection)
    (sql : @& String) (params : @& Array Value) : IO (Array (Array Value))

-- The bridge binds integers with duckdb_bind_int64, whereas Lean's Int is unbounded.
def Connection.execute (connection : Connection) (sql : String)
    (params : Array Value := #[]) : IO (Array (Array Value)) := do
  for param in params do
    if let .integer value := param then
      if value < -9223372036854775808 || value > 9223372036854775807 then
        throw (IO.userError "SQL parameter is outside DuckDB's signed 64-bit integer range")
  connection.executeNative sql params

private def sqlStringLiteral (value : String) : String :=
  "'" ++ value.replace "'" "''" ++ "'"

-- Only the app-controlled file path is embedded as a literal; DuckDB cannot
-- bind parameters inside COPY targets. User values travel as bound parameters.
private def dataFileLiteral : String :=
  sqlStringLiteral Parquet.dataFile.toString

def analyzeFile (connection : Connection) (file : System.FilePath) :
    IO (Array Parquet.SalesTotal) := do
  discard <| connection.execute (Parquet.analysisNullCheckSql file)
  let rows ← connection.execute (Parquet.analysisSql file)
  rows.mapM fun row =>
    match row.toList with
    | [.text city, .integer orders, .integer revenue] => do
      let some orders := orders.toNat? |
        throw (IO.userError "City order count must be non-negative")
      let some revenue := revenue.toNat? |
        throw (IO.userError "City revenue must be non-negative")
      pure { city, orders, revenue : Parquet.SalesTotal }
    | _ => throw (IO.userError "Unexpected DuckDB analysis result")

def allSales (connection : Connection) : IO (Array Parquet.Sale) := do
  let rows ← connection.execute
    s!"SELECT id, city, amount FROM read_parquet({dataFileLiteral}) ORDER BY id"
  rows.mapM fun row =>
    match row.toList with
    | [.integer id, .text city, .integer amount] => do
      let some id := id.toNat? | throw (IO.userError "Sale id must be non-negative")
      let some amount := amount.toNat? |
        throw (IO.userError "Sale amount must be non-negative")
      pure { id, city, amount : Parquet.Sale }
    | _ => throw (IO.userError "Unexpected DuckDB sales query result")

def salesByCity (connection : Connection) : IO (Array Parquet.SalesTotal) := do
  let rows ← connection.execute
    (s!"SELECT city, CAST(count(*) AS BIGINT) AS orders, " ++
      s!"CAST(sum(amount) AS BIGINT) AS revenue " ++
      s!"FROM read_parquet({dataFileLiteral}) GROUP BY city ORDER BY city")
  rows.mapM fun row =>
    match row.toList with
    | [.text city, .integer orders, .integer revenue] => do
      let some orders := orders.toNat? |
        throw (IO.userError "City order count must be non-negative")
      let some revenue := revenue.toNat? |
        throw (IO.userError "City revenue must be non-negative")
      pure { city, orders, revenue : Parquet.SalesTotal }
    | _ => throw (IO.userError "Unexpected DuckDB totals query result")

private def writeSalesFile (connection : Connection) (sales : Array Parquet.Sale) :
    IO Unit := do
  IO.FS.createDirAll (Parquet.dataFile.parent.getD ".")
  let stagingFile := System.FilePath.mk (Parquet.dataFile.toString ++ ".next")
  if ← stagingFile.pathExists then
    IO.FS.removeFile stagingFile
  try
    let _ ← connection.execute
      "CREATE OR REPLACE TEMP TABLE sales_out (id INTEGER, city VARCHAR, amount INTEGER)"
    for sale in sales do
      let _ ← connection.execute "INSERT INTO sales_out VALUES (?, ?, ?)"
        #[.integer (Int.ofNat sale.id), .text sale.city,
          .integer (Int.ofNat sale.amount)]
    let _ ← connection.execute
      s!"COPY sales_out TO {sqlStringLiteral stagingFile.toString} (FORMAT PARQUET)"
    IO.FS.rename stagingFile Parquet.dataFile
  finally
    let _ ← connection.execute "DROP TABLE IF EXISTS sales_out"
    if ← stagingFile.pathExists then
      IO.FS.removeFile stagingFile

def addSale (connection : Connection) (city : String) (amount : Nat) :
    IO (Except String Parquet.Sale) := do
  let sales ← allSales connection
  match Parquet.appendSale sales city amount with
  | .error error => return .error error
  | .ok updated =>
    writeSalesFile connection updated
    match updated.back? with
    | some sale => return .ok sale
    | none => throw (IO.userError "Adding a sale unexpectedly produced an empty result")

def updateSale (connection : Connection) (id : Nat) (city : String) (amount : Nat) :
    IO (Except String Unit) := do
  let sales ← allSales connection
  match Parquet.replaceSale sales id city amount with
  | .error error => return .error error
  | .ok updated =>
    writeSalesFile connection updated
    return .ok ()

end LeanWebStudy.ParquetFFI
