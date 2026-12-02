import LeanWebStudy
import DuckDBTypedQuery.QueryBuilder.Sales
import DuckDBTypedQuery.QueryBuilder.TextRecords

open LeanWebStudy

def queryMatches (requestId : Nat) : Bool :=
  match sampleQuery requestId with
  | .ok formatted =>
    formatted.sql == "SELECT * FROM \"users\" WHERE \"id\" > ?" &&
      formatted.params == #[.integer (Int.ofNat requestId)]
  | .error _ => false

#guard queryMatches 7
#guard queryMatches 8
#guard queryMatches 0

#guard match queryJson 7 with
  | .ok json => json == Lean.Json.mkObj [
      ("requestId", Lean.toJson (7 : Nat)),
      ("sql", Lean.toJson ("SELECT * FROM \"users\" WHERE \"id\" > ?" : String)),
      ("params", .arr #[Lean.toJson (7 : Int)])]
  | .error _ => false

#guard valueJson (.text "\"<user>") == Lean.toJson ("\"<user>" : String)

#guard escapeHtml "<script>&\"'" == "&lt;script&gt;&amp;&quot;&#39;"

#guard match Parquet.decodeSalesTotals
    "[{\"city\":\"大阪\",\"orders\":2,\"revenue\":1750}]" with
  | .ok totals => totals == #[{ city := "大阪", orders := 2, revenue := 1750 }]
  | .error _ => false

#guard match Parquet.decodeSalesTotals "[{\"city\":\"大阪\",\"orders\":\"2\",\"revenue\":1750}]" with
  | .ok _ => false
  | .error _ => true

#guard match Parquet.validateSale " 東京 " 100 with
  | .ok city => city == "東京"
  | .error _ => false
#guard match Parquet.validateSale "  " 100 with
  | .ok _ => false
  | .error _ => true
#guard match Parquet.validateSale "東京" 1000000001 with
  | .ok _ => false
  | .error _ => true
#guard match Parquet.appendSale #[{ id := 4, city := "大阪", amount := 950 }] "京都" 300 with
  | .ok sales => sales.back? == some { id := 5, city := "京都", amount := 300 }
  | .error _ => false
#guard match Parquet.replaceSale
    #[{ id := 4, city := "大阪", amount := 950 }] 4 "奈良" 1200 with
  | .ok sales => sales == #[{ id := 4, city := "奈良", amount := 1200 }]
  | .error _ => false
#guard match Parquet.replaceSale
    #[{ id := 4, city := "大阪", amount := 950 }] 5 "奈良" 1200 with
  | .ok _ => false
  | .error _ => true

open LeanWebStudy.Dataset

def datasetTestSchema : Schema := { fields := #[
  { name := "id", type := .int32, nullable := false },
  { name := "note", type := .string, nullable := true }] }

def datasetTest : Except String Dataset :=
  Dataset.fromRows datasetTestSchema #[
    #[some (.int32 1), some (.string "first")],
    #[some (.int32 2), none],
    #[some (.int32 3), some (.string "last")]]

def datasetRowEquals (result : Except String (Array (Option Value)))
    (expected : Array (Option Value)) : Bool :=
  match result with
  | .ok row => row == expected
  | .error _ => false

def datasetDropMissingTest : Bool := match datasetTest with
  | .ok dataset =>
    dataset.rowCount == 3 &&
      match dataset.dropMissing "note" with
      | .ok dropped =>
        dropped.rowCount == 2 &&
          dropped.schema.fields[1]?.map Field.nullable == some false &&
          datasetRowEquals (dropped.row 1) #[some (.int32 3), some (.string "last")]
      | .error _ => false
  | .error _ => false

def datasetNullFilterTest : Bool := match datasetTest with
  | .ok dataset =>
    match dataset.filter (.isNull "note") with
    | .ok filtered =>
      filtered.rowCount == 1 &&
        datasetRowEquals (filtered.row 0) #[some (.int32 2), none] &&
        dataset.rowCount == 3
    | .error _ => false
  | .error _ => false

def datasetNullableCompareRejectTest : Bool := match datasetTest with
  | .ok dataset =>
    match dataset.filter (.equal (.column "note") (.literal (.string "first"))) with
    | .ok _ => false
    | .error _ => true
  | .error _ => false

def datasetNullableGroupKeyRejectTest : Bool := match datasetTest with
  | .ok dataset =>
    match dataset.groupBy #["note"] #[{
      name := "n", kind := .countRows }] with
    | .ok _ => false
    | .error _ => true
  | .error _ => false

def datasetRequireNonNullTest : Bool := match datasetTest with
  | .ok dataset =>
    match dataset.requireNonNull "note" with
    | .ok _ => false
    | .error _ => true
  | .error _ => false

def datasetAppendAlignmentTest : Bool := match datasetTest with
  | .ok dataset =>
    let reordered := Dataset.fromRows
      { fields := #[datasetTestSchema.fields[1]!, datasetTestSchema.fields[0]!] } #[
        #[some (.string "new"), some (.int32 4)]]
    match reordered with
    | .error _ => false
    | .ok appended =>
      match dataset.appendRows appended with
      | .ok result =>
        result.rowCount == 4 &&
          datasetRowEquals (result.row 3) #[some (.int32 4), some (.string "new")]
      | .error _ => false
  | .error _ => false

def datasetEmptyValidationTest : Bool := match Dataset.empty datasetTestSchema with
  | .ok empty =>
    match empty.filter (.equal (.column "note") (.literal (.string "x"))) with
    | .ok _ => false
    | .error _ => true
  | .error _ => false

def datasetSortTest : Bool := match Dataset.fromRows datasetTestSchema #[
    #[some (.int32 2), none],
    #[some (.int32 1), some (.string "z")],
    #[some (.int32 3), some (.string "a")]] with
  | .error _ => false
  | .ok dataset =>
    match dataset.sort "note" false with
    | .error _ => false
    | .ok sorted =>
      datasetRowEquals (sorted.row 0) #[some (.int32 1), some (.string "z")] &&
        datasetRowEquals (sorted.row 2) #[some (.int32 2), none]

def datasetMultiKeySortTest : Bool := match Dataset.fromRows
    { fields := #[
      { name := "city", type := .string, nullable := false },
      { name := "amount", type := .int32, nullable := false }] }
    #[#[some (.string "B"), some (.int32 1)],
      #[some (.string "A"), some (.int32 2)],
      #[some (.string "A"), some (.int32 1)]] with
  | .error _ => false
  | .ok dataset =>
    match dataset.sortBy #[{ name := "city" }, { name := "amount" }] with
    | .error _ => false
    | .ok sorted =>
      datasetRowEquals (sorted.row 0) #[some (.string "A"), some (.int32 1)] &&
        datasetRowEquals (sorted.row 1) #[some (.string "A"), some (.int32 2)] &&
        datasetRowEquals (sorted.row 2) #[some (.string "B"), some (.int32 1)] &&
        match dataset.sortBy #[] with
        | .ok _ => false
        | .error _ => true

def datasetGroupSchema : Schema := { fields := #[
  { name := "group", type := .string, nullable := false },
  { name := "amount", type := .int32, nullable := true }] }

def allNullGroupTest : Bool := match Dataset.fromRows datasetGroupSchema #[
    #[some (.string "a"), none],
    #[some (.string "a"), none]] with
  | .error _ => false
  | .ok dataset =>
    match dataset.groupBy #["group"] #[
      { name := "rows", kind := .countRows },
      { name := "present", kind := .countValues, column := some "amount" },
      { name := "total", kind := .sum, column := some "amount",
        nullPolicy := some .ignore }] with
    | .error _ => false
    | .ok grouped =>
      grouped.rowCount == 1 &&
        datasetRowEquals (grouped.row 0) #[
          some (.string "a"), some (.int64 2), some (.int64 0), none]

def rejectNullAggregateTest : Bool := match Dataset.fromRows datasetGroupSchema #[
    #[some (.string "a"), none]] with
  | .error _ => false
  | .ok dataset =>
    match dataset.groupBy #["group"] #[{
      name := "total", kind := .sum, column := some "amount",
      nullPolicy := some .reject }] with
    | .ok _ => false
    | .error _ => true

def int32SumOverflowTest (values : Array Int) : Bool :=
  match Dataset.fromRows
      { fields := #[
        { name := "group", type := .bool, nullable := false },
        { name := "amount", type := .int32, nullable := false }] }
      (values.map fun value => #[some (.bool true), some (.int32 value)]) with
  | .error _ => false
  | .ok dataset =>
    match dataset.groupBy #["group"] #[{
      name := "total", kind := .sum, column := some "amount",
      nullPolicy := some .reject }] with
    | .error _ => true
    | .ok _ => false

def typedSalesTestSchema : Schema := { fields := #[
  { name := "city", type := .string, nullable := false },
  { name := "amount", type := .int32, nullable := false },
  { name := "id", type := .int32, nullable := false }] }

def typedSalesRoundTripTest : Bool := match Dataset.fromRows typedSalesTestSchema #[#[
    some (.string "東京"), some (.int32 1200), some (.int32 1)]] with
  | .error _ => false
  | .ok dataset =>
    match Dataset.Sales.fromDataset dataset with
    | .error _ => false
    | .ok table =>
      table.columnOrder == #["city", "amount", "id"] &&
        match Dataset.Sales.toDataset table with
        | .error _ => false
        | .ok restored =>
          restored.schema.fields.map Field.name == #["city", "amount", "id"] &&
            datasetRowEquals (restored.row 0) #[
              some (.string "東京"), some (.int32 1200), some (.int32 1)]

def typedSalesRejectsMismatchTest : Bool := match Dataset.fromRows
    { fields := #[
      { name := "id", type := .int64, nullable := false },
      { name := "city", type := .string, nullable := false },
      { name := "amount", type := .int32, nullable := false }] }
    #[#[some (.int64 1), some (.string "東京"), some (.int32 10)]] with
  | .error _ => false
  | .ok dataset =>
    match Dataset.Sales.fromDataset dataset with
    | .ok _ => false
    | .error _ => true

#guard (Chat.response 1
  "{\"type\":\"message\",\"requestId\":\"test\",\"author\":\" Ada \",\"message\":\"Hi\"}".toUTF8).1
#guard !(Chat.response 1 "{}".toUTF8).1
#guard !(Chat.response 1
  "{\"type\":\"message\",\"requestId\":\"test\",\"author\":\" \",\"message\":\"Hi\"}".toUTF8).1
#guard (Pong.response 1 "{\"type\":\"paddle\",\"y\":120}".toUTF8).1
#guard !(Pong.response 1 "{\"type\":\"paddle\",\"y\":371}".toUTF8).1
#guard (Pong.response 1
  "{\"type\":\"ball\",\"x\":400,\"y\":225,\"left\":0,\"right\":0}".toUTF8).1
