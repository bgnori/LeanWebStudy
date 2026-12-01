import Lean

namespace LeanWebStudy.Dataset

inductive DataType where
  | bool
  | int32
  | int64
  | string
  deriving BEq, DecidableEq, Repr, Inhabited

structure Field where
  name : String
  type : DataType
  nullable : Bool
  deriving BEq, DecidableEq, Repr, Inhabited

inductive Value where
  | bool (value : Bool)
  | int32 (value : Int)
  | int64 (value : Int)
  | string (value : String)
  deriving BEq, Repr

inductive Expr where
  | literal (value : Value)
  | column (name : String)
  | add (left right : Expr)
  | subtract (left right : Expr)
  | multiply (left right : Expr)
  deriving BEq, Repr

inductive Predicate where
  | equal (left right : Expr)
  | notEqual (left right : Expr)
  | lessThan (left right : Expr)
  | lessOrEqual (left right : Expr)
  | greaterThan (left right : Expr)
  | greaterOrEqual (left right : Expr)
  | isNull (column : String)
  | isNotNull (column : String)
  | and (left right : Predicate)
  | or (left right : Predicate)
  | not (predicate : Predicate)
  deriving BEq, Repr

inductive NullPolicy where
  | ignore
  | reject
  deriving BEq, Repr

inductive AggregateKind where
  | countRows
  | countValues
  | sum
  | minimum
  | maximum
  deriving BEq, Repr

structure Aggregate where
  name : String
  kind : AggregateKind
  column : Option String := none
  nullPolicy : Option NullPolicy := none
  deriving BEq, Repr

structure SortKey where
  name : String
  ascending : Bool := true
  deriving BEq, Repr

inductive ColumnData where
  | bools (values : Array (Option Bool))
  | int32s (values : Array (Option Int))
  | int64s (values : Array (Option Int))
  | strings (values : Array (Option String))
  deriving BEq, Repr, Inhabited

structure Schema where
  fields : Array Field
  deriving BEq, Repr

structure Dataset where
  schema : Schema
  columns : Array ColumnData
  rowCount : Nat
  deriving BEq, Repr

private def int32Min : Int := -2147483648
private def int32Max : Int := 2147483647
private def int64Min : Int := -9223372036854775808
private def int64Max : Int := 9223372036854775807

private def valueType : Value → DataType
  | .bool _ => .bool
  | .int32 _ => .int32
  | .int64 _ => .int64
  | .string _ => .string

private def validValue (field : Field) (value : Option Value) : Bool :=
  match value with
  | none => field.nullable
  | some value =>
    valueType value == field.type &&
      match value with
      | .int32 n => n >= int32Min && n <= int32Max
      | .int64 n => n >= int64Min && n <= int64Max
      | _ => true

private def columnLength : ColumnData → Nat
  | .bools values => values.size
  | .int32s values => values.size
  | .int64s values => values.size
  | .strings values => values.size

private def columnMatches (field : Field) (column : ColumnData) : Bool :=
  match field.type, column with
  | .bool, .bools values => values.all fun value =>
    match value with
    | none => field.nullable
    | some _ => true
  | .int32, .int32s values => values.all fun value =>
    match value with
    | none => field.nullable
    | some n => n >= int32Min && n <= int32Max
  | .int64, .int64s values => values.all fun value =>
    match value with
    | none => field.nullable
    | some n => n >= int64Min && n <= int64Max
  | .string, .strings values => values.all fun value =>
    value.isSome || field.nullable
  | _, _ => false

private def columnValueAt (column : ColumnData) (index : Nat) : Option (Option Value) :=
  match column with
  | .bools values => values[index]?.map (·.map Value.bool)
  | .int32s values => values[index]?.map (·.map Value.int32)
  | .int64s values => values[index]?.map (·.map Value.int64)
  | .strings values => values[index]?.map (·.map Value.string)

