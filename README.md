# LLM Inference Platform on AWS

Production-oriented LLM inference platform built with AWS, Terraform,
Amazon EKS, Kubernetes, NVIDIA GPU, vLLM, S3, EBS CSI, ECR, and a
FastAPI LLM Gateway.

## Architecture

``` text
Client
  |
  v
AWS Load Balancer
  |
  v
FastAPI LLM Gateway
  |-- API key authentication
  |-- request ID
  |-- backend routing
  |-- health/readiness checks
  |
  v
Kubernetes Service
  |
  v
vLLM Deployment
  |
  v
GPU Worker Node
  |
  v
NVIDIA Driver + Device Plugin
  |
  v
NVIDIA GPU
  |
  v
Qwen/Qwen2.5-0.5B-Instruct
```

## Project Goals

-   Build AWS infrastructure with Terraform.
-   Run a managed Kubernetes cluster with Amazon EKS.
-   Run GPU workloads on EC2 GPU worker nodes.
-   Expose GPU resources to Kubernetes.
-   Serve an LLM through vLLM.
-   Store models in Amazon S3.
-   Mount persistent storage through EBS CSI.
-   Secure S3 access with IAM Roles for Service Accounts.
-   Put a FastAPI gateway in front of vLLM.
-   Add health checks, resource limits, and operational runbooks.
-   Keep development cost controlled.

## Technology Stack

  Layer                Technology
  -------------------- -------------------------------------------------
  Cloud                AWS
  Region               `ap-south-1`
  IaC                  Terraform
  Kubernetes           Amazon EKS
  Compute              EC2 GPU worker node (`g4dn.xlarge`/`g5.xlarge`, **Spot**, scaled to 0 by default — see [Cost Safety](docs/cost-safety.md))
  GPU integration      NVIDIA Kubernetes Device Plugin
  LLM server           vLLM
  Model                `Qwen/Qwen2.5-0.5B-Instruct`
  Object storage       Amazon S3
  Persistent storage   Amazon EBS
  CSI driver           AWS EBS CSI
  Registry             Amazon ECR
  Gateway              FastAPI
  HTTP client          HTTPX
  Load balancer        Kubernetes `LoadBalancer` Service
  Monitoring           Prometheus/Grafana files included for later use

## Repository Layout

``` text
llm-inference-platform/
├── .github/
│   └── workflows/
│       └── deploy-gateway.yml
├── applications/
│   ├── gateway/
│   │   ├── Dockerfile
│   │   ├── main.py
│   │   └── requirements.txt
│   └── vllm-client/
│       ├── client.py
│       └── requirements.txt
├── docs/
│   ├── architecture.md
│   ├── ci-cd.md
│   ├── cost-safety.md
│   └── runbook.md
├── infrastructure/
│   ├── kubernetes/
│   │   ├── gateway/
│   │   ├── gpu/
│   │   ├── iam/
│   │   ├── monitoring/
│   │   ├── storage/
│   │   └── vllm/
│   └── terraform/
│       ├── ecr/
│       ├── eks/
│       ├── github-oidc/
│       ├── s3/
│       └── vpc/
└── scripts/
    ├── ci-check-infra.sh
    ├── cleanup.sh
    ├── connect-eks.sh
    ├── destroy-infra.sh
    ├── scale-gpu.sh
    ├── setup-infra.sh
    └── verify-infra.sh
```

Each `infrastructure/terraform/<module>` directory is a standalone
Terraform root (its own provider block, own state) — that's why the
deployment order below `cd`s into each one individually rather than
running Terraform once from the repo root.

All infra above is applied **manually** by you (never by CI). Once it's
up, `.github/workflows/deploy-gateway.yml` handles building the gateway
image, pushing to ECR, and applying the gateway/vLLM manifests — gated
behind an infra health check and a manual approval. See
`docs/ci-cd.md` for the one-time setup (OIDC role, GitHub secret,
approval environment) and how the pipeline is wired.

## Prerequisites

Install:

-   AWS CLI
-   Terraform
-   kubectl
-   Docker
-   Git
-   jq

Verify:

``` bash
aws --version
terraform version
kubectl version --client
docker --version
git --version
jq --version
```

## AWS Setup

Configure AWS:

``` bash
aws configure
```

Use:

``` text
Region: ap-south-1
Output: json
```

Verify:

``` bash
aws sts get-caller-identity
aws configure get region
```

## CI/CD

