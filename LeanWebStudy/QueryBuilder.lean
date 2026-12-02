import LeanWebStudy.Dataset.DuckDB

namespace LeanWebStudy.QueryBuilder

open LeanWebStudy.Dataset

structure Field where
  name : String
  type : DataType
  nullable : Bool
  deriving BEq, DecidableEq, Repr

abbrev Schema := List Field

inductive Column : Schema → Field → Type where
  | here : Column (field :: rest) field
  | there : Column rest field → Column (other :: rest) field

def Column.find? (name : String) : (schema : Schema) →
    Option (Sigma (fun field => Column schema field))
  | [] => none
  | field :: rest =>
    if field.name == name then some ⟨field, .here⟩
    else (Column.find? name rest).map fun ⟨field, column⟩ => ⟨field, .there column⟩

def Column.named {schema : Schema} (name : String)
    (found : (Column.find? name schema).isSome = true := by decide) :
    Column schema ((Column.find? name schema).get found).1 :=
  ((Column.find? name schema).get found).2

def col {schema : Schema} (field : Field)
    (found : (Column.find? field.name schema).isSome = true := by decide)
    (equal : ((Column.find? field.name schema).get found).1 = field := by decide) :
    Column schema field :=
  equal ▸ ((Column.find? field.name schema).get found).2

inductive Projection (input : Schema) : Schema → Type where
  | nil : Projection input []
  | cons (column : Column input field) (name : String)
      (tail : Projection input output) :
      Projection input ({ field with name } :: output)

structure SelectedColumn (schema : Schema) where
  field : Field
  column : Column schema field

def keep {schema : Schema} {field : Field} (column : Column schema field) :
    SelectedColumn schema :=
  ⟨field, column⟩

def Projection.ofColumns {schema : Schema} : (columns : List (SelectedColumn schema)) →
    Projection schema (columns.map SelectedColumn.field)
  | [] => .nil
  | ⟨_, column⟩ :: rest => .cons column _ (Projection.ofColumns rest)

structure SortKey (schema : Schema) where
  field : Field
  column : Column schema field
  ascending : Bool

def SortKey.ascColumn {schema : Schema} {field : Field}
    (column : Column schema field) : SortKey schema :=
  { field, column, ascending := true }

def SortKey.descColumn {schema : Schema} {field : Field}
    (column : Column schema field) : SortKey schema :=
  { field, column, ascending := false }

def SortKey.asc {schema : Schema} (name : String)
    (found : (Column.find? name schema).isSome = true := by decide) : SortKey schema :=
  SortKey.ascColumn (Column.named name found)

def SortKey.desc {schema : Schema} (name : String)
    (found : (Column.find? name schema).isSome = true := by decide) : SortKey schema :=
  SortKey.descColumn (Column.named name found)

inductive SumExpr (schema : Schema) where
  | int32 (column : Column schema { name := name, type := .int32, nullable := true }) :
      SumExpr schema

inductive AggregateExpr (schema : Schema) : DataType → Bool → Type where
  | countRows : AggregateExpr schema .int64 false
  | castSum (expression : SumExpr schema) : AggregateExpr schema .int64 true

structure AggregateItem (schema : Schema) where
  field : Field
  expression : AggregateExpr schema field.type field.nullable

def countRows {schema : Schema} : AggregateExpr schema .int64 false := .countRows

def sum {schema : Schema}
    (column : Column schema { name := name, type := .int32, nullable := true }) :
    SumExpr schema :=
  .int32 column

def SumExpr.castInt64 {schema : Schema} (expression : SumExpr schema) :
    AggregateExpr schema .int64 true :=
  .castSum expression

def AggregateExpr.as {schema : Schema} {type : DataType} {nullable : Bool}
    (expression : AggregateExpr schema type nullable) (field : Field)
    (typeMatches : field.type = type := by first | rfl | decide)
    (nullabilityMatches : field.nullable = nullable := by first | rfl | decide) : AggregateItem schema :=
  ⟨field, typeMatches ▸ nullabilityMatches ▸ expression⟩

