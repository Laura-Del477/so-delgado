#!/usr/bin/env bash
# Restaura un archivo o carpeta de /srv/proyecto desde una instantanea.
# -a conserva permisos, propietario, grupo y fechas; -A/-X conservan ACL y
# atributos extendidos; -H conserva enlaces duros.
# Uso:  sudo restaurar.sh docs/LEAME.txt                  (desde ultimo)
#       sudo restaurar.sh docs/LEAME.txt proyecto-20261125-1400
#       sudo restaurar.sh -l docs/LEAME.txt               (lista instantaneas)
set -euo pipefail
export LC_ALL=C

DESTINO=/srv/respaldos
PROYECTO=/srv/proyecto
METADATOS="$DESTINO/.respaldo-metadata"
ULTIMO="$DESTINO/ultimo"
PATRON_INSTANTANEA='^proyecto-[0-9]{8}-([0-9]{4}|[0-9]{6})$'

fallar() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

for comando in ls mkdir readlink realpath rsync stat; do
    command -v "$comando" >/dev/null 2>&1 || fallar "no se encontro el comando requerido: $comando"
done

[[ $EUID -eq 0 ]] || fallar "ejecute el restaurador como root para conservar propietario, grupo, ACL y atributos extendidos"
[[ $# -ge 1 && $# -le 2 ]] || fallar "uso: $0 [-l] <ruta dentro de /srv/proyecto> [instantanea]"

validar_ruta() {
    local ruta="$1"
    local componente
    local -a componentes
    local tiene_componente=0

    [[ -n "$ruta" ]] || fallar "ruta vacia"
    [[ "$ruta" != /* ]] || fallar "use una ruta relativa"
    [[ "/$ruta/" != *"/../"* ]] || fallar "no se permiten componentes .."

    IFS='/' read -r -a componentes <<< "$ruta"
    for componente in "${componentes[@]}"; do
        if [[ -n "$componente" && "$componente" != "." ]]; then
            tiene_componente=1
        fi
    done
    [[ $tiene_componente -eq 1 ]] || fallar "indique un archivo o carpeta dentro de /srv/proyecto"
}

dentro_de() {
    [[ "$2" == "/" || "$1" == "$2" || "$1" == "$2/"* ]]
}

validar_nombre_instantanea() {
    [[ "$1" =~ $PATRON_INSTANTANEA ]]
}

marca_valida() {
    local nombre="$1"
    local marca="$METADATOS/$nombre.complete"
    local modo_metadatos
    local -a lineas

    [[ -d "$METADATOS" && ! -L "$METADATOS" && -O "$METADATOS" ]] || return 1
    modo_metadatos="$(stat -c '%a' -- "$METADATOS")" || return 1
    [[ "$modo_metadatos" =~ ^[0-7]+$ ]] || return 1
    (( (8#$modo_metadatos & 18) == 0 )) || return 1
    [[ -f "$marca" && ! -L "$marca" && -O "$marca" ]] || return 1

    lineas=()
    mapfile -t lineas < "$marca" || return 1
    ((${#lineas[@]} == 1)) && [[ "${lineas[0]}" == "$nombre" ]]
}

estado_marca() {
    local nombre="$1"
    local marca="$METADATOS/$nombre.complete"

    if [[ ! -e "$marca" && ! -L "$marca" ]]; then
        printf 'antigua, sin marca'
    elif marca_valida "$nombre"; then
        printf 'completa, marca valida'
    else
        printf 'marca invalida; no restaurable'
    fi
}

validar_instantanea_directa() {
    local ruta="$1"
    local nombre="${ruta##*/}"
    local real

    validar_nombre_instantanea "$nombre" || fallar "nombre de instantanea invalido: $nombre"
    [[ "$ruta" == "$DESTINO/$nombre" ]] || fallar "la instantanea debe ser una entrada directa de $DESTINO"
    [[ -d "$ruta" && ! -L "$ruta" ]] || fallar "$ruta no es un directorio de instantanea real"
    real="$(realpath -e -- "$ruta")" || fallar "no se pudo resolver $ruta"
    [[ "$real" == "$DESTINO_REAL/$nombre" ]] \
        || fallar "$ruta no resuelve a una instantanea directa dentro de $DESTINO"
}

DESTINO_REAL="$(realpath -e -- "$DESTINO")" || fallar "$DESTINO no existe o no se puede resolver"
[[ -d "$DESTINO_REAL" ]] || fallar "$DESTINO no es un directorio"

if [[ ${1:-} == -l ]]; then
    [[ $# -eq 2 ]] || fallar "uso: $0 -l <ruta dentro de /srv/proyecto>"
    RUTA="$2"
    validar_ruta "$RUTA"
    encontrado=0
    shopt -s nullglob

    for FOTO in "$DESTINO"/proyecto-*; do
        nombre="${FOTO##*/}"
        validar_nombre_instantanea "$nombre" || continue
        if [[ ! -d "$FOTO" || -L "$FOTO" ]]; then
            printf 'AVISO: se omite una entrada que no es un directorio real: %s\n' "$FOTO" >&2
            continue
        fi
        FOTO_REAL="$(realpath -e -- "$FOTO")" || {
            printf 'AVISO: no se puede resolver %s; se omite\n' "$FOTO" >&2
            continue
        }
        [[ "$FOTO_REAL" == "$DESTINO_REAL/$nombre" ]] || {
            printf 'AVISO: %s no es una instantanea directa; se omite\n' "$FOTO" >&2
            continue
        }

        estado="$(estado_marca "$nombre")"
        if [[ "$estado" == 'marca invalida; no restaurable' ]]; then
            printf '[%s] %s\n' "$estado" "$nombre"
            continue
        fi

        ORIGEN="$FOTO/$RUTA"
        [[ -e "$ORIGEN" || -L "$ORIGEN" ]] || continue
        ORIGEN_REAL="$(realpath -e -- "$ORIGEN")" || {
            printf 'AVISO: no se puede resolver %s dentro de la instantanea; se omite\n' "$ORIGEN" >&2
            continue
        }
        dentro_de "$ORIGEN_REAL" "$FOTO_REAL" || {
            printf 'AVISO: %s resuelve fuera de la instantanea; se omite\n' "$ORIGEN" >&2
            continue
        }

        printf '[%s] ' "$estado"
        ls -ld --time-style=+%F_%T -- "$ORIGEN"
        encontrado=1
    done

    [[ $encontrado -eq 1 ]] || fallar "no se encontro $RUTA en instantaneas restaurables"
    exit 0
fi

RUTA="${1:-}"
validar_ruta "$RUTA"
validar_nombre_instantanea "${2:-ultimo}" || [[ ${2:-ultimo} == ultimo ]] \
    || fallar "instantanea invalida: ${2:-ultimo}"

PROYECTO_REAL="$(realpath -e -- "$PROYECTO")" || fallar "$PROYECTO no existe o no se puede resolver"
[[ -d "$PROYECTO_REAL" ]] || fallar "$PROYECTO no es un directorio"

if [[ ${2:-ultimo} == ultimo ]]; then
    [[ -L "$ULTIMO" ]] || fallar "$ULTIMO no existe o no es un enlace simbolico"
    FOTO_REAL="$(realpath -e -- "$ULTIMO")" || fallar "$ULTIMO esta roto o no se puede resolver"
    nombre="${FOTO_REAL##*/}"
    validar_nombre_instantanea "$nombre" || fallar "$ULTIMO no apunta a una instantanea con nombre valido"
    FOTO="$DESTINO/$nombre"
    validar_instantanea_directa "$FOTO"
    [[ "$FOTO_REAL" == "$DESTINO_REAL/$nombre" ]] || fallar "$ULTIMO no apunta directamente a una instantanea de $DESTINO"
    marca_valida "$nombre" || fallar "$ULTIMO no apunta a una instantanea con marca de completitud valida"
else
    nombre="${2}"
    validar_nombre_instantanea "$nombre" || fallar "nombre de instantanea invalido: $nombre"
    FOTO="$DESTINO/$nombre"
    validar_instantanea_directa "$FOTO"
    if [[ -e "$METADATOS/$nombre.complete" || -L "$METADATOS/$nombre.complete" ]]; then
        marca_valida "$nombre" || fallar "la marca de $nombre existe, pero no es valida"
    fi
fi

RUTA="${RUTA%/}"
ORIGEN="$FOTO/$RUTA"
[[ -e "$ORIGEN" || -L "$ORIGEN" ]] || fallar "no existe $RUTA en la instantanea $nombre"
ORIGEN_REAL="$(realpath -e -- "$ORIGEN")" || fallar "no se puede resolver $ORIGEN"
FOTO_REAL="$(realpath -e -- "$FOTO")" || fallar "no se puede resolver la instantanea $FOTO"
dentro_de "$ORIGEN_REAL" "$FOTO_REAL" || fallar "$ORIGEN resuelve fuera de la instantanea"

DIRECTORIO_DESTINO="$(realpath -m -- "$PROYECTO_REAL/$(dirname -- "$RUTA")")" \
    || fallar "no se pudo resolver el directorio de destino"
dentro_de "$DIRECTORIO_DESTINO" "$PROYECTO_REAL" \
    || fallar "el directorio destino queda fuera de $PROYECTO"

mkdir -p -- "$DIRECTORIO_DESTINO" || fallar "no se pudo preparar el directorio destino"
DIRECTORIO_DESTINO="$(realpath -e -- "$DIRECTORIO_DESTINO")" \
    || fallar "no se pudo resolver el directorio destino preparado"
dentro_de "$DIRECTORIO_DESTINO" "$PROYECTO_REAL" \
    || fallar "el directorio destino queda fuera de $PROYECTO"

DESTINO_ARCHIVO="$DIRECTORIO_DESTINO/$(basename -- "$RUTA")"
DESTINO_ARCHIVO_REAL="$(realpath -m -- "$DESTINO_ARCHIVO")" \
    || fallar "no se pudo resolver el destino final"
dentro_de "$DESTINO_ARCHIVO_REAL" "$PROYECTO_REAL" \
    || fallar "el destino final queda fuera de $PROYECTO"
[[ ! -e "$DESTINO_ARCHIVO" && ! -L "$DESTINO_ARCHIVO" ]] \
    || fallar "$DESTINO_ARCHIVO ya existe; no se sobrescribira"

if [[ -d "$ORIGEN" && ! -L "$ORIGEN" ]]; then
    if ! rsync -aAXH -- "$ORIGEN/" "$DESTINO_ARCHIVO/"; then
        fallar "fallo la restauracion de $RUTA; puede haber quedado una restauracion parcial en $DESTINO_ARCHIVO"
    fi
else
    if ! rsync -aAXH -- "$ORIGEN" "$DIRECTORIO_DESTINO/"; then
        fallar "fallo la restauracion de $RUTA; puede haber quedado una restauracion parcial en $DESTINO_ARCHIVO"
    fi
fi

printf 'restaurado /srv/proyecto/%s desde %s (%s)\n' "$RUTA" "$nombre" "$(readlink -f -- "$FOTO")"
