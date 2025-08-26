#!/bin/bash
# Clean EFS+S3 Langfuse Deployment Script

set -e

NAMESPACE="langfuse"
RELEASE_NAME="langfuse"

# Colors
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
RED='\033[0;31m'
NC='\033[0m'

log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }

# Check prerequisites
check_prereqs() {
    log_info "Checking prerequisites..."
    
    for cmd in kubectl helm openssl; do
        if ! command -v $cmd &> /dev/null; then
            log_error "$cmd is not installed"
            exit 1
        fi
    done
    
    if ! kubectl cluster-info &> /dev/null; then
        log_error "Cannot connect to Kubernetes cluster"
        exit 1
    fi
    
    log_info "Prerequisites OK"
}

# Create namespace
create_namespace() {
    log_info "Creating namespace: $NAMESPACE"
    kubectl create namespace $NAMESPACE --dry-run=client -o yaml | kubectl apply -f -
}

# Create secrets
create_secrets() {
    log_info "Creating application secrets..."
    
    # Generate secure values
    SALT=$(openssl rand -base64 32)
    NEXTAUTH_SECRET=$(openssl rand -base64 32)
    ENCRYPTION_KEY=$(openssl rand -hex 32)
    CLICKHOUSE_PASSWORD=$(openssl rand -base64 32)
    REDIS_PASSWORD=$(openssl rand -base64 32)

    # PostgreSQL password
    echo -e "\n${YELLOW}Enter PostgreSQL RDS password:${NC}"
    read -s -p "Password: " PG_PASSWORD
    echo ""
    
    # Create secrets
    kubectl create secret generic langfuse-core-secrets \
        --from-literal=salt="$SALT" \
        --from-literal=nextauth-secret="$NEXTAUTH_SECRET" \
        --from-literal=encryption-key="$ENCRYPTION_KEY" \
        --namespace $NAMESPACE \
        --dry-run=client -o yaml | kubectl apply -f -

    kubectl create secret generic langfuse-postgresql-auth \
        --from-literal=password="$PG_PASSWORD" \
        --namespace $NAMESPACE \
        --dry-run=client -o yaml | kubectl apply -f -

    kubectl create secret generic langfuse-clickhouse-auth \
        --from-literal=password="$CLICKHOUSE_PASSWORD" \
        --namespace $NAMESPACE \
        --dry-run=client -o yaml | kubectl apply -f -

    kubectl create secret generic langfuse-redis-auth \
        --from-literal=password="$REDIS_PASSWORD" \
        --namespace $NAMESPACE \
        --dry-run=client -o yaml | kubectl apply -f -

    log_info "Secrets created successfully"
}

# Setup EFS storage
setup_efs() {
    log_info "Setting up EFS storage..."
    
    if [[ ! -f "efs-storage.yaml" ]]; then
        log_error "efs-storage.yaml not found. Please ensure it exists in current directory."
        exit 1
    fi

    # Check if EFS filesystem ID is configured
    if grep -q "fs-XXXXXXXXX" efs-storage.yaml; then
        log_warn "Please update efs-storage.yaml with your actual EFS filesystem ID"
        read -p "Continue anyway? (y/N): " -n 1 -r
        echo ""
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            exit 1
        fi
    fi

    kubectl apply -f efs-storage.yaml
    log_info "EFS storage configured"
}

# Setup Helm
setup_helm() {
    log_info "Setting up Helm repository..."
    helm repo add langfuse https://langfuse.github.io/langfuse-k8s
    helm repo update
}

# Validate configuration
validate_config() {
    log_info "Validating configuration..."
    
    if [[ ! -f "values.yaml" ]]; then
        log_error "values.yaml not found in current directory"
        exit 1
    fi

    # Check for placeholder values
    if grep -q "ACCOUNT-ID\|your-domain\|XXXXXXXXX\|your-org" values.yaml; then
        log_warn "Found placeholder values in values.yaml:"
        grep -n "ACCOUNT-ID\|your-domain\|XXXXXXXXX\|your-org" values.yaml
        echo ""
        read -p "Continue anyway? (y/N): " -n 1 -r
        echo ""
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            log_error "Please update values.yaml with your actual values"
            exit 1
        fi
    fi
}

# Deploy Langfuse
deploy() {
    log_info "Deploying Langfuse with EFS+S3 configuration..."
    
    helm upgrade --install $RELEASE_NAME langfuse/langfuse \
        -f values.yaml \
        --namespace $NAMESPACE \
        --wait \
        --timeout 15m

    log_info "Deployment completed successfully"
}

# Verify deployment
verify() {
    log_info "Verifying deployment..."
    
    # Wait for pods
    kubectl wait --for=condition=ready pod \
        -l app.kubernetes.io/instance=$RELEASE_NAME \
        --namespace $NAMESPACE \
        --timeout=300s

    # Show status
    echo ""
    kubectl get pods -n $NAMESPACE
    echo ""
    kubectl get pvc -n $NAMESPACE
    echo ""
    kubectl get ingress -n $NAMESPACE
    
    log_info "Verification completed"
}

# Main execution
main() {
    echo "================================================"
    echo "    Langfuse EFS+S3 Deployment (Clean)        "
    echo "================================================"
    echo ""
    
    check_prereqs
    create_namespace
    
    read -p "Create new secrets? (y/N): " -n 1 -r
    echo ""
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        create_secrets
    fi
    
    setup_efs
    setup_helm
    validate_config
    deploy
    verify
    
    echo ""
    log_info "🎉 Deployment completed!"
    echo ""
    echo "Next steps:"
    echo "1. Check logs: kubectl logs -l app=langfuse-web -n $NAMESPACE"
    echo "2. Access via ingress: kubectl get ingress -n $NAMESPACE"
    echo "3. Monitor: kubectl get pods -n $NAMESPACE -w"
}

# Run main function
main "$@"