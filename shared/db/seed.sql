-- Deterministic sample data for the citizen services database.
--
-- The same file always produces exactly the same rows, so the REST, gRPC and
-- GraphQL services read identical data and benchmark differences come from the
-- protocols, not from the data. Nothing random and no current time is used.
-- All people, numbers and e-mail addresses are fictional.
--
-- To change the size of the data set, edit citizen_count below and recreate the
-- database (docker compose down -v, then docker compose up -d --build).
--
-- Resulting size for the default of 1000 citizens:
--   citizens                1000
--   service_applications    3000   (1 to 5 per citizen)
--   documents               about 7000   (1 to 3 per application, plus 1 per citizen)

TRUNCATE documents, service_applications, citizens RESTART IDENTITY CASCADE;

CREATE TEMP TABLE seed_settings AS SELECT 1000 AS citizen_count;

-- Citizens
WITH names AS (
    SELECT
        ARRAY['Aarav','Anita','Bikash','Binita','Deepak','Dipesh','Gita','Hari','Isha','Janak',
              'Kabita','Kiran','Krishna','Laxmi','Manish','Mina','Nabin','Nisha','Pawan','Prakash',
              'Rabin','Rojina','Sabin','Sarita','Shyam','Sita','Sunil','Sunita','Suresh','Tara',
              'Umesh','Usha','Vijay','Yamuna','Anil','Bimala','Chandra','Dhan','Ganesh','Kamala'] AS first_names,
        ARRAY['Adhikari','Basnet','Bhandari','Bhattarai','Gurung','Karki','KC','Khadka','Lama','Magar',
              'Neupane','Pandey','Poudel','Rai','Regmi','Sharma','Shakya','Shrestha','Sherpa','Subedi',
              'Tamang','Thapa','Thakuri','Tiwari','Yadav'] AS last_names,
        ARRAY['Kathmandu','Lalitpur','Bhaktapur','Hetauda','Pokhara','Gorkha','Baglung','Surkhet',
              'Jumla','Dailekh','Dhangadhi','Mahendranagar','Dipayal','Butwal','Nepalgunj',
              'Bhairahawa','Dharan','Biratnagar','Itahari','Birgunj','Janakpur','Rajbiraj'] AS districts,
        ARRAY['Bagmati','Bagmati','Bagmati','Bagmati','Gandaki','Gandaki','Gandaki','Karnali',
              'Karnali','Karnali','Sudurpashchim','Sudurpashchim','Sudurpashchim','Lumbini','Lumbini',
              'Lumbini','Koshi','Koshi','Koshi','Madhesh','Madhesh','Madhesh'] AS provinces
)
INSERT INTO citizens (citizen_id, full_name, citizenship_no, district, province, phone_number, email, date_of_birth, created_at)
SELECT
    g.n,
    names.first_names[1 + (g.n * 7) % cardinality(names.first_names)] || ' ' ||
        names.last_names[1 + (g.n * 13) % cardinality(names.last_names)],
    'CIT-2081-' || lpad(g.n::text, 5, '0'),
    names.districts[1 + (g.n * 11) % cardinality(names.districts)],
    names.provinces[1 + (g.n * 11) % cardinality(names.districts)],
    '98' || lpad(g.n::text, 8, '0'),
    lower(names.first_names[1 + (g.n * 7) % cardinality(names.first_names)]) || '.' ||
        lower(names.last_names[1 + (g.n * 13) % cardinality(names.last_names)]) || g.n || '@example.com',
    DATE '1955-01-01' + ((g.n * 3571) % 18000),
    TIMESTAMPTZ '2026-01-01 00:00:00+00' + g.n * INTERVAL '7 minutes'
FROM generate_series(1, (SELECT citizen_count FROM seed_settings)) AS g(n)
CROSS JOIN names
ORDER BY g.n;

