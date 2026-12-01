#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
port="${1:-18732}"
base="http://127.0.0.1:$port"
work="$(mktemp -d)"
server_pid=""

cleanup() {
  if [[ -n "$server_pid" ]]; then
    if kill -0 "$server_pid" 2>/dev/null; then
      kill "$server_pid"
    fi
    wait "$server_pid" 2>/dev/null || true
  fi
  rm -f "$work/data/sales.parquet" "$work/data/sales-dataset.parquet" \
    "$work/data/sales-analysis.parquet" "$work/data/sales-analysis.parquet.next"
  rmdir "$work/data" 2>/dev/null || true
  rm -f "$work/server.log" "$work/cli.html" "$work/ffi.html" "$work/dataset.html" \
    "$work/post.body" "$work/analysis-before.parquet" \
    "$work/.lake" "$work/Pages" "$work/LeanWebStudy" "$work/LeanWebStudy.lean" \
    "$work/lakefile.lean" "$work/lake-manifest.json" "$work/lean-toolchain"
  rmdir "$work"
}
trap cleanup EXIT

for path in .lake Pages LeanWebStudy LeanWebStudy.lean lakefile.lean lake-manifest.json lean-toolchain; do
  ln -s "$root/$path" "$work/$path"
done
(cd "$work" && exec "$root/.lake/build/bin/leanwebstudy" "$port") >"$work/server.log" 2>&1 &
server_pid=$!
ready=false
for _ in $(seq 1 100); do
  kill -0 "$server_pid" 2>/dev/null || { cat "$work/server.log" >&2; exit 1; }
  if curl -fsS --max-time 1 "$base/health" >/dev/null 2>&1; then
    ready=true
    break
  fi
  sleep 0.1
done
if [[ "$ready" != true ]]; then
  cat "$work/server.log" >&2
  exit 1
fi

for page in 'parquet:cli' 'parquet-ffi:ffi' 'parquet-dataset:dataset'; do
  route="${page%%:*}"
  output="${page#*:}"
  if ! curl -fsS --max-time 120 "$base/$route/" >"$work/$output.html"; then
    cat "$work/server.log" >&2
    exit 1
  fi
done
python3 - "$work" <<'PY'
from html.parser import HTMLParser
from pathlib import Path
import sys

class TableReader(HTMLParser):
    def __init__(self):
        super().__init__()
        self.in_body = False
        self.in_cell = False
        self.rows = []

    def handle_starttag(self, tag, attrs):
        if tag == "tbody":
            self.in_body = True
        elif self.in_body and tag == "tr":
            self.rows.append([])
        elif self.in_body and tag in ("td", "th"):
            self.in_cell = True

    def handle_endtag(self, tag):
        if tag == "tbody":
            self.in_body = False
        elif tag in ("td", "th"):
            self.in_cell = False

    def handle_data(self, data):
        if self.in_body and self.in_cell:
            self.rows[-1].append(data)

expected = [
    ["Tokyo", "2", "2700"], ["Osaka", "1", "1800"],
    ["Fukuoka", "1", "1600"], ["Sapporo", "1", "1600"],
    ["Kobe", "1", "1500"], ["Sendai", "1", "1400"],
    ["Nara", "1", "1300"], ["Nagoya", "1", "1200"],
    ["Hiroshima", "1", "1100"], ["Kanazawa", "1", "1000"],
]
for name in ("cli", "ffi", "dataset"):
    html = (Path(sys.argv[1]) / f"{name}.html").read_text()
    parser = TableReader()
    parser.feed(html)
    if parser.rows != expected or "<form" in html or "sales-analysis.parquet" not in html:
        raise SystemExit(f"{name} analysis page: unexpected result {parser.rows}")
print("PASS: all Parquet analysis pages show the same top 10")
PY

cp "$work/data/sales-analysis.parquet" "$work/analysis-before.parquet"
post() {
  local route="$1" data="$2" status
  status="$(curl -sS --max-time 30 -o "$work/post.body" -w '%{http_code}' \
    -H "Origin: $base" --data "$data" "$base$route")"
  if [[ "$status" != 303 ]]; then
    echo "Expected 303 for $route, got $status" >&2
    cat "$work/server.log" >&2
    exit 1
  fi
}
post /parquet/add 'city=LegacyCLI&amount=1000'
post /parquet/update 'id=5&city=LegacyCLIUpdated&amount=1100'
post /parquet-ffi/add 'city=LegacyFFI&amount=1000'
post /parquet-ffi/update 'id=6&city=LegacyFFIUpdated&amount=1200'
post /parquet-dataset/add 'city=LegacyDataset&amount=1000'
post /parquet-dataset/update 'id=5&city=LegacyDatasetUpdated&amount=1300'
cmp "$work/analysis-before.parquet" "$work/data/sales-analysis.parquet"
python3 - "$work" <<'PY'
import json
from pathlib import Path
import subprocess
import sys

data = Path(sys.argv[1]) / "data"
for filename, expected in (
    ("sales.parquet", [
        {"id": 5, "city": "LegacyCLIUpdated", "amount": 1100},
        {"id": 6, "city": "LegacyFFIUpdated", "amount": 1200},
    ]),
    ("sales-dataset.parquet", [
        {"id": 5, "city": "LegacyDatasetUpdated", "amount": 1300},
    ]),
):
    path = str(data / filename).replace("'", "''")
    sql = f"SELECT id, city, amount FROM read_parquet('{path}') WHERE id >= 5 ORDER BY id"
    actual = json.loads(subprocess.check_output(["duckdb", "-json", "-c", sql], text=True))
    if actual != expected:
        raise SystemExit(f"{filename}: unexpected legacy rows {actual}")
PY
echo "PASS: legacy sales updates do not alter the analysis snapshot"
