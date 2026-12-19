// Shared settings for all k6 tests. Every value can be overridden with an
// environment variable, for example: VUS=50 DURATION=60s SCENARIO=heavy

export const REST_URL = __ENV.REST_URL || 'http://127.0.0.1:4001';
export const GRPC_URL = __ENV.GRPC_URL || '127.0.0.1:4002';
export const GRAPHQL_URL = __ENV.GRAPHQL_URL || 'http://127.0.0.1:4003/graphql';

export const VUS = Number(__ENV.VUS || 10);
export const DURATION = __ENV.DURATION || '30s';

// Which set of operations each virtual user repeats: light, heavy or mixed.
export const SCENARIO = __ENV.SCENARIO || 'light';

// GraphQL only: "full" asks for every field that REST and gRPC return,
// "partial" asks only for the fields a client screen needs.
export const GRAPHQL_FIELDS = __ENV.GRAPHQL_FIELDS || 'full';

// Pause between iterations of one virtual user, in seconds.
export const THINK_TIME_S = Number(__ENV.THINK_TIME_S || 0.1);

// Per-request timeout. Slow network profiles need a generous value.
export const REQUEST_TIMEOUT_MS = Number(__ENV.REQUEST_TIMEOUT_MS || 10000);

// Records used by the operations.
export const CITIZEN_ID = Number(__ENV.CITIZEN_ID || 1);
export const APPLICATION_ID = Number(__ENV.APPLICATION_ID || 1);
export const LIST_LIMIT = Number(__ENV.LIST_LIMIT || 20);
export const HEAVY_LIST_LIMIT = Number(__ENV.HEAVY_LIST_LIMIT || 100);

// When STRICT=true the run fails if the success rate drops below 99%.
// P95_LIMIT_MS (optional) also fails the run when p95 latency is above the limit.
export const STRICT = (__ENV.STRICT || 'false') === 'true';
export const P95_LIMIT_MS = Number(__ENV.P95_LIMIT_MS || 0);