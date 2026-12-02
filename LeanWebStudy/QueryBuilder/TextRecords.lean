import LeanWebStudy.QueryBuilder

namespace LeanWebStudy.QueryBuilder.TextRecords

def recordId : Field := { name := "record_id", type := .int64, nullable := true }
def text : Field := { name := "text", type := .string, nullable := true }

abbrev Input : Schema := [recordId, text]

structure TextRecord where
  recordId : Option Int
  text : Option String
  deriving BEq, Repr

def TextRecord.ofRow (row : Row Input) : TextRecord :=
  { recordId := row.get (col TextRecords.recordId), text := row.get (col TextRecords.text) }

def byRecordId (file : System.FilePath) (id : Int) : Query Input :=
  let input : Query Input := .parquet Input file
  input.filter (Predicate.int64Eq (col recordId) id)

def fetch (connection : LeanWebStudy.ParquetFFI.Connection)
    (file : System.FilePath) (id : Int) : IO (Array TextRecord) := do
  let rows ← (byRecordId file id).execute connection
  pure (rows.map TextRecord.ofRow)

structure Summary where
  records : Nat := 0
  missingTexts : Nat := 0
  totalLength : Nat := 0
  deriving BEq, Repr

def summarize (records : Array TextRecord) : Summary :=
  records.foldl (fun summary record =>
    match record.text with
    | none => { summary with
        records := summary.records + 1
        missingTexts := summary.missingTexts + 1 }
    | some value => { summary with
        records := summary.records + 1
        totalLength := summary.totalLength + value.length }) {}

end LeanWebStudy.QueryBuilder.TextRecords
