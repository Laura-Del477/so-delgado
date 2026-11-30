#!/usr/bin/env bash
# Paso 7: hardening según sugerencias de Lynis.
# Antes: instantánea "antes-hardening" en VirtualBox y sudo ./scripts/lynis.sh linea-base
# NO cierre la sesión SSH actual hasta probar "ssh laura@10.10.10.2" desde otra terminal.
source "$(dirname "$0")/lib.sh"
requiere_root

paso "Cambio 1 - DEB-0280: /tmp privado por sesión"
apt-get install -y libpam-tmpdir >/dev/null && ok libpam-tmpdir

paso "Cambio 2 - PKGS-7394: apt-show-versions"
apt-get install -y apt-show-versions >/dev/null && ok apt-show-versions

paso "Cambio 3 - SSH-7408: opciones de SSH"
instalar "$CONFIG/ssh/sshd_config.d/10-endurecimiento.conf" /etc/ssh/sshd_config.d/10-endurecimiento.conf 644
sshd -t && echo sintaxis-ok
systemctl restart ssh

paso "Cambio 4 - KRNL-6000: parámetros del kernel"
instalar "$CONFIG/sysctl.d/90-endurecimiento.conf" /etc/sysctl.d/90-endurecimiento.conf 644
sysctl --system >/dev/null
sysctl kernel.kptr_restrict kernel.dmesg_restrict fs.suid_dumpable

paso "Comprobando que nada se rompió"
systemctl is-active estado ssh docker
curl -s -o /dev/null -w 'estado %{http_code}\n' http://127.0.0.1:8080/
curl -s -o /dev/null -w 'estado-c %{http_code}\n' http://127.0.0.1:8081/