private def columnFromValues (type : DataType) (values : Array (Option Value)) :
    Except String ColumnData := do
  match type with
  | .bool => return .bools (← values.mapM fun value => match value with
      | none => pure none
      | some (.bool value) => pure (some value)
      | some _ => throw "column value type mismatch")
  | .int32 => return .int32s (← values.mapM fun value => match value with
      | none => pure none
      | some (.int32 value) =>
        if value < int32Min || value > int32Max then throw "Int32 value out of range"
        else pure (some value)
      | some _ => throw "column value type mismatch")
  | .int64 => return .int64s (← values.mapM fun value => match value with
      | none => pure none
      | some (.int64 value) =>
        if value < int64Min || value > int64Max then throw "Int64 value out of range"
        else pure (some value)
      | some _ => throw "column value type mismatch")
  | .string => return .strings (← values.mapM fun value => match value with
      | none => pure none
      | some (.string value) => pure (some value)
      | some _ => throw "column value type mismatch")

def Schema.validate (schema : Schema) : Except String Unit := do
  for index in [:schema.fields.size] do
    let field := schema.fields[index]!
    if field.name.isEmpty then throw "column name must not be empty"
    for other in [:index] do
      if schema.fields[other]!.name == field.name then
        throw s!"duplicate column name: {field.name}"

def Dataset.create (schema : Schema) (columns : Array ColumnData) (rowCount : Nat := 0) :
    Except String Dataset := do
  schema.validate
  if columns.size != schema.fields.size then
    throw "schema and column count mismatch"
  for index in [:columns.size] do
    let field := schema.fields[index]!
    let column := columns[index]!
    if columnLength column != rowCount then throw s!"column length mismatch: {field.name}"
    if !columnMatches field column then throw s!"column values do not match field: {field.name}"
  return { schema, columns, rowCount }

def Dataset.columnIndex (dataset : Dataset) (name : String) : Except String Nat := do
  match dataset.schema.fields.findIdx? (·.name == name) with
  | some index => pure index
  | none => throw s!"unknown column: {name}"

def Dataset.row (dataset : Dataset) (index : Nat) : Except String (Array (Option Value)) := do
  if index >= dataset.rowCount then throw "row index out of range"
  return dataset.columns.map fun column =>
    (columnValueAt column index).getD none

def Dataset.fromRows (schema : Schema) (rows : Array (Array (Option Value))) :
    Except String Dataset := do
  schema.validate
  for row in rows do
    if row.size != schema.fields.size then throw "row width does not match schema"
    for index in [:row.size] do
      if !validValue schema.fields[index]! row[index]! then
        throw s!"row value does not match field: {schema.fields[index]!.name}"
  let columns ← schema.fields.mapIdxM fun index field =>
    columnFromValues field.type (rows.map fun row => row[index]!)
  Dataset.create schema columns rows.size

private def expressionType (dataset : Dataset) : Expr → Except String (DataType × Bool)
  | .literal value => pure (valueType value, false)
  | .column name => do
    let index ← dataset.columnIndex name
    let field := dataset.schema.fields[index]!
    pure (field.type, field.nullable)
  | .add left right | .subtract left right | .multiply left right => do
    let (leftType, leftNullable) ← expressionType dataset left
    let (rightType, rightNullable) ← expressionType dataset right
    if leftType != rightType || !(leftType == .int32 || leftType == .int64) then
      throw "arithmetic requires operands of the same integer type"
    pure (leftType, leftNullable || rightNullable)

private def validatePredicate (dataset : Dataset) : Predicate → Except String Unit
  | .equal left right | .notEqual left right => do
    let (leftType, leftNullable) ← expressionType dataset left
    let (rightType, rightNullable) ← expressionType dataset right
    if leftType != rightType then throw "comparison type mismatch"
    if leftNullable || rightNullable then throw "nullable values must be handled before comparison"
  | .lessThan left right | .lessOrEqual left right
      | .greaterThan left right | .greaterOrEqual left right => do
    let (leftType, leftNullable) ← expressionType dataset left
    let (rightType, rightNullable) ← expressionType dataset right
    if leftType != rightType then throw "comparison type mismatch"
    if leftNullable || rightNullable then throw "nullable values must be handled before comparison"
    if leftType == .bool then throw "boolean ordering is unsupported"
  | .isNull name | .isNotNull name => do
    let _ ← dataset.columnIndex name
    pure ()
  | .and left right | .or left right => do
    validatePredicate dataset left
    validatePredicate dataset right
  | .not predicate => validatePredicate dataset predicate

