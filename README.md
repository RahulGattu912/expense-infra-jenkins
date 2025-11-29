# Expense DEV Infrastructure – Terraform + Jenkins

This repository provisions the complete **Expense Application** infrastructure on AWS using **Terraform**, fully automated through **Jenkins pipelines**.

The infrastructure follows a **modular, staged, and orchestrated deployment**, where Jenkins jobs trigger each other using upstream/downstream dependencies.

---

## 📌 Architecture Overview

The modules collectively provision:

- **VPC** (Custom network for the application)
- **Security Groups**
- **Bastion Host** (EKS client)
- **RDS (MySQL)** database
- **EKS** cluster
- **ECR** registry
- **ACM** SSL certificate
- **ALB** application load balancer
- **CloudFront** CDN

All resources are created with **`dev`** naming to avoid collisions with production.

---

# 1. Jenkins Setup

## Required Plugins

Install the following Jenkins plugins:

- Pipeline Stage View _(Provides a visual UI to inspect pipeline stages, logs, and timings)_
- AnsiColor _(Enables colored output in Jenkins console logs for better readability)_
- AWS Credentials _(Lets Jenkins securely store and use AWS access keys)_
- Pipeline: AWS Steps _(Adds AWS CLI-like steps for interacting with AWS services inside pipelines)_
- Workspace Cleanup _(Cleans the job workspace before/after builds to avoid leftover files)_
- Pipeline Utility Steps _(provides file reading/writing, JSON/YAML handling, archive handling)_

## AWS Credentials

Configure AWS credentials:

```
ID: aws-creds
Permissions: Full access to create/manage infra in this project
```

---

# 2. Terraform Backend Configuration

Create the Terraform backend manually:

| Resource Type       | Name                     |
| ------------------- | ------------------------ |
| S3 Bucket           | `expense-dev-bucket`     |
| DynamoDB Lock Table | `expense-infra-dev-lock` |

Terraform state for all modules will be stored here.

---

# 3. Jenkins Pipeline Flow

The infrastructure is deployed **via chained Jenkins jobs**.

## Deployment Order

### 1. VPC (`00-vpc`)

Creates VPC + subnets.

### 2. Security Groups (`10-sg`)

Triggers all other modules.

### 3. Parallel Deployments (Triggered from `10-sg`)

- `20-bastion`
- `30-rds`
- `40-eks`
- `70-ecr`

### 4. Sequential Deployments

- `50-acm`
- `60-alb`
- `80-cdn`

---

## Job Dependency Table

| Job          | Upstream | Downstream                                                               |
| ------------ | -------- | ------------------------------------------------------------------------ |
| `00-vpc`     | Manual   | `10-sg`                                                                  |
| `10-sg`      | `00-vpc` | `20-bastion`, `30-rds`, `40-eks`, `70-ecr`, `50-acm`, `60-alb`, `80-cdn` |
| `20-bastion` | `10-sg`  | —                                                                        |
| `30-rds`     | `10-sg`  | —                                                                        |
| `40-eks`     | `10-sg`  | —                                                                        |
| `50-acm`     | `10-sg`  | —                                                                        |
| `60-alb`     | `10-sg`  | —                                                                        |
| `70-ecr`     | `10-sg`  | —                                                                        |
| `80-cdn`     | `10-sg`  | —                                                                        |

---

## How to Deploy

### Deploy Entire Infra

Trigger:

```
00-vpc (ACTION = apply)
```

This triggers the full chain.

### Destroy Entire Infra

```
10-sg (ACTION = destroy)
```

This destroys everything including VPC.

### Deploy Specific Module

Example:

```
20-bastion (ACTION = apply)
```

➡ Ensure dependencies (VPC, SGs) exist.

---

# 4. Post-Infrastructure Setup

After infra creation, some manual configuration is required.

---

# A. RDS Configuration (MySQL)

Terraform creates:

- RDS instance
- Database **transactions**

You must manually create:

- Table
- Application user

### Connect from Bastion

```
mysql -h <RDS_ENDPOINT> -u root -p<ROOT_PASSWORD>
```

(Replace `<RDS_ENDPOINT>` and `<ROOT_PASSWORD>` with values from Terraform outputs or AWS console.)

### Create Table & User

```sql
USE transactions;

CREATE TABLE IF NOT EXISTS transactions (
    id INT AUTO_INCREMENT PRIMARY KEY,
    amount INT,
    description VARCHAR(255)
);

CREATE USER IF NOT EXISTS 'expense'@'%' IDENTIFIED BY 'ExpenseApp@1';
GRANT ALL ON transactions.* TO 'expense'@'%';
FLUSH PRIVILEGES;
```

Ensure:

- RDS allows **port 3306** from **bastion SG**.

---

# B. Frontend Port Configuration (8080)

Non-root containers **cannot bind below 1024**.

So:

| Component          | Value                    |
| ------------------ | ------------------------ |
| Nginx config       | Listen on **8080**       |
| ALB Target Group   | Health check on **8080** |
| Kubernetes Service | `targetPort = 8080`      |

---

# C. Ingress Controller Setup (AWS Load Balancer Controller)

We use **Bastion** as the EKS client. It includes:

- kubectl
- helm
- k9s
- AWS CLI

---

## 1. Connect to EKS

```
aws configure
aws eks update-kubeconfig --region us-east-1 --name expense-dev
kubectl get nodes
```

---

## 2. Create Namespace

```
kubectl create namespace expense
```

---

## 3. IAM Policy for LB Controller

Download policy:

```
curl -o iam-policy.json https://raw.githubusercontent.com/kubernetes-sigs/aws-load-balancer-controller/v2.10.0/docs/install/iam_policy.json
```

Create policy:

```
aws iam create-policy \
    --policy-name AWSLoadBalancerControllerIAMPolicy \
    --policy-document file://iam-policy.json
```

---

## 4. Create Service Account

Replace `<ACCOUNT_ID>`:

```
eksctl create iamserviceaccount \
--cluster=expense-dev \
--namespace=kube-system \
--name=aws-load-balancer-controller \
--attach-policy-arn=arn:aws:iam::<ACCOUNT_ID>:policy/AWSLoadBalancerControllerIAMPolicy \
--override-existing-serviceaccounts \
--region us-east-1 \
--approve
```

---

## 5. Install AWS Load Balancer Controller

```
helm repo add eks https://aws.github.io/eks-charts
```

```
helm install aws-load-balancer-controller eks/aws-load-balancer-controller \
  -n kube-system \
  --set clusterName=expense-dev \
  --set serviceAccount.create=true \
  --set serviceAccount.name=aws-load-balancer-controller
```

---

## 6. Verify Installation

```
kubectl get pods -n kube-system
```

Expected:

```
aws-load-balancer-controller-xxxxx   Running
```

---

# Final Notes

- All infra resources **must include `dev`**.
- Never mix dev/prod resources.
- Jenkins is the **central orchestrator** for Terraform runs.
- Bastion is the **EKS control machine**.

---