`.github/workflows/deploy-gateway.yml` handles **application** deploys
only (build gateway image → push to ECR → apply gateway/vLLM manifests).
It never creates, modifies, or destroys infra — its first job,
`verify-infra`, only **checks** whether infra is ready
(`scripts/ci-check-infra.sh`) and fails fast if it isn't. Infra itself is
always applied manually, with `scripts/setup-infra.sh` /
`scripts/destroy-infra.sh` (see Deployment Order below). Full one-time
setup steps (OIDC role, GitHub secret, approval environment) are in
`docs/ci-cd.md`.

## Deployment Order

### Recommended: two central scripts

Instead of applying each Terraform module by hand, use the two runner
scripts. These are the canonical, single entry points for **manual**
infra setup and teardown — the CI/CD pipeline never creates or destroys
infra itself; it only checks whether infra is ready (see
[CI/CD](#cicd) below).

``` bash
# Full infra setup: vpc -> eks -> s3 -> ecr -> github-oidc, in order
scripts/setup-infra.sh your-github-org/your-repo-name

# ... deploy the app (steps 8-14 below, or push to main and let the
#     pipeline build/deploy the gateway) ...

# Full, irreversible teardown: reverse order, with a confirmation prompt
scripts/destroy-infra.sh
```

`setup-infra.sh` prints the GitHub OIDC role ARN at the end — copy it
into the `AWS_DEPLOY_ROLE_ARN` GitHub secret (see `docs/ci-cd.md`).

For day-to-day on/off cycling without a full destroy, use
`scripts/scale-gpu.sh up|down` and `scripts/cleanup.sh` instead — see
[Cost Safety](#cost-safety).

### Step by step (what the scripts above actually do, or if you want to run each stage yourself / debug a specific module)

1.  VPC (2 Availability Zones, no NAT Gateway)
2.  EKS cluster and GPU node group (Spot, scaled to 0)
3.  EBS CSI driver
4.  S3 bucket
5.  S3 IRSA role
6.  ECR repository
7.  GitHub OIDC role (for CI/CD — `scripts/setup-infra.sh` includes this; see `docs/ci-cd.md`)
8.  Scale the GPU node group up
9.  Kubernetes storage
10. NVIDIA device plugin
11. GPU test
12. vLLM deployment and service
13. Gateway image
14. Gateway deployment and service
15. End-to-end inference test

------------------------------------------------------------------------

# 1. Create the VPC

``` bash
cd infrastructure/terraform/vpc
terraform init
terraform fmt
terraform validate
terraform plan
terraform apply
```

The VPC contains, across **two Availability Zones**:

-   CIDR: `10.0.0.0/16`
-   Public subnets (one per AZ) — the EKS control plane and the GPU node
    group both run here, with public IPs, so **no NAT Gateway is needed**
    to pull images or model weights. See `docs/architecture.md`.
-   Private subnets (one per AZ) — created but unused by default, no
    internet route, available if you want to isolate a future workload.
-   Internet Gateway
-   Public route table (0.0.0.0/0 → IGW)
-   Private route table (local only, no internet route)

Actual layout:

``` text
ap-south-1a:
  public:  10.0.1.0/24
  private: 10.0.11.0/24

ap-south-1b:
  public:  10.0.2.0/24
  private: 10.0.12.0/24
```

Verify:

``` bash
aws ec2 describe-vpcs \
  --filters "Name=tag:Name,Values=llm-platform-vpc"

aws ec2 describe-subnets \
  --filters "Name=tag:Tier,Values=public"
```

(Two public subnets, one per AZ, is what matters for the steps below.)

# 2. Create EKS

``` bash
cd ../eks
terraform init
terraform fmt
terraform validate
terraform plan
terraform apply
```

The EKS module creates:

-   EKS control plane (in the public subnets — see Architecture)
-   Cluster IAM role
-   Cluster security group
-   GPU worker node IAM role, with `AmazonEBSCSIDriverPolicy` attached so
    the EBS CSI driver can actually provision volumes
-   GPU managed node group — **Spot capacity**, `min_size=0`,
    `max_size=1`, `desired_size=0` (no GPU instance runs, no cost, until
    you scale it up in step 7 below)
-   EBS CSI addon
-   OIDC provider
-   S3 IAM role for vLLM

Connect kubectl:

``` bash
aws eks update-kubeconfig \
  --region ap-south-1 \
  --name llm-platform-eks
```

Verify:

``` bash
kubectl config current-context
kubectl get nodes -o wide
kubectl get nodes --show-labels
```

Expected GPU node labels:

``` text
workload=llm-inference
gpu=nvidia
```

# 3. Verify GPU Capacity

Install the NVIDIA device plugin:

``` bash
kubectl apply \
  -f infrastructure/kubernetes/gpu/nvidia-device-plugin.yaml
```

Verify:

``` bash
kubectl get daemonset -n kube-system
kubectl get pods -n kube-system
```

Apply the GPU test:

``` bash
kubectl apply \
  -f infrastructure/kubernetes/gpu/gpu-test.yaml
```

Check:

``` bash
kubectl get pod gpu-test-pod
kubectl logs gpu-test-pod
```

Expected output includes NVIDIA-SMI and CUDA information.

Check GPU allocation:

``` bash
kubectl describe node
```

Search for:

``` text
nvidia.com/gpu
```

# 4. Create S3 Model Storage

``` bash
cd infrastructure/terraform/s3
terraform init
terraform fmt
terraform validate
terraform plan
terraform apply
```

Get the bucket name:

``` bash
terraform output model_bucket_name
```

Create a model prefix:

``` bash
aws s3api put-object \
  --bucket "$(terraform output -raw model_bucket_name)" \
  --key models/
```

Upload a test object:

``` bash
echo "model-storage-test" > test-model.txt

aws s3 cp \
  test-model.txt \
  "s3://$(terraform output -raw model_bucket_name)/models/test-model.txt"
```

Verify:

``` bash
aws s3 ls \
  "s3://$(terraform output -raw model_bucket_name)/models/"
```

The bucket should use:

-   Versioning
-   Server-side encryption
-   Public access block
-   IAM-based access

# 5. Configure S3 IRSA

The vLLM Pod accesses S3 through:

``` text
vLLM Pod
  -> Kubernetes ServiceAccount
  -> IAM Role
  -> S3 permissions
```

Apply the ServiceAccount:

``` bash
kubectl apply \
  -f infrastructure/kubernetes/iam/vllm-serviceaccount.yaml
```

Verify:

``` bash
kubectl get serviceaccount vllm-s3-access
kubectl describe serviceaccount vllm-s3-access
```

The annotation must reference:

``` yaml
eks.amazonaws.com/role-arn: arn:aws:iam::<ACCOUNT_ID>:role/llm-vllm-s3-role
```

# 6. Configure EBS Storage

Apply the StorageClass:

``` bash
kubectl apply \
  -f infrastructure/kubernetes/storage/storage-class.yaml
```

Apply the PVC:

``` bash
kubectl apply \
  -f infrastructure/kubernetes/storage/pvc.yaml
```

Verify:

``` bash
kubectl get storageclass
kubectl get pvc
```

Run the storage test:

``` bash
kubectl apply \
  -f infrastructure/kubernetes/storage/storage-test-pod.yaml
```

Check:

``` bash
kubectl get pod storage-test-pod
kubectl logs storage-test-pod
```

Expected output:

``` text
model-storage-test
```

# 7. Scale Up the GPU Node Group

The node group is created with `desired_size=0` on purpose (no cost while
idle). Start a GPU instance before deploying vLLM:

``` bash
scripts/scale-gpu.sh up
```

This waits for the Spot instance to launch and register with Kubernetes.
When you're done testing, scale it back down:

``` bash
scripts/scale-gpu.sh down
```

Check status any time:

``` bash
scripts/scale-gpu.sh status
```

# 8. Deploy vLLM

Apply the vLLM Deployment:

``` bash
kubectl apply \
  -f infrastructure/kubernetes/vllm/vllm-deployment.yaml
```

Apply the Service:

``` bash
kubectl apply \
  -f infrastructure/kubernetes/vllm/vllm-service.yaml
```

Verify:

``` bash
kubectl get deployment vllm-server
kubectl get pods -l app=vllm-server -o wide
kubectl get service vllm-service
```

Watch rollout:

``` bash
kubectl rollout status deployment/vllm-server
```

View logs:

``` bash
kubectl logs -f deployment/vllm-server
```

The Deployment uses:

``` text
Model: Qwen/Qwen2.5-0.5B-Instruct
Port: 8000
GPU memory utilization: 0.85
Maximum model length: 2048
GPU request: 1
```

Check the vLLM health endpoint from inside the cluster:

``` bash
kubectl run curl-test \
  --rm -it \
  --image=curlimages/curl \
  --restart=Never \
  -- \
  curl http://vllm-service.default.svc.cluster.local:8000/health
```

# 9. Build the Gateway Image

Go to the gateway directory:

``` bash
cd applications/gateway
```

Build:

``` bash
docker build -t llm-gateway:latest .
```

Test locally:

``` bash
docker run --rm \
  -p 8080:8080 \
  -e VLLM_URL=http://host.docker.internal:8000 \
  -e GATEWAY_API_KEY=dev-key \
  llm-gateway:latest
```

Health test:

``` bash
curl http://localhost:8080/health
```

# 10. Push Gateway to ECR

Create or verify the ECR repository:

``` bash
cd infrastructure/terraform/ecr
terraform init
terraform fmt
terraform validate
terraform plan
terraform apply
```

Get the AWS account ID:

``` bash
AWS_ACCOUNT_ID=$(aws sts get-caller-identity \
  --query Account \
  --output text)
```

Login to ECR:

``` bash
aws ecr get-login-password \
  --region ap-south-1 | \
docker login \
  --username AWS \
  --password-stdin \
  "${AWS_ACCOUNT_ID}.dkr.ecr.ap-south-1.amazonaws.com"
```

Tag the image:

``` bash
docker tag \
  llm-gateway:latest \
  "${AWS_ACCOUNT_ID}.dkr.ecr.ap-south-1.amazonaws.com/llm-gateway:latest"
```

Push:

``` bash
docker push \
  "${AWS_ACCOUNT_ID}.dkr.ecr.ap-south-1.amazonaws.com/llm-gateway:latest"
```

`infrastructure/kubernetes/gateway/deployment.yaml` uses a template
placeholder (`${GATEWAY_IMAGE}`) instead of a hardcoded image, so it can
be applied manually or by CI without editing the file. To apply it
manually:

``` bash
export GATEWAY_IMAGE="${AWS_ACCOUNT_ID}.dkr.ecr.ap-south-1.amazonaws.com/llm-gateway:latest"
envsubst < infrastructure/kubernetes/gateway/deployment.yaml | kubectl apply -f -
```

> Once you've set up the CI/CD pipeline (see `docs/ci-cd.md`), steps 9–11
> below happen automatically on every push to `main` — this manual path
> is here for the first deploy, or for debugging without CI.

# 11. Deploy the Gateway

Apply the ConfigMap:

``` bash
kubectl apply \
  -f infrastructure/kubernetes/gateway/configmap.yaml
```

Apply the Deployment:

``` bash
envsubst < infrastructure/kubernetes/gateway/deployment.yaml | kubectl apply -f -
```

(`$GATEWAY_IMAGE` must already be exported — see step 10 above.)

Apply the Service:

``` bash
kubectl apply \
  -f infrastructure/kubernetes/gateway/service.yaml
```

Verify:

``` bash
kubectl get deployment llm-gateway
kubectl get pods -l app=llm-gateway
kubectl get service llm-gateway-service
```

View logs:

``` bash
kubectl logs -f deployment/llm-gateway
```

Get the Load Balancer address:

``` bash
kubectl get service llm-gateway-service \
  -o jsonpath='{.status.loadBalancer.ingress[0].hostname}'
```

# 12. End-to-End Inference Test

Set the gateway URL:

``` bash
export GATEWAY_URL="http://LOAD_BALANCER_HOSTNAME"
```

Health:

``` bash
curl "$GATEWAY_URL/health"
```

Readiness:

``` bash
curl "$GATEWAY_URL/ready"
```

Chat completion:

``` bash
curl -X POST \
  "$GATEWAY_URL/v1/chat/completions" \
  -H "Content-Type: application/json" \
  -H "X-API-Key: dev-key" \
  -d '{
    "model": "Qwen/Qwen2.5-0.5B-Instruct",
    "messages": [
      {
        "role": "user",
        "content": "Explain Kubernetes in one sentence."
      }
    ],
    "max_tokens": 50,
    "temperature": 0.7,
    "stream": false
  }'
```

Expected flow:

``` text
Client
  -> Load Balancer
  -> FastAPI Gateway
  -> API key validation
  -> Request ID creation
  -> vLLM Service
  -> vLLM Pod
  -> GPU
  -> Model response
```

# 13. Useful Kubernetes Commands

``` bash
kubectl get all
kubectl get pods -A
kubectl get nodes -o wide
kubectl get svc
kubectl get pvc
kubectl get events --sort-by=.metadata.creationTimestamp
```

Describe a resource:

``` bash
kubectl describe pod POD_NAME
kubectl describe node NODE_NAME
kubectl describe deployment vllm-server
```

Logs:

``` bash
kubectl logs POD_NAME
kubectl logs -f deployment/vllm-server
kubectl logs -f deployment/llm-gateway
```

Restart a Deployment:

``` bash
kubectl rollout restart deployment/vllm-server
kubectl rollout restart deployment/llm-gateway
```

Check rollout:

``` bash
kubectl rollout status deployment/vllm-server
kubectl rollout status deployment/llm-gateway
```

Port-forward for local testing:

``` bash
kubectl port-forward service/llm-gateway-service 8080:80
```

# 14. Troubleshooting

## Pod is Pending

``` bash
kubectl describe pod POD_NAME
```

Check:

-   GPU availability
-   Node labels
-   CPU and memory
-   PVC status
-   Taints and tolerations

## GPU is not visible

``` bash
kubectl get pods -n kube-system
kubectl logs -n kube-system \
  -l name=nvidia-device-plugin-ds
kubectl describe node
```

Check:

``` text
nvidia.com/gpu
```

## vLLM Pod is restarting

``` bash
kubectl logs deployment/vllm-server --previous
kubectl describe pod -l app=vllm-server
```

Possible causes:

-   GPU memory insufficient
-   Model download failure
-   Invalid vLLM argument
-   Image issue
-   Readiness probe timing

## PVC is Pending

``` bash
kubectl get pvc
kubectl describe pvc model-cache-pvc
kubectl get pods -n kube-system
```

Check:

-   EBS CSI addon
-   IAM permissions
-   Availability Zone
-   StorageClass name
-   Pod scheduling

## Gateway cannot reach vLLM

Check Service:

``` bash
kubectl get service vllm-service
kubectl get endpoints vllm-service
```

Test DNS:

``` bash
kubectl run dns-test \
  --rm -it \
  --image=busybox:1.36 \
  --restart=Never \
  -- nslookup vllm-service.default.svc.cluster.local
```

Check gateway logs:

``` bash
kubectl logs deployment/llm-gateway
```

## Gateway Load Balancer is not ready

``` bash
kubectl describe service llm-gateway-service
kubectl get events --sort-by=.metadata.creationTimestamp
```

# 15. Cost Safety

GPU instances are expensive. This project defaults the GPU node group to
**0 instances** and **Spot capacity** so it costs nothing until you
explicitly turn it on — see `docs/cost-safety.md` for the full breakdown.

``` bash
scripts/scale-gpu.sh up      # start paying for a GPU instance
scripts/scale-gpu.sh down    # stop paying for it
scripts/scale-gpu.sh status  # check current size
```

Always stop or destroy resources after testing.

Before starting:

``` bash
aws sts get-caller-identity
aws configure get region
```

Check running EC2 instances:

``` bash
aws ec2 describe-instances \
  --filters "Name=instance-state-name,Values=running"
```

Check EKS:

``` bash
aws eks describe-cluster \
  --name llm-platform-eks \
  --query 'cluster.status'
```

`scripts/cleanup.sh` automates the app-level part (fast, reversible,
no Terraform involved):

``` bash
scripts/cleanup.sh   # delete LB + app resources, scale GPU to 0
```

For a full, irreversible teardown of all AWS infra, use the central
teardown script instead (see Deployment Order above):

``` bash
scripts/destroy-infra.sh
```

Equivalent manual steps, if you'd rather run them yourself. Delete the
gateway Load Balancer:

``` bash
kubectl delete \
  -f infrastructure/kubernetes/gateway/service.yaml
```

Delete application resources:

``` bash
kubectl delete \
  -f infrastructure/kubernetes/gateway/

kubectl delete \
  -f infrastructure/kubernetes/vllm/

kubectl delete \
  -f infrastructure/kubernetes/storage/
```

Scale the GPU node group to 0 (much faster and cheaper than a full
destroy/recreate cycle if you'll be back later):

``` bash
scripts/scale-gpu.sh down
```

Destroy Terraform resources in reverse order:

``` bash
cd infrastructure/terraform/eks
terraform destroy

cd ../s3
terraform destroy

cd ../ecr
terraform destroy

cd ../vpc
terraform destroy
```

Before `terraform destroy`, inspect:

``` bash
terraform plan -destroy
```

Important cost sources:

-   GPU EC2 instance
-   EKS control plane
-   Load Balancer
-   NAT Gateway, if created
-   EBS volumes
-   S3 storage and requests
-   ECR storage
-   CloudWatch logs

Avoid NAT Gateway during basic learning if possible because it can
create recurring hourly and data-processing charges.

# 16. Security Notes

For production, improve the following before exposing the platform
publicly:

-   Store gateway API keys in Kubernetes Secrets or AWS Secrets Manager.
-   Do not hardcode `dev-key`.
-   Use HTTPS/TLS.
-   Restrict the Load Balancer source ranges.
-   Use private EKS endpoint where appropriate.
-   Use least-privilege IAM policies.
-   Use separate namespaces for gateway and vLLM.
-   Pin container image versions instead of `latest`.
-   Add network policies.
-   Add request size limits.
-   Add rate limiting and quotas.
-   Add audit logging.
-   Add image scanning.
-   Add Pod Security Standards.
-   Use dedicated node groups for GPU workloads.
-   Add monitoring and alerting.
-   Use separate Terraform state per environment.
-   Move the GPU node group back to private subnets and add a NAT
    Gateway (or ECR/S3 VPC endpoints). This project runs nodes in
    public subnets with public IPs to avoid NAT Gateway cost in a dev
    environment — acceptable for learning, not for production.
-   Switch `capacity_type` from `SPOT` to `ON_DEMAND` (or use a Spot +
    On-Demand mixed policy) wherever availability guarantees matter;
    Spot instances can be interrupted with a 2-minute warning.

# 17. Production Improvements Roadmap

## Phase 1: Infrastructure

-   Multi-AZ VPC
-   Private worker nodes
-   EKS managed node groups
-   IAM and IRSA
-   EBS CSI
-   S3 model storage
-   ECR image registry

## Phase 2: Inference

-   vLLM deployment
-   GPU scheduling
-   Model caching
-   Readiness and liveness probes
-   Service discovery
-   GPU resource limits

## Phase 3: Gateway

-   API key authentication
-   Team-based authorization
-   Rate limiting
-   Quotas
-   Request validation
-   Request IDs
-   Model routing
-   Streaming responses
-   Timeout and retry handling

## Phase 4: Reliability

-   PodDisruptionBudgets
-   Rolling deployments
-   HPA where applicable
-   Cluster Autoscaler or Karpenter
-   Multi-node GPU pools
-   Backup and restore
-   Disaster recovery

## Phase 5: Observability

-   Prometheus
-   Grafana
-   DCGM exporter
-   GPU utilization
-   GPU memory
-   Request latency
-   Time to first token
-   Tokens per second
-   Error rate
-   Queue time
-   Cost per team

# 18. Validation Checklist

## AWS

-   [ ] AWS CLI configured
-   [ ] Correct AWS account verified
-   [ ] Correct region verified
-   [ ] VPC created
-   [ ] Two Availability Zones configured
-   [ ] Public subnets available (used by the GPU node group, no NAT)
-   [ ] EKS cluster active
-   [ ] GPU node group active (scale up with `scripts/scale-gpu.sh up`)

## Kubernetes

-   [ ] kubectl connected
-   [ ] Nodes are Ready
-   [ ] GPU labels exist
-   [ ] NVIDIA device plugin is running
-   [ ] GPU test passed
-   [ ] StorageClass exists
-   [ ] PVC is Bound
-   [ ] vLLM Pod is Running
-   [ ] vLLM Service has endpoints
-   [ ] Gateway Pod is Running
-   [ ] Gateway Service has an external address

## Application

-   [ ] `/health` works
-   [ ] `/ready` works
-   [ ] API key validation works
-   [ ] vLLM backend is reachable
-   [ ] Chat completion works
-   [ ] Request ID is returned
-   [ ] Gateway logs are visible

## Cleanup

-   [ ] Load Balancer deleted
-   [ ] GPU workload deleted
-   [ ] GPU node group destroyed when not needed
-   [ ] EKS destroyed when not needed
-   [ ] EBS volumes removed
-   [ ] S3 objects removed if required
-   [ ] S3 bucket destroyed if required
-   [ ] ECR repository cleaned
-   [ ] Terraform destroy completed

## License

This project is for learning, experimentation, and
production-infrastructure practice. Add an appropriate license before
public distribution.
