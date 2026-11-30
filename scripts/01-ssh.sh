#!/usr/bin/env bash
# Paso 1: SSH solo con llaves.
# Antes (desde SU EQUIPO, no la VM):
#   ssh-copy-id -p 22 laura@10.10.10.2
#   cat config/ssh/ssh_config.equipo >> ~/.ssh/config
# Luego en la VM: sudo ./scripts/01-ssh.sh
source "$(dirname "$0")/lib.sh"
requiere_root

paso "Comprobando que $ADMIN ya entra con llave (si no, este script lo dejaría fuera)"
llaves="$(getent passwd "$ADMIN" | cut -d: -f6)/.ssh/authorized_keys"
[[ -s $llaves ]] || error "$llaves no existe o está vacío. Haga ssh-copy-id primero."
ok "$llaves tiene $(wc -l < "$llaves") llave(s)"

paso "Instalando OpenSSH y la configuración solo-llaves"
apt-get install -y openssh-server >/dev/null
instalar "$CONFIG/ssh/sshd_config.d/00-llaves.conf" /etc/ssh/sshd_config.d/00-llaves.conf 644

paso "Validando y reiniciando sshd (NO cierre esta sesión hasta probar 'ssh laura@10.10.10.2' en otra terminal)"
sshd -t && ok "sintaxis-ok"
systemctl restart ssh
sshd -T | grep -E '^(passwordauthentication|permitrootlogin|pubkeyauthentication) '