#guard !(Pong.response 1
  "{\"type\":\"ball\",\"x\":801,\"y\":225,\"left\":0,\"right\":0}".toUTF8).1

#guard OrderBook.parsePrice "101" == some 10100
#guard OrderBook.parsePrice "101.5" == some 10150
#guard OrderBook.parsePrice "101.05" == some 10105
#guard OrderBook.parsePrice "0.00" == none
#guard OrderBook.parsePrice "1.001" == none
#guard OrderBook.formatPrice 10105 == "101.05"

def partialOrderMatchWorks : Bool := Id.run do
  let result := OrderBook.submit OrderBook.initial .buy 10100 7
  return result.trades == #[{
      id := 1, makerOrderId := 3, takerOrderId := 5, price := 10100, quantity := 4 }] &&
    result.remaining == 3 &&
    result.book.orders.any (fun order =>
      order.id == 5 && order.side == .buy && order.price == 10100 && order.remaining == 3)

def multipleOrderMatchWorks : Bool := Id.run do
  let result := OrderBook.submit OrderBook.initial .sell 9950 13
  return result.trades == #[
      { id := 1, makerOrderId := 1, takerOrderId := 5, price := 10000, quantity := 5 },
      { id := 2, makerOrderId := 2, takerOrderId := 5, price := 9950, quantity := 8 }] &&
    result.remaining == 0 &&
    result.book.orders.all (fun order => order.side == .sell)

def timePriorityMatchWorks : Bool := Id.run do
  let book := { OrderBook.initial with
    orders := #[
      { id := 2, side := .sell, price := 10200, remaining := 2 },
      { id := 1, side := .sell, price := 10200, remaining := 5 }]
    nextOrderId := 3 }
  let result := OrderBook.submit book .buy 10200 4
  return result.trades == #[{
      id := 1, makerOrderId := 1, takerOrderId := 3, price := 10200, quantity := 4 }] &&
    result.book.orders.size == 2 &&
    result.book.orders[0]!.id == 2 &&
    result.book.orders[1]!.id == 1 &&
    result.book.orders[1]!.remaining == 1

#guard partialOrderMatchWorks
#guard multipleOrderMatchWorks
#guard timePriorityMatchWorks

#guard DevPages.relativePath "/" == some (System.FilePath.mk "index.lean")
#guard DevPages.relativePath "/hello" == some (System.FilePath.mk "hello.lean")
#guard DevPages.relativePath "/sqlite/" ==
  some (System.FilePath.mk "sqlite/index.lean")
#guard DevPages.relativePath "/blog/new-page_2" ==
  some (System.FilePath.mk "blog/new-page_2.lean")
#guard DevPages.relativePath "/../Main" == none
#guard DevPages.relativePath "/%2e%2e/Main" == none
#guard DevPages.relativePath "/hello/" ==
  some (System.FilePath.mk "hello/index.lean")
#guard DevPages.relativePath "//hello" == none
#guard DevPages.relativePath "/hello\\world" == none
#guard DevPages.relativePath "hello" == none

#guard rowsJson #[#[.integer 4, .text "Dave"]] ==
  Lean.Json.arr #[Lean.Json.arr #[Lean.toJson (4 : Int), Lean.toJson ("Dave" : String)]]

def expectFailure (action : IO α) (message : String) : IO Unit := do
  let error <- try
    discard action
    pure none
  catch error =>
    pure (some error.toString)
  match error with
  | some error =>
    unless (error.splitOn message).length > 1 do
      throw (IO.userError s!"Expected error containing '{message}', got '{error}'")
  | none => throw (IO.userError s!"Expected failure: {message}")

def analysisSchema : Schema := { fields := #[
  { name := "city", type := .string, nullable := true },
  { name := "amount", type := .int32, nullable := true }] }

namespace QueryBuilderTests

open LeanWebStudy.QueryBuilder

def quotedCity : QueryBuilder.Field := { name := "city\"name", type := .string, nullable := true }
def quotedAmount : QueryBuilder.Field := { name := "order", type := .int32, nullable := true }

example : True := by
  fail_if_success
    have _ : Column Sales.Input Sales.amount := .here
  trivial

example (_query : Query Sales.Input) : True := by
  fail_if_success
    have _ := _query.filterInt32Ge (Column.here : Column Sales.Input Sales.city) 1000
  trivial

example (_query : Query Sales.Input) : True := by
  fail_if_success
    have _ := _query.filterInt32Ge (Column.named "city") 1000
  fail_if_success
    have _ : Column Sales.Input Sales.city := Column.named "missing"
  fail_if_success
    have _ : SortKey Sales.Input := SortKey.asc "CITY"
  trivial

example (_query : Query Sales.Input) : True := by
  have _ := _query.filterInt32Ge (col Sales.amount) 1000
  fail_if_success
    have _ := _query.filterInt32Ge (col Sales.city) 1000
  fail_if_success
    have _ : Column Sales.Input { Sales.amount with type := .int64 } :=
      col { Sales.amount with type := .int64 }
  fail_if_success
    have _ : Column Sales.Input { Sales.amount with nullable := false } :=
      col { Sales.amount with nullable := false }
  fail_if_success
    have _ : Column Sales.Input Sales.revenue := col Sales.revenue
  trivial

example : True := by
  have _ : AggregateItem Sales.Input := countRows.as Sales.orders
  have _ : AggregateItem Sales.Input := (sum (col Sales.amount)).castInt64.as Sales.revenue
  fail_if_success
    have _ : AggregateItem Sales.Input := (sum (col Sales.city)).castInt64.as Sales.revenue
  fail_if_success
    have _ : AggregateItem Sales.Input := (sum (col Sales.revenue)).castInt64.as Sales.revenue
  fail_if_success
    have _ : AggregateItem Sales.Input := countRows.as Sales.revenue
  fail_if_success
    have _ : AggregateItem Sales.Input := (sum (col Sales.amount)).castInt64.as Sales.orders
  fail_if_success
    have _ : AggregateItem Sales.Input := (sum (col Sales.amount)).as Sales.revenue
  fail_if_success
    have _ : AggregateItem Sales.Input :=
      countRows.as { Sales.orders with type := .int32 }
  trivial

example : True := by
  let selected : Query [Sales.city] :=
    (Query.parquet Sales.Input "unused").select (.cons .here "city" .nil)
  fail_if_success
    have _ := selected.filterInt32Ge .here 1000
  trivial

example : True := by
  let selected : Query [{ Sales.city with name := "place" }] :=
    (Query.parquet Sales.Input "unused").select (.cons (Column.named "city") "place" .nil)
  have _ := selected.orderBy [SortKey.asc "place"]
  have _ := selected.orderBy [SortKey.ascColumn (col { Sales.city with name := "place" })]
  fail_if_success
    have _ := selected.orderBy [SortKey.asc "city"]
  fail_if_success
    have _ := selected.orderBy [SortKey.ascColumn (col Sales.city)]
  trivial

example (grouped : Query Sales.Output) : True := by
  have _ := grouped.filterInt64Ge (col Sales.revenue) 5000
  have _ := grouped.filterInt64Ge (col Sales.orders) 1
  fail_if_success
    have _ := grouped.filterInt64Ge (col Sales.city) 5000
  fail_if_success
    have _ := grouped.filterInt64Ge (col Sales.amount) 5000
  let selected : Query Sales.RevenueOutput :=
    grouped.selectColumns [keep (col Sales.city), keep (col Sales.revenue)]
  have _ := selected.filterInt64Ge (col Sales.revenue) 5000
  fail_if_success
    have _ := selected.orderBy [SortKey.ascColumn (col Sales.orders)]
  fail_if_success
    have _ := grouped.selectColumns [keep (col Sales.amount)]
  trivial

example (input : Query Sales.Input) : True := by
  have _ := input.filter ((Predicate.stringEq (col Sales.city) "A").and
    (Predicate.int32Ge (col Sales.amount) 1000))
  fail_if_success
    have _ := input.filter (Predicate.stringEq (col Sales.amount) "A")
  fail_if_success
    have _ := input.filter (Predicate.int32Ge (col Sales.city) 1000)
  fail_if_success
    have _ := input.filter (Predicate.stringEq (col Sales.city) (1000 : Int))
  fail_if_success
    have _ := input.filter (Predicate.int32Ge (col Sales.amount) "1000")
  fail_if_success
    have _ := input.filter (Predicate.stringEq (col Sales.revenue) "A")
  trivial

example (grouped : Query Sales.Output)
    (_selected : Query [{ Sales.city with name := "place" }, Sales.amount]) : True := by
  have _ := grouped.filter ((Predicate.stringEq (col Sales.city) "A").and
    (Predicate.int64Ge (col Sales.orders) 1))
  have _ := grouped.filter (Predicate.int64Ge (col Sales.revenue) 5000)
  fail_if_success
    have _ := grouped.filter (Predicate.int64Ge (col Sales.city) 1)
  fail_if_success
    have _ := _selected.filter (Predicate.stringEq (col Sales.city) "A")
  trivial

example (input : Query TextRecords.Input) (grouped : Query Sales.Output)
    (_sales : Query Sales.Input) : True := by
  have _ := input.filter (Predicate.int64Eq (col TextRecords.recordId) 1)
  have _ := grouped.filter (Predicate.int64Eq (col Sales.orders) 1)
  fail_if_success
    have _ := input.filter (Predicate.int64Eq (col TextRecords.text) 1)
  fail_if_success
    have _ := _sales.filter (Predicate.int64Eq (col Sales.amount) 1)
  fail_if_success
    have _ := input.filter (Predicate.int64Eq (col TextRecords.recordId) "1")
  fail_if_success
    have _ := input.filter (Predicate.int64Eq (col Sales.orders) 1)
  trivial

example (row : Row Sales.Output) : True := by
  have _ : Option String := row.get (col Sales.city)
  have _ : Int := row.get (col Sales.orders)
  have _ : Option Int := row.get (col Sales.revenue)
  fail_if_success
    have _ : Int := row.get (col Sales.revenue)
  fail_if_success
    have _ : Option Int := row.get (col Sales.city)
  fail_if_success
    have _ := row.get (col Sales.amount)
  fail_if_success
    have _ := row.get (col { Sales.orders with nullable := true })
  fail_if_success
    have _ := row.get (col { Sales.revenue with type := .int32 })
  trivial

example (row : Row [{ Sales.city with name := "place" }, Sales.revenue]) : True := by
  have _ : Option String := row.get (col { Sales.city with name := "place" })
  fail_if_success
    have _ := row.get (col Sales.city)
  trivial

