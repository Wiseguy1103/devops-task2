#!/usr/bin/env bash
# Task 4: Terraform network (emulated AWS) + Kubernetes on Minikube
set -e
[ -f compose.yaml ] || { echo "Run this inside the project folder"; exit 1; }
mkdir -p infra k8s

cat > infra/main.tf <<'EOF'
terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

# Points at Moto, a local AWS emulator: no account, card or cost
provider "aws" {
  region                      = "us-east-1"
  access_key                  = "test"
  secret_key                  = "test"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
  endpoints {
    ec2 = "http://localhost:5000"
    sts = "http://localhost:5000"
  }
}

locals {
  azs = ["us-east-1a", "us-east-1b"]
}

resource "aws_vpc" "main" {
  cidr_block = "10.0.0.0/16"
  tags       = { Name = "task4-vpc" }
}

resource "aws_subnet" "public" {
  count             = 2
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.0.${count.index + 1}.0/24"
  availability_zone = local.azs[count.index]
  tags              = { Name = "public-${count.index + 1}" }
}

resource "aws_subnet" "private" {
  count             = 2
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.0.${count.index + 11}.0/24"
  availability_zone = local.azs[count.index]
  tags              = { Name = "private-${count.index + 1}" }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id
}

# Only public subnets get a route to the internet
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }
}

