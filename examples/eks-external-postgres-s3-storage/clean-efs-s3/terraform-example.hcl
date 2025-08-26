# Terraform Resources for Langfuse EFS+S3 Deployment
# This file shows the required AWS infrastructure

# === EKS CLUSTER ===
module "eks" {
  source = "terraform-aws-modules/eks/aws"
  
  cluster_name    = "langfuse-cluster"
  cluster_version = "1.29"
  
  vpc_id     = var.vpc_id
  subnet_ids = var.private_subnet_ids
  
  # Enable OIDC provider for IRSA
  cluster_endpoint_config = {
    public_access  = true
    private_access = true
  }
  
  # EKS managed node groups
  eks_managed_node_groups = {
    main = {
      instance_types = ["m5.2xlarge"]
      min_size       = 3
      max_size       = 10
      desired_size   = 6
    }
  }
  
  # Add EFS CSI driver
  cluster_addons = {
    aws-efs-csi-driver = {
      most_recent = true
    }
  }
}

# === EFS FILE SYSTEM ===
resource "aws_efs_file_system" "clickhouse_metadata" {
  creation_token = "langfuse-clickhouse-metadata"
  
  performance_mode = "generalPurpose"
  throughput_mode  = "provisioned"
  provisioned_throughput_in_mibps = 500
  
  encrypted = true
  
  tags = {
    Name = "langfuse-clickhouse-efs"
  }
}

# EFS mount targets in each AZ
resource "aws_efs_mount_target" "clickhouse_metadata" {
  count           = length(var.private_subnet_ids)
  file_system_id  = aws_efs_file_system.clickhouse_metadata.id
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

  tags = {
    Name = "langfuse-efs-sg"
  }
}

# === POSTGRESQL RDS ===
resource "aws_db_instance" "postgres" {
  identifier = "langfuse-postgres"
  
  engine         = "postgres"
  engine_version = "15.4"
  instance_class = "db.r6g.2xlarge"
  
  allocated_storage     = 500
  max_allocated_storage = 2000
  storage_encrypted     = true
  storage_type          = "gp3"
  
  db_name  = "langfuse"
  username = "langfuse_user"
  password = var.postgres_password
  
  vpc_security_group_ids = [aws_security_group.rds.id]
  db_subnet_group_name   = aws_db_subnet_group.postgres.name
  
  backup_retention_period = 30
  backup_window          = "03:00-04:00"
  maintenance_window     = "sun:04:00-sun:05:00"
  
  multi_az = true
  
  skip_final_snapshot = false
  final_snapshot_identifier = "langfuse-postgres-final"
  
  tags = {
    Name = "langfuse-postgres"
  }
}

# === S3 BUCKETS ===

# Langfuse object storage (events, exports, media)
resource "aws_s3_bucket" "langfuse_storage" {
  bucket = "your-org-langfuse-storage-${random_id.bucket_suffix.hex}"
  
  tags = {
    Name = "langfuse-storage"
  }
}

# ClickHouse data storage  
resource "aws_s3_bucket" "clickhouse_data" {
  bucket = "your-org-langfuse-clickhouse-${random_id.bucket_suffix.hex}"
  
  tags = {
    Name = "langfuse-clickhouse"
  }
}

# Bucket configurations
resource "aws_s3_bucket_versioning" "langfuse_storage" {
  bucket = aws_s3_bucket.langfuse_storage.id
  versioning_configuration {
    status = "Enabled"
  }
}

# DO NOT enable versioning on ClickHouse bucket (cost optimization)
resource "aws_s3_bucket_versioning" "clickhouse_data" {
  bucket = aws_s3_bucket.clickhouse_data.id
  versioning_configuration {
    status = "Disabled"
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

resource "aws_s3_bucket_server_side_encryption_configuration" "clickhouse_data" {
  bucket = aws_s3_bucket.clickhouse_data.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Lifecycle policy for cost optimization
resource "aws_s3_bucket_lifecycle_configuration" "clickhouse_data" {
  bucket = aws_s3_bucket.clickhouse_data.id

  rule {
    id     = "cost_optimization"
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

# === IRSA IAM ROLE ===
module "irsa_langfuse" {
  source = "terraform-aws-modules/iam/aws//modules/iam-role-for-service-accounts-eks"
  
  role_name = "langfuse-irsa-role"
  
  attach_custom_iam_policy = true
  custom_iam_policy_arns   = [aws_iam_policy.langfuse_s3.arn]
  
  oidc_providers = {
    main = {
      provider_arn               = module.eks.oidc_provider_arn
      namespace_service_accounts = ["langfuse:langfuse"]
    }
  }
}

resource "aws_iam_policy" "langfuse_s3" {
  name = "langfuse-s3-access"
  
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
          aws_s3_bucket.clickhouse_data.arn,
          "${aws_s3_bucket.clickhouse_data.arn}/*"
        ]
      }
    ]
  })
}

# === OUTPUTS ===
output "cluster_endpoint" {
  value = module.eks.cluster_endpoint
}

output "postgres_endpoint" {
  value = aws_db_instance.postgres.endpoint
}

output "efs_filesystem_id" {
  value = aws_efs_file_system.clickhouse_metadata.id
}

output "langfuse_bucket" {
  value = aws_s3_bucket.langfuse_storage.bucket
}

output "clickhouse_bucket" {
  value = aws_s3_bucket.clickhouse_data.bucket
}

output "irsa_role_arn" {
  value = module.irsa_langfuse.iam_role_arn
}