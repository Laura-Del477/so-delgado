#!/usr/bin/env bash
# Respaldo de /srv/proyecto como instantaneas con enlaces duros (rsync --link-dest).
# -a conserva permisos, duenos y fechas; -A/-X conservan ACL y atributos extendidos;
# -H conserva enlaces duros.
# Lo instala 05-almacenamiento.sh en /usr/local/sbin y lo corre respaldo.timer.
set -euo pipefail
export LC_ALL=C
umask 077

ORIGEN=/srv/proyecto
DESTINO=/srv/respaldos
LV=/dev/datos/respaldos
METADATOS="$DESTINO/.respaldo-metadata"
ULTIMO="$DESTINO/ultimo"
CONSERVAR=24

fallar() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

for comando in blkid date findmnt flock ln mountpoint mktemp mv readlink rm rsync stat; do
    command -v "$comando" >/dev/null 2>&1 || fallar "no se encontro el comando requerido: $comando"
done

[[ $EUID -eq 0 ]] || fallar "ejecute el respaldo como root para conservar propietarios, ACL y atributos extendidos"
[[ -d "$ORIGEN" && ! -L "$ORIGEN" && -r "$ORIGEN" && -x "$ORIGEN" ]] \
    || fallar "el origen $ORIGEN no existe, no es un directorio real o no se puede leer"

validar_montaje() {
    local uuid_lv uuid_montado origen_montado dispositivo_lv dispositivo_montado sistema_archivos

    [[ -b "$LV" ]] || fallar "no existe el volumen logico esperado $LV"
    [[ -d "$DESTINO" && ! -L "$DESTINO" ]] || fallar "$DESTINO no existe o no es un directorio real"
    mountpoint -q -- "$DESTINO" || fallar "$DESTINO no esta montado"

    uuid_lv="$(blkid -s UUID -o value "$LV")" || fallar "no se pudo leer el UUID de $LV"
    [[ -n "$uuid_lv" ]] || fallar "$LV no tiene un UUID legible"

    uuid_montado="$(findmnt --noheadings --raw --mountpoint "$DESTINO" --output UUID)" \
        || fallar "no se pudo identificar el UUID montado en $DESTINO"
    [[ -n "$uuid_montado" && "$uuid_montado" == "$uuid_lv" ]] \
        || fallar "el UUID montado en $DESTINO no coincide con el UUID de $LV"

    origen_montado="$(findmnt --noheadings --raw --mountpoint "$DESTINO" --output SOURCE)" \
        || fallar "no se pudo identificar el dispositivo montado en $DESTINO"
    dispositivo_lv="$(readlink -e -- "$LV")" || fallar "no se pudo resolver el dispositivo $LV"
    dispositivo_montado="$(readlink -e -- "$origen_montado")" \
        || fallar "no se pudo resolver el dispositivo montado en $DESTINO"
    [[ "$dispositivo_montado" == "$dispositivo_lv" ]] \
        || fallar "$DESTINO no esta montado desde el volumen logico $LV"

    sistema_archivos="$(findmnt --noheadings --raw --mountpoint "$DESTINO" --output FSTYPE)" \
        || fallar "no se pudo identificar el sistema de archivos de $DESTINO"
    [[ "$sistema_archivos" == ext4 ]] || fallar "$DESTINO no esta montado con ext4"
}

# Esta comprobacion no crea ni monta nada. Se repite tras tomar el bloqueo.
validar_montaje

exec {lock_fd}>/run/lock/respaldo-proyecto.lock \
    || fallar "no se pudo abrir el archivo de bloqueo en /run/lock"
flock -n "$lock_fd" || fallar "ya hay otro respaldo en ejecucion"

validar_montaje

