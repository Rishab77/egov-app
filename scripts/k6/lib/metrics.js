import { Counter, Rate, Trend } from 'k6/metrics';

// Counts every network request or call that a test sends.
export const requestsTotal = new Counter('requests_total');

// Counts finished operations. One operation can need several requests:
// the citizen overview is 3 calls for REST and gRPC but 1 query for GraphQL.
export const operationsTotal = new Counter('operations_total');

// Share of operations in which every request succeeded.
export const opSuccess = new Rate('op_success');

// Time for a whole operation, from its first request to its last response,
// in milliseconds. This is the figure to compare between protocols.
export const operationDuration = new Trend('operation_duration', true);

// Records the end of one operation.
export function recordOperation(tags, startedAt, allOk) {
  operationDuration.add(Date.now() - startedAt, tags);
  operationsTotal.add(1, tags);
  opSuccess.add(allOk, tags);
}