example (_sales : Query Sales.Input) (_cities : Query Sales.CityInput) : True := by
  have _ : Query Sales.SalesWithRegion := _sales.innerJoin _cities
    (col Sales.city) (col Sales.city) [
      JoinColumn.keepLeft (col Sales.city), JoinColumn.keepLeft (col Sales.amount),
      JoinColumn.keepRight (col Sales.region)]
  fail_if_success
    have _ := _sales.innerJoin _cities (col Sales.amount) (col Sales.city)
      [JoinColumn.keepLeft (col Sales.city)]
  fail_if_success
    have _ := _sales.innerJoin _cities (col Sales.city) (col Sales.city)
      [JoinColumn.keepLeft (col Sales.region)]
  fail_if_success
    have _ := _sales.innerJoin _cities (col Sales.city) (col Sales.city)
      [JoinColumn.keepRight (col Sales.amount)]
  trivial

example (_grouped : Query Sales.Output)
    (_other : Query [{ name := "number", type := .int64, nullable := true }]) : True := by
  have _ := _grouped.innerJoin _other (col Sales.orders)
    (col { name := "number", type := .int64, nullable := true }) [
      JoinColumn.keepLeft (col Sales.orders)]
  trivial

example : (Cell.toLean (.bool false : Cell .bool false)) = false := rfl
example : (Cell.toLean (.int32 7 : Cell .int32 true)) = some (7 : Int) := rfl

def reorderedTopCities (file : System.FilePath) : Query Sales.Output :=
  let input : Query [Sales.amount, Sales.city] := .parquet [Sales.amount, Sales.city] file
  let filtered := input.filterInt32Ge (col Sales.amount) 1000
  let grouped : Query Sales.Output :=
    filtered.groupSum (col Sales.city) (col Sales.amount)
      Sales.city.name Sales.orders.name Sales.revenue.name
  (grouped.orderBy [SortKey.descColumn (col Sales.revenue),
    SortKey.ascColumn (col Sales.city)]).limit 10

def unpack (row : Row Sales.Output) : Option String × Int × Option Int :=
  match row with
  | .cons city (.cons (.int64 orders) (.cons revenue .nil)) =>
    let city := match city with
      | .null => none
      | .string city => some city
    let revenue := match revenue with
      | .null => none
      | .int64 revenue => some revenue
    (city, orders, revenue)

def unpackCounts (row : Row [Sales.city, Sales.orders]) : Option String × Int :=
  match row with
  | .cons city (.cons (.int64 orders) .nil) =>
    let city := match city with
      | .null => none
      | .string city => some city
    (city, orders)

def unpackSums (row : Row [Sales.city, Sales.revenue]) : Option String × Option Int :=
  match row with
  | .cons city (.cons revenue .nil) =>
    let city := match city with
      | .null => none
      | .string city => some city
    let revenue := match revenue with
      | .null => none
      | .int64 revenue => some revenue
    (city, revenue)

def testAggregates (duck : ParquetFFI.Connection) (input : Query Sales.Input) : IO Unit := do
  let counts : Query [Sales.city, Sales.orders] :=
    (input.groupBy (col Sales.city)).aggregate [countRows.as Sales.orders]
  let countRowsResult ← (counts.orderBy [SortKey.ascColumn (col Sales.city)]).execute duck
  unless countRowsResult.map unpackCounts == #[
      (some "A", 2), (some "B", 1), (some "C", 1), (some "D", 1),
      (some "E", 1), (none, 1)] do
    throw (IO.userError s!"Unexpected count-only result: {repr countRowsResult}")

  let sums : Query [Sales.city, Sales.revenue] :=
    (input.groupBy (col Sales.city)).aggregate [(sum (col Sales.amount)).castInt64.as Sales.revenue]
  let sumRows ← (sums.orderBy [SortKey.ascColumn (col Sales.city)]).execute duck
  unless sumRows.map unpackSums == #[
      (some "A", some 2500), (some "B", none), (some "C", some 999),
      (some "D", some 2000), (some "E", some 2000), (none, some 2000)] do
    throw (IO.userError s!"Unexpected sum-only result: {repr sumRows}")

  let reversed : Query [Sales.city, Sales.revenue, Sales.orders] :=
    (input.filterInt32Ge (col Sales.amount) 1000 |>.groupBy (col Sales.city)).aggregate [
      (sum (col Sales.amount)).castInt64.as Sales.revenue, countRows.as Sales.orders]
  let reversedRows ← (reversed.orderBy [SortKey.ascColumn (col Sales.city)] |>.limit 1).execute duck
  match reversedRows.toList with
  | [.cons (.string "A") (.cons (.int64 2500) (.cons (.int64 2) .nil))] => pure ()
  | _ => throw (IO.userError s!"Unexpected reversed aggregate result: {repr reversedRows}")

  let repeated : Query [Sales.city, Sales.revenue, { Sales.revenue with name := "second" }] :=
    (input.limit 2 |>.groupBy (col Sales.city)).aggregate [
      (sum (col Sales.amount)).castInt64.as Sales.revenue,
      (sum (col Sales.amount)).castInt64.as { Sales.revenue with name := "second" }]
  match (← repeated.execute duck).toList with
  | [.cons (.string "A") (.cons (.int64 2500) (.cons (.int64 2500) .nil))] => pure ()
  | rows => throw (IO.userError s!"Unexpected repeated aggregate result: {repr rows}")

  let keyOnly : Query [Sales.city] := (input.groupBy (col Sales.city)).aggregate []
  unless (← keyOnly.execute duck).size == 6 do
    throw (IO.userError "Grouping without aggregate items must return distinct keys")
  let duplicateAggregates := (input.groupBy (col Sales.city)).aggregate [
    countRows.as Sales.orders, countRows.as { Sales.orders with name := "ORDERS" }]
  expectFailure (duplicateAggregates.execute duck) "duplicate or ambiguous column name"
  let duplicateKey := (input.groupBy (col Sales.city)).aggregate [
    countRows.as { Sales.orders with name := "CITY" }]
  expectFailure (duplicateKey.execute duck) "duplicate or ambiguous column name"
  let emptyAlias := (input.groupBy (col Sales.city)).aggregate [
    countRows.as { Sales.orders with name := "" }]
  expectFailure (emptyAlias.execute duck) "column name must not be empty"

def testCityRevenueRecords (duck : ParquetFFI.Connection)
    (file missing : System.FilePath) : IO Unit := do
  let cities ← Sales.fetchCitiesByMinimumRevenue duck file 5000
  unless cities.size == 3 &&
      cities.contains { city := some "A", revenue := some 5000 } &&
      cities.contains { city := some "D", revenue := some 5001 } &&
      cities.contains { city := none, revenue := some 5000 } do
    throw (IO.userError s!"Unexpected city revenue records: {repr cities}")
  unless (← Sales.fetchCitiesByMinimumRevenue duck file 5002).isEmpty do
    throw (IO.userError "No matching groups must return an empty record array")
  expectFailure (Sales.fetchCitiesByMinimumRevenue duck missing 5000)
    "Input schema inspection failed"
  let input : Query Sales.Input := .parquet Sales.Input file
  let allSums : Query Sales.RevenueOutput :=
    (input.groupBy (col Sales.city)).aggregate [
      (sum (col Sales.amount)).castInt64.as Sales.revenue]
  let allCities ← (allSums.orderBy [SortKey.ascColumn (col Sales.city)]).execute duck
  unless allCities.map Sales.CityRevenue.ofRow == #[
      { city := some "A", revenue := some 5000 },
      { city := some "B", revenue := none },
      { city := some "C", revenue := some 4999 },
      { city := some "D", revenue := some 5001 },
      { city := none, revenue := some 5000 }] do
    throw (IO.userError "Record conversion must preserve NULL city and revenue")
  let reversed := allSums.selectColumns [keep (col Sales.revenue), keep (col Sales.city)]
  let reversedRows ← (reversed.orderBy [SortKey.ascColumn (col Sales.city)]).execute duck
  let reversedCities : Array Sales.CityRevenue := reversedRows.map fun row =>
    { city := row.get (col Sales.city), revenue := row.get (col Sales.revenue) }
  unless reversedCities == allCities.map Sales.CityRevenue.ofRow do
    throw (IO.userError "Named row access must preserve values after column reordering")

def testRowAccess : IO Unit := do
  let flag : QueryBuilder.Field := { name := "flag", type := .bool, nullable := true }
  let quantity : QueryBuilder.Field := { name := "quantity", type := .int32, nullable := false }
  let label : QueryBuilder.Field := { name := "label", type := .string, nullable := false }
  let row : Row [flag, quantity, label] :=
    .cons (.bool true) (.cons (.int32 (-3)) (.cons (.string "item") .nil))
  let flagValue : Option Bool := row.get (col flag)
  let quantityValue : Int := row.get (col quantity)
  let labelValue : String := row.get (col label)
  unless flagValue == some true && quantityValue == -3 && labelValue == "item" do
    throw (IO.userError "Named row access returned incorrect typed values")
  let nullRow : Row [flag] := .cons .null .nil
  unless (nullRow.get (col flag)).isNone do
    throw (IO.userError "Named row access must preserve NULL")
  let countRow : Row Sales.Output :=
    .cons (.string "A") (.cons (.int64 2) (.cons (.int64 5000) .nil))
  let count : Int := countRow.get (col Sales.orders)
  unless count == 2 do
    throw (IO.userError "Named row access must read non-null aggregate results")
  let revenue : Option Int := countRow.get (Column.named "revenue")
  unless revenue == some 5000 do
    throw (IO.userError "Row access by column name must return the correct value")
  let renamed : Row [{ Sales.city with name := "place" }] := .cons (.string "A") .nil
  let place : Option String := renamed.get (col { Sales.city with name := "place" })
  unless place == some "A" do
    throw (IO.userError "Named row access must use the selected alias")

def unpackJoined (row : Row Sales.SalesWithRegion) :
    Option String × Option Int × Option String :=
  (row.get (col Sales.city), row.get (col Sales.amount), row.get (col Sales.region))

def testJoinResults (duck : ParquetFFI.Connection) (salesFile citiesFile : System.FilePath) :
    IO Unit := do
  let query := Sales.salesWithRegion salesFile citiesFile
  let rows ← (query.orderBy [SortKey.ascColumn (col Sales.city),
    SortKey.ascColumn (col Sales.amount), SortKey.ascColumn (col Sales.region)]).execute duck
  unless rows.map unpackJoined == #[
      (some "A", some 1000, some "East"), (some "A", some 1000, some "West"),
      (some "A", some 1500, some "East"), (some "A", some 1500, some "West"),
      (some "A", none, some "East"), (some "A", none, some "West"),
      (some "O'Brien", some 3000, none)] do
    throw (IO.userError s!"Unexpected inner join result: {repr rows}")
  let grouped : Query [Sales.region, Sales.orders] :=
    (query.groupBy (col Sales.region)).aggregate [countRows.as Sales.orders]
  let totals ← (grouped.orderBy [SortKey.ascColumn (col Sales.region)]).execute duck
  match totals.toList with
  | [.cons (.string "East") (.cons (.int64 3) .nil),
     .cons (.string "West") (.cons (.int64 3) .nil),
     .cons .null (.cons (.int64 1) .nil)] => pure ()
  | _ => throw (IO.userError s!"Unexpected post-join aggregation: {repr totals}")

