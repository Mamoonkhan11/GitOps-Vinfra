# GitOps-Vinfra

Terraform configuration and GitHub Actions CI/CD pipeline for provisioning a minimal, cost-optimized AWS EKS cluster in public subnets with Argo CD ALB Ingress support.

## Architecture Overview

- **Region:** `us-east-1`
- **Networking:** Single VPC (`10.0.0.0/16`) with an Internet Gateway and **2 public subnets** across `us-east-1a` and `us-east-1b` (`map_public_ip_on_launch = true`). No private subnets or NAT gateways are provisioned.
- **Load Balancer Integration:** Public subnets are tagged with:
  - `kubernetes.io/cluster/<cluster_name> = "shared"`
  - `kubernetes.io/role/elb = "1"`
- **EKS Cluster:** `gitops-eks-cluster` with public API endpoint enabled (`endpoint_public_access = "true"`, `endpoint_private_access = false`).
- **Managed Node Group:** `m7i-flex.large` (`desired = 1`, `min = 1`, `max = 2`) deployed in the public subnets.
- **State Backend:** Amazon S3 (`gitops-vprofile-backend`, key `eks/terraform.tfstate`, encrypted, without DynamoDB locking).

## Repository Structure

| File | Purpose |
| --- | --- |
| [main.tf](main.tf) | Provider, VPC, public subnets, IGW, route table, IAM roles/policies, EKS cluster, and managed node group |
| [variables.tf](variables.tf) | Configurable input variables and defaults |
| [outputs.tf](outputs.tf) | Cluster outputs (`cluster_endpoint`, `cluster_name`, `cluster_arn`) |
| [backend.tf](backend.tf) | S3 remote state backend configuration |
| [argocd-ingress.yaml](argocd-ingress.yaml) | Kubernetes `Ingress` manifest exposing `argocd-server` via AWS ALB (`argocd.local`) |
| [.github/workflows/terraform-pipeline.yaml](.github/workflows/terraform-pipeline.yaml) | GitHub Actions CI/CD workflow for PR validation/planning and gated `main` applies |
| [.gitignore](.gitignore) | Ignores `.terraform/`, state files, plan artifacts, `.tfvars`, and OS noise |

## Prerequisites

1. **AWS S3 Backend Bucket:** Ensure the S3 bucket `gitops-vprofile-backend` exists in `us-east-1` (or update [backend.tf](backend.tf)).
2. **GitHub Repository Secrets** (*Settings -> Secrets and variables -> Actions*):
   - `AWS_ACCESS_KEY_ID`
   - `AWS_SECRET_ACCESS_KEY`
   - `SLACK_WEBHOOK` (Incoming Webhook URL for Slack notifications)
3. **GitHub Environment Protection** (*Settings -> Environments*):
   - Create `production` with **Required reviewers** (gates `terraform apply`).
   - Create `production-destroy` with **Required reviewers** (gates `terraform destroy`).

## CI/CD Pipeline Behavior

Defined in [.github/workflows/terraform-pipeline.yaml](.github/workflows/terraform-pipeline.yaml):

- **On Pull Request to `main` (`plan` job):**
  - Runs `terraform fmt -check -recursive`, `terraform init`, `terraform validate`, and `terraform plan -detailed-exitcode -out=tfplan`.
  - Comments the plan output on same-repo pull requests and uploads the `pr-plan-<pr_number>` artifact (`plan_status.txt` and `tfplan`).
- **On Push / Merge to `main` (`resolve-pr-plan` -> `notify-apply-pending` -> `apply` or `notify-no-changes` -> `destroy`):**
  - Skips `fmt`, `validate`, and `plan` completely (`plan` job only runs on pull requests).
  - Resolves the merged PR's successful `pull_request` workflow run and downloads its `pr-plan-<pr_number>` artifact:
    - **Changes / drift detected (`has_changes = true`):** `notify-apply-pending` sends a Slack alert that changes were detected and admin approval is required, then the `apply` job pauses under the `production` environment (**Review deployments -> Approve and deploy**). After approval, it downloads `tfplan`, runs `terraform apply -auto-approve tfplan`, and sends a Slack success notification.
    - **No changes detected (`has_changes = false`):** The `apply` job is skipped. `notify-no-changes` sends a Slack alert that no changes were found and a destroy approval is pending, and the `destroy` job pauses under the separate `production-destroy` environment. If the admin approves, it runs `terraform destroy -auto-approve` and sends a Slack confirmation; if rejected, infrastructure remains untouched.

## Variables

| Name | Type | Default | Description |
| --- | --- | --- | --- |
| `aws_region` | `string` | `"us-east-1"` | AWS region for deployment |
| `cluster_name` | `string` | `"gitops-eks-cluster"` | Name of the EKS cluster |
| `kubernetes_version` | `string` | `null` | Kubernetes version (`null` uses AWS default) |
| `vpc_cidr` | `string` | `"10.0.0.0/16"` | CIDR block for the VPC |
| `availability_zones` | `list(string)` | `["us-east-1a", "us-east-1b"]` | Availability zones for public subnets |
| `public_subnet_cidrs` | `list(string)` | `["10.0.1.0/24", "10.0.2.0/24"]` | CIDR blocks for public subnets |
| `node_instance_type` | `string` | `"m7i-flex.large"` | EC2 instance type for worker nodes |
| `node_desired_size` | `number` | `1` | Desired number of worker nodes |
| `node_min_size` | `number` | `1` | Minimum number of worker nodes |
| `node_max_size` | `number` | `2` | Maximum number of worker nodes |

## Outputs

| Name | Description |
| --- | --- |
| `cluster_endpoint` | Endpoint URL for the EKS Kubernetes API server |
| `cluster_name` | Name of the EKS cluster |
| `cluster_arn` | ARN of the EKS cluster |

## Local Usage

```bash
terraform init
terraform fmt -check -recursive
terraform validate
terraform plan
terraform apply
```

Configure `kubectl` and apply the Argo CD Ingress (requires AWS Load Balancer Controller installed in the cluster):

```bash
aws eks update-kubeconfig --region us-east-1 --name gitops-eks-cluster
kubectl apply -f argocd-ingress.yaml
```
