const citizensRepository = require('../repositories/citizens.repository');
const { notFound, invalidArgument, internal } = require('../utils/grpcError');
const { Pagination } = require('../../../../shared/constants/pagination');

function toProtoCitizen(row) {
  return {
    citizen_id: row.citizen_id,
    full_name: row.full_name,
    citizenship_no: row.citizenship_no,
    district: row.district,
    province: row.province,
    phone_number: row.phone_number || '',
    email: row.email || '',
    date_of_birth: row.date_of_birth.toISOString().split('T')[0],
    created_at: row.created_at.toISOString(),
  };
}

async function getCitizenProfile(call, callback) {
  try {
    const { citizen_id: citizenId } = call.request;

    if (!Number.isInteger(citizenId)) {
      return callback(invalidArgument('citizen_id must be an integer'));
    }

    const citizen = await citizensRepository.findById(citizenId);
    if (!citizen) {
      return callback(notFound('Citizen not found'));
    }

    callback(null, toProtoCitizen(citizen));
  } catch (err) {
    console.error('GetCitizenProfile failed:', err);
    callback(internal('Internal server error'));
  }
}

async function listCitizens(call, callback) {
  try {
    const { limit, offset } = call.request;
    const safeLimit = Math.min(limit || Pagination.DEFAULT_LIMIT, Pagination.MAX_LIMIT);
    const safeOffset = offset || Pagination.DEFAULT_OFFSET;

    const citizens = await citizensRepository.findAll(safeLimit, safeOffset);
    callback(null, { items: citizens.map(toProtoCitizen) });
  } catch (err) {
    console.error('ListCitizens failed:', err);
    callback(internal('Internal server error'));
  }
}

module.exports = { getCitizenProfile, listCitizens };