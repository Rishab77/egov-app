#!/usr/bin/env bash
# Checks that the sample data is complete, consistent and identical on every
# rebuild, and that all three services read it.
#
# Run from the project root with the containers running:
#   bash scripts/manual/verify-data.sh
#
# Optional settings:
#   EXPECTED_CITIZENS=1000   expected number of citizens (seed.sql default)
#   EXPECTED_CHECKSUM=skip   skip the checksum when seed.sql was edited

export MSYS_NO_PATHCONV=1

EXPECTED_CITIZENS="${EXPECTED_CITIZENS:-1000}"
EXPECTED_APPLICATIONS="${EXPECTED_APPLICATIONS:-$((EXPECTED_CITIZENS * 3))}"
EXPECTED_DOCUMENTS="${EXPECTED_DOCUMENTS:-$((EXPECTED_CITIZENS * 7))}"
EXPECTED_CHECKSUM="${EXPECTED_CHECKSUM:-78a051f6066417111aa494f8ac527897}"
LIST_LIMIT="${LIST_LIMIT:-20}"
CHECK_SERVICES="${CHECK_SERVICES:-true}"

env_value() {
  # Reads a value from .env, ignoring Windows line endings.
  [ -f .env ] && grep -E "^$1=" .env | head -1 | cut -d= -f2- | tr -d '\r'
}
PG_USER="${POSTGRES_USER:-$(env_value POSTGRES_USER)}"
PG_DB="${POSTGRES_DB:-$(env_value POSTGRES_DB)}"
PG_USER="${PG_USER:-egov}"
PG_DB="${PG_DB:-egov_app}"

# Command used to run SQL. It can be replaced, for example for a local database.
PSQL_CMD="${PSQL_CMD:-docker exec -i egov-postgres psql -U $PG_USER -d $PG_DB -tA -q}"

PASSED=0
FAILED=0
ok()  { printf '\033[32m[PASS]\033[0m %s\n' "$1"; PASSED=$((PASSED + 1)); }
bad() { printf '\033[31m[FAIL]\033[0m %s\n        %s\n' "$1" "$2"; FAILED=$((FAILED + 1)); }

sql() { echo "$1" | $PSQL_CMD 2>&1 | tr -d '\r' | tail -1; }

expect_equal() {
  # usage: expect_equal "<description>" "<actual>" "<expected>"
  if [ "$2" = "$3" ]; then ok "$1 ($2)"; else bad "$1" "expected $3, got $2"; fi
}

echo
echo "=== Sample data verification ==="

expect_equal "citizens"             "$(sql 'SELECT count(*) FROM citizens;')"             "$EXPECTED_CITIZENS"
expect_equal "service applications" "$(sql 'SELECT count(*) FROM service_applications;')" "$EXPECTED_APPLICATIONS"
expect_equal "documents"            "$(sql 'SELECT count(*) FROM documents;')"            "$EXPECTED_DOCUMENTS"

expect_equal "applications without a citizen" \
  "$(sql 'SELECT count(*) FROM service_applications a LEFT JOIN citizens c USING (citizen_id) WHERE c.citizen_id IS NULL;')" 0
expect_equal "documents without a citizen" \
  "$(sql 'SELECT count(*) FROM documents d LEFT JOIN citizens c USING (citizen_id) WHERE c.citizen_id IS NULL;')" 0
expect_equal "documents linked to another citizen's application" \
  "$(sql 'SELECT count(*) FROM documents d JOIN service_applications a USING (application_id) WHERE a.citizen_id <> d.citizen_id;')" 0
expect_equal "duplicate citizenship numbers" \
  "$(sql 'SELECT count(*) - count(DISTINCT citizenship_no) FROM citizens;')" 0
expect_equal "application 1 belongs to citizen 1" \
  "$(sql 'SELECT citizen_id FROM service_applications WHERE application_id = 1;')" 1

MAX_DOCS="$(sql 'SELECT max(c) FROM (SELECT count(*) AS c FROM documents GROUP BY citizen_id) x;')"
if [ -n "$MAX_DOCS" ] && [ "$MAX_DOCS" -le "$LIST_LIMIT" ] 2> /dev/null; then
  ok "no citizen has more than $LIST_LIMIT documents (largest: $MAX_DOCS)"
else
  bad "documents per citizen" "largest is $MAX_DOCS, above the list limit of $LIST_LIMIT"
fi

# The checksum is the same on every rebuild when the data is deterministic.
if [ "$EXPECTED_CHECKSUM" = "skip" ]; then
  echo "[SKIP] checksum"
else
  CHECKSUM="$(echo "SET TIME ZONE 'UTC'; SET DateStyle = 'ISO, MDY'; SET extra_float_digits = 0;
SELECT md5(string_agg(t, '|' ORDER BY k COLLATE \"C\")) FROM (
  SELECT 'c' || lpad(citizen_id::text, 8, '0') AS k, c::text AS t FROM citizens c
  UNION ALL SELECT 'a' || lpad(application_id::text, 8, '0'), a::text FROM service_applications a
  UNION ALL SELECT 'd' || lpad(document_id::text, 8, '0'), d::text FROM documents d
) x;" | $PSQL_CMD 2>&1 | tr -d '\r' | tail -1)"
  expect_equal "data checksum" "$CHECKSUM" "$EXPECTED_CHECKSUM"
fi

if [ "$CHECK_SERVICES" = "true" ]; then
  echo
  echo "--- The three services read the same data ---"

  REST_COUNT=$(curl -fsS --max-time 15 "http://127.0.0.1:4001/api/citizens?limit=100&offset=0" 2> /dev/null | grep -o '"citizen_id"' | wc -l | tr -d ' ')
  expect_equal "REST returns 100 citizens for limit=100" "$REST_COUNT" 100

  GQL_COUNT=$(curl -fsS --max-time 15 -X POST http://127.0.0.1:4003/graphql -H 'Content-Type: application/json' \
    -d '{"query":"{ citizens(limit: 100, offset: 0) { items { citizenId } } }"}' 2> /dev/null | grep -o '"citizenId"' | wc -l | tr -d ' ')
  expect_equal "GraphQL returns 100 citizens for limit 100" "$GQL_COUNT" 100

  GRPC_JS="const grpc=require('@grpc/grpc-js');const pl=require('@grpc/proto-loader');const pkg=pl.loadSync('/app/services/grpc-service/src/proto/citizen_services.proto',{keepCase:true,longs:String,enums:String,defaults:true,oneofs:true});const proto=grpc.loadPackageDefinition(pkg).citizenservices;const c=new proto.CitizenServices('127.0.0.1:4002',grpc.credentials.createInsecure());c.ListCitizens({limit:500,offset:0},(e,r)=>{if(e){console.log('ERROR '+e.message);process.exit(0)}console.log(r.items.length)});"
  GRPC_COUNT=$(docker exec egov-grpc node -e "$GRPC_JS" 2>&1 | tr -d '\r' | tail -1)
  expect_equal "gRPC returns 100 citizens for limit 500 (cap)" "$GRPC_COUNT" 100
fi

echo
if [ "$FAILED" -eq 0 ]; then
  printf '\033[32mResult: %d passed, %d failed. Data verified.\033[0m\n' "$PASSED" "$FAILED"
else
  printf '\033[31mResult: %d passed, %d failed.\033[0m\n' "$PASSED" "$FAILED"
  exit 1
fi
