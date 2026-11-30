#!/usr/bin/env bash
# Paso 6: Docker (paquete de Ubuntu) y el contenedor estado-c.
# No agrego mi usuario al grupo docker: pertenecer a ese grupo equivale a ser root
# (docker run -v /:/host ...). Se usa siempre "sudo docker".
source "$(dirname "$0")/lib.sh"
requiere_root

paso "Instalando Docker"
apt-get install -y docker.io curl >/dev/null
systemctl enable --now docker
docker --version

bash "$REPO/scripts/contenedor.sh"
