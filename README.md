# REST, gRPC and GraphQL on low-bandwidth links

This is the benchmark code for my MSc dissertation, *Performance Comparison of REST, gRPC, and
GraphQL for E-Government Microservices in Low-Bandwidth Environments*.

Three Node.js services offer the same citizen, application and document functions, one over each
protocol. All three read the same PostgreSQL database. I load-test them with k6, both directly and
through Toxiproxy, which slows the connection down to 512 Kbps, 2 Mbps, 5 Mbps or 10 Mbps and adds
25 ms of delay in each direction. Everything runs in Docker Desktop on one Windows machine, so no
virtual machine is needed.

GraphQL is tested in two ways. "Full" queries ask for the same fields that REST and gRPC return.
"Partial" queries ask only for the fields a screen needs.

## Layout

| Path | What it holds |
|---|---|
| `services/rest-service` | Express REST API (port 4001) |
| `services/grpc-service` | gRPC service (port 4002) |
| `services/graphql-service` | GraphQL API (port 4003) |
| `shared/db` | Database schema and seed data, loaded when the database is first created |
| `scripts/k6` | k6 tests and the benchmark scripts |
| `docs/TOXIPROXY_SETUP.md` | Full guide to the Toxiproxy benchmark |
| `results` | Results of the runs reported in the dissertation |

## Running it

You need Docker Desktop and [k6](https://k6.io) v0.57.0.

1. Copy `.env.example` to `.env` and set `POSTGRES_PASSWORD`.
2. Start everything:

   ```powershell
   docker compose up -d --build
   docker compose ps
   ```

3. Run the benchmarks.

   - Direct runs, with no network limits (Git Bash):

     ```bash
     SCENARIO=light VUS=10 DURATION=30s bash scripts/k6/compare-protocols.sh
     ```

   - The Toxiproxy matrix (PowerShell). The defaults run 180 tests, which takes about three and a half
     hours:

     ```powershell
     powershell -ExecutionPolicy Bypass -File .\scripts\k6\run-proxy-matrix.ps1
     ```

     For a quick check first, add `-Profiles 0,512 -VUs 10 -Duration 10s -Repetitions 1`.

See [docs/TOXIPROXY_SETUP.md](docs/TOXIPROXY_SETUP.md) for the profiles, the options and the output
files.

## Results

The main results are in `results/proxy`:

- `matrix-runs.csv`: one row per k6 run.
- `matrix-operations.csv`: one row per operation in each run.
- `matrix-summary.csv`: the mean and standard deviation across the three repetitions.

All services bind to `127.0.0.1` only. The ports are not exposed to your network.
