#!/usr/bin/env bash
set -euo pipefail

#============================================================================
# Complete Harbor-Style Registry Setup Script
#============================================================================
# This script combines installation and bootstrap functionality to:
# - Install Docker and dependencies (if needed)
# - Create a simplified registry with UI that provides Harbor-like functionality
# - Docker Registry with proxy cache capability
# - Clean web UI for registry management
# - PostgreSQL for future extensions
# - Redis for caching
#
# Can be run on:
# - Fresh Ubuntu/Debian systems (full installation)
# - Systems with Docker already installed (bootstrap only)
#============================================================================

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
NC='\033[0m' # No Color

# Configuration
HARBOR_USER="harbor"
INSTALL_DIR="/opt/harbor-registry"
SERVICE_NAME="harbor-registry"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# URLs
REGISTRY_URL="http://localhost:5000"
HARBOR_URL="http://localhost:${HARBOR_HTTP_PORT:-80}"

print_header() {
    echo -e "${PURPLE}
╔═══════════════════════════════════════════════════════════════╗
║                  Harbor Registry Complete Setup              ║
║              Docker Registry with Proxy Cache                ║
╚═══════════════════════════════════════════════════════════════╝
${NC}"
}

log_info() {
    echo -e "${BLUE}[INFO]${NC} $1" >&2
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1" >&2
}

log_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1" >&2
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1" >&2
}

check_root() {
    if [[ $EUID -eq 0 ]]; then
        log_info "Running as root - full installation mode"
        return 0
    else
        log_info "Running as regular user - bootstrap mode only"
        return 1
    fi
}

check_system() {
    log_info "Checking system requirements..."
    
    # Check OS
    if ! grep -q "Ubuntu\|Debian" /etc/os-release 2>/dev/null; then
        log_warning "This script is optimized for Ubuntu/Debian. Proceeding anyway..."
    fi
    
    # Check available space
    available_space=$(df . | awk 'NR==2 {print $4}')
    if [[ $available_space -lt 5242880 ]]; then  # 5GB in KB
        log_warning "Less than 5GB disk space available. Registry may run out of space."
    fi
    
    # Check memory
    total_mem=$(free -m | awk 'NR==2{print $2}')
    if [[ $total_mem -lt 1024 ]]; then
        log_warning "Less than 1GB RAM available. Registry may perform poorly."
    fi
    
    log_success "System requirements check completed"
}

install_docker() {
    if command -v docker &> /dev/null; then
        log_info "Docker already installed: $(docker --version)"
        return 0
    fi
    
    log_info "Installing Docker..."
    
    # Update package index
    apt-get update
    
    # Install prerequisites
    apt-get install -y \
        apt-transport-https \
        ca-certificates \
        curl \
        gnupg \
        lsb-release
    
    # Add Docker's official GPG key
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /usr/share/keyrings/docker-archive-keyring.gpg
    
    # Set up stable repository
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/docker-archive-keyring.gpg] https://download.docker.com/linux/ubuntu $(lsb_release -cs) stable" | tee /etc/apt/sources.list.d/docker.list > /dev/null
    
    # Install Docker Engine
    apt-get update
    apt-get install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin
    
    # Start and enable Docker
    systemctl start docker
    systemctl enable docker
    
    log_success "Docker installed successfully: $(docker --version)"
}

create_user() {
    log_info "Setting up harbor user..."
    
    if id "$HARBOR_USER" &>/dev/null; then
        log_info "User $HARBOR_USER already exists"
    else
        useradd -m -s /bin/bash "$HARBOR_USER"
        log_success "Created user: $HARBOR_USER"
    fi
    
    # Add to docker group
    usermod -aG docker "$HARBOR_USER"
    log_success "Added $HARBOR_USER to docker group"
}

