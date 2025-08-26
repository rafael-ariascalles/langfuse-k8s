# EKS Langfuse with S3 + EFS (Fully Stateless)

**Clean deployment using S3 for data storage and EFS for metadata - no local EBS volumes.**

## Architecture

- **PostgreSQL**: External AWS RDS  
- **S3**: All data storage (Langfuse objects + ClickHouse data)
- **EFS**: ClickHouse metadata (shared across pods)
- **No Local Storage**: Completely stateless pods

## Prerequisites

### AWS Infrastructure (Terraform)

You need these resources created via Terraform:

1. **EKS Cluster** with OIDC provider
2. **RDS PostgreSQL** instance  
3. **2x S3 Buckets** (Langfuse + ClickHouse)
4. **EFS File System** with mount targets
5. **IAM Role** for IRSA S3 access
6. **EFS CSI Driver** installed on cluster

## Deployment

### 1. Create Namespace
```bash
kubectl create namespace langfuse
```

### 2. Create Secrets
```bash
# PostgreSQL password
kubectl create secret generic langfuse-postgresql-auth \
  --from-literal=password="your-rds-password" \
  --namespace langfuse

# Core application secrets
SALT=$(openssl rand -base64 32)
NEXTAUTH_SECRET=$(openssl rand -base64 32)  
ENCRYPTION_KEY=$(openssl rand -hex 32)

kubectl create secret generic langfuse-core-secrets \
  --from-literal=salt="$SALT" \
  --from-literal=nextauth-secret="$NEXTAUTH_SECRET" \
  --from-literal=encryption-key="$ENCRYPTION_KEY" \
  --namespace langfuse

# ClickHouse and Redis passwords  
kubectl create secret generic langfuse-clickhouse-auth \
  --from-literal=password="$(openssl rand -base64 32)" \
  --namespace langfuse

kubectl create secret generic langfuse-redis-auth \
  --from-literal=password="$(openssl rand -base64 32)" \
  --namespace langfuse
```

### 3. Configure EFS Storage
```bash
# Update efs-storage.yaml with your EFS file system ID
kubectl apply -f efs-storage.yaml
```

### 4. Install Langfuse
```bash
# Add Helm repo
helm repo add langfuse https://langfuse.github.io/langfuse-k8s
helm repo update

# Deploy with EFS+S3 configuration
helm install langfuse langfuse/langfuse \
  -f values.yaml \
  --namespace langfuse \
  --wait
```

### 5. Verify Deployment
```bash
kubectl get pods -n langfuse
kubectl logs -l app=langfuse-web -n langfuse
```

## Configuration Details

### ClickHouse Storage Architecture

**ConfigMap Creation**: The `configdFiles` section in values.yaml creates a ConfigMap that gets mounted to `/opt/bitnami/clickhouse/etc/conf.d/storage.xml`

**Storage Flow**:
1. **Metadata**: Stored on EFS shared filesystem (accessible by all pods)
2. **Data**: Stored directly in S3 buckets  
3. **No Cache**: All reads go directly to S3 (trade performance for simplicity)

### Key Benefits

- **Stateless Pods**: No local storage dependencies
- **Pod Mobility**: Pods can restart/move freely across nodes
- **Shared Metadata**: Multiple ClickHouse replicas share metadata via EFS
- **Cost Effective**: No EBS volumes to manage, S3 lifecycle policies reduce costs
- **IRSA Security**: No hardcoded AWS credentials

## Files Structure

```
clean-efs-s3/
├── README.md              # This file
├── values.yaml            # Helm values for S3+EFS deployment  
├── efs-storage.yaml       # EFS storage class and PVC
├── terraform-example.hcl  # Terraform resources example
└── deploy.sh              # Automated deployment script
```