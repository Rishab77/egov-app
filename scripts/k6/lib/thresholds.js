import { STRICT, P95_LIMIT_MS } from './config.js';
export function buildThresholds(protocol, operationNames) {
  const durationMetric = protocol === 'grpc' ? 'grpc_req_duration' : 'http_req_duration';
  const thresholds = {};

  for (const name of operationNames) {
    thresholds[`${durationMetric}{operation:${name}}`] = ['max>=0'];
    thresholds[`operation_duration{operation:${name}}`] = ['max>=0'];
    thresholds[`requests_total{operation:${name}}`] = ['count>=0'];
    thresholds[`operations_total{operation:${name}}`] = ['count>=0'];
    thresholds[`op_success{operation:${name}}`] = ['rate>=0'];
  }

  if (STRICT) {
    thresholds['op_success'] = ['rate>0.99'];
    if (P95_LIMIT_MS > 0) {
      thresholds['operation_duration'] = [`p(95)<${P95_LIMIT_MS}`];
    }
  }

  return thresholds;
}