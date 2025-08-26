# EKS Deployment with External PostgreSQL and S3 Storage

This example demonstrates deploying Langfuse on Amazon EKS with external AWS services for production workloads.

## Architecture Overview

This deployment configuration includes:

1. **External PostgreSQL Database** (AWS RDS) - Primary application database
2. **External S3 Storage** with IRSA authentication - Object storage for events, exports, and media
3. **ClickHouse with S3+EFS Storage** - S3 for all data, EFS for metadata (no local EBS volumes)
4. **Redis/Valkey** - Running in Kubernetes for caching and sessions

## Prerequisites

### Terraform Resources (assumed to be created)

This example assumes the following AWS resources are created via Terraform:

#### EKS Cluster
- EKS cluster with OIDC provider enabled
- Node groups with appropriate instance types
- VPC with public/private subnets
- Security groups for cluster communication
- EFS file system with mount targets in each AZ
- EFS CSI driver installed on the cluster

#### PostgreSQL RDS
```hcl
# Example Terraform resource
resource "aws_db_instance" "langfuse_postgres" {
  identifier     = "langfuse-postgres"
  engine         = "postgres"
  engine_version = "15.4"
  instance_class = "db.t3.medium"
  allocated_storage = 100
  
  db_name  = "langfuse"
  username = "langfuse_user"
  password = var.db_password  # Use AWS Secrets Manager or similar
  
  vpc_security_group_ids = [aws_security_group.rds.id]
  db_subnet_group_name   = aws_db_subnet_group.langfuse.name
  
  backup_retention_period = 7
  backup_window          = "03:00-04:00"
  maintenance_window     = "sun:04:00-sun:05:00"
  
  skip_final_snapshot = false
  final_snapshot_identifier = "langfuse-postgres-final-snapshot"
  
  tags = {
    Name        = "langfuse-postgres"
    Environment = "production"
  }
}
```

#### S3 Buckets
```hcl
# S3 bucket for Langfuse object storage (events, exports, media)
resource "aws_s3_bucket" "langfuse_storage" {
  bucket = "your-org-langfuse-storage-${random_id.bucket_suffix.hex}"
  tags = {
    Name        = "langfuse-storage"
    Environment = "production"
  }
}

# S3 bucket for ClickHouse data storage
resource "aws_s3_bucket" "langfuse_clickhouse" {
  bucket = "your-org-langfuse-clickhouse-${random_id.bucket_suffix.hex}"
  tags = {
    Name        = "langfuse-clickhouse"
    Environment = "production"
  }
}

# Versioning for object storage bucket only (DO NOT enable for ClickHouse bucket)
resource "aws_s3_bucket_versioning" "langfuse_storage" {
  bucket = aws_s3_bucket.langfuse_storage.id
  versioning_configuration {
    status = "Enabled"
  }
}

# Encryption for both buckets
resource "aws_s3_bucket_server_side_encryption_configuration" "langfuse_storage" {
  bucket = aws_s3_bucket.langfuse_storage.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "langfuse_clickhouse" {
  bucket = aws_s3_bucket.langfuse_clickhouse.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Lifecycle policy for ClickHouse bucket to optimize storage costs
resource "aws_s3_bucket_lifecycle_configuration" "langfuse_clickhouse" {
  bucket = aws_s3_bucket.langfuse_clickhouse.id

  rule {
    id     = "clickhouse_storage_optimization"
    status = "Enabled"

    transition {
      days          = 30
      storage_class = "STANDARD_IA"
    }

    transition {
      days          = 90
      storage_class = "GLACIER_IR"
    }
  }
}
```

#### EFS File System
```hcl
# EFS file system for ClickHouse metadata
resource "aws_efs_file_system" "langfuse_clickhouse" {
  creation_token = "langfuse-clickhouse-efs"
  
  performance_mode = "generalPurpose"
  throughput_mode  = "provisioned"
  provisioned_throughput_in_mibps = 500
  
  encrypted = true
  
  tags = {
    Name        = "langfuse-clickhouse-efs"
    Environment = "production"
  }
}

# EFS mount targets for each subnet
resource "aws_efs_mount_target" "langfuse_clickhouse" {
  count           = length(var.private_subnet_ids)
  file_system_id  = aws_efs_file_system.langfuse_clickhouse.id
  subnet_id       = var.private_subnet_ids[count.index]
  security_groups = [aws_security_group.efs.id]
}

# Security group for EFS
resource "aws_security_group" "efs" {
  name_prefix = "langfuse-efs-"
  vpc_id      = var.vpc_id

  ingress {
    description = "NFS from EKS nodes"
    from_port   = 2049
    to_port     = 2049
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "langfuse-efs-sg"
  }
}
```

