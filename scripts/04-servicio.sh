#!/usr/bin/env bash
# Paso 4: servicio "estado" (unidad + drop-in), firewall ufw y actualizaciones automáticas.
source "$(dirname "$0")/lib.sh"
requiere_root

paso "Servicio estado"
apt-get install -y python3 >/dev/null
instalar "$REPO/app/estado.py" /usr/local/lib/estado/estado.py 755
instalar "$CONFIG/systemd/estado.service" /etc/systemd/system/estado.service 644
instalar "$CONFIG/systemd/estado.service.d/limites.conf" /etc/systemd/system/estado.service.d/limites.conf 644
systemctl daemon-reload
systemctl enable --now estado
systemctl restart estado
sleep 1
systemctl is-active estado
systemd-analyze security estado --no-pager | tail -1

paso "Firewall: solo SSH y la página de estado"
apt-get install -y ufw >/dev/null
ufw default deny incoming
ufw default allow outgoing
ufw allow OpenSSH          # primero SSH, para no quedar fuera
ufw allow 8080/tcp
ufw --force enable
ufw status verbose

paso "Actualizaciones de seguridad automáticas"
apt-get install -y unattended-upgrades >/dev/null
instalar "$CONFIG/apt/20auto-upgrades" /etc/apt/apt.conf.d/20auto-upgrades 644
