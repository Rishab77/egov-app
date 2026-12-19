import { VUS, SCENARIO, GRAPHQL_FIELDS } from './config.js';

export const trendStats = ['avg', 'min', 'med', 'max', 'p(90)', 'p(95)', 'p(99)'];

export const ROW_HEADER = [
  'protocol', 'variant', 'scenario', 'vus', 'seconds',
  'requests', 'requests_per_s', 'operations', 'operations_per_s',
  'req_avg_ms', 'req_p50_ms', 'req_p95_ms', 'req_p99_ms',
  'op_avg_ms', 'op_p50_ms', 'op_p95_ms', 'op_p99_ms', 'op_max_ms',
  'success_rate', 'bytes_received', 'bytes_sent', 'bytes_received_per_operation',
].join(',');

export const OPS_HEADER = [
  'protocol', 'variant', 'scenario', 'vus', 'operation',
  'requests', 'operations',
  'op_avg_ms', 'op_p50_ms', 'op_p95_ms', 'op_p99_ms', 'op_max_ms',
  'success_rate',
].join(',');

const num = (v) => (typeof v === 'number' && isFinite(v) ? v : 0);
const fix = (v, digits) => num(v).toFixed(digits);

function values(data, metricName) {
  const metric = data.metrics[metricName];
  return metric && metric.values ? metric.values : {};
}

export function makeSummaryHandler(protocol) {
  const durationMetric = protocol === 'grpc' ? 'grpc_req_duration' : 'http_req_duration';
  const variant = protocol === 'graphql' ? GRAPHQL_FIELDS : 'standard';

  return function handleSummary(data) {
    const req = values(data, durationMetric);
    const op = values(data, 'operation_duration');
    const requests = num(values(data, 'requests_total').count);
    const operations = num(values(data, 'operations_total').count);
    const seconds = num(data.state && data.state.testRunDurationMs) / 1000;
    const success = values(data, 'op_success').rate;
    const received = num(values(data, 'data_received').count);
    const sent = num(values(data, 'data_sent').count);
    const vus = num(values(data, 'vus_max').max) || VUS;
    const reqPerSecond = seconds > 0 ? requests / seconds : 0;
    const opPerSecond = seconds > 0 ? operations / seconds : 0;
    const bytesPerOperation = operations > 0 ? received / operations : 0;

    const row = [
      protocol, variant, SCENARIO, vus, fix(seconds, 1),
      requests, fix(reqPerSecond, 2), operations, fix(opPerSecond, 2),
      fix(req.avg, 2), fix(req.med, 2), fix(req['p(95)'], 2), fix(req['p(99)'], 2),
      fix(op.avg, 2), fix(op.med, 2), fix(op['p(95)'], 2), fix(op['p(99)'], 2), fix(op.max, 2),
      fix(success, 4), received, sent, fix(bytesPerOperation, 0),
    ].join(',');

    // Per-operation rows, built from the tagged metrics.
    const opRows = [];
    const opText = [];
    for (const key of Object.keys(data.metrics)) {
      const match = key.match(/^operations_total\{operation:(.+)\}$/);
      if (!match) continue;
      const name = match[1];
      const d = values(data, `operation_duration{operation:${name}}`);
      const count = num(values(data, key).count);
      const reqCount = num(values(data, `requests_total{operation:${name}}`).count);
      const ok = values(data, `op_success{operation:${name}}`).rate;
      opRows.push([
        protocol, variant, SCENARIO, vus, name, reqCount, count,
        fix(d.avg, 2), fix(d.med, 2), fix(d['p(95)'], 2), fix(d['p(99)'], 2), fix(d.max, 2),
        fix(ok, 4),
      ].join(','));
      opText.push(
        `    ${name.padEnd(22)} ops ${String(count).padStart(6)} | p50 ${fix(d.med, 1).padStart(8)} | p95 ${fix(d['p(95)'], 1).padStart(8)} | p99 ${fix(d['p(99)'], 1).padStart(8)} ms`
      );
    }

    const lines = [];
    lines.push('');
    lines.push(`  ${protocol.toUpperCase()} (${variant}) | scenario: ${SCENARIO} | virtual users: ${vus} | ${fix(seconds, 1)} s`);
    lines.push(`  operations: ${operations} (${fix(opPerSecond, 1)} per second) | requests: ${requests} (${fix(reqPerSecond, 1)} per second) | success: ${fix(num(success) * 100, 2)}%`);
    lines.push(`  operation latency ms  avg ${fix(op.avg, 1)} | p50 ${fix(op.med, 1)} | p95 ${fix(op['p(95)'], 1)} | p99 ${fix(op['p(99)'], 1)} | max ${fix(op.max, 1)}`);
    lines.push(`  request latency ms    avg ${fix(req.avg, 1)} | p50 ${fix(req.med, 1)} | p95 ${fix(req['p(95)'], 1)} | p99 ${fix(req['p(99)'], 1)}`);
    lines.push(`  data received: ${received} bytes (${fix(bytesPerOperation, 0)} per operation)`);
    for (const line of opText) lines.push(line);
    lines.push('');

    const output = { stdout: lines.join('\n') };
    if (__ENV.SUMMARY_FILE) output[__ENV.SUMMARY_FILE] = JSON.stringify(data, null, 2);
    if (__ENV.SUMMARY_ROW_FILE) output[__ENV.SUMMARY_ROW_FILE] = row + '\n';
    if (__ENV.SUMMARY_OPS_FILE) output[__ENV.SUMMARY_OPS_FILE] = opRows.join('\n') + '\n';
    return output;
  };
}