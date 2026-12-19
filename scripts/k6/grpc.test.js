import grpc from 'k6/net/grpc';
import { check, sleep } from 'k6';
import { GRPC_URL, VUS, DURATION, THINK_TIME_S, REQUEST_TIMEOUT_MS } from './lib/config.js';
import { activeOperations } from './lib/operations.js';
import { requestsTotal, recordOperation } from './lib/metrics.js';
import { buildThresholds } from './lib/thresholds.js';
import { trendStats, makeSummaryHandler } from './lib/summary.js';

const operations = activeOperations();

export const options = {
  vus: VUS,
  duration: DURATION,
  summaryTrendStats: trendStats,
  thresholds: buildThresholds('grpc', operations.map((op) => op.name)),
};

const protoPath = __ENV.GRPC_PROTO_PATH || '../../services/grpc-service/src/proto/citizen_services.proto';
const SERVICE = 'citizenservices.CitizenServices';

const client = new grpc.Client();
client.load([], protoPath);

// Each virtual user opens one connection and keeps it, the same way the
// REST and GraphQL tests reuse their HTTP keep-alive connections.
let connected = false;

export default function () {
  if (!connected) {
    client.connect(GRPC_URL, { plaintext: true, timeout: `${REQUEST_TIMEOUT_MS}ms` });
    connected = true;
  }

  for (const op of operations) {
    const tags = { operation: op.name };
    const startedAt = Date.now();
    let allOk = true;

    for (const [method, message] of op.grpc) {
      const res = client.invoke(`${SERVICE}/${method}`, message, {
        timeout: `${REQUEST_TIMEOUT_MS}ms`,
        tags,
      });
      requestsTotal.add(1, tags);
      const ok = check(res, { [`gRPC ${op.name} returns OK`]: (r) => r && r.status === grpc.StatusOK });
      allOk = allOk && ok;
    }

    recordOperation(tags, startedAt, allOk);
  }

  sleep(THINK_TIME_S);
}

export const handleSummary = makeSummaryHandler('grpc');