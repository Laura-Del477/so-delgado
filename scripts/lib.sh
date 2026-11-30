# Funciones comunes. Se carga con: source "$(dirname "$0")/lib.sh"
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="$REPO/config"

# Usuario administrador: quien ejecuta el script con sudo
ADMIN="${SUDO_USER:-$(logname 2>/dev/null || echo root)}"

paso()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
ok()    { printf '\033[1;32m    ok:\033[0m %s\n' "$*"; }
aviso() { printf '\033[1;33m    aviso:\033[0m %s\n' "$*" >&2; }
error() { printf '\033[1;31m    error:\033[0m %s\n' "$*" >&2; exit 1; }

requiere_root() {
    [[ $EUID -eq 0 ]] || error "ejecute con sudo: sudo $0 $*"
}

# Instala un archivo del repositorio con dueño y permisos explícitos
instalar() { # instalar <origen> <destino> <modo> [dueño:grupo]
    local dueno="${4:-root:root}"
    install -D -m "$3" -o "${dueno%%:*}" -g "${dueno##*:}" "$1" "$2"
    ok "$2"
}