private def evalArithmetic (leftValue rightValue : Option Value)
    (operation : Int → Int → Int) : Except String (Option Value) := do
  match leftValue, rightValue with
  | none, _ | _, none => pure none
  | some (.int32 left), some (.int32 right) =>
    let value := operation left right
    if value < int32Min || value > int32Max then throw "Int32 arithmetic overflow"
    pure (some (.int32 value))
  | some (.int64 left), some (.int64 right) =>
    let value := operation left right
    if value < int64Min || value > int64Max then throw "Int64 arithmetic overflow"
    pure (some (.int64 value))
  | _, _ => throw "arithmetic expression evaluated to NULL"

private def evalExpression (dataset : Dataset) (rowIndex : Nat) : Expr →
    Except String (Option Value)
  | .literal value => pure (some value)
  | .column name => do
    let index ← dataset.columnIndex name
    return (columnValueAt dataset.columns[index]! rowIndex).getD none
  | .add left right => do
    let leftValue ← evalExpression dataset rowIndex left
    let rightValue ← evalExpression dataset rowIndex right
    evalArithmetic leftValue rightValue (· + ·)
  | .subtract left right => do
    let leftValue ← evalExpression dataset rowIndex left
    let rightValue ← evalExpression dataset rowIndex right
    evalArithmetic leftValue rightValue (· - ·)
  | .multiply left right => do
    let leftValue ← evalExpression dataset rowIndex left
    let rightValue ← evalExpression dataset rowIndex right
    evalArithmetic leftValue rightValue (· * ·)

private def compareValues (left right : Value) : Except String Ordering := do
  match left, right with
  | .bool left, .bool right => pure (compare left right)
  | .int32 left, .int32 right => pure (compare left right)
  | .int64 left, .int64 right => pure (compare left right)
  | .string left, .string right => pure (compare left right)
  | _, _ => throw "comparison type mismatch"

private def evalPredicate (dataset : Dataset) (rowIndex : Nat) : Predicate →
    Except String Bool
  | .equal left right => compareExpr left right (· == .eq)
  | .notEqual left right => compareExpr left right (· != .eq)
  | .lessThan left right => compareExpr left right (· == .lt)
  | .lessOrEqual left right => compareExpr left right (· != .gt)
  | .greaterThan left right => compareExpr left right (· == .gt)
  | .greaterOrEqual left right => compareExpr left right (· != .lt)
  | .isNull name => do
    let index ← dataset.columnIndex name
    pure ((columnValueAt dataset.columns[index]! rowIndex).getD none |>.isNone)
  | .isNotNull name => do
    let index ← dataset.columnIndex name
    pure ((columnValueAt dataset.columns[index]! rowIndex).getD none |>.isSome)
  | .and left right => do
    let leftValue ← evalPredicate dataset rowIndex left
    if !leftValue then pure false else evalPredicate dataset rowIndex right
  | .or left right => do
    let leftValue ← evalPredicate dataset rowIndex left
    if leftValue then pure true else evalPredicate dataset rowIndex right
  | .not predicate => return !(← evalPredicate dataset rowIndex predicate)
where
  compareExpr (left right : Expr) (test : Ordering → Bool) : Except String Bool := do
    let leftValue ← evalExpression dataset rowIndex left
    let rightValue ← evalExpression dataset rowIndex right
    match leftValue, rightValue with
    | some left, some right => return test (← compareValues left right)
    | _, _ => throw "comparison evaluated to NULL"

def Dataset.filter (dataset : Dataset) (predicate : Predicate) :
    Except String Dataset := do
  validatePredicate dataset predicate
  let mut rows := #[]
  for index in [:dataset.rowCount] do
    if ← evalPredicate dataset index predicate then
      rows := rows.push (← dataset.row index)
  Dataset.fromRows dataset.schema rows