inductive Predicate (schema : Schema) where
  | stringEq (column : Column schema { name := name, type := .string, nullable := nullable })
      (value : String)
  | int32Ge (column : Column schema { name := name, type := .int32, nullable := nullable })
      (value : Int)
  | int64Eq (column : Column schema { name := name, type := .int64, nullable := nullable })
      (value : Int)
  | int64Ge (column : Column schema { name := name, type := .int64, nullable := nullable })
      (value : Int)
  | and (left right : Predicate schema)

inductive JoinColumn (leftSchema rightSchema : Schema) where
  | left (column : Column leftSchema field) (name : String)
  | right (column : Column rightSchema field) (name : String)

def JoinColumn.field : JoinColumn leftSchema rightSchema → Field
  | .left (field := field) _ name => { field with name }
  | .right (field := field) _ name => { field with name }

def JoinColumn.keepLeft {leftSchema rightSchema : Schema} {field : Field}
    (column : Column leftSchema field) : JoinColumn leftSchema rightSchema :=
  .left column field.name

def JoinColumn.keepRight {leftSchema rightSchema : Schema} {field : Field}
    (column : Column rightSchema field) : JoinColumn leftSchema rightSchema :=
  .right column field.name

inductive Query : Schema → Type where
  | parquet (schema : Schema) (file : System.FilePath) : Query schema
  | filterInt32Ge (input : Query schema)
      (column : Column schema { name := name, type := .int32, nullable := true })
      (value : Int) : Query schema
  | filterInt64Ge (input : Query schema)
      (column : Column schema { name := name, type := .int64, nullable := nullable })
      (value : Int) : Query schema
  | filter (input : Query schema) (predicate : Predicate schema) : Query schema
  | select (input : Query schema) (columns : Projection schema output) : Query output
  | innerJoin (left : Query leftSchema) (right : Query rightSchema)
      (leftKey : Column leftSchema { name := leftName, type := type, nullable := leftNullable })
      (rightKey : Column rightSchema { name := rightName, type := type, nullable := rightNullable })
      (columns : List (JoinColumn leftSchema rightSchema)) :
      Query (columns.map JoinColumn.field)
  | aggregate (input : Query schema) (key : Column schema field)
      (keyName : String) (items : List (AggregateItem schema)) :
      Query ({ field with name := keyName } :: items.map AggregateItem.field)
  | orderBy (input : Query schema) (keys : List (SortKey schema)) : Query schema
  | limit (input : Query schema) (count : Nat) : Query schema

def Query.selectColumns (query : Query schema) (columns : List (SelectedColumn schema)) :
    Query (columns.map SelectedColumn.field) :=
  query.select (Projection.ofColumns columns)

structure Grouped (schema : Schema) (field : Field) where
  input : Query schema
  key : Column schema field

def Query.groupBy (input : Query schema) (key : Column schema field) : Grouped schema field :=
  ⟨input, key⟩

def Grouped.aggregateAs (grouped : Grouped schema field) (keyName : String)
    (items : List (AggregateItem schema)) :
    Query ({ field with name := keyName } :: items.map AggregateItem.field) :=
  .aggregate grouped.input grouped.key keyName items

def Grouped.aggregate (grouped : Grouped schema field) (items : List (AggregateItem schema)) :
    Query (field :: items.map AggregateItem.field) :=
  grouped.aggregateAs field.name items

def Query.groupSum (input : Query schema) (key : Column schema field)
    (amount : Column schema { name := amountName, type := .int32, nullable := true })
    (keyName countName sumName : String) :
    Query [{ field with name := keyName },
      { name := countName, type := .int64, nullable := false },
      { name := sumName, type := .int64, nullable := true }] :=
  (input.groupBy key).aggregateAs keyName [
    countRows.as { name := countName, type := .int64, nullable := false },
    (sum amount).castInt64.as { name := sumName, type := .int64, nullable := true }]

inductive Cell : DataType → Bool → Type where
  | null : Cell type true
  | bool (value : Bool) : Cell .bool nullable
  | int32 (value : Int) : Cell .int32 nullable
  | int64 (value : Int) : Cell .int64 nullable
  | string (value : String) : Cell .string nullable
  deriving Repr

inductive Row : Schema → Type where
  | nil : Row []
  | cons (head : Cell field.type field.nullable) (tail : Row rest) : Row (field :: rest)
  deriving Repr