def testJoinComposition (duck : ParquetFFI.Connection) (salesFile citiesFile : System.FilePath) :
    IO Unit := do
  let sales : Query Sales.Input :=
    (Query.parquet Sales.Input salesFile).filterInt32Ge (col Sales.amount) 1200
  let cities : Query Sales.CityInput :=
    (Query.parquet Sales.CityInput citiesFile).filter (Predicate.stringEq (col Sales.region) "West")
  let joined : Query [{ Sales.city with name := "sales_city" }, Sales.amount,
      { Sales.city with name := "master_city" }, Sales.region] :=
    sales.innerJoin cities (col Sales.city) (col Sales.city) [
      .left (col Sales.city) "sales_city", JoinColumn.keepLeft (col Sales.amount),
      .right (col Sales.city) "master_city", JoinColumn.keepRight (col Sales.region)]
  let filtered := joined.filterInt32Ge (col Sales.amount) 1300
  match (← (filtered.limit 1).execute duck).toList with
  | [.cons (.string "A") (.cons (.int32 1500) (.cons (.string "A")
      (.cons (.string "West") .nil)))] => pure ()
  | rows => throw (IO.userError s!"Unexpected filtered join result: {repr rows}")
  let emptyProjection := sales.innerJoin cities (col Sales.city) (col Sales.city) []
  expectFailure (emptyProjection.execute duck) "projection must not be empty"
  let duplicate := sales.innerJoin cities (col Sales.city) (col Sales.city) [
    JoinColumn.keepLeft (col Sales.city), JoinColumn.keepRight (col Sales.city)]
  expectFailure (duplicate.execute duck) "duplicate or ambiguous column name"

def testJoinInputs (duck : ParquetFFI.Connection)
    (salesFile citiesFile missing : System.FilePath) : IO Unit := do
  let missingRight := Sales.salesWithRegion salesFile missing
  expectFailure (missingRight.execute duck) "Input schema inspection failed"
  expectFailure (missingRight.execute duck) missing.toString
  expectFailure ((Sales.salesWithRegion missing citiesFile).execute duck)
    "Input schema inspection failed"
  let schema : Dataset.Schema := { fields := #[
    { name := "city", type := .string, nullable := true },
    { name := "region", type := .int32, nullable := true }] }
  let dataset ← match Dataset.empty schema with
    | .ok dataset => pure dataset
    | .error error => throw (IO.userError error)
  let wrongFile := citiesFile.withExtension "wrong.parquet"
  Dataset.DuckDB.writeParquet duck wrongFile dataset
  expectFailure ((Sales.salesWithRegion salesFile wrongFile).execute duck)
    "input column type mismatch: region"
  expectFailure ((Sales.salesWithRegion salesFile salesFile).execute duck)
    "missing input column: region"

def testEmptyJoin (duck : ParquetFFI.Connection)
    (salesFile emptyFile missing : System.FilePath) : IO Unit := do
  let emptySchema : Dataset.Schema := { fields := #[
    { name := "city", type := .string, nullable := true },
    { name := "region", type := .string, nullable := true }] }
  let empty ← match Dataset.empty emptySchema with
    | .ok dataset => pure dataset
    | .error error => throw (IO.userError error)
  Dataset.DuckDB.writeParquet duck emptyFile empty
  unless (← (Sales.salesWithRegion salesFile emptyFile).execute duck).isEmpty do
    throw (IO.userError "Joining an empty input must return no rows")
  expectFailure ((Sales.salesWithRegion missing emptyFile).execute duck)
    "Input schema inspection failed"

def testNestedJoin (duck : ParquetFFI.Connection)
    (salesFile citiesFile missing : System.FilePath) : IO Unit := do
  let joined := Sales.salesWithRegion salesFile citiesFile
  let cities : Query Sales.CityInput := .parquet Sales.CityInput citiesFile
  let nested : Query [Sales.city, Sales.region] :=
    joined.innerJoin cities (col Sales.city) (col Sales.city) [
      JoinColumn.keepLeft (col Sales.city), JoinColumn.keepRight (col Sales.region)]
  unless (← nested.execute duck).size == 13 do
    throw (IO.userError "Nested joins must preserve the matching pairs from both joins")
  let missingCities : Query Sales.CityInput := .parquet Sales.CityInput missing
  let invalid := joined.innerJoin missingCities (col Sales.city) (col Sales.city) [
    JoinColumn.keepLeft (col Sales.city)]
  expectFailure (invalid.execute duck) "Input schema inspection failed"

def testJoinQuotedNames (duck : ParquetFFI.Connection)
    (salesFile citiesFile : System.FilePath) : IO Unit := do
  let schema : Dataset.Schema := { fields := #[
    { name := quotedCity.name, type := .string, nullable := true },
    { name := "region", type := .string, nullable := true }] }
  let cities ← match Dataset.fromRows schema #[
      #[some (.string "O'Brien"), some (.string "East")]] with
    | .ok dataset => pure dataset
    | .error error => throw (IO.userError error)
  Dataset.DuckDB.writeParquet duck citiesFile cities
  let sales : Query Sales.Input := .parquet Sales.Input salesFile
  let cities : Query [quotedCity, Sales.region] := .parquet [quotedCity, Sales.region] citiesFile
  let query : Query [Sales.city, { Sales.region with name := "area\"name" }] :=
    sales.innerJoin cities (col Sales.city) (col quotedCity) [
      JoinColumn.keepLeft (col Sales.city), .right (col Sales.region) "area\"name"]
  match (← query.execute duck).toList with
  | [.cons (.string "O'Brien") (.cons (.string "East") .nil)] => pure ()
  | rows => throw (IO.userError s!"Quoted join identifiers did not round-trip: {repr rows}")

def testJoins (duck : ParquetFFI.Connection) : IO Unit :=
  IO.FS.withTempDir fun dir => do
    let salesFile := dir / "sales'join.parquet"
    let citiesFile := dir / "city'join.parquet"
    let sales ← match Dataset.fromRows analysisSchema #[
        #[some (.string "A"), some (.int32 1000)],
        #[some (.string "A"), some (.int32 1500)],
        #[some (.string "A"), none],
        #[some (.string "B"), some (.int32 2000)],
        #[none, some (.int32 999)],
        #[some (.string "O'Brien"), some (.int32 3000)]] with
      | .ok dataset => pure dataset
      | .error error => throw (IO.userError error)
    let schema : Dataset.Schema := { fields := #[
      { name := "city", type := .string, nullable := true },
      { name := "region", type := .string, nullable := true }] }
    let cities ← match Dataset.fromRows schema #[
        #[some (.string "A"), some (.string "East")],
        #[some (.string "A"), some (.string "West")],
        #[none, some (.string "Unknown")],
        #[some (.string "C"), some (.string "East")],
        #[some (.string "O'Brien"), none]] with
      | .ok dataset => pure dataset
      | .error error => throw (IO.userError error)
    Dataset.DuckDB.writeParquet duck salesFile sales
    Dataset.DuckDB.writeParquet duck citiesFile cities
    testJoinResults duck salesFile citiesFile
    testJoinComposition duck salesFile citiesFile
    testNestedJoin duck salesFile citiesFile (dir / "missing.parquet")
    testJoinQuotedNames duck salesFile (dir / "quoted.parquet")
    testJoinInputs duck salesFile citiesFile (dir / "missing.parquet")
    testEmptyJoin duck salesFile (dir / "empty.parquet") (dir / "missing.parquet")

def unpackInput (row : Row Sales.Input) : Option String × Option Int :=
  (row.get (col Sales.city), row.get (col Sales.amount))

def testPredicateValues (duck : ParquetFFI.Connection) (file : System.FilePath) : IO Unit := do
  let query := Sales.salesInCity file "A" 1000
  let rows ← (query.orderBy [SortKey.ascColumn (col Sales.amount)]).execute duck
  unless rows.map unpackInput == #[
      (some "A", some 1000), (some "A", some 1500),
      (some "A", some 2147483647)] do
    throw (IO.userError s!"Unexpected combined filter result: {repr rows}")
  for city in ["O'Brien", "A' OR 1=1 --", "東京", "A\x00Z", ""] do
    let rows ← (Sales.salesInCity file city 0).execute duck
    unless rows.map unpackInput == #[(some city, some 1300)] do
      throw (IO.userError s!"String predicate did not round-trip: {repr city} {repr rows}")
  let maximum ← (Sales.salesInCity file "A" 2147483647).execute duck
  unless maximum.map unpackInput == #[(some "A", some 2147483647)] do
    throw (IO.userError "INTEGER maximum must be a valid filter value")
  let minimum ← (Sales.salesInCity file "A" (-2147483648)).execute duck
  unless minimum.size == 5 && (minimum.map unpackInput).contains (some "A", some (-2147483648)) do
    throw (IO.userError "INTEGER minimum must include all non-NULL A amounts")
  expectFailure ((Sales.salesInCity file "missing" 2147483648).execute duck)
    "filter value is outside INTEGER range"
  expectFailure ((Sales.salesInCity file "missing" (-2147483649)).execute duck)
    "filter value is outside INTEGER range"

def testPredicateChaining (duck : ParquetFFI.Connection) (file : System.FilePath) : IO Unit := do
  let input : Query Sales.Input := .parquet Sales.Input file
  let predicate : Predicate Sales.Input := (Predicate.stringEq (col Sales.city) "A").and
    ((Predicate.int32Ge (col Sales.amount) 1400).and
      (Predicate.int32Ge (col Sales.amount) 1499))
  let query := (input.filterInt32Ge (col Sales.amount) 0).filter predicate
  let rows ← (query.orderBy [SortKey.ascColumn (col Sales.amount)] |>.limit 1).execute duck
  unless rows.map unpackInput == #[(some "A", some 1500)] do
    throw (IO.userError s!"Nested predicate parameters were bound incorrectly: {repr rows}")
  let selected : Query [{ Sales.city with name := "place" }, Sales.amount] :=
    input.select (.cons (col Sales.city) "place" (.cons (col Sales.amount) "amount" .nil))
  let byAlias := selected.filter ((Predicate.stringEq (col { Sales.city with name := "place" }) "A").and
    (Predicate.int32Ge (col Sales.amount) 2147483647))
  unless (← byAlias.execute duck).size == 1 do
    throw (IO.userError "Predicates must reference selected aliases")

