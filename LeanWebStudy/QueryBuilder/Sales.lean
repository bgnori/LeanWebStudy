import LeanWebStudy.QueryBuilder

namespace LeanWebStudy.QueryBuilder.Sales

def city : Field := { name := "city", type := .string, nullable := true }
def amount : Field := { name := "amount", type := .int32, nullable := true }
def orders : Field := { name := "orders", type := .int64, nullable := false }
def revenue : Field := { name := "revenue", type := .int64, nullable := true }

abbrev Input : Schema := [city, amount]
abbrev Output : Schema := [city, orders, revenue]
abbrev RevenueOutput : Schema := [city, revenue]

structure CityRevenue where
  city : Option String
  revenue : Option Int
  deriving BEq, Repr

def CityRevenue.ofRow (row : Row RevenueOutput) : CityRevenue :=
  match row with
  | .cons city (.cons revenue .nil) =>
    let city := match city with
      | .null => none
      | .string city => some city
    let revenue := match revenue with
      | .null => none
      | .int64 revenue => some revenue
    { city, revenue }

def topCities (file : System.FilePath) : Query Output :=
  let input : Query Input := .parquet Input file
  let filtered := input.filterInt32Ge (col amount) 1000
  let grouped : Query Output :=
    (filtered.groupBy (col city)).aggregate [
      countRows.as orders,
      (sum (col amount)).castInt64.as revenue]
  let ordered := grouped.orderBy [SortKey.descColumn (col revenue), SortKey.ascColumn (col city)]
  ordered.limit 10

def citiesByMinimumRevenue (file : System.FilePath) (minimum : Int) : Query RevenueOutput :=
  let input : Query Input := .parquet Input file
  let grouped : Query Output :=
    (input.groupBy (col city)).aggregate [
      countRows.as orders,
      (sum (col amount)).castInt64.as revenue]
  let filtered := grouped.filterInt64Ge (col revenue) minimum
  filtered.selectColumns [keep (col city), keep (col revenue)]

def fetchCitiesByMinimumRevenue (connection : LeanWebStudy.ParquetFFI.Connection)
    (file : System.FilePath) (minimum : Int) : IO (Array CityRevenue) := do
  let rows ← (citiesByMinimumRevenue file minimum).execute connection
  pure (rows.map CityRevenue.ofRow)

end LeanWebStudy.QueryBuilder.Sales
