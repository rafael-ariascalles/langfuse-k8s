# EKS External Services Example

Minimal Langfuse deployment on EKS using external AWS services with fully stateless in-cluster components.

## Architecture

- **PostgreSQL**: External RDS
- **S3**: External buckets (object storage + ClickHouse data)  
- **ClickHouse/Redis/ZooKeeper**: In-cluster with EFS storage (no local EBS)

## Prerequisites

- EKS cluster with EFS CSI driver
- RDS PostgreSQL instance  
- 2x S3 buckets
- EFS filesystem
- IRSA role for S3 access

## Installation

1. **Create EFS storage**:
```bash
# Update efs-storage.yaml with your EFS filesystem ID
kubectl apply -f efs-storage.yaml
```

2. **Create secret**:
```bash
# Edit secret.yaml with your actual values
kubectl apply -f secret.yaml
```

3. **Install Langfuse**:
```bash
helm repo add langfuse https://langfuse.github.io/langfuse-k8s
helm repo update

# Basic installation (no ingress)
helm install langfuse langfuse/langfuse -f values.yaml

# With internal HTTPS ingress
helm install langfuse langfuse/langfuse -f values.yaml -f with-stable-ingress.yaml

# With internal HTTP ingress (no SSL)
helm install langfuse langfuse/langfuse -f values.yaml -f with-stable-no-ssl.yaml
```

## Configuration Files

- **`secret.yaml`**: Single secret for all credentials
- **`values.yaml`**: Minimal EFS+S3 configuration  
- **`efs-storage.yaml`**: EFS StorageClass and PVC
- **`with-stable-ingress.yaml`**: Internal ALB with HTTPS + stable naming
- **`with-stable-no-ssl.yaml`**: Internal ALB with HTTP + stable naming
- **`external-dns-setup.yaml`**: Optional External DNS for automatic Route53