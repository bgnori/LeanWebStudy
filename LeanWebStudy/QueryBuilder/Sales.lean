import LeanWebStudy.QueryBuilder

namespace LeanWebStudy.QueryBuilder.Sales

def city : Field := { name := "city", type := .string, nullable := true }
def amount : Field := { name := "amount", type := .int32, nullable := true }
def orders : Field := { name := "orders", type := .int64, nullable := false }
def revenue : Field := { name := "revenue", type := .int64, nullable := true }

abbrev Input : Schema := [city, amount]
abbrev Output : Schema := [city, orders, revenue]

def topCities (file : System.FilePath) : Query Output :=
  let input : Query Input := .parquet Input file
  let filtered := input.filterInt32Ge (Column.named "amount") 1000
  let grouped : Query Output :=
    filtered.groupSum (Column.named "city") (Column.named "amount") "city" "orders" "revenue"
  let ordered := grouped.orderBy [SortKey.desc "revenue", SortKey.asc "city"]
  ordered.limit 10

end LeanWebStudy.QueryBuilder.Sales
