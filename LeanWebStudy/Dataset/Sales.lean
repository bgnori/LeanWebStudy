import LeanWebStudy.Dataset
import LeanWebStudy.Dataset.DuckDB
import LeanWebStudy.Parquet
import LeanWebStudy.ParquetFFI

namespace LeanWebStudy.Dataset.Sales

open LeanWebStudy.Dataset

structure Table where
  ids : Array Int
  cities : Array String
  amounts : Array Int
  columnOrder : Array String
  deriving BEq, Repr

def schema : Schema := { fields := #[
  { name := "id", type := .int32, nullable := false },
  { name := "city", type := .string, nullable := false },
  { name := "amount", type := .int32, nullable := false }] }

private def expectedField (name : String) : Option Field :=
  schema.fields.find? (·.name == name)

def fromDataset (dataset : Dataset) : Except String Table := do
  if dataset.schema.fields.size != schema.fields.size then
    throw "sales schema must contain exactly id, city, and amount"
  for field in schema.fields do
    let some index := dataset.schema.fields.findIdx? (·.name == field.name)
      | throw s!"missing sales column: {field.name}"
    let actual := dataset.schema.fields[index]!
    if actual.type != field.type then throw s!"sales column type mismatch: {field.name}"
    if actual.nullable != field.nullable then
      throw s!"sales column NULL constraint mismatch: {field.name}"
  for field in dataset.schema.fields do
    if (expectedField field.name).isNone then
      throw s!"unexpected sales column: {field.name}"
  let idIndex := (dataset.schema.fields.findIdx? (·.name == "id")).getD 0
  let cityIndex := (dataset.schema.fields.findIdx? (·.name == "city")).getD 0
  let amountIndex := (dataset.schema.fields.findIdx? (·.name == "amount")).getD 0
  let .int32s ids := dataset.columns[idIndex]!
    | throw "sales id column has an invalid representation"
  let .strings cities := dataset.columns[cityIndex]!
    | throw "sales city column has an invalid representation"
  let .int32s amounts := dataset.columns[amountIndex]!
    | throw "sales amount column has an invalid representation"
  let ids ← ids.mapM fun value => do
    let some value := value | throw "sales id must not be NULL"
    if value < 1 then throw "sales id must be positive"
    pure value
  let cities ← cities.mapM fun value => do
    let some value := value | throw "sales city must not be NULL"
    pure value
  let amounts ← amounts.mapM fun value => do
    let some value := value | throw "sales amount must not be NULL"
    let some _ := value.toNat? | throw "sales amount must not be non-negative"
    pure value
  for index in [:ids.size] do
    let some amount := amounts[index]!.toNat? | throw "sales amount must not be non-negative"
    let _ ← LeanWebStudy.Parquet.validateSale cities[index]! amount
  return {
    ids
    cities
    amounts
    columnOrder := dataset.schema.fields.map Field.name }

def toDataset (table : Table) : Except String Dataset := do
  if table.ids.size != table.cities.size || table.ids.size != table.amounts.size then
    throw "sales column length mismatch"
  let expectedNames := #["id", "city", "amount"]
  if table.columnOrder.size != schema.fields.size ||
      table.columnOrder.any (!expectedNames.contains ·) ||
      expectedNames.any (!table.columnOrder.contains ·) then
    throw "sales column order is invalid"
  let orderedFields ← table.columnOrder.mapM fun name => do
    let some field := expectedField name | throw s!"unknown sales column: {name}"
    pure field
  let mut rows := #[]
  for rowIndex in [:table.ids.size] do
    if table.ids[rowIndex]! < 1 then throw "sales id must be positive"
    let some amount := table.amounts[rowIndex]!.toNat? |
      throw "sales amount must be non-negative"
    let _ ← LeanWebStudy.Parquet.validateSale table.cities[rowIndex]! amount
    let values := table.columnOrder.map fun name =>
      if name == "id" then some (.int32 table.ids[rowIndex]!)
      else if name == "city" then some (.string table.cities[rowIndex]!)
      else some (.int32 table.amounts[rowIndex]!)
    rows := rows.push values
  Dataset.fromRows { fields := orderedFields } rows