def Cell.ScalarType : DataType → Type
  | .bool => Bool
  | .int32 => Int
  | .int64 => Int
  | .string => String

def Cell.LeanType (type : DataType) (nullable : Bool) : Type :=
  if nullable then Option (ScalarType type) else ScalarType type

def Cell.toLean : {type : DataType} → {nullable : Bool} →
    Cell type nullable → Cell.LeanType type nullable
  | _, true, .null => none
  | .bool, true, .bool value => some value
  | .bool, false, .bool value => value
  | .int32, true, .int32 value => some value
  | .int32, false, .int32 value => value
  | .int64, true, .int64 value => some value
  | .int64, false, .int64 value => value
  | .string, true, .string value => some value
  | .string, false, .string value => value

def Row.getCell : {schema : Schema} → {field : Field} →
    Row schema → Column schema field → Cell field.type field.nullable
  | _, _, .cons head _, .here => head
  | _, _, .cons _ tail, .there column => Row.getCell tail column

def Row.get {schema : Schema} {field : Field} (row : Row schema)
    (column : Column schema field) : Cell.LeanType field.type field.nullable :=
  (row.getCell column).toLean

private def quoteIdentifier (name : String) : String :=
  "\"" ++ name.replace "\"" "\"\"" ++ "\""

private def validateNames (schema : Schema) : Except String Unit := do
  let mut names : List String := []
  for field in schema do
    if field.name.isEmpty || field.name.contains '\x00' then
      throw "column name must not be empty or contain NUL"
    if names.contains field.name.toLower then
      throw s!"duplicate or ambiguous column name: {field.name}"
    names := field.name.toLower :: names

private def projectionSql : Projection input output → List String
  | .nil => []
  | @Projection.cons _ field _ _ name tail =>
    (quoteIdentifier field.name ++ " AS " ++ quoteIdentifier name) :: projectionSql tail

private def joinColumnSql : JoinColumn leftSchema rightSchema → String
  | .left (field := field) _ name =>
    "join_left." ++ quoteIdentifier field.name ++ " AS " ++ quoteIdentifier name
  | .right (field := field) _ name =>
    "join_right." ++ quoteIdentifier field.name ++ " AS " ++ quoteIdentifier name

private def sumSql : SumExpr schema → String
  | .int32 (name := name) _ => "sum(" ++ quoteIdentifier name ++ ")"

private def aggregateExprSql : {type : DataType} → {nullable : Bool} →
    AggregateExpr schema type nullable → String
  | _, _, .countRows => "count(*)"
  | _, _, .castSum expression => "CAST(" ++ sumSql expression ++ " AS BIGINT)"

private def aggregateSql (item : AggregateItem schema) : String :=
  aggregateExprSql item.expression ++ " AS " ++ quoteIdentifier item.field.name

private structure Rendered where
  sql : String
  params : Array (Option Value)

