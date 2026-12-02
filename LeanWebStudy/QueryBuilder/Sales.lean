import LeanWebStudy.QueryBuilder

namespace LeanWebStudy.QueryBuilder.Sales

def city : Field := { name := "city", type := .string, nullable := true }
def amount : Field := { name := "amount", type := .int32, nullable := true }
def orders : Field := { name := "orders", type := .int64, nullable := false }
def revenue : Field := { name := "revenue", type := .int64, nullable := true }
def region : Field := { name := "region", type := .string, nullable := true }

abbrev Input : Schema := [city, amount]
abbrev Output : Schema := [city, orders, revenue]
abbrev RevenueOutput : Schema := [city, revenue]
abbrev CityInput : Schema := [city, region]
abbrev SalesWithRegion : Schema := [city, amount, region]

structure CityRevenue where
  city : Option String
  revenue : Option Int
  deriving BEq, Repr

def CityRevenue.ofRow (row : Row RevenueOutput) : CityRevenue :=
  { city := row.get (col Sales.city), revenue := row.get (col Sales.revenue) }

def topCities (file : System.FilePath) : Query Output :=
  let input : Query Input := .parquet Input file
  let filtered := input.filterInt32Ge (col amount) 1000
  let grouped : Query Output :=
    (filtered.groupBy (col city)).aggregate [
      countRows.as orders,
      (sum (col amount)).castInt64.as revenue]
  let ordered := grouped.orderBy [SortKey.descColumn (col revenue), SortKey.ascColumn (col city)]
  ordered.limit 10

def salesInCity (file : System.FilePath) (cityName : String) (minimum : Int) : Query Input :=
  let input : Query Input := .parquet Input file
  input.filter ((Predicate.stringEq (col city) cityName).and
    (Predicate.int32Ge (col amount) minimum))

def salesWithRegion (salesFile citiesFile : System.FilePath) : Query SalesWithRegion :=
  let sales : Query Input := .parquet Input salesFile
  let cities : Query CityInput := .parquet CityInput citiesFile
  sales.innerJoin cities (col city) (col city) [
    JoinColumn.keepLeft (col city),
    JoinColumn.keepLeft (col amount),
    JoinColumn.keepRight (col region)]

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
