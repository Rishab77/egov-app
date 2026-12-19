# Docker Desktop and Toxiproxy benchmark setup

This experiment does not require a virtual machine or Linux Traffic Control. It runs
the services and Toxiproxy with Docker Desktop on Windows and runs k6 from Windows.

## 1. Start the benchmark environment

```powershell
docker compose up -d --build
docker compose ps
```

The Docker Compose configuration creates the REST, gRPC, GraphQL, PostgreSQL and
Toxiproxy containers. Toxiproxy exposes its API on `127.0.0.1:8474` and the three
protocol proxies on ports 4101 to 4103.

## 2. Verify k6

Place k6 at `C:\k6\k6-v0.57.0-windows-amd64\k6.exe`, or pass the executable path with
`-K6Path`.

```powershell
C:\k6\k6-v0.57.0-windows-amd64\k6.exe version
Invoke-RestMethod http://127.0.0.1:8474/version
```

## 3. Run the benchmark matrix

From the project root:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\k6\run-proxy-matrix.ps1
```

The default matrix is:

| Profile | Bandwidth | Delay |
|---|---:|---:|
| Baseline | No limit | No added delay |
| 512 Kbps | 512 Kbit/s | 25 ms upstream and 25 ms downstream |
| 2 Mbps | 2000 Kbit/s | 25 ms upstream and 25 ms downstream |
| 5 Mbps | 5000 Kbit/s | 25 ms upstream and 25 ms downstream |
| 10 Mbps | 10000 Kbit/s | 25 ms upstream and 25 ms downstream |

Each profile adds 25 ms of latency in each direction (50 ms round trip) and the
bandwidth limit to both the request and response streams.

The default matrix runs the `mixed` scenario at 10, 50 and 100 virtual users, 60
seconds per run and three repetitions. Every combination runs four targets: REST,
gRPC, GraphQL full and GraphQL partial (180 k6 runs, about 3.5 hours). Override the
values when needed (comma-separated lists work with `-File`):

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\k6\run-proxy-matrix.ps1 `
  -Profiles 0,512,2000 -VUs 10,50 -Scenarios mixed,heavy `
  -Duration 60s -Repetitions 3
```

For a quick check of the setup:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\k6\run-proxy-matrix.ps1 `
  -Profiles 0,512 -VUs 10 -Duration 10s -Repetitions 1 -ResultsDir results\proxy-smoke
```

During every run the script samples CPU and memory of the service containers with
`docker stats`. A failed k6 run is recorded and reported at the end; it does not stop
the matrix.

### Output

| File | Content |
|---|---|
| `results/proxy/matrix-runs.csv` | One row per k6 run, with CPU and memory of the service under test |
| `results/proxy/matrix-operations.csv` | One row per operation per k6 run |
| `results/proxy/matrix-summary.csv` | Mean and standard deviation across repetitions |
| `results/proxy/<scenario>/<profile>/<vus>vu/run<n>/` | k6 JSON, logs and raw CPU samples |

`matrix-summary.csv` can be rebuilt from `matrix-runs.csv` at any time:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\k6\summarize-proxy-matrix.ps1
```

## 4. Clean up

The script removes Toxiproxy toxics after the matrix. To stop the containers:

```powershell
docker compose down
```
