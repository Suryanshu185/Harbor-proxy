# Harbor-Style Docker Registry with Proxy Cache

This project provides a **complete Harbor-style container registry** with proxy caching, web UI, and automatic setup. It combines installation and configuration into a single script that works on fresh Ubuntu/Debian systems or existing Docker environments.

---

## ✨ Features
- **Docker Registry v2** with proxy cache capability (automatically caches images from Docker Hub)
- **Clean Web UI** for browsing and managing cached images and repositories
- **PostgreSQL** and **Redis** for future extensions and performance
- **Automatic Docker daemon configuration** for insecure registry access
- **systemd service** integration for production use
- **Management scripts** for status, logs, and restarts
- **Firewall auto-configuration** (ports `80` and `5000`)
- **Dual-mode operation**: Full installation or bootstrap-only

---

## 🚀 Quick Start

### Single Command Setup

Run the unified setup script:

```bash
# Full installation (Ubuntu/Debian with sudo)
sudo ./harbor-setup.sh

# Or bootstrap only (if Docker already installed)
./harbor-setup.sh
```

**That's it!** The script will:
- Install Docker (if needed)
- Configure Docker daemon for HTTP registry access
- Set up the registry stack with UI
- Populate with sample cached images
- Start all services automatically

---

## 🌐 Access Points

After installation:
- **Registry UI**: `http://your-server-ip` (port 80)
- **Registry API**: `http://your-server-ip:5000`

---

## 🧪 Testing Proxy Cache

Pull images through your registry (they get cached automatically):

```bash
# Pull through proxy cache
docker pull your-server-ip:5000/library/alpine:latest
docker pull your-server-ip:5000/library/nginx:latest
docker pull your-server-ip:5000/library/redis:alpine

# Check cached images in API
curl http://your-server-ip:5000/v2/_catalog

# View in web UI
open http://your-server-ip
```

Images are automatically cached on first pull and served locally on subsequent requests.

---

## 📋 Management

### Status and Monitoring
```bash
# Quick status check
/opt/harbor-registry/status.sh

# View logs
/opt/harbor-registry/logs.sh

# Restart services
/opt/harbor-registry/restart.sh
```

### systemd Service
```bash
# Service management
sudo systemctl status harbor-registry
sudo systemctl start harbor-registry
sudo systemctl stop harbor-registry
sudo systemctl restart harbor-registry
```

### Manual Docker Compose
```bash
# In the installation directory
cd /opt/harbor-registry

# View running containers
docker compose ps

# View logs
docker compose logs -f

# Restart stack
docker compose restart
```

---

## 🔧 Configuration

### Environment Variables
Edit `/opt/harbor-registry/.env`:
```bash
# Basic settings
HARBOR_HTTP_PORT=80
POSTGRES_PASSWORD=root123
UPSTREAM_REGISTRY_URL=https://registry-1.docker.io

# Corporate proxy (optional)
CONFIGURE_PROXY=false
HTTP_PROXY_HOST=
HTTP_PROXY_PORT=8080
```

### Docker Daemon Configuration
The script automatically configures `/etc/docker/daemon.json` for insecure registry access:
```json
{
  "insecure-registries": [
    "localhost:5000",
    "127.0.0.1:5000",
    "your-server-ip:5000"
  ]
}
```

---

## 🏗 Architecture

<img width="3840" height="1332" alt="image" src="https://github.com/user-attachments/assets/a1f0a6b3-49da-43a2-9452-77dbd62dca22" />


```
┌─────────────────┐    ┌──────────────────┐    ┌─────────────────┐
│   Docker Client │────│  Harbor Registry │────│   Docker Hub    │
│                 │    │   (Proxy Cache)  │    │  (Upstream)     │
└─────────────────┘    └──────────────────┘    └─────────────────┘
                                │
                       ┌────────▼────────┐
                       │   Registry UI   │
                       │  (Port 80/443)  │
                       └─────────────────┘
```

**Components:**
- **Registry**: Docker Registry v2 with proxy cache
- **Web UI**: Clean interface for browsing cached images
- **Database**: PostgreSQL for future extensions  
- **Cache**: Redis for performance optimization

---

## 🔍 Troubleshooting

### Check Services
```bash
# All services status
/opt/harbor-registry/status.sh

# Individual container logs
docker compose -f /opt/harbor-registry/docker-compose.yaml logs registry
docker compose -f /opt/harbor-registry/docker-compose.yaml logs registry-ui
```

### Common Issues

**"HTTP response to HTTPS client" error:**
- The script automatically configures Docker daemon for HTTP access
- If you still see this error, restart Docker: `sudo systemctl restart docker`

**UI not showing images:**
- Pull some images through the proxy first: `docker pull your-ip:5000/library/alpine:latest`
- Check catalog API: `curl http://your-ip:5000/v2/_catalog`

**Permission issues:**
- Ensure you ran the script with `sudo` for full installation
- Check file ownership: `ls -la /opt/harbor-registry/`

---

## � File Structure

```
/opt/harbor-registry/
├── docker-compose.yaml    # Main service definitions
├── .env                   # Environment configuration
├── status.sh              # Status check script
├── logs.sh               # Log viewing script
└── restart.sh            # Restart script
```

---

## 🔒 Security Notes

- This setup uses **HTTP** for simplicity and development use
- For production, consider adding SSL/TLS certificates
- The registry allows deletion of images (configurable)
- Default PostgreSQL password should be changed for production use

---

## 🤝 Contributing

1. Fork the repository
2. Create your feature branch (`git checkout -b feature/amazing-feature`)
3. Commit your changes (`git commit -m 'Add amazing feature'`)
4. Push to the branch (`git push origin feature/amazing-feature`)
5. Open a Pull Request

---

## 📜 License

This project is open source and available under the [MIT License](LICENSE).