def Dataset.derive (dataset : Dataset) (field : Field) (expression : Expr) :
    Except String Dataset := do
  if dataset.schema.fields.any (·.name == field.name) then
    throw s!"duplicate column name: {field.name}"
  let (type, nullable) ← expressionType dataset expression
  if type != field.type || nullable != field.nullable then
    throw s!"derived column type mismatch: {field.name}"
  let mut rows := #[]
  for index in [:dataset.rowCount] do
    let mut row ← dataset.row index
    row := row.push (← evalExpression dataset index expression)
    rows := rows.push row
  Dataset.fromRows { fields := dataset.schema.fields.push field } rows

private def compareSortValue (left right : Option Value) : Ordering :=
  match left, right with
  | none, none => .eq
  | none, some _ => .gt
  | some _, none => .lt
  | some (.bool left), some (.bool right) => compare left right
  | some (.int32 left), some (.int32 right) => compare left right
  | some (.int64 left), some (.int64 right) => compare left right
  | some (.string left), some (.string right) => compare left right
  | _, _ => .eq

private def reverseOrdering : Ordering → Ordering
  | .lt => .gt
  | .eq => .eq
  | .gt => .lt

def Dataset.sortBy (dataset : Dataset) (keys : Array SortKey) :
    Except String Dataset := do
  if keys.isEmpty then throw "at least one sort key is required"
  let indices ← keys.mapM fun key => dataset.columnIndex key.name
  let mut rowIndices := Array.range dataset.rowCount
  rowIndices := rowIndices.qsort fun left right =>
    let ordering := (keys.zip indices).foldl (fun ordering pair =>
      if ordering != .eq then ordering
      else
        let key := pair.1
        let index := pair.2
        let leftValue := (columnValueAt dataset.columns[index]! left).getD none
        let rightValue := (columnValueAt dataset.columns[index]! right).getD none
        let ordering := compareSortValue leftValue rightValue
        if key.ascending || leftValue.isNone || rightValue.isNone then ordering
        else reverseOrdering ordering) .eq
    ordering == .lt
  let mut rows := #[]
  for index in rowIndices do
    rows := rows.push (← dataset.row index)
  Dataset.fromRows dataset.schema rows

def Dataset.sort (dataset : Dataset) (name : String) (ascending : Bool := true) :
    Except String Dataset :=
  dataset.sortBy #[{ name, ascending }]

def Dataset.limit (dataset : Dataset) (count : Nat) : Except String Dataset := do
  let rows ← (Array.range (min count dataset.rowCount)).mapM dataset.row
  Dataset.fromRows dataset.schema rows

private def aggregateType (field : Option Field) (aggregate : Aggregate) :
    Except String (DataType × Bool) := do
  match aggregate.kind with
  | .countRows =>
    if aggregate.column.isSome || aggregate.nullPolicy.isSome then
      throw "countRows does not accept a column or NULL policy"
    pure (.int64, false)
  | .countValues =>
    if aggregate.nullPolicy.isSome then throw "countValues does not accept a NULL policy"
    if field.isNone then throw "countValues requires a column"
    pure (.int64, false)
  | .sum | .minimum | .maximum =>
    if aggregate.nullPolicy.isNone then throw "aggregate requires an explicit NULL policy"
    let some field := field | throw "aggregate requires a column"
    if aggregate.kind == .sum && !(field.type == .int32 || field.type == .int64) then
      throw "sum requires an integer column"
    if aggregate.kind != .sum && field.type == .bool then
      throw "min/max do not support Bool columns"
    pure (field.type, aggregate.nullPolicy == some .ignore && field.nullable)

