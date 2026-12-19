set -euo pipefail

# Stop Git Bash on Windows from rewriting paths inside arguments.
export MSYS_NO_PATHCONV=1

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT_DIR"

VUS="${VUS:-10}"
DURATION="${DURATION:-30s}"
SCENARIO="${SCENARIO:-light}"
COOLDOWN_S="${COOLDOWN_S:-3}"
RESULTS_DIR="${RESULTS_DIR:-results/direct/${SCENARIO}-${VUS}vu}"

REST_URL="${REST_URL:-http://127.0.0.1:4001}"
GRAPHQL_URL="${GRAPHQL_URL:-http://127.0.0.1:4003/graphql}"
GRAPHQL_HEALTH_URL="${GRAPHQL_URL%/graphql}/health"

if [ -z "${K6_BIN:-}" ]; then
  if command -v k6 > /dev/null 2>&1; then
    K6_BIN="k6"
  elif [ -x "/c/k6/k6-v0.57.0-windows-amd64/k6.exe" ]; then
    K6_BIN="/c/k6/k6-v0.57.0-windows-amd64/k6.exe"
  elif [ -x "/mnt/c/k6/k6-v0.57.0-windows-amd64/k6.exe" ]; then
    K6_BIN="/mnt/c/k6/k6-v0.57.0-windows-amd64/k6.exe"
  else
    echo "k6 was not found. Install it, or run: K6_BIN=/path/to/k6 bash $0" >&2
    exit 1
  fi
fi

# Both HTTP services must answer before the tests start.
if ! curl -fsS --max-time 5 "${REST_URL}/api/health" > /dev/null; then
  echo "The REST service does not answer at ${REST_URL}. Run: docker compose up -d" >&2
  exit 1
fi
if ! curl -fsS --max-time 5 "$GRAPHQL_HEALTH_URL" > /dev/null; then
  echo "The GraphQL service does not answer at ${GRAPHQL_HEALTH_URL}. Run: docker compose up -d" >&2
  exit 1
fi

mkdir -p "$RESULTS_DIR/raw"

# Keep these two headers the same as ROW_HEADER and OPS_HEADER in scripts/k6/lib/summary.js.
ROW_HEADER="protocol,variant,scenario,vus,seconds,requests,requests_per_s,operations,operations_per_s,req_avg_ms,req_p50_ms,req_p95_ms,req_p99_ms,op_avg_ms,op_p50_ms,op_p95_ms,op_p99_ms,op_max_ms,success_rate,bytes_received,bytes_sent,bytes_received_per_operation"
OPS_HEADER="protocol,variant,scenario,vus,operation,requests,operations,op_avg_ms,op_p50_ms,op_p95_ms,op_p99_ms,op_max_ms,success_rate"

# label | k6 script | GraphQL fields
TARGETS=(
  "rest|rest.test.js|full"
  "grpc|grpc.test.js|full"
  "graphql-full|graphql.test.js|full"
  "graphql-partial|graphql.test.js|partial"
)

echo "Scenario: ${SCENARIO} | virtual users: ${VUS} | duration: ${DURATION} per run"
echo "Results folder: ${RESULTS_DIR}"
echo

echo "$ROW_HEADER" > "$RESULTS_DIR/summary.csv"
echo "$OPS_HEADER" > "$RESULTS_DIR/operations.csv"

count=0
for target in "${TARGETS[@]}"; do
  IFS='|' read -r label script fields <<< "$target"
  count=$((count + 1))
  [ "$count" -gt 1 ] && sleep "$COOLDOWN_S"

  printf 'Running %-16s ... ' "$label"
  if env VUS="$VUS" DURATION="$DURATION" SCENARIO="$SCENARIO" GRAPHQL_FIELDS="$fields" \
      SUMMARY_FILE="$RESULTS_DIR/raw/${label}.json" \
      SUMMARY_ROW_FILE="$RESULTS_DIR/raw/${label}.row.csv" \
      SUMMARY_OPS_FILE="$RESULTS_DIR/raw/${label}.ops.csv" \
      "$K6_BIN" run "scripts/k6/${script}" > "$RESULTS_DIR/raw/${label}.log" 2>&1; then
    echo "done"
  else
    echo "k6 reported a problem, see $RESULTS_DIR/raw/${label}.log"
  fi

  if [ -s "$RESULTS_DIR/raw/${label}.row.csv" ]; then
    cat "$RESULTS_DIR/raw/${label}.row.csv" >> "$RESULTS_DIR/summary.csv"
    grep -v '^$' "$RESULTS_DIR/raw/${label}.ops.csv" >> "$RESULTS_DIR/operations.csv" || true
  fi
done

echo
echo "=== Overall (per whole operation) ==="
awk -F, 'NR == 1 {
  printf "%-18s %10s %9s %9s %9s %9s %12s\n", "target", "ops/s", "p50 ms", "p95 ms", "p99 ms", "success", "bytes/op"; next }
  { name = ($1 == "graphql") ? $1 "-" $2 : $1;
    printf "%-18s %10s %9s %9s %9s %8.2f%% %12s\n", name, $9, $15, $16, $17, $19 * 100, $22 }' "$RESULTS_DIR/summary.csv"

echo
echo "=== Per operation ==="
{
  echo "operation,target,ops,p50_ms,p95_ms,p99_ms"
  awk -F, 'NR > 1 { name = ($1 == "graphql") ? $1 "-" $2 : $1;
    printf "%s,%s,%s,%s,%s,%s\n", $5, name, $7, $9, $10, $11 }' "$RESULTS_DIR/operations.csv" | sort -t, -k1,1 -k2,2
} | awk -F, '{ printf "%-22s %-18s %8s %9s %9s %9s\n", $1, $2, $3, $4, $5, $6 }'

# Warn when any run had failed requests.
LOW=$(awk -F, 'NR > 1 && $19 < 0.99 { print $1 "-" $2 " (" $19 * 100 "%)" }' "$RESULTS_DIR/summary.csv")
if [ -n "$LOW" ]; then
  echo
  echo "WARNING: success rate below 99% for: $LOW"
  echo "The numbers above include failed requests. Check the .log files in $RESULTS_DIR/raw."
fi

echo
echo "Files written:"
echo "  $RESULTS_DIR/summary.csv"
echo "  $RESULTS_DIR/operations.csv"
echo "  $RESULTS_DIR/raw/ (k6 logs and full JSON for each run)"