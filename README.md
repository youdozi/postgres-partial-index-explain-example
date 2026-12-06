# PostgreSQL partial index for a job queue

Find the 20 oldest pending jobs in a table of 300,000 synthetic jobs. Run the same query before and after adding a partial index, then compare the plans and returned IDs.

This example accompanies the job queue articles in [English](https://youdozi.github.io/en/posts/2026-11-27-postgres-queue-partial-index/) and [한국어](https://youdozi.github.io/ko/posts/2026-11-27-postgres-queue-partial-index/). The captures here use a standalone PostgreSQL server.

## Reproduce

With Docker running, clone the repository and enter it.

```sh
git clone https://github.com/youdozi/postgres-partial-index-explain-example.git
cd postgres-partial-index-explain-example
```

Run the block below to start a fresh PostgreSQL container, execute [demo.sql](demo.sql), and check the returned IDs. The container has no external network connection or published ports. It is removed when the block exits. The script prints the directory containing the two JSON plans and two ID lists.

```sh
(
set -eu

image='postgres:17.9-bookworm@sha256:47f917f7409eacd22fc5dfb1dee634e1b55cf0c01d1a7eb701be2227a03e0641'
container=$(docker run --rm --detach --network none \
  -e POSTGRES_HOST_AUTH_METHOD=trust "$image")
trap 'docker stop "$container" >/dev/null' EXIT

for attempt in $(seq 1 30); do
  if docker exec "$container" pg_isready -q -h 127.0.0.1 -U postgres; then
    break
  fi
  sleep 1
done

results=$(mktemp -d)
docker exec -i -w /tmp "$container" psql -X -U postgres -d postgres -f - < demo.sql
for file in before.json after.json before.ids after.ids; do
  docker cp "$container:/tmp/$file" "$results/$file"
done

cmp "$results/before.ids" "$results/after.ids"
seq 100 100 2000 | diff - "$results/after.ids"
printf 'Plans and matching ordered IDs: %s\n' "$results"
)
```

Expect `300000|3000` for total and pending rows. Both ID files should contain `100, 200, …, 2000`, one per line. `cmp` compares the two result files byte for byte, including the order, and `diff` checks the complete sequence against the fixture.

## Experiment conditions

- The committed plans were captured on `linux/arm64`. `SHOW server_version` reported `17.9 (Debian 17.9-1.pgdg12+1)`.
- The `jobs` table starts with a primary-key index on `id`. Every 100th row is pending, and `created_at` advances one second per ID.
- The script disables autovacuum on `jobs` and runs `VACUUM (ANALYZE)` once after loading the fixture, before the first plan. It disables parallel query in the session with `max_parallel_workers_per_gather = 0`. Between the captures there are no row changes or further vacuum or analyze commands.
- Both captures use `EXPLAIN (ANALYZE, BUFFERS, TIMING OFF, FORMAT JSON)` on `SELECT id FROM jobs WHERE status = 'pending' ORDER BY created_at, id LIMIT 20`. The second capture follows creation of the partial B-tree index `jobs_pending_created_idx` on `(created_at, id)` for rows where `status = 'pending'`.

## Read the plans

Start at `[0].Plan` and follow the nested `Plans` arrays. These are actual captures from a single run.

| Observation | [Before](plans/before.json) | [After](plans/after.json) |
| --- | --- | --- |
| Plan from root to scan | `Limit → Sort → Seq Scan` | `Limit → Index Only Scan` |
| Scan details | 3,000 rows passed the filter, 297,000 were removed | `jobs_pending_created_idx`, 0 heap fetches |
| Actual rows at `Limit` | 20 | 20 |
| Shared blocks at `Limit` | 1,911 hits, 0 reads | 1 hit, 2 reads |

The first plan scans `jobs` for pending rows and sorts the candidates. The indexed plan reads pending rows in the requested order and stops after 20. The earlier vacuum lets the index-only scan skip heap visibility checks for these rows in this run. Shared block reads count reads into PostgreSQL's shared buffers. See the PostgreSQL documentation for [EXPLAIN](https://www.postgresql.org/docs/17/sql-explain.html) and [index-only scans](https://www.postgresql.org/docs/17/indexes-index-only-scans.html).

Plan choices, buffer counts, heap fetches, and execution times can vary with PostgreSQL version, statistics, configuration, and table state. This read query measures neither job claiming nor concurrent worker behavior.

## License

[MIT](LICENSE)
