import http from 'k6/http';
import { check, sleep } from 'k6';
import { REST_URL, VUS, DURATION, THINK_TIME_S, REQUEST_TIMEOUT_MS } from './lib/config.js';
import { activeOperations } from './lib/operations.js';
import { requestsTotal, recordOperation } from './lib/metrics.js';
import { buildThresholds } from './lib/thresholds.js';
import { trendStats, makeSummaryHandler } from './lib/summary.js';

const operations = activeOperations();

export const options = {
  vus: VUS,
  duration: DURATION,
  summaryTrendStats: trendStats,
  thresholds: buildThresholds('rest', operations.map((op) => op.name)),
};

export default function () {
  for (const op of operations) {
    const tags = { operation: op.name };
    const startedAt = Date.now();
    let allOk = true;

    for (const path of op.rest) {
      const res = http.get(`${REST_URL}${path}`, {
        timeout: `${REQUEST_TIMEOUT_MS}ms`,
        tags,
      });
      requestsTotal.add(1, tags);
      const ok = check(res, { [`REST ${op.name} returns 200`]: (r) => r.status === 200 });
      allOk = allOk && ok;
    }

    recordOperation(tags, startedAt, allOk);
  }

  sleep(THINK_TIME_S);
}

export const handleSummary = makeSummaryHandler('rest');