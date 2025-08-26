# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Repository Overview

This is a community-maintained Kubernetes deployment repository for Langfuse, an open-source LLM engineering platform that provides observability, metrics, evaluations, and prompt management. The repository contains Helm charts and example configurations for deploying Langfuse on Kubernetes.

## Architecture

- **Main Component**: Helm chart located in `charts/langfuse/`
- **Dependencies**: Uses Bitnami charts for PostgreSQL, ClickHouse, Redis (Valkey), and MinIO (S3)
- **Two-Pod Architecture**:
  - `web`: Frontend and API server (Next.js application)
  - `worker`: Background job processing
- **Storage**: Supports S3-compatible storage, Azure Blob Storage, and Google Cloud Storage

## Key Commands

### Helm Operations
```bash
# Update chart dependencies
helm dependency update charts/langfuse/

# Install chart locally
helm install langfuse charts/langfuse/ -f values.yaml

# Upgrade existing installation
helm upgrade langfuse charts/langfuse/

# Lint the chart
helm lint charts/langfuse/ -f charts/langfuse/values.lint.yaml

# Template generation (dry run)
helm template langfuse charts/langfuse/ -f values.yaml
```

### Testing
```bash
# Install helm unittest plugin (one-time setup)
helm plugin install https://github.com/helm-unittest/helm-unittest.git

# Run unit tests
helm unittest charts/langfuse/ --color

# Run unit tests with JUnit output
helm unittest charts/langfuse/ --color --output-type JUnit --output-file test-results.xml
```

### Documentation Generation
```bash
# Generate Helm chart documentation (requires helm-docs)
helm-docs charts/langfuse/
```

## Chart Structure

- `charts/langfuse/Chart.yaml`: Chart metadata and dependencies
- `charts/langfuse/values.yaml`: Default configuration values
- `charts/langfuse/values.lint.yaml`: Lint-specific test values
- `charts/langfuse/templates/`: Kubernetes manifest templates
  - `web/`: Web pod deployment, service, HPA, VPA, scaling objects
  - `worker/`: Worker pod deployment, HPA, VPA, scaling objects
  - Core templates for secrets, ingress, service accounts, validations
- `charts/langfuse/tests/`: Helm unit tests
- `examples/`: Example configurations for different deployment scenarios

## Important Configuration Areas

### Required Secrets
All deployments require these secrets to be configured:
- `langfuse.salt`: For API key hashing
- `langfuse.nextauth.secret`: NextAuth.js secret
- `postgresql.auth.password`: Database password
- `clickhouse.auth.password`: ClickHouse password
- `redis.auth.password`: Redis password
- `s3.auth.rootPassword`: S3/MinIO password

### Storage Providers
The chart supports three storage backends via `s3.storageProvider`:
- `s3`: S3-compatible (default) - works with AWS S3, MinIO, Cloudflare R2
- `azure`: Azure Blob Storage native integration
- `gcs`: Google Cloud Storage native integration

### Bitnami Registry Changes
**Important**: As of August 28, 2025, Bitnami restructured their registry. The chart defaults to `bitnamilegacy/*` images to avoid paid tier requirements. Set `global.security.allowInsecureImages: false` and use `bitnami/*` repositories if using Bitnami Secure Images.

## Development Workflow

1. **Making Changes**: Edit templates in `charts/langfuse/templates/`
2. **Update Dependencies**: Run `helm dependency update charts/langfuse/` after changing Chart.yaml
3. **Test Changes**: Run `helm unittest charts/langfuse/ --color`
4. **Lint Changes**: Run `helm lint charts/langfuse/ -f charts/langfuse/values.lint.yaml`
5. **Update Documentation**: Run `helm-docs charts/langfuse/` to regenerate README
6. **Template Validation**: Use `helm template` to verify generated manifests

## External Dependencies

- **PostgreSQL**: Primary database for application data
- **ClickHouse**: Analytics and metrics database with Zookeeper for clustering
- **Redis/Valkey**: Session storage and caching
- **S3/MinIO**: Object storage for file uploads and exports

## Common Patterns

- Use `additionalEnv` for custom environment variables
- Use `extraVolumes` and `extraVolumeMounts` for additional secrets/configs
- Configure `topologySpreadConstraints` for high availability
- Use `hostAliases` for custom DNS resolution
- Storage classes can be set globally or per-component