-- Service applications: 1 to 5 per citizen
WITH catalogue AS (
    SELECT
        ARRAY['Passport Renewal','Tax Clearance Certificate','Land Ownership Transfer',
              'Citizenship Certificate Copy','Driving License Renewal','Business Registration',
              'Recommendation Letter','Birth Registration','Marriage Registration',
              'Vehicle Registration'] AS services,
        ARRAY['PENDING','UNDER_REVIEW','APPROVED','REJECTED','ISSUED'] AS statuses
),
numbered AS (
    SELECT
        row_number() OVER (ORDER BY c.citizen_id, k.k) AS application_id,
        c.citizen_id,
        c.created_at
    FROM citizens c
    CROSS JOIN LATERAL generate_series(1, 1 + (c.citizen_id % 5)) AS k(k)
)
INSERT INTO service_applications (application_id, citizen_id, service_name, status, submitted_at, last_updated_at, remarks)
SELECT
    a.application_id,
    a.citizen_id,
    catalogue.services[1 + (a.application_id * 3) % cardinality(catalogue.services)],
    catalogue.statuses[1 + (a.application_id * 7) % cardinality(catalogue.statuses)],
    a.created_at + (a.application_id % 30 + 1) * INTERVAL '1 day',
    a.created_at + (a.application_id % 30 + 1) * INTERVAL '1 day' + (a.application_id % 48 + 1) * INTERVAL '1 hour',
    CASE catalogue.statuses[1 + (a.application_id * 7) % cardinality(catalogue.statuses)]
        WHEN 'UNDER_REVIEW' THEN 'Awaiting document verification'
        WHEN 'REJECTED'     THEN 'Supporting documents are incomplete'
        WHEN 'ISSUED'       THEN 'Collected at the district administration office'
        WHEN 'APPROVED'     THEN CASE WHEN a.application_id % 2 = 0 THEN 'Approved after verification' END
        ELSE NULL
    END
FROM numbered a
CROSS JOIN catalogue
ORDER BY a.application_id;

-- Documents: 1 to 3 per application, plus one standalone document per citizen
WITH types AS (
    SELECT ARRAY['CITIZENSHIP_CERT','PASSPORT_COPY','LAND_DEED','TAX_CLEARANCE','RECOMMENDATION_LETTER'] AS names
),
all_documents AS (
    SELECT
        a.citizen_id,
        a.application_id,
        a.application_id * 10 + d.d AS sort_key,
        a.submitted_at + d.d * INTERVAL '30 minutes' AS uploaded_at
    FROM service_applications a
    CROSS JOIN LATERAL generate_series(1, 1 + (a.application_id % 3)) AS d(d)
    UNION ALL
    SELECT
        c.citizen_id,
        NULL,
        -c.citizen_id,
        c.created_at + INTERVAL '1 hour'
    FROM citizens c
),
numbered AS (
    SELECT row_number() OVER (ORDER BY citizen_id, sort_key) AS document_id, *
    FROM all_documents
)
INSERT INTO documents (document_id, citizen_id, application_id, document_type, file_name, file_size_bytes, uploaded_at)
SELECT
    n.document_id,
    n.citizen_id,
    n.application_id,
    types.names[1 + (n.document_id * 3) % cardinality(types.names)],
    lower(types.names[1 + (n.document_id * 3) % cardinality(types.names)]) || '_' ||
        n.citizen_id || '_' || n.document_id || '.pdf',
    80000 + (n.document_id * 7919) % 2400000,
    n.uploaded_at
FROM numbered n
CROSS JOIN types
ORDER BY n.document_id;

-- Move the id counters past the rows inserted with explicit ids
SELECT setval(pg_get_serial_sequence('citizens', 'citizen_id'), (SELECT max(citizen_id) FROM citizens));
SELECT setval(pg_get_serial_sequence('service_applications', 'application_id'), (SELECT max(application_id) FROM service_applications));
SELECT setval(pg_get_serial_sequence('documents', 'document_id'), (SELECT max(document_id) FROM documents));
