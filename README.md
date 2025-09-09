# Harbor-Like Lightweight Container Registry

This project provides a **lightweight Harbor-like container registry** with proxy caching, a web UI, and simple management.  
It installs everything automatically on **Ubuntu/Debian**, including Docker, configuration, and systemd integration.

---

## ✨ Features
- **Docker Registry v2** with proxy cache (pull images via local mirror of Docker Hub or custom upstream registry).
- **Web UI** ([joxit/docker-registry-ui](https://github.com/Joxit/docker-registry-ui)) for browsing repositories and tags.
- **PostgreSQL** (for future extension) and **Redis** (cache layer).
- **systemd service** for easy management (`harbor-registry`).
- **Helper scripts**: `status.sh`, `logs.sh`, `backup.sh`.
- **Firewall auto-configuration** (ports `80` and `5000`).

---

## 🚀 Installation

Run the installer script as root:

```bash
# Full system installation (new server)
sudo ./install.sh
# Quick deployment (if Docker already installed)
sudo ./bootstrap.sh
```