def testPredicateAggregates (duck : ParquetFFI.Connection) (file : System.FilePath) : IO Unit := do
  let input : Query Sales.Input := .parquet Sales.Input file
  let grouped : Query Sales.Output :=
    (input.groupBy (col Sales.city)).aggregate [
      countRows.as Sales.orders, (sum (col Sales.amount)).castInt64.as Sales.revenue]
  let predicate : Predicate Sales.Output := (Predicate.stringEq (col Sales.city) "A").and
    ((Predicate.int64Ge (col Sales.orders) 5).and
      (Predicate.int64Ge (col Sales.revenue) (-1)))
  let rows ← (grouped.filter predicate).execute duck
  unless rows.map unpack == #[(some "A", 6, some 3498)] do
    throw (IO.userError s!"Unexpected aggregate predicate result: {repr rows}")
  let nullSum := grouped.filter ((Predicate.stringEq (col Sales.city) "C").and
    (Predicate.int64Ge (col Sales.revenue) (-9223372036854775808)))
  unless (← nullSum.execute duck).isEmpty do
    throw (IO.userError "A NULL aggregate comparison must not pass the filter")
  let outOfRange := grouped.filter ((Predicate.stringEq (col Sales.city) "missing").and
    (Predicate.int64Ge (col Sales.orders) 9223372036854775808))
  expectFailure (outOfRange.execute duck) "filter value is outside BIGINT range"

def testPredicateIdentifiers (duck : ParquetFFI.Connection) (file : System.FilePath) : IO Unit := do
  let schema : Dataset.Schema := { fields := #[
    { name := quotedCity.name, type := .string, nullable := true },
    { name := quotedAmount.name, type := .int32, nullable := true }] }
  let dataset ← match Dataset.fromRows schema #[
      #[some (.string "O'Brien"), some (.int32 1000)]] with
    | .ok dataset => pure dataset
    | .error error => throw (IO.userError error)
  Dataset.DuckDB.writeParquet duck file dataset
  let input : Query [quotedCity, quotedAmount] := .parquet [quotedCity, quotedAmount] file
  let query := input.filter ((Predicate.stringEq (col quotedCity) "O'Brien").and
    (Predicate.int32Ge (col quotedAmount) 1000))
  match (← query.execute duck).toList with
  | [.cons (.string "O'Brien") (.cons (.int32 1000) .nil)] => pure ()
  | rows => throw (IO.userError s!"Quoted predicate identifiers did not round-trip: {repr rows}")

def testPredicates (duck : ParquetFFI.Connection) : IO Unit :=
  IO.FS.withTempDir fun dir => do
    let file := dir / "predicates.parquet"
    let dataset ← match Dataset.fromRows analysisSchema #[
        #[some (.string "A"), some (.int32 999)],
        #[some (.string "A"), some (.int32 1000)],
        #[some (.string "A"), some (.int32 1500)],
        #[some (.string "A"), some (.int32 2147483647)],
        #[some (.string "A"), some (.int32 (-2147483648))],
        #[some (.string "A"), none],
        #[some (.string "B"), some (.int32 1500)],
        #[some (.string "B"), none],
        #[some (.string "C"), none],
        #[none, some (.int32 1500)],
        #[none, none],
        #[some (.string "O'Brien"), some (.int32 1300)],
        #[some (.string "A' OR 1=1 --"), some (.int32 1300)],
        #[some (.string "東京"), some (.int32 1300)],
        #[some (.string "A\x00Z"), some (.int32 1300)],
        #[some (.string ""), some (.int32 1300)]] with
      | .ok dataset => pure dataset
      | .error error => throw (IO.userError error)
    Dataset.DuckDB.writeParquet duck file dataset
    testPredicateValues duck file
    testPredicateChaining duck file
    testPredicateAggregates duck file
    testPredicateIdentifiers duck (dir / "quoted.parquet")
    let empty ← match Dataset.empty analysisSchema with
      | .ok dataset => pure dataset
      | .error error => throw (IO.userError error)
    Dataset.DuckDB.writeParquet duck file empty
    unless (← (Sales.salesInCity file "A" 1000).execute duck).isEmpty do
      throw (IO.userError "A predicate on empty input must return no rows")

def testTextRecords (duck : ParquetFFI.Connection) : IO Unit :=
  IO.FS.withTempDir fun dir => do
    let file := dir / "text-records.parquet"
    let schema : Dataset.Schema := { fields := #[
      { name := "record_id", type := .int64, nullable := true },
      { name := "text", type := .string, nullable := true }] }
    let dataset ← match Dataset.fromRows schema #[
        #[some (.int64 9007199254740993), some (.string "abc")],
        #[some (.int64 9007199254740993), some (.string "東京")],
        #[some (.int64 9007199254740993), none],
        #[some (.int64 9007199254740992), some (.string "other")],
        #[some (.int64 7), none],
        #[some (.int64 8), some (.string "")],
        #[some (.int64 (-9223372036854775808)), some (.string "min")],
        #[some (.int64 9223372036854775807), some (.string "max")],
        #[none, some (.string "unmatched")]] with
      | .ok dataset => pure dataset
      | .error error => throw (IO.userError error)
    Dataset.DuckDB.writeParquet duck file dataset
    let records ← TextRecords.fetch duck file 9007199254740993
    unless records.size == 3 &&
        records.contains { recordId := some 9007199254740993, text := some "abc" } &&
        records.contains { recordId := some 9007199254740993, text := some "東京" } &&
        records.contains { recordId := some 9007199254740993, text := none } do
      throw (IO.userError s!"Unexpected text records: {repr records}")
    unless TextRecords.summarize records == { records := 3, missingTexts := 1, totalLength := 5 } do
      throw (IO.userError "Lean fold must include matching records and account for NULL text")
    let missing ← TextRecords.fetch duck file 42
    unless missing.isEmpty && TextRecords.summarize missing == {} do
      throw (IO.userError "No matching records must produce an empty array and zero summary")
    let nullText ← TextRecords.fetch duck file 7
    let emptyText ← TextRecords.fetch duck file 8
    unless TextRecords.summarize nullText == { records := 1, missingTexts := 1 } &&
        TextRecords.summarize emptyText == { records := 1 } do
      throw (IO.userError "NULL, empty text, and missing records must remain distinct")
    for (id, value) in [(-9223372036854775808, "min"), (9223372036854775807, "max"),
        (9007199254740992, "other")] do
      let found ← TextRecords.fetch duck file id
      unless found == #[{ recordId := some id, text := some value }] do
        throw (IO.userError s!"BIGINT equality did not match {id}: {repr found}")
    let input : Query TextRecords.Input := .parquet TextRecords.Input file
    let combined := input.filter ((Predicate.int64Eq (col TextRecords.recordId) 9007199254740993).and
      (Predicate.stringEq (col TextRecords.text) "東京"))
    let combinedRows ← combined.execute duck
    unless combinedRows.map TextRecords.TextRecord.ofRow ==
        #[{ recordId := some 9007199254740993, text := some "東京" }] do
      throw (IO.userError "Combined equality predicates must bind their parameters in order")
    expectFailure (TextRecords.fetch duck file 9223372036854775808)
      "filter value is outside BIGINT range"
    expectFailure (TextRecords.fetch duck file (-9223372036854775809))
      "filter value is outside BIGINT range"
    expectFailure (TextRecords.fetch duck (dir / "missing.parquet") 42)
      "Input schema inspection failed"

def testRevenueFilter (duck : ParquetFFI.Connection) : IO Unit :=
  IO.FS.withTempDir fun dir => do
    let file := dir / "revenue.parquet"
    let dataset ← match Dataset.fromRows analysisSchema #[
        #[some (.string "A"), some (.int32 3000)],
        #[some (.string "A"), some (.int32 2000)],
        #[some (.string "A"), none],
        #[some (.string "B"), none],
        #[some (.string "C"), some (.int32 4999)],
        #[some (.string "D"), some (.int32 5001)],
        #[none, some (.int32 5000)]] with
      | .ok dataset => pure dataset
      | .error error => throw (IO.userError error)
    Dataset.DuckDB.writeParquet duck file dataset
    testCityRevenueRecords duck file (dir / "missing.parquet")
    let query := Sales.citiesByMinimumRevenue file 5000
    let rows ← (query.orderBy [SortKey.ascColumn (col Sales.city)]).execute duck
    unless rows.map unpackSums == #[
        (some "A", some 5000), (some "D", some 5001), (none, some 5000)] do
      throw (IO.userError s!"Unexpected filtered revenue: {repr rows}")
    unless (← (Sales.citiesByMinimumRevenue file 5002).execute duck).isEmpty do
      throw (IO.userError "A threshold above all sums must return no rows")
    unless (← (Sales.citiesByMinimumRevenue file 9223372036854775807).execute duck).isEmpty do
      throw (IO.userError "BIGINT maximum threshold must be accepted")
    let minimumRows ← (Sales.citiesByMinimumRevenue file (-9223372036854775808)).execute duck
    unless minimumRows.size == 4 do
      throw (IO.userError "BIGINT minimum threshold must exclude only the NULL sum")
    expectFailure ((Sales.citiesByMinimumRevenue file 9223372036854775808).execute duck)
      "filter value is outside BIGINT range"
    expectFailure ((Sales.citiesByMinimumRevenue file (-9223372036854775809)).execute duck)
      "filter value is outside BIGINT range"

    let input : Query Sales.Input := .parquet Sales.Input file
    let grouped : Query Sales.Output :=
      (input.filterInt32Ge (col Sales.amount) 2000 |>.groupBy (col Sales.city)).aggregate [
        countRows.as Sales.orders, (sum (col Sales.amount)).castInt64.as Sales.revenue]
    let ordered : Query [Sales.revenue, Sales.city] :=
      (grouped.filterInt64Ge (col Sales.orders) 2 |>.filterInt64Ge (col Sales.revenue) 5000)
        |>.selectColumns [keep (col Sales.revenue), keep (col Sales.city)]
    match (← (ordered.limit 1).execute duck).toList with
    | [.cons (.int64 5000) (.cons (.string "A") .nil)] => pure ()
    | rows => throw (IO.userError s!"Unexpected reordered projection: {repr rows}")
    let quotedRevenue : QueryBuilder.Field := { Sales.revenue with name := "sum\"value" }
    let quoted : Query [Sales.city, quotedRevenue] :=
      ((input.groupBy (col Sales.city)).aggregate [
        (sum (col Sales.amount)).castInt64.as quotedRevenue]
        |>.filterInt64Ge (col quotedRevenue) 5001)
        |>.selectColumns [keep (col Sales.city), keep (col quotedRevenue)]
    match (← quoted.execute duck).toList with
    | [.cons (.string "D") (.cons (.int64 5001) .nil)] => pure ()
    | rows => throw (IO.userError s!"Unexpected quoted filter column: {repr rows}")
    expectFailure ((grouped.selectColumns []).execute duck) "projection must not be empty"
    expectFailure ((grouped.selectColumns [keep (col Sales.city), keep (col Sales.city)]).execute duck)
      "duplicate or ambiguous column name"

