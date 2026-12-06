\set ON_ERROR_STOP on
\pset format unaligned
\pset tuples_only on

SHOW server_version;
SET max_parallel_workers_per_gather = 0;

CREATE TABLE jobs (
    id bigint PRIMARY KEY,
    status text NOT NULL,
    created_at timestamptz NOT NULL
) WITH (autovacuum_enabled = false);

INSERT INTO jobs (id, status, created_at)
SELECT n,
       CASE WHEN n % 100 = 0 THEN 'pending' ELSE 'done' END,
       timestamptz '2026-01-01 00:00:00+00' + n * interval '1 second'
FROM generate_series(1, 300000) AS g(n);

VACUUM (ANALYZE) jobs;

\echo Total rows|Pending rows
SELECT count(*), count(*) FILTER (WHERE status = 'pending') FROM jobs;

\set queue_query 'SELECT id FROM jobs WHERE status = \'pending\' ORDER BY created_at, id LIMIT 20'

EXPLAIN (ANALYZE, BUFFERS, TIMING OFF, FORMAT JSON) :queue_query
\g before.json
:queue_query
\g before.ids

CREATE INDEX jobs_pending_created_idx ON jobs (created_at, id)
WHERE status = 'pending';

EXPLAIN (ANALYZE, BUFFERS, TIMING OFF, FORMAT JSON) :queue_query
\g after.json
:queue_query
\g after.ids
