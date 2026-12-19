import {
  SCENARIO,
  GRAPHQL_FIELDS,
  CITIZEN_ID,
  APPLICATION_ID,
  LIST_LIMIT,
  HEAVY_LIST_LIMIT,
} from './config.js';

// Fields returned by REST and gRPC are always complete objects.
// GraphQL "full" requests the same fields; "partial" requests fewer.
const FIELD_SETS = {
  full: {
    citizen: 'citizenId fullName citizenshipNo district province phoneNumber email dateOfBirth createdAt',
    application: 'applicationId citizenId serviceName status submittedAt lastUpdatedAt remarks',
    document: 'documentId citizenId applicationId documentType fileName fileSizeBytes uploadedAt',
  },
  partial: {
    citizen: 'citizenId fullName district province',
    application: 'applicationId serviceName status',
    document: 'documentId documentType fileName',
  },
};

if (!FIELD_SETS[GRAPHQL_FIELDS]) {
  throw new Error(`GRAPHQL_FIELDS must be "full" or "partial", got "${GRAPHQL_FIELDS}"`);
}
const f = FIELD_SETS[GRAPHQL_FIELDS];

const restCitizen = `/api/citizens/${CITIZEN_ID}`;
const restApplications = `/api/applications/by-citizen/${CITIZEN_ID}`;
const restDocuments = `/api/documents/by-citizen/${CITIZEN_ID}?limit=${LIST_LIMIT}&offset=0`;

const grpcCitizen = ['GetCitizenProfile', { citizen_id: CITIZEN_ID }];
const grpcApplications = ['ListApplicationsByCitizen', { citizen_id: CITIZEN_ID }];
const grpcDocuments = ['ListDocumentsByCitizen', { citizen_id: CITIZEN_ID, limit: LIST_LIMIT, offset: 0 }];

// Each operation lists the REST requests, the gRPC calls and the single
// GraphQL query that deliver the same information.
const OPERATIONS = {
  citizenProfile: {
    rest: [restCitizen],
    grpc: [grpcCitizen],
    graphql: `{ citizenProfile(citizenId: ${CITIZEN_ID}) { ${f.citizen} } }`,
  },
  applicationStatus: {
    rest: [`/api/applications/${APPLICATION_ID}`],
    grpc: [['GetApplicationStatus', { application_id: APPLICATION_ID }]],
    graphql: `{ applicationStatus(applicationId: ${APPLICATION_ID}) { ${f.application} } }`,
  },
  applicationsByCitizen: {
    rest: [restApplications],
    grpc: [grpcApplications],
    graphql: `{ applicationsByCitizen(citizenId: ${CITIZEN_ID}) { items { ${f.application} } } }`,
  },
  documentsByCitizen: {
    rest: [restDocuments],
    grpc: [grpcDocuments],
    graphql: `{ documentsByCitizen(citizenId: ${CITIZEN_ID}, limit: ${LIST_LIMIT}, offset: 0) { items { ${f.document} } } }`,
  },
  citizenList: {
    rest: [`/api/citizens?limit=${HEAVY_LIST_LIMIT}&offset=0`],
    grpc: [['ListCitizens', { limit: HEAVY_LIST_LIMIT, offset: 0 }]],
    graphql: `{ citizens(limit: ${HEAVY_LIST_LIMIT}, offset: 0) { items { ${f.citizen} } } }`,
  },
  // A citizen overview screen: profile, applications and documents together.
  // REST and gRPC need three calls. GraphQL needs one query.
  citizenOverview: {
    rest: [restCitizen, restApplications, restDocuments],
    grpc: [grpcCitizen, grpcApplications, grpcDocuments],
    graphql: `{ citizenProfile(citizenId: ${CITIZEN_ID}) { ${f.citizen} applications { ${f.application} } documents(limit: ${LIST_LIMIT}, offset: 0) { ${f.document} } } }`,
  },
};

export const SCENARIOS = {
  light: ['citizenProfile', 'applicationStatus', 'applicationsByCitizen', 'documentsByCitizen'],
  heavy: ['citizenList', 'citizenOverview'],
  mixed: [
    'citizenProfile',
    'applicationStatus',
    'applicationsByCitizen',
    'documentsByCitizen',
    'citizenList',
    'citizenOverview',
  ],
};

// Returns the list of operations for the selected scenario, each with its name.
export function activeOperations() {
  const names = SCENARIOS[SCENARIO];
  if (!names) {
    throw new Error(`SCENARIO must be one of ${Object.keys(SCENARIOS).join(', ')}, got "${SCENARIO}"`);
  }
  return names.map((name) => ({ name, ...OPERATIONS[name] }));
}