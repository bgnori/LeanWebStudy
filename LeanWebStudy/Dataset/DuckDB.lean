import LeanWebStudy.Dataset
import LeanWebStudy.ParquetFFI

namespace LeanWebStudy.Dataset.DuckDB

open LeanWebStudy.Dataset

structure ColumnInfo where
  name : String
  type : DataType
  nullable : Bool
  deriving BEq, Repr

structure QueryResult where
  columns : Array ColumnInfo
  rows : Array (Array (Option Value))
  deriving BEq, Repr

@[extern "leanwebstudy_duckdb_dataset_execute"]
private opaque executeNative (connection : @& LeanWebStudy.ParquetFFI.Connection)
    (sql : @& String) (params : @& Array (Option Value)) : IO QueryResult

def executeDataset (connection : LeanWebStudy.ParquetFFI.Connection)
    (sql : String) (params : Array (Option Value) := #[]) : IO QueryResult := do
  for param in params do
    match param with
    | some (.int32 value) =>
      if value < -2147483648 || value > 2147483647 then
        throw (IO.userError "Dataset Int32 parameter is outside its signed range")
    | some (.int64 value) =>
      if value < -9223372036854775808 || value > 9223372036854775807 then
        throw (IO.userError "Dataset Int64 parameter is outside its signed range")
    | _ => pure ()
  executeNative connection sql params

def dataFile : System.FilePath := "data/sales-dataset.parquet"

private def sqlStringLiteral (value : String) : String :=
  "'" ++ value.replace "'" "''" ++ "'"

private def sqlIdentifier (value : String) : String :=
  "\"" ++ value.replace "\"" "\"\"" ++ "\""

private def duckType : DataType → String
  | .bool => "BOOLEAN"
  | .int32 => "INTEGER"
  | .int64 => "BIGINT"
  | .string => "VARCHAR"

private def stringSqlLiteral (value : String) : String := Id.run do
  let hexDigits := "0123456789abcdef".toList.toArray
  let bytes := value.toUTF8.data
  let mut encoded := ""
  for byte in bytes do
    let value := byte.toNat
    encoded := encoded.push hexDigits[value / 16]!
    encoded := encoded.push hexDigits[value % 16]!
  return s!"decode(from_hex('{encoded}'))"

private def valueSql : Option Value → String
  | none => "NULL"
  | some (.bool true) => "TRUE"
  | some (.bool false) => "FALSE"
  | some (.int32 value) => toString value
  | some (.int64 value) => toString value
  | some (.string value) => stringSqlLiteral value

def toDataset (result : QueryResult) : Except String Dataset := do
  let fields := result.columns.map fun column =>
    { name := column.name, type := column.type, nullable := column.nullable : Field }
  let schema : Schema := { fields }
  Dataset.fromRows schema result.rows

def readParquet (connection : LeanWebStudy.ParquetFFI.Connection)
    (file : System.FilePath) : IO Dataset := do
  let query := s!"SELECT * FROM read_parquet({sqlStringLiteral file.toString})"
  let result ← executeDataset connection query
  match toDataset result with
  | .ok dataset => pure dataset
  | .error error => throw (IO.userError s!"Could not decode Parquet dataset: {error}")

def writeParquet (connection : LeanWebStudy.ParquetFFI.Connection)
    (file : System.FilePath) (dataset : Dataset) : IO Unit := do
  match Dataset.create dataset.schema dataset.columns dataset.rowCount with
  | .error error => throw (IO.userError s!"Invalid Dataset: {error}")
  | .ok _ => pure ()
  if dataset.schema.fields.isEmpty then
    throw (IO.userError "Parquet output requires at least one column")
  let mut names := #[]
  for index in [:dataset.schema.fields.size] do
    names := names.push s!"column_{index}"
  let mut rows := #[]
  for rowIndex in [:dataset.rowCount] do
    let values ← match dataset.row rowIndex with
      | .ok values => pure values
      | .error error => throw (IO.userError error)
    let mut row := #[toString rowIndex]
    for columnIndex in [:values.size] do
      let field := dataset.schema.fields[columnIndex]!
      row := row.push s!"CAST({valueSql values[columnIndex]!} AS {duckType field.type})"
    rows := rows.push ("(" ++ String.intercalate ", " row.toList ++ ")")
  let projections := dataset.schema.fields.mapIdx fun index field =>
    s!"{sqlIdentifier s!"column_{index}"} AS {sqlIdentifier field.name}"
  let query := if rows.isEmpty then
    let emptyColumns := dataset.schema.fields.map fun field =>
      s!"CAST(NULL AS {duckType field.type}) AS {sqlIdentifier field.name}"
    "SELECT " ++ String.intercalate ", " emptyColumns.toList ++ " WHERE FALSE"
  else
    let valuesColumns := #["__dataset_row"] ++ names
    "SELECT " ++ String.intercalate ", " projections.toList ++
      " FROM (VALUES " ++ String.intercalate ", " rows.toList ++
      ") AS dataset_values(" ++ String.intercalate ", " (valuesColumns.map sqlIdentifier).toList ++
      ") ORDER BY \"__dataset_row\""
  let parent := file.parent.getD "."
  IO.FS.createDirAll parent
  let staging := System.FilePath.mk (file.toString ++ ".next")
  if ← staging.pathExists then IO.FS.removeFile staging
  try
    let _ ← executeDataset connection
      s!"COPY ({query}) TO {sqlStringLiteral staging.toString} (FORMAT PARQUET)"
    IO.FS.rename staging file
  finally
    if ← staging.pathExists then IO.FS.removeFile staging

end LeanWebStudy.Dataset.DuckDB
