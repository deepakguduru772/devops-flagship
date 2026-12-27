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
4. **Check Terraform:** `terraform fmt` and `terraform validate`, with no access to AWS. Runs alongside the tests.

The image is not published yet. That comes with deployment in stage 4.

## AWS infrastructure

The Terraform code in [`infra/`](infra) describes a VPC with one public subnet, a security group, an IAM role and one small EC2 instance. It has been validated but not created in AWS yet.

```mermaid
flowchart LR
  user[Allowed IP range] -->|HTTP 80| igw[Internet gateway]
  subgraph vpc[VPC 10.0.0.0/16]
    subgraph subnet[Public subnet 10.0.1.0/24]
      ec2[EC2 with Docker]
    end
  end
  igw --> ec2
  ec2 -. uses .-> role[IAM role for SSM]
```

Choices made:

- **No SSH:** admin access uses SSM Session Manager, so port 22 stays closed and there is no key to leak.
- **No NAT gateway or load balancer:** both cost extra, and one instance does not need them. The trade-off is no redundancy.
- **Restricted access:** the API has no login, so `allowed_cidr` must be set to the range that may reach it.
- **Local state for now:** it moves to S3 before the pipeline runs Terraform.

Check the code without touching AWS:

```powershell
cd infra
terraform init -backend=false
terraform fmt -check
terraform validate
```

## Endpoints

| Method | Path | Purpose |
|---|---|---|
| GET | `/health` | Health and running version |
| GET | `/tasks` | List tasks |
| POST | `/tasks` | Create a task |
| POST | `/tasks/{id}/complete` | Mark a task done |

## Known limitation

Tasks are stored in memory, so they are lost on restart. This keeps the focus on delivery and avoids database costs.
