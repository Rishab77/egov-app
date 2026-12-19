const documentsRepository = require('../repositories/documents.repository');
const { invalidArgument, internal } = require('../utils/grpcError');
const { Pagination } = require('../../../../shared/constants/pagination');

function toProtoDocument(row) {
  return {
    document_id: row.document_id,
    citizen_id: row.citizen_id,
    application_id: row.application_id || 0,
    document_type: row.document_type,
    file_name: row.file_name,
    file_size_bytes: row.file_size_bytes,
    uploaded_at: row.uploaded_at.toISOString(),
  };
}

async function listDocumentsByCitizen(call, callback) {
  try {
    const { citizen_id: citizenId, limit, offset } = call.request;

    if (!Number.isInteger(citizenId)) {
      return callback(invalidArgument('citizen_id must be an integer'));
    }

    const safeLimit = Math.min(limit || Pagination.DEFAULT_LIMIT, Pagination.MAX_LIMIT);
    const safeOffset = offset || Pagination.DEFAULT_OFFSET;

    const documents = await documentsRepository.findByCitizenId(citizenId, safeLimit, safeOffset);
    callback(null, { items: documents.map(toProtoDocument) });
  } catch (err) {
    console.error('ListDocumentsByCitizen failed:', err);
    callback(internal('Internal server error'));
  }
}

module.exports = { listDocumentsByCitizen };