private def renderInt64Comparison (name operator : String) (value : Int) :
    Except String Rendered := do
  if value < -9223372036854775808 || value > 9223372036854775807 then
    throw "filter value is outside BIGINT range"
  pure { sql := s!"{quoteIdentifier name} {operator} ?::BIGINT", params := #[some (.int64 value)] }

private def renderPredicate : Predicate schema → Except String Rendered
  | .stringEq (name := name) _ value =>
    pure { sql := s!"{quoteIdentifier name} = ?::VARCHAR", params := #[some (.string value)] }
  | .int32Ge (name := name) _ value => do
    if value < -2147483648 || value > 2147483647 then
      throw "filter value is outside INTEGER range"
    pure { sql := s!"{quoteIdentifier name} >= ?::INTEGER", params := #[some (.int32 value)] }
  | .int64Eq (name := name) _ value => renderInt64Comparison name "=" value
  | .int64Ge (name := name) _ value => renderInt64Comparison name ">=" value
  | .and left right => do
    let left ← renderPredicate left
    let right ← renderPredicate right
    pure { sql := s!"({left.sql} AND {right.sql})", params := left.params ++ right.params }

private def applyFilter (input predicate : Rendered) : Rendered :=
  { sql := s!"SELECT * FROM ({input.sql}) AS source WHERE {predicate.sql}"
    params := input.params ++ predicate.params }

private def render : Query schema → Except String Rendered
  | .parquet schema file => do
    validateNames schema
    if schema.isEmpty then throw "input schema must not be empty"
    if schema.any (fun field => !field.nullable) then
      throw "input columns must be nullable"
    if file.toString.contains '\x00' then throw "file path must not contain NUL"
    let columns := schema.map (fun field => quoteIdentifier field.name)
    pure {
      sql := "SELECT " ++ String.intercalate ", " columns ++ " FROM read_parquet(?)"
      params := #[some (.string file.toString)] }
  | .filterInt32Ge input column value => do
    let predicate ← renderPredicate (.int32Ge column value)
    let result ← render input
    pure (applyFilter result predicate)
  | .filterInt64Ge input column value => do
    let predicate ← renderPredicate (.int64Ge column value)
    let result ← render input
    pure (applyFilter result predicate)
  | .filter input predicate => do
    let predicate ← renderPredicate predicate
    let result ← render input
    pure (applyFilter result predicate)
  | .select (output := output) input columns => do
    let result ← render input
    validateNames output
    let projections := projectionSql columns
    if projections.isEmpty then throw "projection must not be empty"
    pure { result with sql := "SELECT " ++ String.intercalate ", " projections ++
      s!" FROM ({result.sql}) AS source" }
  | .innerJoin left right (leftName := leftName) (rightName := rightName) _ _ columns => do
    let left ← render left
    let right ← render right
    validateNames (columns.map JoinColumn.field)
    if columns.isEmpty then throw "projection must not be empty"
    let projections := columns.map joinColumnSql
    pure {
      sql := "SELECT " ++ String.intercalate ", " projections ++
        s!" FROM ({left.sql}) AS join_left INNER JOIN ({right.sql}) AS join_right ON " ++
        s!"join_left.{quoteIdentifier leftName} = join_right.{quoteIdentifier rightName}"
      params := left.params ++ right.params }
  | .aggregate input (field := field) _ keyName items => do
    let result ← render input
    validateNames ({ field with name := keyName } :: items.map AggregateItem.field)
    let key := quoteIdentifier field.name
    let projections := (key ++ " AS " ++ quoteIdentifier keyName) :: items.map aggregateSql
    pure { result with sql := "SELECT " ++ String.intercalate ", " projections ++
      s!" FROM ({result.sql}) AS source GROUP BY {key}" }
  | .orderBy input keys => do
    let result ← render input
    if keys.isEmpty then throw "at least one sort key is required"
    let items := keys.map fun key =>
      let direction := if key.ascending then " ASC" else " DESC"
      let collation := if key.field.type == .string then " COLLATE \"binary\"" else ""
      quoteIdentifier key.field.name ++ collation ++ direction ++ " NULLS LAST"
    pure { result with sql := s!"SELECT * FROM ({result.sql}) AS source ORDER BY " ++
      String.intercalate ", " items }
  | .limit input count => do
    let result ← render input
    if count > 9223372036854775807 then throw "limit is outside BIGINT range"
    pure {
      sql := s!"SELECT * FROM ({result.sql}) AS source LIMIT ?::BIGINT"
      params := result.params.push (some (.int64 (Int.ofNat count))) }

private def sources : Query schema → List (System.FilePath × Schema)
  | .parquet schema file => [(file, schema)]
  | .filterInt32Ge input _ _ => sources input
  | .filterInt64Ge input _ _ => sources input
  | .filter input _ => sources input
  | .select input _ => sources input
  | .innerJoin left right _ _ _ => sources left ++ sources right
  | .aggregate input _ _ _ => sources input
  | .orderBy input _ => sources input
  | .limit input _ => sources input

private def sqlType : DataType → String
  | .bool => "BOOLEAN"
  | .int32 => "INTEGER"
  | .int64 => "BIGINT"
  | .string => "VARCHAR"

private def validateInput (expected : Schema) (result : DuckDB.QueryResult) : Except String Unit := do
  let mut actual : List (String × String) := []
  for row in result.rows do
    match row.toList with
    | some (.string name) :: some (.string type) :: _ => actual := (name, type) :: actual
    | _ => throw "invalid DuckDB input schema metadata"
  for field in expected do
    let matching := actual.filter (fun column => column.1.toLower == field.name.toLower)
    match matching with
    | [(name, type)] =>
      if name != field.name then throw s!"input column name mismatch: {field.name}"
      if type != sqlType field.type then
        throw s!"input column type mismatch: {field.name}: expected {sqlType field.type}, got {type}"
    | [] => throw s!"missing input column: {field.name}"
    | _ => throw s!"ambiguous input column: {field.name}"

private def decodeCell : (type : DataType) → (nullable : Bool) → Option Value →
    Except String (Cell type nullable)
  | .bool, true, value =>
    match value with
    | none => pure .null
    | some (.bool value) => pure (.bool value)
    | _ => throw "invalid BOOLEAN result"
  | .bool, false, value =>
    match value with
    | some (.bool value) => pure (.bool value)
    | _ => throw "invalid non-null BOOLEAN result"
  | .int32, true, value => do
    match value with
    | none => pure .null
    | some (.int32 value) =>
      if value < -2147483648 || value > 2147483647 then throw "INTEGER result out of range"
      pure (.int32 value)
    | _ => throw "invalid INTEGER result"
  | .int32, false, value => do
    match value with
    | some (.int32 value) =>
      if value < -2147483648 || value > 2147483647 then throw "INTEGER result out of range"
      pure (.int32 value)
    | _ => throw "invalid non-null INTEGER result"
  | .int64, true, value => do
    match value with
    | none => pure .null
    | some (.int64 value) =>
      if value < -9223372036854775808 || value > 9223372036854775807 then
        throw "BIGINT result out of range"
      pure (.int64 value)
    | _ => throw "invalid BIGINT result"
  | .int64, false, value => do
    match value with
    | some (.int64 value) =>
      if value < -9223372036854775808 || value > 9223372036854775807 then
        throw "BIGINT result out of range"
      pure (.int64 value)
    | _ => throw "invalid non-null BIGINT result"
  | .string, true, value =>
    match value with
    | none => pure .null
    | some (.string value) => pure (.string value)
    | _ => throw "invalid VARCHAR result"
  | .string, false, value =>
    match value with
    | some (.string value) => pure (.string value)
    | _ => throw "invalid non-null VARCHAR result"

private def decodeRow : (schema : Schema) → List (Option Value) → Except String (Row schema)
  | [], [] => pure .nil
  | field :: rest, value :: values =>
    return .cons (← decodeCell field.type field.nullable value) (← decodeRow rest values)
  | _, _ => throw "result row width mismatch"

def decodeResult (schema : Schema) (result : DuckDB.QueryResult) :
    Except String (Array (Row schema)) := do
  validateNames schema
  if result.columns.size != schema.length then throw "result column count mismatch"
  for (field, column) in schema.zip result.columns.toList do
    if field.name != column.name || field.type != column.type then
      throw s!"result column mismatch: {field.name}"
  result.rows.mapM fun row => decodeRow schema row.toList

def Query.execute (connection : LeanWebStudy.ParquetFFI.Connection) (query : Query schema) :
    IO (Array (Row schema)) := do
  let rendered ← match render query with
    | .ok rendered => pure rendered
    | .error error => throw (IO.userError s!"Invalid query: {error}")
  match validateNames schema with
  | .ok _ => pure ()
  | .error error => throw (IO.userError s!"Invalid result schema: {error}")
  for (file, inputSchema) in sources query do
    let metadata ← try
      DuckDB.executeDataset connection "DESCRIBE SELECT * FROM read_parquet(?)"
        #[some (.string file.toString)]
    catch error =>
      throw (IO.userError s!"Input schema inspection failed: {file}: {error}")
    match validateInput inputSchema metadata with
    | .ok _ => pure ()
    | .error error => throw (IO.userError s!"Input schema mismatch: {file}: {error}")
  let result ← try
    DuckDB.executeDataset connection rendered.sql rendered.params
  catch error =>
    throw (IO.userError s!"DuckDB query execution failed: {error}")
  match decodeResult schema result with
  | .ok rows => pure rows
  | .error error => throw (IO.userError s!"Result validation failed: {error}")

end LeanWebStudy.QueryBuilder