resource "aws_route_table_association" "public" {
  count          = 2
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

resource "aws_security_group" "web" {
  name   = "task4-web"
  vpc_id = aws_vpc.main.id
  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

output "vpc_id" { value = aws_vpc.main.id }
output "public_subnets" { value = aws_subnet.public[*].id }
output "private_subnets" { value = aws_subnet.private[*].id }
EOF

cat > k8s/data.yaml <<'EOF'
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: db-data
spec:
  accessModes: [ReadWriteOnce]
  resources:
    requests:
      storage: 1Gi
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: db
spec:
  replicas: 1
  strategy: { type: Recreate }
  selector: { matchLabels: { app: db } }
  template:
    metadata: { labels: { app: db } }
    spec:
      containers:
        - name: db
          image: postgres:17-alpine
          env:
            - { name: POSTGRES_USER, value: appuser }
            - { name: POSTGRES_DB, value: appdb }
            - { name: POSTGRES_PASSWORD_FILE, value: /etc/app-secrets/db_password }
            - { name: PGDATA, value: /var/lib/postgresql/data/pgdata }
          readinessProbe:
            exec: { command: [pg_isready, -U, appuser, -d, appdb] }
            periodSeconds: 5
          volumeMounts:
            - { name: data, mountPath: /var/lib/postgresql/data }
            - { name: secret, mountPath: /etc/app-secrets, readOnly: true }
      volumes:
        - name: data
          persistentVolumeClaim: { claimName: db-data }
        - name: secret
          secret: { secretName: db-secret }
---
apiVersion: v1
kind: Service
metadata: { name: db }
spec:
  selector: { app: db }
  ports: [{ port: 5432 }]
---
apiVersion: apps/v1
kind: Deployment
metadata: { name: cache }
spec:
  replicas: 1
  selector: { matchLabels: { app: cache } }
  template:
    metadata: { labels: { app: cache } }
    spec:
      containers:
        - name: cache
          image: redis:7-alpine
---
apiVersion: v1
kind: Service
metadata: { name: cache }
spec:
  selector: { app: cache }
  ports: [{ port: 6379 }]
EOF

cat > k8s/app.yaml <<'EOF'
apiVersion: apps/v1
kind: Deployment
metadata: { name: api }
spec:
  selector: { matchLabels: { app: api } }
  template:
    metadata: { labels: { app: api } }
    spec:
      containers:
        - name: api
          image: task4-api:v1
          imagePullPolicy: Never
          env:
            - { name: PORT, value: "3000" }
            - { name: DB_HOST, value: db }
            - { name: DB_USER, value: appuser }
            - { name: DB_NAME, value: appdb }
            - { name: DB_PASSWORD_FILE, value: /etc/app-secrets/db_password }
            - { name: REDIS_URL, value: "redis://cache:6379" }
          resources:
            requests: { cpu: 100m, memory: 64Mi }
            limits: { cpu: 500m, memory: 256Mi }
          readinessProbe:
            httpGet: { path: /health, port: 3000 }
          livenessProbe:
            httpGet: { path: /health, port: 3000 }
            initialDelaySeconds: 15
          volumeMounts:
            - { name: secret, mountPath: /etc/app-secrets, readOnly: true }
      volumes:
        - name: secret
          secret: { secretName: db-secret }
---
apiVersion: v1
kind: Service
metadata: { name: api }
spec:
  selector: { app: api }
  ports: [{ port: 3000 }]
---
apiVersion: apps/v1
kind: Deployment
metadata: { name: web }
spec:
  replicas: 2
  selector: { matchLabels: { app: web } }
  template:
    metadata: { labels: { app: web } }
    spec:
      containers:
        - name: web
          image: task4-web:v1
          imagePullPolicy: Never
          readinessProbe:
            httpGet: { path: /, port: 8080 }
---
apiVersion: v1
kind: Service
metadata: { name: web }
spec:
  selector: { app: web }
  ports: [{ port: 8080 }]
---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata: { name: app }
spec:
  ingressClassName: nginx
  rules:
    - http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service: { name: web, port: { number: 8080 } }
---
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata: { name: api }
spec:
  scaleTargetRef: { apiVersion: apps/v1, kind: Deployment, name: api }
  minReplicas: 2
  maxReplicas: 5
  metrics:
    - type: Resource
      resource:
        name: cpu
        target: { type: Utilization, averageUtilization: 50 }
EOF

grep -q "Task 4" README.md || cat >> README.md <<'EOF'

## Task 4: Infrastructure as Code and Kubernetes
- `infra/`: Terraform for an isolated VPC (public and private subnets), applied to Moto, a local AWS emulator
- `k8s/`: Minikube deployment with a persistent volume claim, Ingress and a Horizontal Pod Autoscaler
- Limits: the cluster does not run inside the emulated VPC, and the database and cache have one replica each
EOF
grep -q tfstate .gitignore || printf 'infra/.terraform/\n*.tfstate*\n' >> .gitignore

echo "== 1/5 Stopping old containers"
docker compose down || true

echo "== 2/5 Terraform network"
docker rm -f moto >/dev/null 2>&1 || true
rm -f infra/terraform.tfstate*
docker run -d --name moto -p 5000:5000 motoserver/moto:5.1.0
sleep 10
tf() { docker run --rm --network host --user "$(id -u):$(id -g)" -v "$PWD/infra:/w" -w /w hashicorp/terraform:1.9 "$@"; }
tf init -no-color
tf apply -auto-approve -no-color

echo "== 3/5 Starting Kubernetes (a few minutes)"
if ! command -v minikube >/dev/null; then
  curl -fsSLo /tmp/minikube https://storage.googleapis.com/minikube/releases/latest/minikube-linux-amd64
  sudo install /tmp/minikube /usr/local/bin/minikube
fi
command -v kubectl >/dev/null || sudo ln -s "$(command -v minikube)" /usr/local/bin/kubectl
minikube start --driver=docker --cpus=2 --memory=4096
minikube addons enable ingress
minikube addons enable metrics-server
kubectl rollout status -n ingress-nginx deployment/ingress-nginx-controller --timeout=240s

echo "== 4/5 Building and deploying the app"
for s in api web; do
  docker build -t task4-$s:v1 $s
  minikube image load task4-$s:v1
done
kubectl get secret db-secret >/dev/null 2>&1 || kubectl create secret generic db-secret --from-literal=db_password="$(openssl rand -hex 16)"
kubectl apply -f k8s/data.yaml
kubectl rollout status deployment/db --timeout=240s
kubectl rollout status deployment/cache --timeout=240s
for i in 1 2 3 4 5 6; do kubectl apply -f k8s/app.yaml && break; sleep 20; done
kubectl rollout status deployment/api --timeout=240s
kubectl rollout status deployment/web --timeout=240s

echo "== 5/5 Saving to GitHub"
rm -- "$0"
git add -A infra k8s README.md .gitignore
git add -u
git commit -m "Add Terraform and Kubernetes setup (Task 4)"
git push
sleep 60
curl -s --retry 5 --retry-all-errors "http://$(minikube ip)/api/status"; echo
kubectl get pods,pvc,ingress,hpa
echo "DONE"