setup_directories() {
    local target_dir
    if [[ $EUID -eq 0 ]]; then
        target_dir="$INSTALL_DIR"
        log_info "Creating directory: $target_dir"
        
        # Create directory first
        if ! mkdir -p "$target_dir"; then
            log_error "Failed to create directory: $target_dir"
            exit 1
        fi
        
        # Set ownership only if harbor user exists
        if id "$HARBOR_USER" &>/dev/null; then
            chown "$HARBOR_USER:$HARBOR_USER" "$target_dir"
            log_success "Set ownership of $target_dir to $HARBOR_USER"
        else
            log_warning "Harbor user not found, skipping ownership change"
        fi
        
        log_info "Using directory: $target_dir"
    else
        target_dir="$SCRIPT_DIR"
        log_info "Using directory: $target_dir"
    fi
    
    # Return the directory path (this should be the only output on stdout)
    printf "%s" "$target_dir"
}

create_env_file() {
    local target_dir="$1"
    log_info "Creating environment configuration..."
    
    # Verify target directory exists and is writable
    if [[ ! -d "$target_dir" ]]; then
        log_error "Target directory does not exist: $target_dir"
        exit 1
    fi
    
    if [[ ! -w "$target_dir" ]]; then
        log_error "Target directory is not writable: $target_dir"
        exit 1
    fi
    
    # Create the .env file
    cat > "$target_dir/.env" << 'EOF'
# Harbor Registry Configuration
HARBOR_HTTP_PORT=80
POSTGRES_PASSWORD=root123

# Upstream Registry for Proxy Cache
UPSTREAM_REGISTRY_URL=https://registry-1.docker.io

# Corporate Proxy Configuration (optional)
CONFIGURE_PROXY=false
HTTP_PROXY_HOST=
HTTP_PROXY_PORT=8080
HTTP_PROXY_USER=
HTTP_PROXY_PASS=
HTTPS_PROXY_HOST=
HTTPS_PROXY_PORT=8080

# Computed proxy URLs (leave empty unless using corporate proxy)
HTTP_PROXY_URL=
HTTPS_PROXY_URL=
EOF

    # Verify the file was created
    if [[ ! -f "$target_dir/.env" ]]; then
        log_error "Failed to create .env file in $target_dir"
        exit 1
    fi

    log_success "Created environment configuration"
}

create_docker_compose() {
    local target_dir="$1"
    log_info "Creating Docker Compose configuration..."
    
    # Verify target directory exists and is writable
    if [[ ! -d "$target_dir" ]]; then
        log_error "Target directory does not exist: $target_dir"
        exit 1
    fi
    
    cat > "$target_dir/docker-compose.yaml" << 'EOF'
services:
  # PostgreSQL Database (for future extensions)
  database:
    image: postgres:13
    container_name: harbor-db
    restart: always
    environment:
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD:-root123}
      POSTGRES_USER: postgres
      POSTGRES_DB: registry
    volumes:
      - database:/var/lib/postgresql/data
    networks:
      - harbor

  # Redis Cache (for performance)
  redis:
    image: redis:7-alpine
    container_name: harbor-redis
    restart: always
    volumes:
      - redis_data:/data
    networks:
      - harbor

  # Docker Registry with Proxy Cache
  registry:
    image: registry:2.8.3
    container_name: harbor-registry
    restart: always
    environment:
      REGISTRY_STORAGE_DELETE_ENABLED: "true"
      REGISTRY_HTTP_ADDR: "0.0.0.0:5000"
      # Proxy cache configuration
      REGISTRY_PROXY_REMOTEURL: ${UPSTREAM_REGISTRY_URL:-https://registry-1.docker.io}
      REGISTRY_PROXY_USERNAME: ""
      REGISTRY_PROXY_PASSWORD: ""
      # Corporate proxy support (optional)
      HTTP_PROXY: ${HTTP_PROXY_URL:-}
      HTTPS_PROXY: ${HTTPS_PROXY_URL:-}
      NO_PROXY: localhost,127.0.0.1,::1,.local
    volumes:
      - registry_data:/var/lib/registry
    networks:
      - harbor
    ports:
      - "5000:5000"
    healthcheck:
      test: ["CMD", "wget", "--quiet", "--tries=1", "--spider", "http://localhost:5000/v2/"]
      interval: 30s
      timeout: 10s
      retries: 3
      start_period: 40s

  # Registry Web UI
  registry-ui:
    image: joxit/docker-registry-ui:2.5.7
    container_name: harbor-ui
    restart: always
    environment:
      SINGLE_REGISTRY: "true"
      REGISTRY_TITLE: "Harbor Registry Proxy"
      DELETE_IMAGES: "true"
      SHOW_CONTENT_DIGEST: "true"
      NGINX_PROXY_PASS_URL: http://registry:5000
      SHOW_CATALOG_NB_TAGS: "true"
      CATALOG_MIN_BRANCHES: 1
      CATALOG_MAX_BRANCHES: 1
      TAGLIST_PAGE_SIZE: 100
      REGISTRY_SECURED: "false"
      CATALOG_ELEMENTS_LIMIT: 1000
    depends_on:
      - registry
    networks:
      - harbor
    ports:
      - "${HARBOR_HTTP_PORT:-80}:80"
    healthcheck:
      test: ["CMD", "wget", "--quiet", "--tries=1", "--spider", "http://localhost:80/"]
      interval: 30s
      timeout: 10s
      retries: 3

networks:
  harbor:
    driver: bridge

volumes:
  registry_data:
  database:
  redis_data:
EOF

    # Verify the file was created
    if [[ ! -f "$target_dir/docker-compose.yaml" ]]; then
        log_error "Failed to create docker-compose.yaml file in $target_dir"
        exit 1
    fi

    log_success "Created Docker Compose configuration"
}

