# Task 2: Application Containerization & Asset Optimization

## Architecture
Browser -> web (Nginx, host 8080) -> api (Node, 3000) -> db (Postgres, 5432) and cache (Redis, 6379)

## Run it (Linux, macOS, or Git Bash/WSL on Windows)
1. Create the lock files (once):

       for d in api web; do docker run --rm -v "$PWD/$d:/app" -w /app node:24-alpine npm install --package-lock-only; done

2. Create the config and password:

       cp .env.example .env
       chmod 700 secrets
       openssl rand -hex 16 > secrets/db_password.txt
       chmod 644 secrets/db_password.txt

3. Start: `docker compose up -d --build`
4. Check: `docker compose ps`, then open http://localhost:8080
5. Stop: `docker compose down` (add `-v` to also delete the database)

## Port map
| Service | Container port | Host port | Network |
|---|---|---|---|
| web | 8080 | 8080 (WEB_PORT) | frontend |
| api | 3000 | none | frontend, backend |
| db | 5432 | none | backend |
| cache | 6379 | none | backend |

## Optimizations
- Multi-stage builds: build tools never reach the web runtime image
- Alpine base images and production-only dependencies
- Dependency layers cached separately from source code
- .dockerignore keeps the build context small

## Security
- Password is mounted as a file (Compose secret), not baked into images or set as a plain variable
- .env and secrets/ are excluded from Git
- api and web run as non-root users
- Database and cache are not exposed to the host (Redis has no password, so it relies on this)

## Size comparison

       docker build -t api:single -f api/Dockerfile.single api
       docker build -t api:multi api
       docker images api
       docker history api:multi

| Image | Size |
|---|---|
| api:single | 1.66 GB |
| api:multi | 264 MB (about 84% smaller) |

## Task 3: CI/CD pipeline
Every push to main runs GitHub Actions: lint (ESLint), unit tests (node:test), then a test deployment on the runner with a smoke test. Metrics appear in the run summary.

## Task 4: Infrastructure as Code and Kubernetes
- `infra/`: Terraform for an isolated VPC (public and private subnets), applied to Moto, a local AWS emulator
- `k8s/`: Minikube deployment with a persistent volume claim, Ingress and a Horizontal Pod Autoscaler
- Limits: the cluster does not run inside the emulated VPC, and the database and cache have one replica each