def Dataset.groupBy (dataset : Dataset) (keys : Array String)
    (aggregates : Array Aggregate) : Except String Dataset := do
  let mut keyIndices := #[]
  let mut outputFields := #[]
  for name in keys do
    let index ← dataset.columnIndex name
    let field := dataset.schema.fields[index]!
    if field.nullable then throw s!"group-by key must be non-nullable: {name}"
    keyIndices := keyIndices.push index
    outputFields := outputFields.push field
  for aggregate in aggregates do
    if aggregate.name.isEmpty || outputFields.any (·.name == aggregate.name) then
      throw s!"duplicate or empty aggregate name: {aggregate.name}"
    let inputField ← match aggregate.column with
      | none => pure none
      | some name => do
        let index ← dataset.columnIndex name
        pure (some dataset.schema.fields[index]!)
    let (type, nullable) ← aggregateType inputField aggregate
    outputFields := outputFields.push {
      name := aggregate.name, type, nullable }
  let mut groups : Array (Array (Option Value) × Array (Nat)) := #[]
  for rowIndex in [:dataset.rowCount] do
    let key := keyIndices.map fun index =>
      (columnValueAt dataset.columns[index]! rowIndex).getD none
    match groups.findIdx? (fun group => group.1 == key) with
    | some index =>
      let group := groups[index]!
      groups := groups.set! index (group.1, group.2.push rowIndex)
    | none => groups := groups.push (key, #[rowIndex])
  let mut rows := #[]
  for (key, rowIndices) in groups do
    let mut outputRow := key
    for aggregate in aggregates do
      let inputIndex ← match aggregate.column with
        | none => pure none
        | some name => some <$> dataset.columnIndex name
      let values := match inputIndex with
        | none => #[]
        | some index => rowIndices.map fun rowIndex =>
          (columnValueAt dataset.columns[index]! rowIndex).getD none
      let nonNull := values.filterMap id
      match aggregate.kind with
      | .countRows => outputRow := outputRow.push (some (.int64 rowIndices.size))
      | .countValues => outputRow := outputRow.push (some (.int64 nonNull.size))
      | .sum =>
        if aggregate.nullPolicy == some .reject && nonNull.size != values.size then
          throw s!"NULL encountered by aggregate: {aggregate.name}"
        if nonNull.isEmpty then outputRow := outputRow.push none
        else
          let mut total := 0
          for value in nonNull do
            let amount ← match value with
              | .int32 amount | .int64 amount => pure amount
              | _ => throw "sum requires an integer column"
            total := total + amount
            let some inputIndex := inputIndex | throw "aggregate column missing"
            match dataset.schema.fields[inputIndex]!.type with
            | .int32 =>
              if total < int32Min || total > int32Max then throw "Int32 sum overflow"
            | .int64 =>
              if total < int64Min || total > int64Max then throw "Int64 sum overflow"
            | _ => throw "sum requires an integer column"
          let some inputIndex := inputIndex | throw "aggregate column missing"
          outputRow := outputRow.push (some (if dataset.schema.fields[inputIndex]!.type == .int32
            then .int32 total else .int64 total))
      | .minimum | .maximum =>
        if aggregate.nullPolicy == some .reject && nonNull.size != values.size then
          throw s!"NULL encountered by aggregate: {aggregate.name}"
        let mut selected : Option Value := none
        for value in nonNull do
          match selected with
          | none => selected := some value
          | some current =>
            let ordering ← compareValues value current
            if (aggregate.kind == .minimum && ordering == .lt) ||
                (aggregate.kind == .maximum && ordering == .gt) then
              selected := some value
        outputRow := outputRow.push selected
    rows := rows.push outputRow
  let outputSchema := { fields := outputFields }
  let columns ← outputSchema.fields.mapM fun field =>
    columnFromValues field.type (rows.map fun row =>
      row[(outputSchema.fields.findIdx? (·.name == field.name)).getD 0]!)
  Dataset.create outputSchema columns rows.size

def Dataset.empty (schema : Schema) : Except String Dataset := do
  let columns ← schema.fields.mapM fun field =>
    columnFromValues field.type #[]
  Dataset.create schema columns 0

def Dataset.column (dataset : Dataset) (name : String) : Except String ColumnData := do
  let index ← dataset.columnIndex name
  return dataset.columns[index]!

def Dataset.select (dataset : Dataset) (names : Array String) : Except String Dataset := do
  let mut fields := #[]
  let mut columns := #[]
  for name in names do
    let index ← dataset.columnIndex name
    fields := fields.push dataset.schema.fields[index]!
    columns := columns.push dataset.columns[index]!
  Dataset.create { fields } columns dataset.rowCount

def Dataset.rename (dataset : Dataset) (oldName newName : String) :
    Except String Dataset := do
  let index ← dataset.columnIndex oldName
  if newName.isEmpty then throw "column name must not be empty"
  if dataset.schema.fields.any (fun field => field.name == newName && field.name != oldName) then
    throw s!"duplicate column name: {newName}"
  let fields := dataset.schema.fields.set! index
    { dataset.schema.fields[index]! with name := newName }
  Dataset.create { fields } dataset.columns dataset.rowCount

def Dataset.drop (dataset : Dataset) (name : String) : Except String Dataset := do
  let index ← dataset.columnIndex name
  let fields := dataset.schema.fields.extract 0 index ++
    dataset.schema.fields.extract (index + 1) dataset.schema.fields.size
  let columns := dataset.columns.extract 0 index ++
    dataset.columns.extract (index + 1) dataset.columns.size
  Dataset.create { fields } columns dataset.rowCount

def Dataset.makeNullable (dataset : Dataset) (name : String) :
    Except String Dataset := do
  let index ← dataset.columnIndex name
  let fields := dataset.schema.fields.set! index
    { dataset.schema.fields[index]! with nullable := true }
  Dataset.create { fields } dataset.columns dataset.rowCount

def Dataset.requireNonNull (dataset : Dataset) (name : String) :
    Except String Dataset := do
  let index ← dataset.columnIndex name
  for rowIndex in [:dataset.rowCount] do
    if (columnValueAt dataset.columns[index]! rowIndex).getD none |>.isNone then
      throw s!"column contains NULL: {name}"
  let fields := dataset.schema.fields.set! index
    { dataset.schema.fields[index]! with nullable := false }
  Dataset.create { fields } dataset.columns dataset.rowCount

def Dataset.dropMissing (dataset : Dataset) (name : String) :
    Except String Dataset := do
  let index ← dataset.columnIndex name
  let field := dataset.schema.fields[index]!
  let kept := (Array.range dataset.rowCount).filter fun rowIndex =>
    (columnValueAt dataset.columns[index]! rowIndex).getD none |>.isSome
  let fields := dataset.schema.fields.set! index { field with nullable := false }
  let columns ← dataset.columns.mapIdxM fun columnIndex column => do
    let values := kept.map fun rowIndex =>
      (columnValueAt column rowIndex).getD none
    columnFromValues (if columnIndex == index then field.type
      else match column with
        | .bools _ => .bool
        | .int32s _ => .int32
        | .int64s _ => .int64
        | .strings _ => .string) values
  Dataset.create { fields } columns kept.size

def Dataset.appendRows (left right : Dataset) : Except String Dataset := do
  if left.schema.fields.size != right.schema.fields.size then
    throw "schema column count mismatch"
  for field in left.schema.fields do
    let some rightIndex := right.schema.fields.findIdx? (·.name == field.name)
      | throw s!"missing column: {field.name}"
    let rightField := right.schema.fields[rightIndex]!
    if field.type != rightField.type then throw s!"column type mismatch: {field.name}"
    if field.nullable != rightField.nullable then
      throw s!"column NULL constraint mismatch: {field.name}"
  for field in right.schema.fields do
    if !left.schema.fields.any (·.name == field.name) then
      throw s!"unexpected column: {field.name}"
  let mut rows := #[]
  for rowIndex in [:left.rowCount] do
    rows := rows.push (← left.row rowIndex)
  for rowIndex in [:right.rowCount] do
    let row ← right.row rowIndex
    let aligned := left.schema.fields.map fun field =>
      row[(right.schema.fields.findIdx? (·.name == field.name)).getD 0]!
    rows := rows.push aligned
  Dataset.fromRows left.schema rows

end LeanWebStudy.Dataset