create_systemd_service() {
    local target_dir="$1"
    log_info "Creating systemd service..."
    
    cat > "/etc/systemd/system/$SERVICE_NAME.service" << EOF
[Unit]
Description=Harbor Registry Service
Requires=docker.service
After=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
WorkingDirectory=$target_dir
ExecStart=/usr/bin/docker compose up -d
ExecStop=/usr/bin/docker compose down
TimeoutStartSec=0
User=$HARBOR_USER
Group=$HARBOR_USER

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    log_success "Created systemd service: $SERVICE_NAME"
}

create_management_scripts() {
    local target_dir="$1"
    log_info "Creating management scripts..."
    
    # Status script
    cat > "$target_dir/status.sh" << 'EOF'
#!/bin/bash
echo "=== Harbor Registry Status ==="
docker compose ps
echo ""
echo "=== Registry Health ==="
curl -s http://localhost:5000/v2/ && echo "Registry: OK" || echo "Registry: FAILED"
curl -s http://localhost:80/ >/dev/null && echo "UI: OK" || echo "UI: FAILED"
echo ""
echo "=== Resource Usage ==="
docker stats --no-stream
EOF
    chmod +x "$target_dir/status.sh"
    
    # Logs script
    cat > "$target_dir/logs.sh" << 'EOF'
#!/bin/bash
if [[ $# -eq 0 ]]; then
    docker compose logs --tail=50 -f
else
    docker compose logs --tail=50 -f "$1"
fi
EOF
    chmod +x "$target_dir/logs.sh"
    
    # Restart script
    cat > "$target_dir/restart.sh" << 'EOF'
#!/bin/bash
echo "Restarting Harbor Registry..."
docker compose down
docker compose up -d
EOF
    chmod +x "$target_dir/restart.sh"
    
    log_success "Created management scripts"
}

detect_compose_command() {
    if command -v docker-compose &> /dev/null; then
        echo "docker-compose"
    elif docker compose version &> /dev/null; then
        echo "docker compose"
    else
        log_error "Docker Compose not found!"
        log_error "Please install Docker Compose and try again."
        exit 1
    fi
}

bootstrap_registry() {
    local target_dir="$1"
    log_info "Starting Harbor registry bootstrap..."
    
    cd "$target_dir"
    
    # Load environment variables
    set -a; [ -f .env ] && . .env; set +a
    
    # Detect compose command
    COMPOSE_CMD=$(detect_compose_command)
    log_info "Using Docker Compose command: $COMPOSE_CMD"
    
    # Avoid corporate proxy interference on localhost
    export NO_PROXY=localhost,127.0.0.1,::1,.local
    unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY
    
    # Use curl with no proxy
    CURL=(curl --noproxy '*' -fsS)
    
    # Clean up any previous containers
    if $COMPOSE_CMD ps | grep -q "Up" 2>/dev/null; then
        log_info "Stopping existing containers..."
        $COMPOSE_CMD down
    fi
    
    log_info "Pulling Docker images..."
    $COMPOSE_CMD pull
    
    log_info "Starting Harbor-style registry stack..."
    $COMPOSE_CMD up -d
    
    # Wait for registry
    log_info "Waiting for registry to become ready..."
    for i in {1..60}; do
        code=$("${CURL[@]}" -sS -o /dev/null -w '%{http_code}' \
               "$REGISTRY_URL/v2/" 2>/dev/null || echo 000)
        
        if [[ "$code" == "200" ]]; then
            log_success "Registry is ready (code=$code)"
            break
        fi
        
        echo "Waiting for registry (attempt $i/60, code=$code)..."
        sleep 2
    done
    
    if [[ "$code" != "200" ]]; then
        log_error "Registry failed to become ready"
        log_error "Check logs with: $COMPOSE_CMD logs"
        exit 1
    fi
    
    # Wait for UI
    log_info "Waiting for UI to become ready..."
    for i in {1..30}; do
        code=$("${CURL[@]}" -sS -o /dev/null -w '%{http_code}' \
               "$HARBOR_URL/" 2>/dev/null || echo 000)
        
        if [[ "$code" == "200" ]]; then
            log_success "Registry UI is ready (code=$code)"
            break
        fi
        
        echo "Waiting for UI (attempt $i/30, code=$code)..."
        sleep 2
    done
    
    # Test registry functionality
    log_info "Testing registry functionality..."
    if "${CURL[@]}" "$REGISTRY_URL/v2/_catalog" > /dev/null; then
        log_success "Registry catalog endpoint is working"
    else
        log_warning "Registry catalog test failed"
    fi
}

populate_registry_cache() {
    local server_ip
    server_ip=$(hostname -I | awk '{print $1}' 2>/dev/null || echo "localhost")
    
    log_info "Populating registry cache with sample images..."
    
    # Sample images to pull through the proxy cache
    local sample_images=(
        "library/alpine:latest"
        "library/nginx:latest"
        "library/redis:alpine"
        "library/hello-world:latest"
    )
    
    for image in "${sample_images[@]}"; do
        log_info "Pulling $image through proxy cache..."
        if docker pull "${server_ip}:5000/${image}" 2>/dev/null; then
            log_success "Cached: $image"
        else
            log_warning "Failed to cache: $image"
        fi
    done
    
    # Wait a moment for the registry to update
    sleep 2
    
    # Check what's now in the catalog
    log_info "Checking updated registry catalog..."
    local catalog_response
    catalog_response=$("${CURL[@]}" "$REGISTRY_URL/v2/_catalog" 2>/dev/null || echo '{"repositories":[]}')
    
    if echo "$catalog_response" | grep -q '"repositories":\[.*\]'; then
        local repo_count
        repo_count=$(echo "$catalog_response" | grep -o '"[^"]*"' | grep -v repositories | wc -l)
        log_success "Registry now contains $repo_count cached repositories"
    else
        log_warning "Registry catalog still appears empty"
    fi
}

configure_firewall() {
    if command -v ufw &> /dev/null; then
        log_info "Configuring firewall..."
        ufw allow 80/tcp comment "Harbor Registry UI" 2>/dev/null || true
        ufw allow 5000/tcp comment "Harbor Registry API" 2>/dev/null || true
        log_success "Firewall rules added"
    else
        log_warning "UFW not found. Please configure firewall manually if needed"
    fi
}

configure_docker_daemon() {
    local server_ip
    server_ip=$(hostname -I | awk '{print $1}' 2>/dev/null || echo "localhost")
    
    log_info "Configuring Docker daemon for insecure registry access..."
    
    local daemon_config="/etc/docker/daemon.json"
    local registry_addresses=("localhost:5000" "127.0.0.1:5000" "${server_ip}:5000")
    
    # Create or update daemon.json
    if [[ -f "$daemon_config" ]]; then
        log_info "Updating existing Docker daemon configuration..."
        # Backup existing config
        cp "$daemon_config" "${daemon_config}.backup"
    else
        log_info "Creating new Docker daemon configuration..."
    fi
    
    # Create the daemon.json with insecure registries
    cat > "$daemon_config" << EOF
{
  "insecure-registries": [
    "localhost:5000",
    "127.0.0.1:5000",
    "${server_ip}:5000"
  ]
}
EOF
    
    log_success "Created Docker daemon configuration"
    
    # Restart Docker daemon to apply changes
    log_info "Restarting Docker daemon to apply configuration..."
    systemctl restart docker
    
    # Wait for Docker to restart
    sleep 3
    
    if systemctl is-active --quiet docker; then
        log_success "Docker daemon restarted successfully"
    else
        log_error "Failed to restart Docker daemon"
        return 1
    fi
}

print_summary() {
    local target_dir="$1"
    local server_ip
    server_ip=$(hostname -I | awk '{print $1}' 2>/dev/null || echo "localhost")
    
    echo -e "${GREEN}
╔═══════════════════════════════════════════════════════════════╗
║                     🎉 Setup Complete! 🎉                    ║
╚═══════════════════════════════════════════════════════════════╝

📍 Installation Details:
   Location: $target_dir
   Docker Images: Running
   
🌐 Access URLs:
   Registry API: http://$server_ip:5000
   Registry UI:  http://$server_ip
   
📋 Management Commands:
   Quick status: $target_dir/status.sh
   View logs:    $target_dir/logs.sh
   Restart:      $target_dir/restart.sh
   
🧪 Test Proxy Cache:
   # Pull images through registry proxy cache
   docker pull $server_ip:5000/library/nginx:latest
   docker pull $server_ip:5000/library/alpine:latest
   
   # Images are cached automatically on first pull
   # Check cached images in UI: http://$server_ip
   
   # Test registry API
   curl http://$server_ip:5000/v2/_catalog

🔧 Features:
   ✅ Docker Registry with proxy cache capability
   ✅ Clean web UI for registry management
   ✅ PostgreSQL for future extensions
   ✅ Redis for caching
   ✅ Automatic image caching from Docker Hub
   ✅ Docker daemon configured for insecure registry access

📝 Note: This is a simplified Harbor-style setup that provides
    proxy cache functionality with a clean web interface.
    Docker is configured to allow HTTP access to the registry.

${NC}"
}

main() {
    print_header
    
    local is_root=false
    local target_dir
    
    # Check if running as root
    if check_root; then
        is_root=true
        log_info "Full installation mode (with system integration)"
    else
        log_info "Bootstrap mode (current directory)"
    fi
    
    # System checks
    check_system
    
    # Installation phase (only if root)
    if [[ "$is_root" == true ]]; then
        install_docker
        create_user
        
        # Setup directories and capture the path
        target_dir=$(setup_directories)
        
        # Now create files in the verified directory
        create_env_file "$target_dir"
        create_docker_compose "$target_dir"
        create_systemd_service "$target_dir"
        create_management_scripts "$target_dir"
        configure_firewall
        configure_docker_daemon
        
        # Change ownership
        chown -R "$HARBOR_USER:$HARBOR_USER" "$target_dir"
        
        # Enable service
        systemctl enable "$SERVICE_NAME"
    else
        target_dir=$(setup_directories)
        create_env_file "$target_dir"
        create_docker_compose "$target_dir"
        create_management_scripts "$target_dir"
    fi
    
    # Bootstrap phase (always run)
    bootstrap_registry "$target_dir"
    
    # Populate registry with sample images
    populate_registry_cache
    
    # Summary
    print_summary "$target_dir"
    
    log_success "Harbor Registry setup completed successfully!"
}

# Run main function
main "$@"

