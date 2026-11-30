#!/usr/bin/env bash
# Crea estado-c con el mínimo privilegio posible. Nunca elimina ni reemplaza
# automáticamente un contenedor o contenido web que ya exista.
# Uso: sudo ./scripts/contenedor.sh
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
IMAGEN=python:3.12-alpine
WEB=/srv/estado-c/web
ORIGEN="$REPO/config/contenedor/index.html"

fallar() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

if ! command -v docker >/dev/null 2>&1; then
    fallar "Docker no está instalado o el comando docker no está en PATH."
fi
if ! command -v systemctl >/dev/null 2>&1; then
    fallar "No se encontró systemctl para comprobar el servicio Docker."
fi
if ! systemctl is-active --quiet docker; then
    fallar "El servicio Docker no está activo. No se modificó ningún recurso."
fi
if ! docker info >/dev/null 2>&1; then
    fallar "No se puede acceder al daemon de Docker. No se modificó ningún recurso."
fi

# Inspeccionar antes de preparar archivos o descargar imágenes.
if docker container inspect estado-c >/dev/null 2>&1; then
    fallar "Ya existe un contenedor llamado estado-c; no se realizará ninguna modificación."
fi

if ! command -v curl >/dev/null 2>&1; then
    fallar "curl no está instalado; se necesita para comprobar la página al final."
fi
if [[ ! -f "$ORIGEN" || ! -r "$ORIGEN" ]]; then
    fallar "No se encuentra o no se puede leer el HTML de origen: $ORIGEN"
fi

if [[ -L /srv/estado-c || -L "$WEB" ]]; then
    fallar "La ruta del directorio web contiene un enlace simbólico; no se modificará."
fi
if [[ -e /srv/estado-c && ! -d /srv/estado-c ]]; then
    fallar "/srv/estado-c existe y no es un directorio."
fi
if [[ -e "$WEB" && ! -d "$WEB" ]]; then
    fallar "$WEB existe y no es un directorio."
fi

if [[ -d "$WEB" ]]; then
    modo_web="$(stat -c '%a' -- "$WEB")" \
        || fallar "No se pudieron comprobar los permisos de $WEB."
    case "${modo_web: -1}" in
        1|3|5|7) ;;
        *) fallar "$WEB no permite acceso de búsqueda al usuario del contenedor (65534)." ;;
    esac

    shopt -s nullglob dotglob
    entradas=("$WEB"/*)
    shopt -u nullglob dotglob
    extras=()
    for entrada in "${entradas[@]}"; do
        [[ "${entrada##*/}" == index.html ]] || extras+=("$entrada")
    done
    if ((${#extras[@]})); then
        printf 'Contenido existente que no se modificará:\n' >&2
        printf '  %s\n' "${extras[@]}" >&2
        fallar "$WEB contiene otros elementos; no se montarán ni expondrán."
    fi

    if [[ -L "$WEB/index.html" ]]; then
        fallar "$WEB/index.html es un enlace simbólico; no se modificará."
    fi
    if [[ -e "$WEB/index.html" ]]; then
        if [[ ! -f "$WEB/index.html" ]] || ! cmp -s "$ORIGEN" "$WEB/index.html"; then
            fallar "$WEB/index.html ya existe y no coincide con el HTML del proyecto; no se sobrescribirá."
        fi
        modo_html="$(stat -c '%a' -- "$WEB/index.html")" \
            || fallar "No se pudieron comprobar los permisos de $WEB/index.html."
        case "${modo_html: -1}" in
            4|5|6|7) ;;
            *) fallar "$WEB/index.html no permite lectura al usuario del contenedor (65534)." ;;
        esac
    fi
fi

if ! docker image inspect "$IMAGEN" >/dev/null 2>&1; then
    printf 'La imagen %s no está disponible localmente; se descargará.\n' "$IMAGEN"
    if ! docker pull -q "$IMAGEN"; then
        fallar "No se pudo descargar la imagen $IMAGEN."
    fi
fi

# No se reemplaza index.html: solo se crea cuando aún no existe.
if [[ ! -d "$WEB" ]]; then
    if ! install -d -m 755 -- "$WEB"; then
        fallar "No se pudo crear el directorio web $WEB."
    fi
fi
if [[ ! -e "$WEB/index.html" ]]; then
    if ! install -m 644 -- "$ORIGEN" "$WEB/index.html"; then
        fallar "No se pudo instalar el HTML en $WEB/index.html."
    fi
fi

# --user 65534:65534    corre como nobody, no como root
# --cap-drop ALL        sin ninguna capability de Linux
# no-new-privileges     un SUID dentro de la imagen no puede subir privilegios
# --read-only           sistema de archivos del contenedor de solo lectura (+ /tmp en RAM)
# --memory/--pids/--cpus límites con cgroups: 128 MiB sin swap extra, 64 procesos, media CPU
# -p 127.0.0.1:8081     publicado solo en la interfaz local, no hacia la red
if ! docker run -d --name estado-c \
    --user 65534:65534 \
    --cap-drop ALL \
    --security-opt no-new-privileges:true \
    --read-only \
    --tmpfs /tmp:rw,noexec,nosuid,size=16m \
    --memory 128m --memory-swap 128m \
    --pids-limit 64 \
    --cpus 0.5 \
    -e PYTHONDONTWRITEBYTECODE=1 \
    -v "$WEB:/web:ro" \
    -p 127.0.0.1:8081:8080 \
    --restart unless-stopped \
    "$IMAGEN" python -m http.server 8080 --directory /web; then
    fallar "Docker no pudo crear estado-c. No se eliminaron ni limpiaron recursos."
fi

sleep 2

if ! estado="$(docker inspect --format '{{.State.Running}}' estado-c)" || [[ "$estado" != true ]]; then
    fallar "estado-c no está funcionando. Se dejó intacto para poder inspeccionarlo."
fi
if ! docker exec estado-c id; then
    fallar "No se pudo comprobar el usuario del contenedor."
fi
if ! docker stats --no-stream estado-c; then
    fallar "No se pudieron obtener las estadísticas de estado-c."
fi
if ! pagina="$(curl --fail --silent --show-error --max-time 10 http://127.0.0.1:8081/)"; then
    fallar "La página no respondió correctamente en http://127.0.0.1:8081/."
fi
printf '%s\n' "$pagina" | head -n 3
