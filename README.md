# DevOps Flagship: Task API

[![CI](https://github.com/deepakguduru772/devops-flagship/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/deepakguduru772/devops-flagship/actions/workflows/ci.yml)

A small API used to practise the full delivery path: test, package, deploy and monitor.

## Progress

- [x] Stage 1: API, tests and Dockerfile
- [x] Stage 2: CI with GitHub Actions
- [x] Stage 3: AWS infrastructure with Terraform
- [x] Stage 4: Automatic deployment to EC2
- [x] Stage 5: Monitoring with Prometheus and Grafana
- [x] Stage 6: Kubernetes with Helm
- [x] Stage 7: GitOps with Argo CD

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
2. **Build:** builds the Docker image, starts it and checks `/health`. Then it tests the alert and starts Prometheus and Grafana next to it.
3. **Scan:** Trivy fails the run on high or critical vulnerabilities that have a fix available.
4. **Check Terraform:** `terraform fmt` and `terraform validate`, with no access to AWS. Runs alongside the tests.
5. **Test on Kubernetes:** creates a temporary cluster, installs the API and tests it there. See [Kubernetes](#kubernetes).

On `main`, the tested image is published to GitHub's registry. It can also be deployed to AWS. See [Automatic deployment](#automatic-deployment).

## AWS infrastructure

The Terraform code in [`infra/`](infra) describes a VPC with one public subnet, a security group, an IAM role and one small EC2 instance. It has been created in AWS, tested and destroyed again to save cost.

```mermaid
flowchart LR
  user[Allowed IP range] -->|Ports 80 and 3000| igw[Internet gateway]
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
- **Restricted access:** the API and Grafana have no login, so `allowed_cidr` must be set to the range that may reach it.
- **Local state:** Terraform is only run from one laptop. If the pipeline ever runs it, the state has to move to S3 first.

Check the code without touching AWS:

```powershell
cd infra
terraform init -backend=false
terraform fmt -check
terraform validate
```

## Automatic deployment

The first deployment to AWS took 3 min 20 s from start to finish, including tests, the image build and the scan.

```mermaid
flowchart LR
  merge[Merge to main] --> ci[Test, build and scan]
  ci --> oidc[Sign in to AWS with OIDC]
  oidc --> ecr[Push image to ECR]
  ecr --> ssm[Run deploy script through SSM]
  ssm --> health{Is /health showing the new commit?}
  health -->|Yes| done[Done]
  health -->|No| back[Go back to the previous version]
```

- **No stored AWS keys:** GitHub gets short-lived credentials, and only for the `main` branch of this repository.
- **The scanned image is the deployed image:** it is passed between jobs, not built again.
- **Waits for the server:** in testing, first boot took almost 4 minutes to install Docker.
- **Rolls back:** if the new version is unhealthy, the previous one is started again and the pipeline fails.
- **Trade-off:** the API is briefly unavailable while the container is replaced, because there is only one server.

To turn it on, run `terraform apply` in `infra/`, then add these in the repository's **Settings > Secrets and variables > Actions**:

| Type | Name | Value |
|---|---|---|
| Secret | `AWS_ROLE_ARN` | The `github_role_arn` output from Terraform |
| Variable | `DEPLOY_ENABLED` | `true`, or `false` when the AWS resources are destroyed |

## Monitoring

The pipeline starts this whole setup for every pull request. It has also run on AWS, where a planned outage tested the alert.

```mermaid
flowchart LR
  user[Allowed IP range] -->|Port 80| api[API]
  user -->|Port 3000| grafana[Grafana]
  grafana --> prometheus[Prometheus]
  prometheus -->|Reads /metrics every 15 s| api
```

- **Dashboard:** whether the API is up, requests per second, failed requests, response times and memory.
- **Alert:** `ApiDown` fires when the API has not answered for 1 minute. It shows on the dashboard. It does not send email yet.
- **No passwords:** Grafana is view-only and has no admin account. Prometheus is not reachable from outside the server.
- **Trade-off:** monitoring runs on the same server as the API. If the whole server fails, monitoring fails with it.

## Planned outage

To test the monitoring, the API container was stopped on purpose on the AWS server. The API was unreachable for 1 min 38 s.

![Dashboard during the outage: API is DOWN and the ApiDown alert is FIRING](docs/images/dashboard-down.jpg)

| Time (IST) | Event |
|---|---|
| 01:45:22 | `docker stop task-api` |
| 01:45:23 | Dashboard shows the API as down |
| 01:46:28 | `ApiDown` alert fires |
| 01:46:59 | `docker start task-api` |
| 01:47:00 | API answers again |
| 01:47:12 | Dashboard and alert are back to normal |

**Finding the cause:** `docker ps -a` showed that only `task-api` had stopped. It had exit code 0, had not run out of memory, and its log ended with a normal shutdown. That pointed to someone stopping it, not a crash.

**What it showed:**

- **Tasks were lost.** All 72 test tasks disappeared, because on this server they are only kept in memory. The [Kubernetes version](#kubernetes) keeps them in Redis.
- **The error rate missed the outage.** It stayed at 0%, because the API cannot count requests that never reach it. The separate `up` check caught it.
- **Docker did not restart the API.** `--restart unless-stopped` leaves a container off when it was stopped by hand.
- **Nobody would have been told.** The alert is only visible on the dashboard. Email or chat notifications are the next improvement.

![Dashboard after the restart: API is UP and the alert is OK](docs/images/dashboard-recovered.jpg)

## Problem found while deploying

On one new server, SSM never connected, so a deployment could not have reached it. The boot log showed that the SSM agent had started before the server's IAM role was available, and a reboot fixed it. The first-boot script now waits for the role and then restarts the agent. This fix has been tested with a simulated server, but not on AWS yet.

## Kubernetes

The Helm chart in [`k8s/chart`](k8s/chart) runs several copies of the API, which share their tasks through Redis.

```mermaid
flowchart LR
  git[main branch on GitHub] -->|Argo CD keeps them the same| cluster
  subgraph cluster[Kubernetes cluster]
    service[Service] --> api1[API copy 1]
    service --> api2[API copy 2]
    scaler[Autoscaler] -. 2 to 5 copies .-> service
    api1 --> redis[(Redis with a disk)]
    api2 --> redis
    job[Nightly cleanup job] --> redis
  end
  user[User] --> service
```

[`k8s/test.sh`](k8s/test.sh) checks each feature on a real cluster, for every pull request. Results from the first run:

| Feature | Result |
|---|---|
| Load balancing | 2 copies shared 40 requests |
| Batch job | Deleted the completed task and kept the open one |
| Network rules | Other containers could not reach Redis |
| Self-healing | A deleted copy was replaced, and 0 of 565 requests failed |
| Rolling update | A new version went live, and 0 of 847 requests failed |
| Rollback | A broken version never went live and was rolled back |
| Storage | Tasks survived a Redis restart |
| Autoscaling | Went from 2 to 4 copies under load |

Choices made:

- **Two health checks:** `/health` asks "is the app running?", and a failure restarts it. `/ready` asks "can it handle requests?", and a failure only stops new requests. A Redis problem therefore does not restart every copy of the API.
- **Limited permissions:** containers do not run as root, cannot write to their own files, and Kubernetes refuses any that ask for more.
- **Trade-off:** there is one copy of Redis, so tasks are unavailable while it restarts. A managed database would avoid this.

### GitOps with Argo CD

[Argo CD](k8s/argocd.yaml) compares the cluster with the `main` branch and corrects any difference. The pipeline names each image after its commit, so merging a change also brings its new image. The old version keeps running until the new image is ready.

[`k8s/argocd-test.sh`](k8s/argocd-test.sh) checks that Argo CD installs the API from GitHub, restores a setting changed by hand, and recreates something deleted by hand.

### Try it

Needs Linux or WSL with Docker, kind, kubectl and Helm, and about 4 GB of free memory.

```bash
bash k8s/up.sh       # Create the cluster and install the API
bash k8s/test.sh     # Run the checks
bash k8s/argocd.sh   # Let Argo CD manage it from now on
kind delete cluster --name task-api
```

**Not tested:** a cloud cluster, or losing a whole machine. The practice cluster is three containers on one computer.

## Endpoints

| Method | Path | Purpose |
|---|---|---|
| GET | `/health` | Whether the API is running, and its version |
| GET | `/ready` | Whether this copy can handle requests |
| GET | `/metrics` | Request counts and timings for Prometheus |
| GET | `/tasks` | List tasks |
| POST | `/tasks` | Create a task |
| POST | `/tasks/{id}/complete` | Mark a task done |

## Known limitation

The AWS version keeps tasks in memory, so they are lost on restart. This avoids database costs. Setting `REDIS_URL` stores them in Redis instead, as the Kubernetes version does.
