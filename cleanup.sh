#!/bin/bash
# cleanup-harbor.sh
# Cleans up all containers, networks, and volumes for harbor-registry / harbor-proxy

echo "[INFO] Stopping and removing containers..."
docker ps -a -q --filter "name=harbor-" | xargs -r docker rm -f

echo "[INFO] Removing networks..."
docker network ls -q --filter "name=harbor" | xargs -r docker network rm

echo "[INFO] Removing volumes..."
docker volume ls -q --filter "name=harbor" | xargs -r docker volume rm

echo "[INFO] Cleanup done. You now have a clean slate!"

