#!/usr/bin/env bash
# Paso 3: límite de procesos por usuario/grupo.
# Comprobar: sudo -iu beto bash -c 'ulimit -u'   -> 80 (soft)
source "$(dirname "$0")/lib.sh"
requiere_root

paso "Límite de procesos (nproc)"
instalar "$CONFIG/limits.d/90-equipo.conf" /etc/security/limits.d/90-equipo.conf 644
grep -q pam_limits.so /etc/pam.d/common-session || error "pam_limits no está en common-session"
ok "pam_limits activo; beto: $(sudo -iu beto bash -c 'ulimit -u')"