def requireSalesNonNull (dataset : Dataset) : Except String Dataset := do
  let dataset ← dataset.requireNonNull "id"
  let dataset ← dataset.requireNonNull "city"
  dataset.requireNonNull "amount"

def toSales (table : Table) : Except String (Array LeanWebStudy.Parquet.Sale) :=
  (Array.range table.ids.size).mapM fun index => do
    let some id := table.ids[index]!.toNat? | throw "sales id must be positive"
    if id == 0 then throw "sales id must be positive"
    let some amount := table.amounts[index]!.toNat? |
      throw "sales amount must be non-negative"
    let city ← LeanWebStudy.Parquet.validateSale table.cities[index]! amount
    pure { id, city, amount : LeanWebStudy.Parquet.Sale }

def append (table : Table) (city : String) (amount : Nat) :
    Except String (Table × LeanWebStudy.Parquet.Sale) := do
  let city ← LeanWebStudy.Parquet.validateSale city amount
  let nextId := table.ids.foldl max 0 + 1
  if nextId > 2147483647 then throw "sale id exceeds Int32 range"
  let dataset ← toDataset table
  let row := table.columnOrder.map fun name =>
    if name == "id" then some (.int32 nextId)
    else if name == "city" then some (.string city)
    else some (.int32 amount)
  let single ← Dataset.fromRows dataset.schema #[row]
  let appended ← Dataset.appendRows dataset single
  let table ← fromDataset appended
  let some nextIdNat := nextId.toNat? | throw "sale id must be positive"
  let sale : LeanWebStudy.Parquet.Sale := { id := nextIdNat, city, amount }
  return (table, sale)

def replace (table : Table) (id : Nat) (city : String) (amount : Nat) :
    Except String Table := do
  let city ← LeanWebStudy.Parquet.validateSale city amount
  let some index := table.ids.findIdx? (· == Int.ofNat id)
    | throw "sale not found"
  let mut updated := table
  updated := { updated with cities := updated.cities.set! index city }
  updated := { updated with amounts := updated.amounts.set! index (Int.ofNat amount) }
  return updated

private def decodeTotals (dataset : Dataset) :
    Except String (Array LeanWebStudy.Parquet.SalesTotal) :=
  (Array.range dataset.rowCount).mapM fun index => do
    let row ← dataset.row index
    match row.toList with
    | [some (.string city), some (.int64 orders), some (.int32 revenue)] =>
      let some orders := orders.toNat? | throw "order count cannot be negative"
      let some revenue := revenue.toNat? | throw "sales revenue cannot be negative"
      pure { city, orders, revenue : LeanWebStudy.Parquet.SalesTotal }
    | _ => throw "unexpected grouped sales result"

def totals (table : Table) : Except String (Array LeanWebStudy.Parquet.SalesTotal) := do
  let dataset ← toDataset table
  let grouped ← Dataset.groupBy dataset #["city"] #[
    { name := "orders", kind := .countRows },
    { name := "revenue", kind := .sum, column := some "amount",
      nullPolicy := some .reject }]
  let ordered ← Dataset.sort grouped "city"
  decodeTotals ordered

def analyze (dataset : Dataset) : Except String (Array LeanWebStudy.Parquet.SalesTotal) := do
  let dataset ← dataset.select #["city", "amount"]
  let dataset ← dataset.requireNonNull "city"
  let dataset ← dataset.requireNonNull "amount"
  let selected ← dataset.filter
    (.greaterOrEqual (.column "amount") (.literal (.int32 1000)))
  let grouped ← selected.groupBy #["city"] #[
    { name := "orders", kind := .countRows },
    { name := "revenue", kind := .sum, column := some "amount",
      nullPolicy := some .reject }]
  let sorted ← grouped.sortBy #[
    { name := "revenue", ascending := false },
    { name := "city" }]
  let result ← sorted.limit 10
  decodeTotals result

