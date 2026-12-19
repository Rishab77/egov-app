const applicationsRepository = require('../repositories/applications.repository');
const { notFound, invalidArgument, internal } = require('../utils/grpcError');

function toProtoApplication(row) {
  return {
    application_id: row.application_id,
    citizen_id: row.citizen_id,
    service_name: row.service_name,
    status: row.status,
    submitted_at: row.submitted_at.toISOString(),
    last_updated_at: row.last_updated_at.toISOString(),
    remarks: row.remarks || '',
  };
}

async function getApplicationStatus(call, callback) {
  try {
    const { application_id: applicationId } = call.request;

    if (!Number.isInteger(applicationId)) {
      return callback(invalidArgument('application_id must be an integer'));
    }

    const application = await applicationsRepository.findById(applicationId);
    if (!application) {
      return callback(notFound('Application not found'));
    }

    callback(null, toProtoApplication(application));
  } catch (err) {
    console.error('GetApplicationStatus failed:', err);
    callback(internal('Internal server error'));
  }
}

async function listApplicationsByCitizen(call, callback) {
  try {
    const { citizen_id: citizenId } = call.request;

    if (!Number.isInteger(citizenId)) {
      return callback(invalidArgument('citizen_id must be an integer'));
    }

    const applications = await applicationsRepository.findByCitizenId(citizenId);
    callback(null, { items: applications.map(toProtoApplication) });
  } catch (err) {
    console.error('ListApplicationsByCitizen failed:', err);
    callback(internal('Internal server error'));
  }
}

module.exports = { getApplicationStatus, listApplicationsByCitizen };