#### IAM Role for IRSA
```hcl
module "irsa_langfuse" {
  source = "terraform-aws-modules/iam/aws//modules/iam-role-for-service-accounts-eks"
  
  role_name = "langfuse-irsa-role"
  
  attach_custom_iam_policy = true
  custom_iam_policy_arns = [aws_iam_policy.langfuse_s3_access.arn]
  
  oidc_providers = {
    main = {
      provider_arn               = module.eks.oidc_provider_arn
      namespace_service_accounts = ["langfuse:langfuse"]
    }
  }
  
  tags = {
    Environment = "production"
  }
}

resource "aws_iam_policy" "langfuse_s3_access" {
  name        = "langfuse-s3-access"
  description = "IAM policy for Langfuse S3 access"
  
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:PutObject",
          "s3:DeleteObject",
          "s3:ListBucket"
        ]
        Resource = [
          aws_s3_bucket.langfuse_storage.arn,
          "${aws_s3_bucket.langfuse_storage.arn}/*",
          aws_s3_bucket.langfuse_clickhouse.arn,
          "${aws_s3_bucket.langfuse_clickhouse.arn}/*"
        ]
      }
    ]
  })
}
```

## Configuration Files

### Required Secrets

Create these secrets in your Kubernetes cluster before deploying:

#### PostgreSQL credentials
```bash
kubectl create secret generic langfuse-postgresql-auth \
  --from-literal=password="your-secure-db-password" \
  --namespace langfuse
```

#### Core application secrets
```bash
# Generate secure values
SALT=$(openssl rand -base64 32)
NEXTAUTH_SECRET=$(openssl rand -base64 32)
ENCRYPTION_KEY=$(openssl rand -hex 32)

kubectl create secret generic langfuse-core-secrets \
  --from-literal=salt="$SALT" \
  --from-literal=nextauth-secret="$NEXTAUTH_SECRET" \
  --from-literal=encryption-key="$ENCRYPTION_KEY" \
  --namespace langfuse
```

#### ClickHouse and Redis secrets
```bash
kubectl create secret generic langfuse-clickhouse-auth \
  --from-literal=password="$(openssl rand -base64 32)" \
  --namespace langfuse

kubectl create secret generic langfuse-redis-auth \
  --from-literal=password="$(openssl rand -base64 32)" \
  --namespace langfuse
```

### Storage Options

This example provides two storage configurations:

#### Option 1: S3 + Local EBS Cache (values.yaml)
- **Data**: Stored in S3
- **Metadata**: Local EBS volumes (50GB)
- **Cache**: Local SSD cache for performance
- **Use Case**: Better performance, moderate cost

#### Option 2: S3 + EFS Metadata (values-efs-metadata.yaml) 
- **Data**: Stored in S3  
- **Metadata**: EFS shared storage
- **Cache**: Disabled (fully network-attached)
- **Use Case**: True stateless deployment, no local storage

### Helm Values Configuration

See `values.yaml` or `values-efs-metadata.yaml` for the complete configurations.

## Deployment

1. **Create namespace**:
   ```bash
   kubectl create namespace langfuse
   ```

2. **Create secrets** (as shown above)

3. **For EFS deployment: Create EFS storage**:
   ```bash
   # Update efs-pvc.yaml with your EFS file system ID
   kubectl apply -f efs-pvc.yaml
   ```

4. **Update Helm repository**:
   ```bash
   helm repo add langfuse https://langfuse.github.io/langfuse-k8s
   helm repo update
   ```

5. **Deploy Langfuse**:
   ```bash
   # Option 1: S3 + Local EBS Cache
   helm install langfuse langfuse/langfuse \
     -f values.yaml \
     --namespace langfuse
   
   # Option 2: S3 + EFS Metadata (fully stateless)
   helm install langfuse langfuse/langfuse \
     -f values-efs-metadata.yaml \
     --namespace langfuse
   ```

6. **Verify deployment**:
   ```bash
   kubectl get pods -n langfuse
   kubectl logs -l app=langfuse-web -n langfuse
   ```

## Key Features of This Configuration

- **High Availability**: PostgreSQL RDS with Multi-AZ, ClickHouse with 3 replicas
- **Security**: IRSA for S3 access, secrets stored in Kubernetes secrets
- **Scalability**: HPA enabled for web and worker pods
- **Cost Optimization**: S3 storage with lifecycle policies, reduced EBS volume sizes
- **Performance**: ClickHouse local cache with S3 backend, hot-cold storage tiering
- **Storage**: S3 for all data, with options for local EBS cache or EFS metadata
- **Networking**: Ingress configured for external access

## Production Considerations

1. **Monitoring**: Add Prometheus/Grafana for monitoring
2. **Logging**: Configure centralized logging (e.g., AWS CloudWatch)
3. **Backup**: S3 provides built-in durability; consider cross-region replication for critical data
4. **Updates**: Plan for rolling updates and database migrations
5. **Security**: Network policies, Pod security policies, regular security scans
6. **Cost**: Monitor costs and optimize instance types/storage classes

## Troubleshooting

### Common Issues

1. **IRSA not working**: Verify OIDC provider, service account annotations, and IAM trust policy
2. **Database connection issues**: Check security groups, VPC routing, and credentials
3. **S3 access denied**: Verify IAM policy permissions and bucket policies
4. **ClickHouse issues**: Check persistent volume claims and storage class availability
5. **ClickHouse S3 connectivity**: Verify S3 bucket access and storage policies configuration