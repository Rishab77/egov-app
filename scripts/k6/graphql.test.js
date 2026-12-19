import http from 'k6/http';
import { check, sleep } from 'k6';
import { GRAPHQL_URL, VUS, DURATION, THINK_TIME_S, REQUEST_TIMEOUT_MS } from './lib/config.js';
import { activeOperations } from './lib/operations.js';
import { requestsTotal, recordOperation } from './lib/metrics.js';
import { buildThresholds } from './lib/thresholds.js';
import { trendStats, makeSummaryHandler } from './lib/summary.js';

const operations = activeOperations();

// The request bodies are built once, so JSON.stringify is not repeated per request.
const requests = operations.map((op) => ({
  name: op.name,
  body: JSON.stringify({ query: op.graphql }),
}));

const headers = { 'Content-Type': 'application/json' };

export const options = {
  vus: VUS,
  duration: DURATION,
  summaryTrendStats: trendStats,
  thresholds: buildThresholds('graphql', operations.map((op) => op.name)),
};

export default function () {
  for (const request of requests) {
    const tags = { operation: request.name };
    const startedAt = Date.now();

    const res = http.post(GRAPHQL_URL, request.body, {
      headers,
      timeout: `${REQUEST_TIMEOUT_MS}ms`,
      tags,
    });
    requestsTotal.add(1, tags);

    const ok = check(res, {
      [`GraphQL ${request.name} returns data`]: (r) =>
        r.status === 200 && typeof r.body === 'string' && r.body.indexOf('"errors"') === -1,
    });

    recordOperation(tags, startedAt, ok);
  }

  sleep(THINK_TIME_S);
}

export const handleSummary = makeSummaryHandler('graphql');