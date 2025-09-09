#!/usr/bin/env bash
#============================================================================
# Complete Harbor-Style Registry Installation Script
# This script installs everything from scratch on a fresh Ubuntu system
#============================================================================

set -euo pipefail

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

print_header() {
    echo -e "${PURPLE}
╔═══════════════════════════════════════════════════════════════╗
║                  Harbor Registry Installer                   ║
║              Complete Docker Registry Setup                   ║
╚═══════════════════════════════════════════════════════════════╝
${NC}"
}

log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

log_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

check_system() {
    log_info "Checking system requirements..."
    
    # Check if running as root
    if [[ $EUID -ne 0 ]]; then
        log_error "This script must be run as root (use sudo)"
        exit 1
    fi
    
    # Check OS
    if ! grep -q "Ubuntu\|Debian" /etc/os-release; then
        log_warning "This script is optimized for Ubuntu/Debian. Proceeding anyway..."
    fi
    
    # Check available space
    available_space=$(df / | awk 'NR==2 {print $4}')
    if [[ $available_space -lt 10485760 ]]; then  # 10GB in KB
        log_error "Insufficient disk space. Need at least 10GB free."
        exit 1
    fi
    
    # Check memory
    total_mem=$(free -m | awk 'NR==2{print $2}')
    if [[ $total_mem -lt 1024 ]]; then
        log_warning "Less than 1GB RAM available. Registry may perform poorly."
    fi
    
    log_success "System requirements check passed"
}

