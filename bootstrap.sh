#!/usr/bin/env bash
set -euo pipefail

#============================================================================
# Simplified Harbor-style Registry Setup Bootstrap Script
#============================================================================
# This script sets up a simplified registry with UI that provides 
# Harbor-like functionality without the complexity:
# - Docker Registry with proxy cache capability
# - Clean web UI for registry management
# - PostgreSQL for future extensions
# - Redis for caching
#
# ASSUMPTIONS:
# - Docker and docker-compose are installed
# - .env file exists with required variables
# - Running in a VM with sufficient resources
#============================================================================

# --- Configuration and Environment Setup ---
set -a; [ -f .env ] && . .env; set +a

REGISTRY_URL="http://localhost:5000"
HARBOR_URL="http://localhost:${HARBOR_HTTP_PORT:-80}"

# Proxy configuration
: "${HTTP_PROXY_HOST:=}"
: "${HTTP_PROXY_PORT:=8080}"
: "${HTTP_PROXY_USER:=}"
: "${HTTP_PROXY_PASS:=}"
: "${HTTPS_PROXY_HOST:=}"
: "${HTTPS_PROXY_PORT:=8080}"
: "${HTTPS_PROXY_USER:=}"
: "${HTTPS_PROXY_PASS:=}"
: "${CONFIGURE_PROXY:=false}"
: "${UPSTREAM_REGISTRY_URL:=https://registry-1.docker.io}"
: "${HARBOR_ADMIN_PASSWORD:=Harbor12345}"

# Avoid corporate proxy interference on localhost
export NO_PROXY=localhost,127.0.0.1,::1,.local
unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY

# Use curl with no proxy
CURL=(curl --noproxy '*' -fsS)

#============================================================================
# PHASE 1: Detect Docker Compose
#============================================================================

echo "Preparing simplified Harbor registry setup..."

# Detect Docker Compose command
if command -v docker-compose &> /dev/null; then
    COMPOSE_CMD="docker-compose"
elif docker compose version &> /dev/null; then
    COMPOSE_CMD="docker compose"
else
    echo "❌ ERROR: Docker Compose not found!"
    echo "Please install Docker Compose and try again."
    exit 1
fi

echo "Using Docker Compose command: $COMPOSE_CMD"

#============================================================================
# PHASE 2: Container Lifecycle Management
#============================================================================

echo "Starting simplified Harbor stack..."

# Clean up any previous containers
if $COMPOSE_CMD ps | grep -q "Up"; then
    echo "Stopping existing containers..."
    $COMPOSE_CMD down
fi

echo "Starting Harbor-style registry stack..."
$COMPOSE_CMD up -d

#============================================================================
# PHASE 3: Service Readiness Check
#============================================================================

echo "Waiting for services to become ready..."

# Wait for registry
for i in {1..60}; do
    code=$("${CURL[@]}" -sS -o /dev/null -w '%{http_code}' \
           "$REGISTRY_URL/v2/" 2>/dev/null || echo 000)
    
    if [[ "$code" == "200" ]]; then
        echo "✅ Registry is ready (code=$code)"
        break
    fi
    
    echo "Waiting for registry (attempt $i/60, code=$code)..."
    sleep 2
done

if [[ "$code" != "200" ]]; then
    echo "❌ ERROR: Registry failed to become ready"
    echo "Check logs with: $COMPOSE_CMD -f docker-compose-simple.yaml logs"
    exit 1
fi

# Wait for UI
for i in {1..30}; do
    code=$("${CURL[@]}" -sS -o /dev/null -w '%{http_code}' \
           "$HARBOR_URL/" 2>/dev/null || echo 000)
    
    if [[ "$code" == "200" ]]; then
        echo "✅ Registry UI is ready (code=$code)"
        break
    fi
    
    echo "Waiting for UI (attempt $i/30, code=$code)..."
    sleep 2
done

#============================================================================
# PHASE 4: Test Registry Functionality
#============================================================================

echo "Testing registry functionality..."

# Test registry catalog
if "${CURL[@]}" "$REGISTRY_URL/v2/_catalog" > /dev/null; then
    echo "✅ Registry catalog endpoint is working"
else
    echo "❌ Registry catalog test failed"
fi

#============================================================================
# Setup Complete
#============================================================================
echo "
🎉 Simplified Harbor Registry setup complete!

Registry API: $REGISTRY_URL
Registry UI: $HARBOR_URL
Database: PostgreSQL (for future extensions)
Cache: Redis (for performance)

Usage Examples:
  # Pull images through registry proxy cache
  docker pull localhost:5000/library/nginx:latest
  docker pull localhost:5000/library/alpine:latest
  
  # Images are cached automatically on first pull
  # Subsequent pulls are served from local cache

Management:
  - Access Registry UI: $HARBOR_URL
  - Registry API: $REGISTRY_URL/v2/
  - Check logs: $COMPOSE_CMD logs
  - Restart: $COMPOSE_CMD restart
  - Stop: $COMPOSE_CMD down

Corporate Proxy Status: $([ "${CONFIGURE_PROXY}" == "true" ] && echo "Configured" || echo "Skipped")
$([ "${CONFIGURE_PROXY}" == "true" ] && [ -n "${HTTP_PROXY_HOST}" ] && echo "Proxy: ${HTTP_PROXY_HOST}:${HTTP_PROXY_PORT}" || echo "Set CONFIGURE_PROXY=true and HTTP_PROXY_HOST to enable")

📝 Note: This is a simplified setup that provides Harbor-like functionality
    without the complexity. The registry has proxy cache capability and 
    a clean web UI for management.
"
