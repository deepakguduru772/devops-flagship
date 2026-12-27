# DevOps Flagship: Task API

A small API used to practise the full delivery path: test, package, deploy and monitor.

## Progress

- [x] Stage 1: API, tests and Dockerfile
- [x] Stage 2: CI with GitHub Actions
- [ ] Stage 3: AWS infrastructure with Terraform
- [ ] Stage 4: Automatic deployment to EC2
- [ ] Stage 5: Monitoring with Prometheus and Grafana

## Run locally (Windows PowerShell)

```powershell
py -3.12 -m venv .venv
.venv\Scripts\python -m pip install -r requirements-dev.txt
.venv\Scripts\python -m pytest
.venv\Scripts\python -m uvicorn app.main:app --reload
```

Open http://127.0.0.1:8000/docs to try the API.

## Run with Docker

```powershell
docker build -t task-api .
docker run --rm -p 8000:8000 task-api
```

## CI pipeline

[The workflow](.github/workflows/ci.yml) runs on every pull request and every push to `main`:

1. **Lint and test:** Ruff and pytest.
2. **Build:** builds the Docker image, starts it and checks `/health`.
3. **Scan:** Trivy fails the run on high or critical vulnerabilities that have a fix available.

The image is not published yet. That comes with deployment in stage 4.

## Endpoints

| Method | Path | Purpose |
|---|---|---|
| GET | `/health` | Health and running version |
| GET | `/tasks` | List tasks |
| POST | `/tasks` | Create a task |
| POST | `/tasks/{id}/complete` | Mark a task done |

## Known limitation

Tasks are stored in memory, so they are lost on restart. This keeps the focus on delivery and avoids database costs.