def test (duck : ParquetFFI.Connection) : IO Unit := do
  testRowAccess
  testJoins duck
  testPredicates duck
  testTextRecords duck
  testRevenueFilter duck
  IO.FS.withTempDir fun dir => do
    let file := dir / "sales'quoted.parquet"
    let writeRows (rows : Array (Array (Option Value))) : IO Unit := do
      let dataset ← match Dataset.fromRows analysisSchema rows with
        | .ok dataset => pure dataset
        | .error error => throw (IO.userError error)
      Dataset.DuckDB.writeParquet duck file dataset
    writeRows #[
      #[some (.string "A"), some (.int32 1000)],
      #[some (.string "A"), some (.int32 1500)],
      #[some (.string "B"), none],
      #[none, some (.int32 2000)],
      #[some (.string "E"), some (.int32 2000)],
      #[some (.string "D"), some (.int32 2000)],
      #[some (.string "C"), some (.int32 999)]]
    let result ← (Sales.topCities file).execute duck
    unless result.map unpack == #[
        (some "A", 2, some 2500), (some "D", 1, some 2000),
        (some "E", 1, some 2000), (none, 1, some 2000)] do
      throw (IO.userError s!"Unexpected typed query result: {repr result}")
    let reordered ← (reorderedTopCities file).execute duck
    unless reordered.map unpack == result.map unpack do
      throw (IO.userError "Named columns must preserve results after schema reordering")

    let input : Query Sales.Input := .parquet Sales.Input file
    let grouped : Query Sales.Output :=
      input.groupSum (Column.named "city") (Column.named "amount") "city" "orders" "revenue"
    let allGroups ← (grouped.orderBy [SortKey.asc "city"]).execute duck
    unless allGroups.map unpack == #[
        (some "A", 2, some 2500), (some "B", 1, none),
        (some "C", 1, some 999), (some "D", 1, some 2000),
        (some "E", 1, some 2000), (none, 1, some 2000)] do
      throw (IO.userError s!"Unexpected NULL aggregate result: {repr allGroups}")

    testAggregates duck input

    let firstOnly := (input.limit 1).groupSum .here (.there .here) "city" "orders" "revenue"
    unless (← firstOnly.execute duck).map unpack == #[(some "A", 1, some 1000)] do
      throw (IO.userError "limit before groupBy must limit input rows")
    let empty ← (Sales.topCities file |>.limit 0).execute duck
    unless empty.isEmpty do
      throw (IO.userError "limit 0 must return no rows")
    let cities : Query [{ Sales.city with name := "place" }] :=
      input.select (.cons (Column.named "city") "place" .nil)
    let cityRows ← (cities.orderBy [SortKey.asc "place"] |>.limit 1).execute duck
    match cityRows.toList with
    | [.cons (.string "A") .nil] => pure ()
    | _ => throw (IO.userError s!"Unexpected projected result: {repr cityRows}")

    let quotedPath := "'" ++ file.toString.replace "'" "''" ++ "'"
    discard <| duck.execute <|
      "COPY (SELECT 1000::INTEGER AS amount, 'A'::VARCHAR AS city, " ++
      s!"DATE '2020-01-01' AS extra) TO {quotedPath} (FORMAT PARQUET)"
    unless (← (Sales.topCities file).execute duck).map unpack == #[(some "A", 1, some 1000)] do
      throw (IO.userError "Reordered columns and extra unsupported types must be accepted")

    let quotedSchema : Dataset.Schema := { fields := #[
      { name := quotedCity.name, type := .string, nullable := true },
      { name := quotedAmount.name, type := .int32, nullable := true }] }
    let quotedDataset ← match Dataset.fromRows quotedSchema #[
        #[some (.string "O'Brien"), some (.int32 1000)]] with
      | .ok dataset => pure dataset
      | .error error => throw (IO.userError error)
    Dataset.DuckDB.writeParquet duck file quotedDataset
    let quotedInput : Query [quotedCity, quotedAmount] :=
      .parquet [quotedCity, quotedAmount] file
    let quotedQuery : Query Sales.Output :=
      quotedInput.groupSum (Column.named "city\"name") (Column.named "order")
        "city" "orders" "revenue"
    unless (← quotedQuery.execute duck).map unpack == #[(some "O'Brien", 1, some 1000)] do
      throw (IO.userError "Quoted identifiers and values must round-trip")
    let quotedAliases : Query [{ quotedCity with name := "key\"name" },
        { Sales.orders with name := "count\"name" }] :=
      (quotedInput.groupBy (col quotedCity)).aggregateAs "key\"name" [
        countRows.as { Sales.orders with name := "count\"name" }]
    match (← quotedAliases.execute duck).toList with
    | [.cons (.string "O'Brien") (.cons (.int64 1) .nil)] => pure ()
    | rows => throw (IO.userError s!"Quoted aggregate aliases must round-trip: {repr rows}")

    writeRows #[]
    unless (← (Sales.topCities file).execute duck).isEmpty do
      throw (IO.userError "Empty input must return no rows")
    unless (← (Sales.citiesByMinimumRevenue file 5000).execute duck).isEmpty do
      throw (IO.userError "Filtering aggregate results of empty input must return no rows")
    let counts := (input.groupBy (col Sales.city)).aggregate [countRows.as Sales.orders]
    let sums := (input.groupBy (col Sales.city)).aggregate [
      (sum (col Sales.amount)).castInt64.as Sales.revenue]
    unless (← counts.execute duck).isEmpty && (← sums.execute duck).isEmpty do
      throw (IO.userError "Aggregates over empty input must return no groups")

    let wrongSchema : Dataset.Schema := { fields := #[
      { name := "city", type := .string, nullable := true },
      { name := "amount", type := .int64, nullable := true }] }
    let wrong ← match Dataset.empty wrongSchema with
      | .ok dataset => pure dataset
      | .error error => throw (IO.userError error)
    Dataset.DuckDB.writeParquet duck file wrong
    expectFailure ((Sales.topCities file).execute duck) "input column type mismatch"
    let missing ← match Dataset.empty
        { fields := #[{ name := "city", type := .string, nullable := true }] } with
      | .ok dataset => pure dataset
      | .error error => throw (IO.userError error)
    Dataset.DuckDB.writeParquet duck file missing
    expectFailure ((Sales.topCities file).execute duck) "missing input column: amount"
    expectFailure ((Sales.topCities (dir / "missing.parquet")).execute duck)
      "Input schema inspection failed"

    let wrongResult : Dataset.DuckDB.QueryResult := {
      columns := #[
        { name := "wrong", type := .string, nullable := true },
        { name := "orders", type := .int64, nullable := true },
        { name := "revenue", type := .int64, nullable := true }]
      rows := #[] }
    match decodeResult Sales.Output wrongResult with
    | .ok _ => throw (IO.userError "Empty result must still validate column names")
    | .error _ => pure ()
    let wrongValue : Dataset.DuckDB.QueryResult := {
      columns := #[
        { name := "city", type := .string, nullable := true },
        { name := "orders", type := .int64, nullable := true },
        { name := "revenue", type := .int64, nullable := true }]
      rows := #[#[some (.string "A"), none, some (.int64 1000)]] }
    match decodeResult Sales.Output wrongValue with
    | .ok _ => throw (IO.userError "Non-null result must reject NULL")
    | .error _ => pure ()
    let tooLarge := { wrongValue with
      rows := #[#[some (.string "A"), some (.int64 9223372036854775808), none]] }
    match decodeResult Sales.Output tooLarge with
    | .ok _ => throw (IO.userError "BIGINT result must reject out-of-range values")
    | .error _ => pure ()
    let badFilter := (Query.parquet Sales.Input file).filterInt32Ge (.there .here) 2147483648
    expectFailure (badFilter.execute duck) "filter value is outside INTEGER range"
    let duplicate := (Query.parquet Sales.Input file).select
      (.cons .here "same" (.cons (.there .here) "SAME" .nil))
    expectFailure (duplicate.execute duck) "duplicate or ambiguous column name"

end QueryBuilderTests

def testParquetAnalysis (duck : ParquetFFI.Connection) : IO Unit :=
  IO.FS.withTempDir fun dir => do
    let file := dir / "sales.parquet"
    let writeRows (rows : Array (Array (Option Value))) : IO Unit := do
      let dataset ← match Dataset.fromRows analysisSchema rows with
        | .ok dataset => pure dataset
        | .error error => throw (IO.userError error)
      Dataset.DuckDB.writeParquet duck file dataset
    let checkAll (expected : Array Parquet.SalesTotal) : IO Unit := do
      let before ← IO.FS.readBinFile file
      let cli ← Parquet.analyzeFile file
      let ffi ← ParquetFFI.analyzeFile duck file
      let lean ← Dataset.Sales.analyzeFile duck file
      unless cli == expected && ffi == expected && lean == expected do
        throw (IO.userError s!"Analysis results differ: CLI {repr cli}, FFI {repr ffi}, Lean {repr lean}")
      unless (← IO.FS.readBinFile file) == before do
        throw (IO.userError "Analysis must not modify the source Parquet file")
    let pairs : Array (String × Int) := #[
      ("A", 1000), ("B", 1000), ("C", 1100), ("D", 1200),
      ("E", 1300), ("F", 1400), ("G", 1500), ("H", 1600),
      ("I", 1800), ("J", 1800), ("K", 1900), ("L", 2000),
      ("K", 1000), ("K", 999)]
    writeRows (pairs.map fun (city, amount) =>
      #[some (.string city), some (.int32 amount)])
    checkAll #[
      { city := "K", orders := 2, revenue := 2900 },
      { city := "L", orders := 1, revenue := 2000 },
      { city := "I", orders := 1, revenue := 1800 },
      { city := "J", orders := 1, revenue := 1800 },
      { city := "H", orders := 1, revenue := 1600 },
      { city := "G", orders := 1, revenue := 1500 },
      { city := "F", orders := 1, revenue := 1400 },
      { city := "E", orders := 1, revenue := 1300 },
      { city := "D", orders := 1, revenue := 1200 },
      { city := "C", orders := 1, revenue := 1100 }]
    writeRows #[]
    checkAll #[]
    writeRows #[#[none, some (.int32 999)]]
    expectFailure (Parquet.analyzeFile file) "NULL"
    expectFailure (ParquetFFI.analyzeFile duck file) "NULL"
    expectFailure (Dataset.Sales.analyzeFile duck file) "NULL"
    writeRows #[#[some (.string "A"), none]]
    expectFailure (Parquet.analyzeFile file) "NULL"
    expectFailure (ParquetFFI.analyzeFile duck file) "NULL"
    expectFailure (Dataset.Sales.analyzeFile duck file) "NULL"
    writeRows #[
      #[some (.string "A"), some (.int32 2147483647)],
      #[some (.string "A"), some (.int32 1000)]]
    expectFailure (Parquet.analyzeFile file) "out of range"
    expectFailure (ParquetFFI.analyzeFile duck file) "out of range"
    expectFailure (Dataset.Sales.analyzeFile duck file) "overflow"

def main : IO Unit := do
  unless datasetDropMissingTest && datasetNullFilterTest &&
      datasetNullableCompareRejectTest && datasetNullableGroupKeyRejectTest &&
      datasetRequireNonNullTest && datasetAppendAlignmentTest &&
      datasetEmptyValidationTest && datasetSortTest && datasetMultiKeySortTest &&
      allNullGroupTest && rejectNullAggregateTest &&
      int32SumOverflowTest #[2147483647, 1, -1] &&
      !(int32SumOverflowTest #[2147483647, -1, 1]) &&
      typedSalesRoundTripTest && typedSalesRejectsMismatchTest do
    throw (IO.userError "Dataset boundary and typed-schema contract tests failed")
  let testProduct : Page.ShopProduct := {
    slug := "test", name := "Test", category := "Demo", price := 100,
    art := "x", kind := "test", badge := "NEW", description := "Description",
    details := "Details" }
  let context : Page.Context := {
    requestId := 7, path := "/hello", usersHtml := "<ul></ul>", sqliteDemoHtml := "<pre>demo</pre>",
    boardPosts := #[{ id := 3, author := "Ada", message := "Hello" }],
    wikiArticles := #[{ slug := "hello", title := "Hello", content := "Wiki text" }],
    shopProducts := #[testProduct],
    shopCart := #[{ product := testProduct, quantity := 2 }],
    shopLatestOrderId := some 4,
    shopInventory := #[{ product := testProduct, stock := 7 }],
    shopOrders := #[{
      id := 4, customerName := "Test User", postalCode := "000-0000",
      address := "Test Address", phone := "000-0000-0000", total := 200,
      paymentStatus := "paid", fulfillmentStatus := "shipped",
      items := #[{
        productSlug := "test", productName := "Test", quantity := 2, unitPrice := 100 }] }],
    chatPort := 12345 }
  match (Lean.fromJson? (Lean.toJson context) : Except String Page.Context) with
  | .ok decoded =>
    unless decoded.requestId == context.requestId && decoded.path == context.path &&
        decoded.usersHtml == context.usersHtml && decoded.sqliteDemoHtml == context.sqliteDemoHtml &&
        decoded.boardPosts == context.boardPosts && decoded.wikiArticles == context.wikiArticles &&
        decoded.shopProducts == context.shopProducts && decoded.shopCart == context.shopCart &&
        decoded.shopLatestOrderId == context.shopLatestOrderId &&
        decoded.shopInventory == context.shopInventory && decoded.shopOrders == context.shopOrders &&
        decoded.chatPort == context.chatPort do
      throw (IO.userError "Page context must preserve every field through JSON")
  | .error error => throw (IO.userError s!"Page context decoding failed: {error}")
  let legacyContext := Lean.Json.mkObj [
    ("requestId", Lean.toJson (1 : Nat)), ("path", Lean.toJson ("/" : String)),
    ("usersHtml", Lean.toJson ("<ul></ul>" : String))]
  match (Lean.fromJson? legacyContext : Except String Page.Context) with
  | .ok decoded =>
    unless decoded.sqliteDemoHtml.isEmpty && decoded.boardPosts.isEmpty &&
        decoded.wikiArticles.isEmpty && decoded.shopProducts.isEmpty &&
        decoded.shopCart.isEmpty && decoded.shopLatestOrderId.isNone &&
        decoded.shopInventory.isEmpty && decoded.shopOrders.isEmpty && decoded.chatPort == 0 do
      throw (IO.userError "Legacy page context must default optional fields")
  | .error error => throw (IO.userError s!"Legacy page context decoding failed: {error}")
  let invalidContext := Lean.Json.mkObj [
    ("requestId", Lean.toJson (1 : Nat)), ("path", Lean.toJson ("/" : String)),
    ("usersHtml", Lean.toJson ("<ul></ul>" : String)), ("sqliteDemoHtml", .null)]
  match (Lean.fromJson? invalidContext : Except String Page.Context) with
  | .error _ => pure ()
  | .ok _ => throw (IO.userError "Present but invalid demo HTML must not be silently defaulted")
  let db <- Database.seededMemory
  unless IRT.itemPool.size == 30 do
    throw (IO.userError "CAT item pool must contain exactly thirty items")
  let catItems ← db.execute {
    sql := "SELECT item_id, a_milli, b_milli, c_milli FROM cat_items ORDER BY item_id"
    params := #[] }
  unless catItems.size == 30 && catItems[0]? ==
      some #[.integer 1, .integer 800, .integer (-2600), .integer 150] do
    throw (IO.userError "CAT item parameters must be seeded in SQLite")
  let catResponses ← db.execute { sql := "SELECT * FROM cat_responses", params := #[] }
  unless catResponses.isEmpty do
    throw (IO.userError "A new CAT run must have no saved responses")
  let startingAbility := IRT.posteriorAbility IRT.itemPool #[]
  let correctAbility := IRT.posteriorAbility IRT.itemPool
    #[{ itemId := 14, correct := true }]
  let incorrectAbility := IRT.posteriorAbility IRT.itemPool
    #[{ itemId := 14, correct := false }]
  unless correctAbility > startingAbility && incorrectAbility < startingAbility do
    throw (IO.userError "CAT EAP ability estimates must respond to correctness")
  let some firstItem := IRT.nextItem IRT.itemPool #[] |
    throw (IO.userError "CAT must select an initial item")
  unless IRT.nextItem IRT.itemPool #[{ itemId := firstItem.id, correct := true }] !=
      some firstItem do
    throw (IO.userError "CAT must not select an item more than once")
  let query <- match sampleQuery 3 with
    | .ok query => pure query
    | .error error => throw (IO.userError error)
  let expected := SampleData.users.extract 3 10
  unless (← db.execute query) == expected do
    throw (IO.userError "Parameterized query returned incorrect rows")
  let all <- renderQuery (.select #[.all] "users" none)
  unless SampleData.users.size == 10 && (← db.execute all) == SampleData.users do
    throw (IO.userError "Seeded database must contain exactly the ten synthetic source users")
  unless (← db.execute {
      sql := "SELECT sql FROM sqlite_master WHERE name = ?"
      params := #[.text "users"] }) == #[#[.text SampleData.sqliteSchema]] do
    throw (IO.userError "Displayed schema must match the actual database schema")
  let boardSelect <- renderQuery (.select #[.all] "posts" none)
  unless (← db.execute boardSelect).isEmpty do
    throw (IO.userError "A newly seeded bulletin board must have no posts")
  let boardInsert <- renderQuery (.insert "posts" #["author", "message"]
    #[#[.text "Ada", .text "Hello from SQLite"]])
  let _ ← db.execute boardInsert
  unless (← db.execute boardSelect) ==
      #[#[.integer 1, .text "Ada", .text "Hello from SQLite"]] do
    throw (IO.userError "MapleSQL post insertion and retrieval must use the shared SQLite database")
  let productSelect <- renderQuery (.select #[.all] "shop_products" none)
  unless (← db.execute productSelect).size == 8 do
    throw (IO.userError "A newly seeded shop must contain eight products")
  let inventorySelect <- renderQuery (.select #[.all] "shop_inventory" none)
  let inventoryRows ← db.execute inventorySelect
  unless inventoryRows.size == 8 &&
      inventoryRows.all (fun row => row[1]? == some (.integer 20)) do
    throw (IO.userError "A newly seeded shop must have inventory for every product")
  let cartInsert <- renderQuery (.insert "shop_cart_items" #["product_slug", "quantity"]
    #[#[.text "canvas-tote", .integer 2]])
  discard <| db.execute cartInsert
  let cartSelect <- renderQuery (.select #[.all] "shop_cart_items" none)
  unless (← db.execute cartSelect) == #[#[.text "canvas-tote", .integer 2]] do
    throw (IO.userError "MapleSQL cart insertion must persist in the shared SQLite database")
  let orderInsert <- renderQuery (.insert "shop_orders"
    #["customer_name", "postal_code", "address", "phone", "total",
      "payment_status", "fulfillment_status"]
    #[#[.text "Test User", .text "000-0000", .text "Test Address",
      .text "000-0000-0000", .integer 8250, .text "pending", .text "new"]])
  discard <| db.execute orderInsert
  let orderSelect <- renderQuery (.select #[.all] "shop_orders" none)
  unless (← db.execute orderSelect) ==
      #[#[.integer 1, .text "Test User", .text "000-0000", .text "Test Address",
        .text "000-0000-0000", .integer 8250, .text "pending", .text "new"]] do
    throw (IO.userError "MapleSQL order insertion must persist in the shared SQLite database")
  let wikiSelect <- renderQuery (.select #[.all] "wiki_articles" none)
  unless (← db.execute wikiSelect).size == 3 do
    throw (IO.userError "A newly seeded wiki must contain three starter articles")
  for row in SampleData.users do
    match row.toList with
    | [.integer id, .text _, .text email] =>
      unless email == s!"user-{id}@example.invalid" do
        throw (IO.userError "Dummy emails must use the reserved invalid domain")
    | _ => throw (IO.userError "Dummy users must have id, name and email")
  let emailQuery <- renderQuery (SampleData.emailsByNameStatement SampleData.duplicateName)
  unless emailQuery.sql == "SELECT \"email\" FROM \"users\" WHERE \"name\" = ?" &&
      emailQuery.params == #[.text SampleData.duplicateName] do
    throw (IO.userError "Email projection must bind the name separately")
  let expectedEmails := #[#[.text "user-1@example.invalid"], #[.text "user-2@example.invalid"]]
  let emails <- db.execute emailQuery
  unless emails == expectedEmails do
    throw (IO.userError "Same-name SELECT must return exactly two email-only rows")
  let missingName <- renderQuery (SampleData.emailsByNameStatement "No such dummy user")
  unless (← db.execute missingName).isEmpty do
    throw (IO.userError "Unmatched names must return no emails")
  let demo <- sqliteDemoHtml query (← db.execute query) emailQuery emails
  for text in #[SampleData.sourceUrl, SampleData.licenseUrl, SampleData.generatorUrl,
      escapeHtml SampleData.sourceSchema, escapeHtml SampleData.sqliteSchema,
      escapeHtml query.sql, escapeHtml (rowsJson expected).compress,
      escapeHtml (reprStr (sampleStatement 3)), escapeHtml emailQuery.sql,
      escapeHtml (Lean.Json.arr (emailQuery.params.map valueJson)).compress,
      escapeHtml (rowsJson expectedEmails).compress] do
    unless (demo.splitOn text).length > 1 do
      throw (IO.userError s!"Demo must display actual source, schema, and query output: {text}")
  let emptyQuery <- renderQuery (sampleStatement 10)
  unless (← db.execute emptyQuery).isEmpty do
    throw (IO.userError "IDs at or above ten must return empty results")

  let name := "'; DROP TABLE users; -- <script>&\""
  let email := "<script>&\"'@example.invalid"
  let insert <- renderQuery (.insert "users" #["id", "name", "email"]
    #[#[.integer 11, .text name, .text email]])
  unless (← db.execute insert).isEmpty do
    throw (IO.userError "INSERT should not return rows")
  let byName <- renderQuery (.select #[.all] "users"
    (some (.equal (.column "name") (.parameter (.text name)))))
  unless (← db.execute byName) == #[#[.integer 11, .text name, .text email]] do
    throw (IO.userError "Text parameters must round-trip without SQL interpolation")
  let injectedNameQuery <- renderQuery (SampleData.emailsByNameStatement name)
  unless (← db.execute injectedNameQuery) == #[#[.text email]] do
    throw (IO.userError "Email SELECT must bind SQL-like names without interpolation")
  unless (← usersHtml #[#[.integer 11, .text name, .text email]]) ==
      ("<ul><li>11: &#39;; DROP TABLE users; -- &lt;script&gt;&amp;&quot;" ++
        " <span>(&lt;script&gt;&amp;&quot;&#39;@example.invalid)</span></li></ul>") do
    throw (IO.userError "Database content must be HTML-escaped")

  let min : Int := -9223372036854775808
  let max : Int := 9223372036854775807
  unless (← db.execute { sql := "SELECT ?, ?", params := #[.integer min, .integer max] }) ==
      #[#[.integer min, .integer max]] do
    throw (IO.userError "SQLite integer boundaries must round-trip")
  let nulText := "before" ++ String.singleton (Char.ofNat 0) ++ "after"
  unless (← db.execute { sql := "SELECT ?", params := #[.text nulText] }) ==
      #[#[.text nulText]] do
    throw (IO.userError "SQLite text parameters must preserve embedded NUL bytes")

  expectFailure (db.execute { sql := "SELECT ?", params := #[.integer (max + 1)] })
    "signed 64-bit"
  expectFailure (db.execute { sql := "SELECT ?", params := #[.integer (min - 1)] })
    "signed 64-bit"
  expectFailure (db.execute { sql := "SELECT ?", params := #[] }) "parameter count mismatch"
  expectFailure (db.execute { sql := "SELECT 1", params := #[.integer 1] })
    "parameter count mismatch"
  expectFailure (db.execute { sql := "SELECT 1; DROP TABLE users", params := #[] })
    "one SQL statement"
  expectFailure (db.execute { sql := "", params := #[] }) "one statement"
  expectFailure (db.execute {
    sql := "SELECT 1" ++ String.singleton (Char.ofNat 0), params := #[] }) "NUL bytes"
  expectFailure (db.execute { sql := "SELECT * FROM missing", params := #[] })
    "no such table"
  expectFailure (db.execute { sql := "SELECT NULL", params := #[] }) "Unsupported"
  expectFailure (db.execute { sql := "SELECT 1.5", params := #[] }) "Unsupported"
  expectFailure (db.execute { sql := "SELECT x'00'", params := #[] }) "Unsupported"
  expectFailure (db.execute insert) "UNIQUE constraint"
  let repeatedEmail <- renderQuery (.insert "users" #["id", "name", "email"]
    #[#[.integer 12, .text "Another dummy", .text "user-1@example.invalid"]])
  expectFailure (db.execute repeatedEmail) "UNIQUE constraint"
  let missingEmail <- renderQuery (.insert "users" #["id", "name"]
    #[#[.integer 12, .text "Another dummy"]])
  expectFailure (db.execute missingEmail) "NOT NULL constraint"
  unless (← db.execute all).size == 11 do
    throw (IO.userError "Data should persist on the shared connection after query failures")
  let fresh <- Database.seededMemory
  unless (← fresh.execute all) == SampleData.users do
    throw (IO.userError "In-memory databases must be isolated per connection")

  let duck ← ParquetFFI.Connection.openMemory
  QueryBuilderTests.test duck
  testParquetAnalysis duck
  unless (← duck.execute "SELECT CAST(? AS BIGINT) + 1 AS answer, ? AS label"
      #[.integer 41, .text "ok"]) == #[#[.integer 42, .text "ok"]] do
    throw (IO.userError "DuckDB FFI must bind parameters and return typed results")
  unless (← duck.execute "SELECT CAST(? AS BIGINT), CAST(? AS BIGINT)"
      #[.integer min, .integer max]) == #[#[.integer min, .integer max]] do
    throw (IO.userError "DuckDB FFI integer boundaries must round-trip")
  expectFailure (duck.execute "SELECT CAST(? AS BIGINT)" #[.integer (max + 1)])
    "signed 64-bit"
  expectFailure (duck.execute "SELECT 1" #[.integer 1]) "parameter count mismatch"
  expectFailure (duck.execute "SELECT CAST(? AS BIGINT)") "parameter count mismatch"
  expectFailure (duck.execute "SELECT NULL") "NULL"
  expectFailure (duck.execute "SELECT 1.5") "Unsupported"
  expectFailure (duck.execute "SELECT * FROM missing_table") "missing_table"
  unless (← duck.execute "SELECT 1 AS id UNION ALL SELECT 2 ORDER BY id") ==
      #[#[.integer 1], #[.integer 2]] do
    throw (IO.userError "DuckDB FFI must return every result row in order")
  let typedResult ← Dataset.DuckDB.executeDataset duck
    ("SELECT TRUE AS flag, CAST(-2147483648 AS INTEGER) AS small, " ++
      "CAST(9223372036854775807 AS BIGINT) AS large, " ++
      "CAST(NULL AS VARCHAR) AS missing")
  unless typedResult.columns.map Dataset.DuckDB.ColumnInfo.type ==
      #[.bool, .int32, .int64, .string] &&
      typedResult.columns.all Dataset.DuckDB.ColumnInfo.nullable &&
      typedResult.rows == #[#[
        some (.bool true), some (.int32 (-2147483648)),
        some (.int64 9223372036854775807), none]] do
    throw (IO.userError "DuckDB Dataset FFI must preserve type widths and NULL cells")
  let nulText := "before" ++ String.singleton (Char.ofNat 0) ++ "after"
  let nulResult ← Dataset.DuckDB.executeDataset duck
    "SELECT decode(from_hex('6265666f7265006166746572')) AS text"
  unless nulResult.rows == #[#[some (.string nulText)]] do
    throw (IO.userError "DuckDB Dataset FFI must preserve embedded NUL bytes in strings")
  let boundDatasetResult ← Dataset.DuckDB.executeDataset duck
    ("SELECT ?::BOOLEAN AS flag, ?::INTEGER AS small, ?::BIGINT AS large, " ++
      "?::VARCHAR AS text, ?::VARCHAR AS missing")
    #[some (.bool true), some (.int32 (-2147483648)),
      some (.int64 9223372036854775807), some (.string nulText), none]
  unless boundDatasetResult.rows == #[#[
      some (.bool true), some (.int32 (-2147483648)),
      some (.int64 9223372036854775807), some (.string nulText), none]] do
    throw (IO.userError "DuckDB Dataset FFI must bind typed values and NULL safely")
  expectFailure (Dataset.DuckDB.executeDataset duck "SELECT ?::INTEGER" #[])
    "parameter count mismatch"
  expectFailure (Dataset.DuckDB.executeDataset duck "SELECT 1" #[some (.int32 2147483648)])
    "outside its signed range"
  expectFailure (Dataset.DuckDB.executeDataset duck "SELECT 1.5 AS unsupported")
    "Unsupported DuckDB Dataset type"
  expectFailure (Dataset.DuckDB.executeDataset duck
    "SELECT DATE '2020-01-01' AS unsupported") "Unsupported DuckDB Dataset type"
  expectFailure (Dataset.DuckDB.executeDataset duck "SELECT * FROM missing_dataset_table")
    "missing_dataset_table"
  let afterDatasetFailure ← Dataset.DuckDB.executeDataset duck
    "SELECT CAST(4 AS INTEGER) AS id"
  unless afterDatasetFailure.rows == #[#[some (.int32 4)]] do
    throw (IO.userError "DuckDB Dataset connection must remain usable after failures")
  let roundTripFile := System.FilePath.mk ".dataset-ffi-test.parquet"
  let roundTripText := "quote '" ++ String.singleton (Char.ofNat 0) ++ " preserved"
  let roundTripSchema : Schema := { fields := #[
    { name := "flag", type := .bool, nullable := true },
    { name := "small", type := .int32, nullable := true },
    { name := "large", type := .int64, nullable := true },
    { name := "label", type := .string, nullable := true }] }
  let roundTripDataset ← match Dataset.fromRows roundTripSchema #[#[
      some (.bool false), some (.int32 2147483647),
      some (.int64 (-9223372036854775808)), some (.string roundTripText)],
      #[some (.bool true), some (.int32 (-2147483648)),
      some (.int64 9223372036854775807), none]] with
    | .ok dataset => pure dataset
    | .error error => throw (IO.userError error)
  try
    Dataset.DuckDB.writeParquet duck roundTripFile roundTripDataset
    let restored ← Dataset.DuckDB.readParquet duck roundTripFile
    unless restored.rowCount == 2 &&
        restored.schema.fields.map Field.type == roundTripSchema.fields.map Field.type &&
        restored.schema.fields.map Field.name == roundTripSchema.fields.map Field.name &&
        datasetRowEquals (restored.row 0) #[
          some (.bool false), some (.int32 2147483647),
          some (.int64 (-9223372036854775808)), some (.string roundTripText)] &&
        datasetRowEquals (restored.row 1) #[
          some (.bool true), some (.int32 (-2147483648)),
          some (.int64 9223372036854775807), none] do
      throw (IO.userError "Parquet Dataset round-trip must preserve names, widths, order, and NULL")
    let emptyDataset ← match Dataset.empty roundTripSchema with
      | .ok dataset => pure dataset
      | .error error => throw (IO.userError error)
    Dataset.DuckDB.writeParquet duck roundTripFile emptyDataset
    let restoredEmpty ← Dataset.DuckDB.readParquet duck roundTripFile
    unless restoredEmpty.rowCount == 0 &&
        restoredEmpty.schema.fields.map Field.type == roundTripSchema.fields.map Field.type do
      throw (IO.userError "Empty Parquet Dataset round-trip must preserve its schema")
  finally
    if ← roundTripFile.pathExists then IO.FS.removeFile roundTripFile
  IO.println "PASS: SQLite execution, binding, result types, error recovery, memory isolation"
  IO.println "PASS: DuckDB FFI binding, typed results, and error handling"
  IO.println "PASS: Dataset invariants, null behavior, typed DuckDB FFI, and Parquet round-trip"