install_docker() {
    log_info "Installing Docker..."
    
    if command -v docker &> /dev/null; then
        log_info "Docker already installed: $(docker --version)"
        return 0
    fi
    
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
    log_info "Creating harbor user..."
    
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

create_directories() {
    log_info "Creating project directories..."
    
    mkdir -p "$INSTALL_DIR"
    chown "$HARBOR_USER:$HARBOR_USER" "$INSTALL_DIR"
    
    log_success "Created install directory: $INSTALL_DIR"
}

create_docker_compose() {
    log_info "Creating Docker Compose configuration..."
    
    cat > "$INSTALL_DIR/docker-compose.yaml" << 'EOF'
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

    log_success "Created Docker Compose configuration"
}

create_env_file() {
    log_info "Creating environment configuration..."
    
    cat > "$INSTALL_DIR/.env" << 'EOF'
# Harbor Registry Configuration
HARBOR_HTTP_PORT=80
POSTGRES_PASSWORD=root123

# Upstream Registry for Proxy Cache
UPSTREAM_REGISTRY_URL=https://registry-1.docker.io

# Corporate Proxy Configuration (optional)
CONFIGURE_PROXY=false
HTTP_PROXY_HOST=
HTTP_PROXY_PORT=
HTTP_PROXY_USER=
HTTP_PROXY_PASS=
HTTPS_PROXY_HOST=
HTTPS_PROXY_PORT=

# Computed proxy URLs (leave empty unless using corporate proxy)
HTTP_PROXY_URL=
HTTPS_PROXY_URL=
EOF

    log_success "Created environment configuration"
}

create_systemd_service() {
    log_info "Creating systemd service..."
    
    cat > "/etc/systemd/system/$SERVICE_NAME.service" << EOF
[Unit]
Description=Harbor Registry Service
Requires=docker.service
After=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
WorkingDirectory=$INSTALL_DIR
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
    log_info "Creating management scripts..."
    
    # Status script
    cat > "$INSTALL_DIR/status.sh" << 'EOF'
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
    chmod +x "$INSTALL_DIR/status.sh"
    
    # Logs script
    cat > "$INSTALL_DIR/logs.sh" << 'EOF'
#!/bin/bash
if [[ $# -eq 0 ]]; then
    docker compose logs --tail=50 -f
else
    docker compose logs --tail=50 -f "$1"
fi
EOF
    chmod +x "$INSTALL_DIR/logs.sh"
    
    # Backup script
    cat > "$INSTALL_DIR/backup.sh" << 'EOF'
#!/bin/bash
BACKUP_DIR="/opt/harbor-backups"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
mkdir -p "$BACKUP_DIR"

echo "Creating backup: $BACKUP_DIR/harbor-backup-$TIMESTAMP.tar.gz"
docker run --rm \
  -v harbor-registry_registry_data:/data \
  -v "$BACKUP_DIR":/backup \
  alpine tar czf "/backup/harbor-backup-$TIMESTAMP.tar.gz" -C /data .

echo "Backup created successfully"
ls -lh "$BACKUP_DIR/"
EOF
    chmod +x "$INSTALL_DIR/backup.sh"
    
    chown -R "$HARBOR_USER:$HARBOR_USER" "$INSTALL_DIR"
    log_success "Created management scripts"
}

deploy_registry() {
    log_info "Deploying Harbor registry..."
    
    cd "$INSTALL_DIR"
    
    # Pull images first
    log_info "Pulling Docker images..."
    sudo -u "$HARBOR_USER" docker compose pull
    
    # Start services
    log_info "Starting services..."
    sudo -u "$HARBOR_USER" docker compose up -d
    
    # Wait for services to be ready
    log_info "Waiting for services to start..."
    sleep 10
    
    # Test registry
    for i in {1..30}; do
        if curl -fsS http://localhost:5000/v2/ >/dev/null 2>&1; then
            log_success "Registry is ready!"
            break
        fi
        echo -n "."
        sleep 2
        if [[ $i -eq 30 ]]; then
            log_error "Registry failed to start"
            return 1
        fi
    done
    
    # Test UI
    for i in {1..15}; do
        if curl -fsS http://localhost:80/ >/dev/null 2>&1; then
            log_success "Registry UI is ready!"
            break
        fi
        echo -n "."
        sleep 2
    done
}

configure_firewall() {
    log_info "Configuring firewall..."
    
    if command -v ufw &> /dev/null; then
        ufw allow 80/tcp comment "Harbor Registry UI"
        ufw allow 5000/tcp comment "Harbor Registry API"
        log_success "Firewall rules added"
    else
        log_warning "UFW not found. Please configure firewall manually:"
        log_warning "  - Allow port 80 (Registry UI)"
        log_warning "  - Allow port 5000 (Registry API)"
    fi
}

print_summary() {
    local server_ip
    server_ip=$(hostname -I | awk '{print $1}' || echo "localhost")
    
    echo -e "${GREEN}
╔═══════════════════════════════════════════════════════════════╗
║                     🎉 Installation Complete! 🎉             ║
╚═══════════════════════════════════════════════════════════════╝

📍 Installation Details:
   Location: $INSTALL_DIR
   User: $HARBOR_USER
   Service: $SERVICE_NAME

🌐 Access URLs:
   Registry API: http://$server_ip:5000
   Registry UI:  http://$server_ip

📋 Management Commands:
   Status:  sudo systemctl status $SERVICE_NAME
   Start:   sudo systemctl start $SERVICE_NAME
   Stop:    sudo systemctl stop $SERVICE_NAME
   Restart: sudo systemctl restart $SERVICE_NAME
   
   Quick status: $INSTALL_DIR/status.sh
   View logs:    $INSTALL_DIR/logs.sh
   Backup data:  $INSTALL_DIR/backup.sh

🧪 Test Commands:
   # Test registry API
   curl http://$server_ip:5000/v2/
   
   # Test proxy cache
   docker pull $server_ip:5000/library/alpine:latest
   
   # Check cached images
   curl http://$server_ip:5000/v2/_catalog

📚 Documentation:
   Setup Guide: $INSTALL_DIR/SETUP-GUIDE.md (if available)
   Configuration: $INSTALL_DIR/.env

🔧 Next Steps:
   1. Configure authentication (optional)
   2. Set up SSL certificates (for production)
   3. Configure backup schedule
   4. Monitor resource usage

${NC}"
}

main() {
    print_header
    
    log_info "Starting Harbor Registry installation..."
    
    check_system
    install_docker
    create_user
    create_directories
    create_docker_compose
    create_env_file
    create_systemd_service
    create_management_scripts
    deploy_registry
    configure_firewall
    
    # Enable service
    systemctl enable "$SERVICE_NAME"
    
    print_summary
    
    log_success "Harbor Registry installation completed successfully!"
}

# Run main function
main "$@"
