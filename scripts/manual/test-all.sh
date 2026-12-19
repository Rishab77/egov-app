export MSYS_NO_PATHCONV=1

CITIZEN_ID="${1:-1}"
APPLICATION_ID="${2:-1}"

REST_BASE="http://127.0.0.1:4001/api"
GRAPHQL_URL="http://127.0.0.1:4003/graphql"
GRAPHQL_HEALTH="http://127.0.0.1:4003/health"
GRPC_CONTAINER="egov-grpc"

PASSED=0
FAILED=0

# gRPC is tested from inside the egov-grpc container, using the project's own .proto file.
read -r -d '' GRPC_SCRIPT << 'JS'
const grpc = require('@grpc/grpc-js');
const pl = require('@grpc/proto-loader');
const pkg = pl.loadSync('/app/services/grpc-service/src/proto/citizen_services.proto', {
  keepCase: true, longs: String, enums: String, defaults: true, oneofs: true,
});
const proto = grpc.loadPackageDefinition(pkg).citizenservices;
const c = new proto.CitizenServices('127.0.0.1:4002', grpc.credentials.createInsecure());
const id = Number(process.env.ID || 1);
const m = process.env.METHOD;
const reqs = {
  GetCitizenProfile: { citizen_id: id },
  ListCitizens: { limit: 3, offset: 0 },
  GetApplicationStatus: { application_id: id },
  ListApplicationsByCitizen: { citizen_id: id },
  ListDocumentsByCitizen: { citizen_id: id, limit: 5, offset: 0 },
};
c[m](reqs[m], (e, r) => {
  if (e) { console.error(e.message); process.exit(1); }
  console.log(JSON.stringify(r));
});
JS

short() {
  local text="${1:0:300}"
  [ "${#1}" -gt 300 ] && text="${text} ..."
  printf '        \033[90m%s\033[0m\n' "$text"
}

pass() { printf '\033[32m[PASS]\033[0m %s\n' "$1"; PASSED=$((PASSED + 1)); [ -n "${2:-}" ] && short "$2"; }
fail() { printf '\033[31m[FAIL]\033[0m %s\n        %s\n' "$1" "$2"; FAILED=$((FAILED + 1)); }

# REST or health check: expects HTTP 200.
check_http() {
  local name="$1" url="$2" out
  if out=$(curl -sS -f --max-time 15 "$url" 2>&1); then pass "$name" "$out"; else fail "$name" "$out"; fi
}

# GraphQL: expects a "data" field and no "errors" field in the reply.
check_graphql() {
  local name="$1" query="$2" out
  if ! out=$(curl -sS -f --max-time 15 -X POST "$GRAPHQL_URL" \
      -H 'Content-Type: application/json' \
      -d "{\"query\":\"${query}\"}" 2>&1); then
    fail "$name" "$out"; return
  fi
  if [[ "$out" == *'"errors"'* ]] || [[ "$out" != *'"data"'* ]]; then
    fail "$name" "$out"
  else
    pass "$name" "$out"
  fi
}

# gRPC: calls one method inside the container.
check_grpc() {
  local name="$1" method="$2" id="$3" out
  if out=$(docker exec -e "METHOD=${method}" -e "ID=${id}" "$GRPC_CONTAINER" node -e "$GRPC_SCRIPT" 2>&1); then
    pass "$name" "$out"
  else
    fail "$name" "$out"
  fi
}

echo
printf '\033[36m=== REST (http://127.0.0.1:4001) ===\033[0m\n'
check_http "REST health"                   "${REST_BASE}/health"
check_http "REST citizen profile"          "${REST_BASE}/citizens/${CITIZEN_ID}"
check_http "REST citizens list (limit 3)"  "${REST_BASE}/citizens?limit=3&offset=0"
check_http "REST application status"       "${REST_BASE}/applications/${APPLICATION_ID}"
check_http "REST applications by citizen"  "${REST_BASE}/applications/by-citizen/${CITIZEN_ID}"
check_http "REST documents by citizen"     "${REST_BASE}/documents/by-citizen/${CITIZEN_ID}?limit=5&offset=0"

echo
printf '\033[36m=== GraphQL (http://127.0.0.1:4003/graphql) ===\033[0m\n'
check_http    "GraphQL health"                "$GRAPHQL_HEALTH"
check_graphql "GraphQL citizenProfile"        "{ citizenProfile(citizenId: ${CITIZEN_ID}) { citizenId fullName district province } }"
check_graphql "GraphQL citizens (limit 3)"    "{ citizens(limit: 3, offset: 0) { items { citizenId fullName } } }"
check_graphql "GraphQL applicationStatus"     "{ applicationStatus(applicationId: ${APPLICATION_ID}) { applicationId serviceName status } }"
check_graphql "GraphQL applicationsByCitizen" "{ applicationsByCitizen(citizenId: ${CITIZEN_ID}) { items { applicationId serviceName status } } }"
check_graphql "GraphQL documentsByCitizen"    "{ documentsByCitizen(citizenId: ${CITIZEN_ID}, limit: 5, offset: 0) { items { documentId documentType fileName } } }"

echo
printf '\033[36m=== gRPC (127.0.0.1:4002, run inside the %s container) ===\033[0m\n' "$GRPC_CONTAINER"
check_grpc "gRPC GetCitizenProfile"         "GetCitizenProfile"         "$CITIZEN_ID"
check_grpc "gRPC ListCitizens (limit 3)"    "ListCitizens"              0
check_grpc "gRPC GetApplicationStatus"      "GetApplicationStatus"      "$APPLICATION_ID"
check_grpc "gRPC ListApplicationsByCitizen" "ListApplicationsByCitizen" "$CITIZEN_ID"
check_grpc "gRPC ListDocumentsByCitizen"    "ListDocumentsByCitizen"    "$CITIZEN_ID"

echo
if [ "$FAILED" -eq 0 ]; then
  printf '\033[32mResult: %d passed, %d failed\033[0m\n' "$PASSED" "$FAILED"
else
  printf '\033[31mResult: %d passed, %d failed\033[0m\n' "$PASSED" "$FAILED"
  exit 1
fi