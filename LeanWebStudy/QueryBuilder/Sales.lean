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
  let filtered := input.filterInt32Ge (.there .here) 1000
  let grouped : Query Output := filtered.groupSum .here (.there .here) "city" "orders" "revenue"
  let ordered := grouped.orderBy [
    { field := revenue, column := .there (.there .here), ascending := false },
    { field := city, column := .here, ascending := true }]
  ordered.limit 10

end LeanWebStudy.QueryBuilder.Sales
