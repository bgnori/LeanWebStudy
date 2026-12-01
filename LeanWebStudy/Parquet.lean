import Lean

namespace LeanWebStudy.Parquet

structure Sale where
  id : Nat
  city : String
  amount : Nat
  deriving Lean.FromJson, Lean.ToJson, BEq, Repr

structure SalesTotal where
  city : String
  orders : Nat
  revenue : Nat
  deriving Lean.FromJson, BEq, Repr

def decodeSales (output : String) : Except String (Array Sale) :=
  Lean.Json.parse output >>= Lean.fromJson?

def decodeSalesTotals (output : String) : Except String (Array SalesTotal) :=
  Lean.Json.parse output >>= Lean.fromJson?

def dataFile : System.FilePath := "data/sales.parquet"

def analysisFile : System.FilePath := "data/sales-analysis.parquet"

private def sqlStringLiteral (value : String) : String :=
  "'" ++ value.replace "'" "''" ++ "'"

def analysisNullCheckSql (file : System.FilePath) : String :=
  s!"SELECT CASE WHEN count(*) FILTER (WHERE city IS NULL OR amount IS NULL) > 0 " ++
    s!"THEN error('analysis city and amount must not be NULL') ELSE 0 END AS validation " ++
    s!"FROM read_parquet({sqlStringLiteral file.toString})"

def analysisSql (file : System.FilePath) : String :=
  s!"SELECT city, CAST(count(*) AS BIGINT) AS orders, " ++
    s!"CAST(sum(amount) AS INTEGER) AS revenue " ++
    s!"FROM read_parquet({sqlStringLiteral file.toString}) " ++
    "WHERE amount >= 1000 GROUP BY city " ++
    "ORDER BY revenue DESC, city ASC LIMIT 10"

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

def ensureAnalysisInitialized : IO Unit := do
  IO.FS.createDirAll (analysisFile.parent.getD ".")
  unless ← analysisFile.pathExists do
    let staging := System.FilePath.mk (analysisFile.toString ++ ".next")
    if ← staging.pathExists then
      throw (IO.userError s!"Analysis staging file already exists: {staging}")
    try
      let _ ← runDuckDB <|
        "COPY (SELECT id::INTEGER AS id, city::VARCHAR AS city, amount::INTEGER AS amount " ++
        "FROM (VALUES (1, 'Tokyo', 1200), (2, 'Tokyo', 1500), " ++
        "(3, 'Kyoto', 800), (4, 'Kyoto', 1000), (5, 'Osaka', 1800), " ++
        "(6, 'Sapporo', 1600), (7, 'Fukuoka', 1600), (8, 'Kobe', 1500), " ++
        "(9, 'Sendai', 1400), (10, 'Nara', 1300), (11, 'Nagoya', 1200), " ++
        "(12, 'Hiroshima', 1100), (13, 'Kanazawa', 1000), (14, 'Okinawa', 1000), " ++
        "(15, 'Kumamoto', 1000)) AS sales(id, city, amount)) TO " ++
        s!"{sqlStringLiteral staging.toString} (FORMAT PARQUET)"
      IO.FS.rename staging analysisFile
    finally
      if ← staging.pathExists then IO.FS.removeFile staging

def analyzeFile (file : System.FilePath) : IO (Array SalesTotal) := do
  discard <| runDuckDB (analysisNullCheckSql file)
  let output ← runDuckDB (analysisSql file)
  -- DuckDB CLI emits no JSON for an empty result set.
  if output.trimAscii.isEmpty then return #[]
  match decodeSalesTotals output with
  | .ok totals => pure totals
  | .error error => throw (IO.userError s!"Could not decode analysis result: {error}")

def validateSale (city : String) (amount : Nat) : Except String String := do
  let city := city.trimAscii.toString
  unless !city.isEmpty do throw "city must not be empty"
  unless city.length <= 80 do throw "city must not exceed 80 characters"
  unless amount <= 1000000000 do throw "amount must not exceed 1000000000"
  return city

def appendSale (sales : Array Sale) (city : String) (amount : Nat) :
    Except String (Array Sale) := do
  let city ← validateSale city amount
  let nextId := (sales.map (·.id)).foldl max 0 + 1
  return sales.push { id := nextId, city, amount }

def replaceSale (sales : Array Sale) (id : Nat) (city : String) (amount : Nat) :
    Except String (Array Sale) := do
  let city ← validateSale city amount
  let some index := sales.findIdx? (·.id == id)
    | throw "sale not found"
  return sales.set! index { id, city, amount }

private def writeSalesFile (sales : Array Sale) : IO Unit := do
  let parent := dataFile.parent.getD "."
  IO.FS.createDirAll parent
  let stagingFile := System.FilePath.mk (dataFile.toString ++ ".next")
  if ← stagingFile.pathExists then
    IO.FS.removeFile stagingFile
  try
    let rows := String.intercalate ",\n" (sales.toList.map fun sale =>
      s!"({sale.id}, {sqlStringLiteral sale.city}, {sale.amount})")
    let sql := s!"COPY (SELECT * FROM (VALUES {rows}) AS sales(id, city, amount)) TO
      {sqlStringLiteral stagingFile.toString} (FORMAT PARQUET)"
    let _ ← runDuckDB sql
    IO.FS.rename stagingFile dataFile
  finally
    if ← stagingFile.pathExists then
      IO.FS.removeFile stagingFile

def ensureInitialized : IO Unit := do
  IO.FS.createDirAll (dataFile.parent.getD ".")
  unless ← dataFile.pathExists do
    let initial : Array Sale := #[
      { id := 1, city := "東京", amount := 1200 },
      { id := 2, city := "京都", amount := 800 },
      { id := 3, city := "東京", amount := 1500 },
      { id := 4, city := "大阪", amount := 950 }]
    writeSalesFile initial

def allSales : IO (Array Sale) := do
  let sql := s!"SELECT id, city, amount FROM read_parquet(
    {sqlStringLiteral dataFile.toString}) ORDER BY id"
  let output ← runDuckDB sql
  match decodeSales output with
  | .ok sales => return sales
  | .error error => throw (IO.userError s!"Could not decode Parquet sales: {error}")

def addSale (city : String) (amount : Nat) : IO (Except String Sale) := do
  let sales ← allSales
  match appendSale sales city amount with
  | .error error => return .error error
  | .ok updated =>
    writeSalesFile updated
    match updated.back? with
    | some sale => return .ok sale
    | none => throw (IO.userError "Adding a sale unexpectedly produced an empty result")

def updateSale (id : Nat) (city : String) (amount : Nat) :
    IO (Except String Unit) := do
  let sales ← allSales
  match replaceSale sales id city amount with
  | .error error => return .error error
  | .ok updated =>
    writeSalesFile updated
    return .ok ()

def salesByCity : IO (Array SalesTotal) := do
  let querySql := s!"SELECT city, count(*) AS orders, sum(amount) AS revenue
    FROM read_parquet({sqlStringLiteral dataFile.toString})
    GROUP BY city
    ORDER BY city"
  let output ← runDuckDB querySql
  match decodeSalesTotals output with
  | .ok totals => return totals
  | .error error =>
    throw (IO.userError s!"Could not decode DuckDB JSON output: {error}")

end LeanWebStudy.Parquet