if [[ -e "$METADATOS" || -L "$METADATOS" ]]; then
    [[ -d "$METADATOS" && ! -L "$METADATOS" && -O "$METADATOS" ]] \
        || fallar "$METADATOS existe, pero no es un directorio seguro propiedad de root"
    modo_metadatos="$(stat -c '%a' -- "$METADATOS")" \
        || fallar "no se pudieron comprobar los permisos de $METADATOS"
    (( (8#$modo_metadatos & 18) == 0 )) \
        || fallar "$METADATOS no debe permitir escritura al grupo ni a otros"
else
    mkdir -m 700 -- "$METADATOS" || fallar "no se pudo crear $METADATOS"
fi

validas=()
for candidata in "$DESTINO"/proyecto-????????-??????; do
    [[ -e "$candidata" || -L "$candidata" ]] || continue
    nombre="${candidata##*/}"
    [[ "$nombre" =~ ^proyecto-[0-9]{8}-[0-9]{6}$ ]] || continue
    [[ -d "$candidata" && ! -L "$candidata" ]] || {
        printf 'AVISO: se conserva, pero no se considera valida: %s\n' "$candidata" >&2
        continue
    }

    marca="$METADATOS/$nombre.complete"
    [[ -f "$marca" && ! -L "$marca" && -O "$marca" ]] || continue
    lineas_marca=()
    mapfile -t lineas_marca < "$marca"
    if ((${#lineas_marca[@]} != 1)) || [[ "${lineas_marca[0]:-}" != "$nombre" ]]; then
        printf 'AVISO: marca de completitud invalida; se conserva %s sin usarla\n' "$candidata" >&2
        continue
    fi
    validas+=("$candidata")
done

validar_ultimo() {
    local destino_real candidata_real encontrada
    if [[ -e "$ULTIMO" || -L "$ULTIMO" ]]; then
        [[ -L "$ULTIMO" ]] || fallar "$ULTIMO existe y no es un enlace simbolico; no se modificara"
        destino_real="$(readlink -e -- "$ULTIMO")" \
            || fallar "$ULTIMO es un enlace roto o no se puede resolver; no se modificara"
        encontrada=0
        for candidata in "${validas[@]}"; do
            candidata_real="$(readlink -e -- "$candidata")" \
                || fallar "no se pudo resolver una instantanea validada: $candidata"
            if [[ "$destino_real" == "$candidata_real" ]]; then
                encontrada=1
                break
            fi
        done
        [[ $encontrada -eq 1 ]] \
            || fallar "$ULTIMO no apunta a una instantanea publicada y validada; no se modificara"
    fi
}

validar_ultimo

anterior=""
if ((${#validas[@]} > 0)); then
    indice_ultima=$((${#validas[@]} - 1))
    anterior="${validas[$indice_ultima]}"
fi

marca_tiempo="$(date +%Y%m%d-%H%M%S)" || fallar "no se pudo obtener la fecha"
nombre_nueva="proyecto-$marca_tiempo"
nueva="$DESTINO/$nombre_nueva"
marca_nueva="$METADATOS/$nombre_nueva.complete"

[[ ! -e "$nueva" && ! -L "$nueva" ]] || fallar "ya existe $nueva; no se sobrescribira"
[[ ! -e "$marca_nueva" && ! -L "$marca_nueva" ]] || fallar "ya existe la marca $marca_nueva; no se sobrescribira"
if [[ -n "$anterior" ]]; then
    nombre_anterior="${anterior##*/}"
    [[ "$nombre_nueva" > "$nombre_anterior" ]] \
        || fallar "la fecha de esta ejecucion no es posterior a la ultima instantanea validada"
fi

temporal="$(mktemp -d -- "$DESTINO/.proyecto-temporal.XXXXXXXX")" \
    || fallar "no se pudo crear un directorio temporal en $DESTINO"

argumentos_rsync=(-aAXH --delete)
if [[ -n "$anterior" ]]; then
    argumentos_rsync+=("--link-dest=$anterior")
fi
if ! rsync "${argumentos_rsync[@]}" "$ORIGEN/" "$temporal/"; then
    fallar "rsync fallo; el temporal se conserva para inspeccion manual: $temporal"
fi

[[ ! -e "$nueva" && ! -L "$nueva" ]] || fallar "aparecio $nueva durante la copia; el temporal se conserva: $temporal"
[[ ! -e "$marca_nueva" && ! -L "$marca_nueva" ]] \
    || fallar "aparecio la marca $marca_nueva durante la copia; el temporal se conserva: $temporal"
if ! mv -Tn -- "$temporal" "$nueva"; then
    fallar "no se pudo publicar $nueva; el temporal se conserva: $temporal"
fi
[[ ! -e "$temporal" && -d "$nueva" && ! -L "$nueva" ]] \
    || fallar "no se pudo confirmar la publicacion de $nueva; revise tambien $temporal"

marca_temporal="$(mktemp --tmpdir="$METADATOS" ".${nombre_nueva}.complete.temporal.XXXXXXXX")" \
    || fallar "la instantanea se publico, pero no se pudo crear su marca; no se actualizara ultimo ni se rotara"
printf '%s\n' "$nombre_nueva" > "$marca_temporal" \
    || fallar "no se pudo escribir la marca temporal; se conserva: $marca_temporal"
if ! mv -Tn -- "$marca_temporal" "$marca_nueva"; then
    fallar "no se pudo publicar la marca; se conserva la instantanea y el temporal: $marca_temporal"
fi
[[ ! -e "$marca_temporal" && -f "$marca_nueva" && ! -L "$marca_nueva" ]] \
    || fallar "no se pudo confirmar la marca de completitud; no se actualizara ultimo ni se rotara"
lineas_marca=()
mapfile -t lineas_marca < "$marca_nueva"
[[ ${#lineas_marca[@]} -eq 1 && "${lineas_marca[0]}" == "$nombre_nueva" ]] \
    || fallar "la marca de completitud publicada no es valida; no se actualizara ultimo ni se rotara"

validas+=("$nueva")
validar_ultimo

temporal_ultimo="$DESTINO/.ultimo-temporal.$$.$RANDOM"
[[ ! -e "$temporal_ultimo" && ! -L "$temporal_ultimo" ]] \
    || fallar "ya existe el enlace temporal $temporal_ultimo; no se modificara"
ln -s -- "$nombre_nueva" "$temporal_ultimo" \
    || fallar "no se pudo crear el enlace temporal $temporal_ultimo"

if [[ -e "$ULTIMO" || -L "$ULTIMO" ]]; then
    validar_ultimo
    if ! mv -Tf -- "$temporal_ultimo" "$ULTIMO"; then
        fallar "no se pudo actualizar $ULTIMO; se conserva el enlace temporal $temporal_ultimo y no se rotara"
    fi
else
    if ! mv -Tn -- "$temporal_ultimo" "$ULTIMO"; then
        fallar "no se pudo crear $ULTIMO; se conserva el enlace temporal $temporal_ultimo y no se rotara"
    fi
fi

[[ ! -e "$temporal_ultimo" && -L "$ULTIMO" ]] \
    || fallar "no se pudo confirmar la actualizacion de $ULTIMO; no se rotara"
destino_ultimo="$(readlink -e -- "$ULTIMO")" \
    || fallar "$ULTIMO no se puede resolver tras la actualizacion; no se rotara"
[[ "$destino_ultimo" == "$nueva" ]] \
    || fallar "$ULTIMO no apunta a la nueva instantanea; no se rotara"

exceso=$((${#validas[@]} - CONSERVAR))
if ((exceso > 0)); then
    for ((i = 0; i < exceso; i++)); do
        antigua="${validas[$i]}"
        nombre_antiguo="${antigua##*/}"
        marca_antigua="$METADATOS/$nombre_antiguo.complete"

        [[ "$antigua" == "$DESTINO/$nombre_antiguo" \
            && "$nombre_antiguo" =~ ^proyecto-[0-9]{8}-[0-9]{6}$ \
            && -d "$antigua" && ! -L "$antigua" ]] \
            || fallar "se detiene la rotacion: $antigua ya no es una instantanea valida"
        [[ -f "$marca_antigua" && ! -L "$marca_antigua" && -O "$marca_antigua" ]] \
            || fallar "se detiene la rotacion: falta la marca valida de $antigua"
        lineas_marca=()
        mapfile -t lineas_marca < "$marca_antigua"
        [[ ${#lineas_marca[@]} -eq 1 && "${lineas_marca[0]}" == "$nombre_antiguo" ]] \
            || fallar "se detiene la rotacion: la marca de $antigua no coincide"
        destino_ultimo="$(readlink -e -- "$ULTIMO")" \
            || fallar "se detiene la rotacion: no se pudo resolver $ULTIMO"
        [[ "$destino_ultimo" == "$nueva" && "$antigua" != "$destino_ultimo" ]] \
            || fallar "se detiene la rotacion: $ULTIMO ya no apunta a la nueva instantanea"

        rm -f -- "$marca_antigua" \
            || fallar "no se pudo retirar la marca de $antigua; no se borrara la instantanea"
        rm -rf --one-file-system -- "$antigua" \
            || fallar "no se pudo retirar completamente $antigua; revise manualmente el directorio restante"
    done
fi

printf 'respaldo creado: %s\n' "$nueva"
