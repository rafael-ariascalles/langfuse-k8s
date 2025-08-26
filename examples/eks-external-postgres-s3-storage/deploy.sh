#!/bin/bash
# Langfuse EKS Deployment Script
# This script helps deploy Langfuse on EKS with external PostgreSQL and S3

set -e

# Configuration
NAMESPACE="langfuse"
HELM_RELEASE_NAME="langfuse"
HELM_CHART_NAME="langfuse/langfuse"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
NC='\033[0m' # No Color

# Functions
log_info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

check_prerequisites() {
    log_info "Checking prerequisites..."
    
    # Check if kubectl is installed and configured
    if ! command -v kubectl &> /dev/null; then
        log_error "kubectl is not installed or not in PATH"
        exit 1
    fi
    
    # Check if helm is installed
    if ! command -v helm &> /dev/null; then
        log_error "helm is not installed or not in PATH"
        exit 1
    fi
    
    # Check if we can connect to the cluster
    if ! kubectl cluster-info &> /dev/null; then
        log_error "Cannot connect to Kubernetes cluster"
        exit 1
    fi
    
    log_info "Prerequisites check passed"
}

create_namespace() {
    log_info "Creating namespace: $NAMESPACE"
    kubectl create namespace $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
}

generate_secrets() {
    log_info "Generating secure secrets..."
    
    # Generate secure values
    SALT=$(openssl rand -base64 32)
    NEXTAUTH_SECRET=$(openssl rand -base64 32)
    ENCRYPTION_KEY=$(openssl rand -hex 32)
    CLICKHOUSE_PASSWORD=$(openssl rand -base64 32)
    REDIS_PASSWORD=$(openssl rand -base64 32)

    # Prompt for PostgreSQL password
    echo -e "\n${YELLOW}PostgreSQL RDS Password:${NC}"
    read -s -p "Enter your PostgreSQL password: " PG_PASSWORD
    echo ""
    
    # Create core secrets
    kubectl create secret generic langfuse-core-secrets \
        --from-literal=salt="$SALT" \
        --from-literal=nextauth-secret="$NEXTAUTH_SECRET" \
        --from-literal=encryption-key="$ENCRYPTION_KEY" \
        --namespace $NAMESPACE \
        --dry-run=client -o yaml | kubectl apply -f -

    # Create PostgreSQL secret
    kubectl create secret generic langfuse-postgresql-auth \
        --from-literal=password="$PG_PASSWORD" \
        --namespace $NAMESPACE \
        --dry-run=client -o yaml | kubectl apply -f -

    # Create ClickHouse secret
    kubectl create secret generic langfuse-clickhouse-auth \
        --from-literal=password="$CLICKHOUSE_PASSWORD" \
        --namespace $NAMESPACE \
        --dry-run=client -o yaml | kubectl apply -f -

    # Create Redis secret
    kubectl create secret generic langfuse-redis-auth \
        --from-literal=password="$REDIS_PASSWORD" \
        --namespace $NAMESPACE \
        --dry-run=client -o yaml | kubectl apply -f -

    log_info "Secrets created successfully"
}

setup_helm() {
    log_info "Setting up Helm repository..."
    helm repo add langfuse https://langfuse.github.io/langfuse-k8s
    helm repo update
    log_info "Helm repository updated"
}

validate_values() {
    log_info "Validating values.yaml configuration..."
    
    if [[ ! -f "values.yaml" ]]; then
        log_error "values.yaml not found in current directory"
        exit 1
    fi

    # Check if required placeholders have been replaced
    if grep -q "ACCOUNT-ID\|your-domain.com\|your-org-langfuse\|XXXXXXXXXX" values.yaml; then
        log_warn "Found placeholder values in values.yaml. Please update:"
        grep -n "ACCOUNT-ID\|your-domain.com\|your-org-langfuse\|XXXXXXXXXX" values.yaml
        echo ""
        read -p "Continue anyway? (y/N): " -n 1 -r
        echo ""
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            log_error "Please update values.yaml with your specific configuration"
            exit 1
        fi
    fi
}

deploy_langfuse() {
    log_info "Deploying Langfuse..."
    
    helm upgrade --install $HELM_RELEASE_NAME $HELM_CHART_NAME \
        -f values.yaml \
        --namespace $NAMESPACE \
        --wait \
        --timeout 10m
    
    log_info "Langfuse deployed successfully"
}

verify_deployment() {
    log_info "Verifying deployment..."
    
    # Wait for pods to be ready
    kubectl wait --for=condition=ready pod -l app.kubernetes.io/instance=langfuse \
        --namespace $NAMESPACE --timeout=300s
    
    # Show pod status
    kubectl get pods -n $NAMESPACE -l app.kubernetes.io/instance=langfuse
    
    # Get service information
    kubectl get svc -n $NAMESPACE
    
    # Get ingress information if available
    kubectl get ingress -n $NAMESPACE 2>/dev/null || true
    
    log_info "Deployment verification completed"
}

show_next_steps() {
    echo ""
    log_info "Deployment completed successfully!"
    echo ""
    echo "Next steps:"
    echo "1. Check pod logs: kubectl logs -l app=langfuse-web -n $NAMESPACE"
    echo "2. Check ingress status: kubectl get ingress -n $NAMESPACE"
    echo "3. Access Langfuse at your configured domain"
    echo ""
    echo "Monitoring commands:"
    echo "- kubectl get pods -n $NAMESPACE --watch"
    echo "- kubectl describe hpa -n $NAMESPACE"
    echo "- kubectl top pods -n $NAMESPACE"
}

# Main execution
main() {
    echo "=========================================="
    echo "     Langfuse EKS Deployment Script     "
    echo "=========================================="
    echo ""
    
    check_prerequisites
    create_namespace
    
    # Ask if user wants to generate secrets
    read -p "Generate new secrets? (y/N): " -n 1 -r
    echo ""
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        generate_secrets
    else
        log_warn "Assuming secrets already exist"
    fi
    
    setup_helm
    validate_values
    deploy_langfuse
    verify_deployment
    show_next_steps
}

# Run main function
main