def analyzeFile (connection : LeanWebStudy.ParquetFFI.Connection)
    (file : System.FilePath) : IO (Array LeanWebStudy.Parquet.SalesTotal) := do
  let dataset ← LeanWebStudy.Dataset.DuckDB.readParquet connection file
  match analyze dataset with
  | .ok totals => pure totals
  | .error error => throw (IO.userError s!"Could not analyze sales Dataset: {error}")

private def load (connection : LeanWebStudy.ParquetFFI.Connection) :
    IO Table := do
  let dataset ← LeanWebStudy.Dataset.DuckDB.readParquet connection
    LeanWebStudy.Dataset.DuckDB.dataFile
  let dataset ← match requireSalesNonNull dataset with
    | .ok dataset => pure dataset
    | .error error => throw (IO.userError s!"Invalid sales Dataset: {error}")
  match fromDataset dataset with
  | .ok table => pure table
  | .error error => throw (IO.userError s!"Invalid typed sales schema: {error}")

def ensureInitialized (connection : LeanWebStudy.ParquetFFI.Connection) : IO Unit := do
  IO.FS.createDirAll (LeanWebStudy.Dataset.DuckDB.dataFile.parent.getD ".")
  unless ← LeanWebStudy.Dataset.DuckDB.dataFile.pathExists do
    let initial : Table := {
      ids := #[1, 2, 3, 4]
      cities := #["東京", "京都", "東京", "大阪"]
      amounts := #[1200, 800, 1500, 950]
      columnOrder := #["id", "city", "amount"] }
    let dataset ← match toDataset initial with
      | .ok dataset => pure dataset
      | .error error => throw (IO.userError s!"Invalid initial sales Dataset: {error}")
    LeanWebStudy.Dataset.DuckDB.writeParquet connection
      LeanWebStudy.Dataset.DuckDB.dataFile dataset

def allSales (connection : LeanWebStudy.ParquetFFI.Connection) :
    IO (Array LeanWebStudy.Parquet.Sale) := do
  toSales (← load connection) |> fun result =>
    match result with
    | .ok sales => pure sales
    | .error error => throw (IO.userError error)

def salesByCity (connection : LeanWebStudy.ParquetFFI.Connection) :
    IO (Array LeanWebStudy.Parquet.SalesTotal) := do
  match totals (← load connection) with
  | .ok totals => pure totals
  | .error error => throw (IO.userError error)

def addSale (connection : LeanWebStudy.ParquetFFI.Connection)
    (city : String) (amount : Nat) :
    IO (Except String LeanWebStudy.Parquet.Sale) := do
  let table ← load connection
  match append table city amount with
  | .error error => pure (.error error)
  | .ok (updated, sale) =>
    let dataset ← match toDataset updated with
      | .ok dataset => pure dataset
      | .error error => throw (IO.userError error)
    LeanWebStudy.Dataset.DuckDB.writeParquet connection
      LeanWebStudy.Dataset.DuckDB.dataFile dataset
    pure (.ok sale)

def updateSale (connection : LeanWebStudy.ParquetFFI.Connection)
    (id : Nat) (city : String) (amount : Nat) : IO (Except String Unit) := do
  let table ← load connection
  match replace table id city amount with
  | .error error => pure (.error error)
  | .ok updated =>
    let dataset ← match toDataset updated with
      | .ok dataset => pure dataset
      | .error error => throw (IO.userError error)
    LeanWebStudy.Dataset.DuckDB.writeParquet connection
      LeanWebStudy.Dataset.DuckDB.dataFile dataset
    pure (.ok ())

end LeanWebStudy.Dataset.Sales
