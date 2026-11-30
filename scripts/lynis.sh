#!/usr/bin/env bash
# Mide con Lynis y guarda el índice, advertencias y sugerencias.
# Uso: sudo ./scripts/lynis.sh linea-base   (ANTES de cualquier hardening)
#      sudo ./scripts/lynis.sh final        (después de 07-hardening.sh)
# Luego, desde su equipo: scp laura@10.10.10.2:lynis-<tipo>.txt docs/
source "$(dirname "$0")/lib.sh"
requiere_root
TIPO="${1:?uso: $0 linea-base|final}"
SALIDA="$(getent passwd "$ADMIN" | cut -d: -f6)/lynis-$TIPO.txt"

command -v lynis >/dev/null || apt-get install -y lynis >/dev/null
lynis audit system --quick >/dev/null
grep -E '^(hardening_index|warning\[\]|suggestion\[\])' /var/log/lynis-report.dat > "$SALIDA"
chown "$ADMIN:" "$SALIDA"
ok "$SALIDA"
grep -H hardening_index "$(dirname "$SALIDA")"/lynis-*.txt
