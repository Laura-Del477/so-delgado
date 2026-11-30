#!/usr/bin/env bash
# Paso 5: disco dedicado -> LVM (VG "datos", LV "respaldos") en /srv/respaldos.
# Solo crea LVM y ext4 en un disco dedicado, con identidad confirmada y sin uso
# detectable. La ausencia de firmas no demuestra que el disco no tenga datos.
# Los estados parciales se conservan para inspeccion manual.
source "$(dirname "$0")/lib.sh"
requiere_root
[[ $# -eq 1 ]] || error "uso: sudo $0 /dev/disk/by-id/DISCO"

DISCO_ENTRADA="$1"
DISCO=""
VG=datos
LV_NOMBRE=respaldos
LV="/dev/$VG/$LV_NOMBRE"
PUNTO="/srv/respaldos"
FSTAB=/etc/fstab
LOCK_DIR=/run/lock/so-delgado
LOCK_FILE="$LOCK_DIR/05-almacenamiento.lock"
FSTAB_LOCK_FILE="$LOCK_DIR/fstab.lock"
NUEVO_LV=0
FSTAB_ENTRY_PRESENT=0
DISCO_CONFIRMADO=0
DISCO_SERIAL=""
DISCO_WWN=""
DISCO_TAMANO_BYTES=""
IDENTIDAD_DISCO=""
FRASE_CONFIRMACION=""
FSTAB_HASH_INICIAL=""
FSTAB_META_INICIAL=""
temporal_fstab=""

trim() {
    local valor="$1"
    valor="${valor#"${valor%%[![:space:]]*}"}"
    valor="${valor%"${valor##*[![:space:]]}"}"
    printf '%s' "$valor"
}

verificar_identidad_disco() {
    local ruta_actual serial_actual wwn_actual tamano_actual tipo_actual coincidencias
    [[ -L "$DISCO_ENTRADA" ]] || error "la ruta estable del disco dejo de existir; se detiene"
    ruta_actual="$(readlink -e -- "$DISCO_ENTRADA")" \
        || error "no se pudo volver a resolver la ruta estable del disco"
    [[ "$ruta_actual" == "$DISCO" ]] || error "la ruta estable ahora apunta a otro dispositivo"
    tipo_actual="$(lsblk --nodeps --noheadings --raw --output TYPE -- "$DISCO")" \
        || error "no se pudo volver a consultar el tipo del disco"
    serial_actual="$(lsblk --nodeps --noheadings --raw --output SERIAL -- "$DISCO")" \
        || error "no se pudo volver a consultar el serial del disco"
    wwn_actual="$(lsblk --nodeps --noheadings --raw --output WWN -- "$DISCO")" \
        || error "no se pudo volver a consultar el WWN del disco"
    tamano_actual="$(lsblk --bytes --nodeps --noheadings --raw --output SIZE -- "$DISCO")" \
        || error "no se pudo volver a consultar el tamano del disco"
    serial_actual="$(trim "$serial_actual")"
    wwn_actual="$(trim "$wwn_actual")"
    tamano_actual="$(trim "$tamano_actual")"
    [[ "$tipo_actual" == disk && "$serial_actual" == "$DISCO_SERIAL" \
        && "$wwn_actual" == "$DISCO_WWN" && "$tamano_actual" == "$DISCO_TAMANO_BYTES" ]] \
        || error "la identidad del disco cambio desde la confirmacion; no se continuara"
    if [[ -n "$DISCO_SERIAL" ]]; then
        coincidencias="$(contar_identidad_disco SERIAL "$DISCO_SERIAL")" \
            || error "no se pudo volver a validar la unicidad del serial"
        [[ "$coincidencias" == 1 ]] || error "el serial del disco ya no es unico; se detiene"
    fi
    if [[ -n "$DISCO_WWN" ]]; then
        coincidencias="$(contar_identidad_disco WWN "$DISCO_WWN")" \
            || error "no se pudo volver a validar la unicidad del WWN"
        [[ "$coincidencias" == 1 ]] || error "el WWN del disco ya no es unico; se detiene"
    fi
}

contar_identidad_disco() {
    local campo="$1" valor="$2"
    local discos nombre tipo observado cuenta=0 linea_disco
    discos="$(lsblk --nodeps --noheadings --paths --raw --output NAME,TYPE)" || return 1
    while IFS= read -r linea_disco; do
        [[ -n "$linea_disco" ]] || continue
        read -r nombre tipo <<< "$linea_disco"
        [[ "$tipo" == disk ]] || continue
        case "$campo" in
            SERIAL)
                observado="$(lsblk --nodeps --noheadings --raw --output SERIAL -- "$nombre")" || return 1
                ;;
            WWN)
                observado="$(lsblk --nodeps --noheadings --raw --output WWN -- "$nombre")" || return 1
                ;;
            *)
                return 1
                ;;
        esac
        observado="$(trim "$observado")"
        [[ -n "$observado" && "$observado" != "-" ]] || continue
        if [[ "$observado" == "$valor" ]]; then
            cuenta=$((cuenta + 1))
        fi
    done <<< "$discos"
    printf '%s' "$cuenta"
}

hash_archivo() {
    local resultado
    resultado="$(sha256sum -- "$1")" || return 1
    printf '%s' "${resultado%% *}"
    return 0
}

metadatos_fstab() {
    stat -c '%u:%g:%a:%i:%s:%y:%z' -- "$FSTAB"
}

verificar_fstab_sin_cambios() {
    local hash_actual metadatos_actual
    [[ -f "$FSTAB" && ! -L "$FSTAB" ]] \
        || error "$FSTAB dejo de ser un archivo regular; no se reemplazara"
    hash_actual="$(hash_archivo "$FSTAB")" || error "no se pudo volver a calcular la huella de $FSTAB"
    metadatos_actual="$(metadatos_fstab)" || error "no se pudieron volver a comprobar los metadatos de $FSTAB"
    [[ "$hash_actual" == "$FSTAB_HASH_INICIAL" \
        && "$metadatos_actual" == "$FSTAB_META_INICIAL" ]] \
        || error "$FSTAB cambio durante la ejecucion; no se sobrescribiran cambios concurrentes"
}

verificar_vg_ausente() {
    local salida nombre
    salida="$(vgs --noheadings --options vg_name)" \
        || error "no se pudieron volver a consultar los grupos LVM"
    while IFS= read -r nombre; do
        [[ "$(trim "$nombre")" != "$VG" ]] \
            || error "el VG $VG aparecio durante la ejecucion; no se creara ni modificara"
    done <<< "$salida"
    return 0
}

limpiar_temporal_fstab() {
    local estado=$?
    trap - EXIT
    if [[ -n "$temporal_fstab" && "$temporal_fstab" == /etc/.fstab-respaldos.* \
        && -f "$temporal_fstab" && ! -L "$temporal_fstab" ]]; then
        rm -f -- "$temporal_fstab" || aviso "no se pudo retirar el candidato temporal $temporal_fstab"
    fi
    return "$estado"
}

for comando in apt-get blkid chmod cmp cp date find findmnt findfs grep install \
    flock lsblk mkdir mktemp mount mountpoint mv readlink rm sha256sum stat \
    swapon systemctl wipefs; do
    command -v "$comando" >/dev/null 2>&1 || error "falta el comando requerido: $comando"
done

[[ -d /run/lock && ! -L /run/lock ]] || error "/run/lock no es un directorio seguro para el bloqueo"
umask 077
if [[ -e "$LOCK_DIR" || -L "$LOCK_DIR" ]]; then
    [[ -d "$LOCK_DIR" && ! -L "$LOCK_DIR" ]] \
        || error "$LOCK_DIR existe y no es un directorio real"
else
    mkdir -m 700 -- "$LOCK_DIR" 2>/dev/null || {
        [[ -d "$LOCK_DIR" && ! -L "$LOCK_DIR" ]] \
            || error "no se pudo crear un directorio privado para el bloqueo"
    }
fi
permisos_dir_bloqueo="$(stat -c '%u:%g:%a' -- "$LOCK_DIR")" \
    || error "no se pudieron comprobar propietario y permisos de $LOCK_DIR"
[[ "$permisos_dir_bloqueo" == "0:0:700" ]] \
    || error "$LOCK_DIR debe pertenecer a root:root y tener permisos 700"

if [[ -e "$LOCK_FILE" || -L "$LOCK_FILE" ]]; then
    [[ -f "$LOCK_FILE" && ! -L "$LOCK_FILE" ]] \
        || error "$LOCK_FILE existe y no es un archivo regular"
else
    (umask 077; set -o noclobber; : > "$LOCK_FILE") 2>/dev/null || {
        [[ -f "$LOCK_FILE" && ! -L "$LOCK_FILE" ]] \
            || error "no se pudo crear de forma segura el archivo de bloqueo"
    }
fi
propiedad_bloqueo="$(stat -c '%u:%g:%a:%h' -- "$LOCK_FILE")" \
    || error "no se pudieron comprobar propietario y permisos de $LOCK_FILE"
[[ "$propiedad_bloqueo" == "0:0:600:1" ]] \
    || error "$LOCK_FILE debe ser regular, pertenecer a root:root, tener permisos 600 y un solo enlace"
exec {bloqueo_fd}>>"$LOCK_FILE" \
    || error "no se pudo abrir el archivo de bloqueo del instalador"
flock -n "$bloqueo_fd" \
    || error "ya hay otra ejecucion de este instalador; no se realizara ningun cambio"

if [[ -e "$FSTAB_LOCK_FILE" || -L "$FSTAB_LOCK_FILE" ]]; then
    [[ -f "$FSTAB_LOCK_FILE" && ! -L "$FSTAB_LOCK_FILE" ]] \
        || error "$FSTAB_LOCK_FILE existe y no es un archivo regular"
else
    (umask 077; set -o noclobber; : > "$FSTAB_LOCK_FILE") 2>/dev/null || {
        [[ -f "$FSTAB_LOCK_FILE" && ! -L "$FSTAB_LOCK_FILE" ]] \
            || error "no se pudo crear de forma segura el bloqueo cooperativo de fstab"
    }
fi
propiedad_bloqueo_fstab="$(stat -c '%u:%g:%a:%h' -- "$FSTAB_LOCK_FILE")" \
    || error "no se pudieron comprobar propietario y permisos de $FSTAB_LOCK_FILE"
[[ "$propiedad_bloqueo_fstab" == "0:0:600:1" ]] \
    || error "$FSTAB_LOCK_FILE debe pertenecer a root:root, tener permisos 600 y un solo enlace"
exec {fstab_bloqueo_fd}>>"$FSTAB_LOCK_FILE" \
    || error "no se pudo abrir el bloqueo cooperativo de fstab"
flock -n "$fstab_bloqueo_fd" \
    || error "otro proceso cooperativo esta modificando fstab; no se continuara"
trap limpiar_temporal_fstab EXIT

[[ "$DISCO_ENTRADA" == /dev/disk/by-id/* && -L "$DISCO_ENTRADA" ]] \
    || error "use una ruta estable /dev/disk/by-id/ para identificar el disco; revise manualmente su identidad"
[[ "$DISCO_ENTRADA" != *-part* ]] || error "la ruta seleccionada identifica una particion, no un disco completo"
[[ -b "$DISCO_ENTRADA" ]] || error "$DISCO_ENTRADA no es un dispositivo de bloques"
DISCO="$(readlink -e -- "$DISCO_ENTRADA")" || error "no se pudo resolver $DISCO_ENTRADA"
[[ -b "$DISCO" ]] || error "$DISCO no es un dispositivo de bloques valido"
tipo_disco="$(lsblk --nodeps --noheadings --raw --output TYPE -- "$DISCO")" \
    || error "no se pudo identificar el tipo de $DISCO"
[[ "$tipo_disco" == disk ]] || error "$DISCO no es un disco completo; no se aceptan particiones ni dispositivos logicos"
DISCO_SERIAL="$(lsblk --nodeps --noheadings --raw --output SERIAL -- "$DISCO")" \
    || error "no se pudo consultar el serial de $DISCO"
DISCO_SERIAL="$(trim "$DISCO_SERIAL")"
DISCO_WWN="$(lsblk --nodeps --noheadings --raw --output WWN -- "$DISCO")" \
    || error "no se pudo consultar el WWN de $DISCO"
DISCO_WWN="$(trim "$DISCO_WWN")"
modelo_disco="$(lsblk --nodeps --noheadings --raw --output MODEL -- "$DISCO")" \
    || error "no se pudo consultar el modelo de $DISCO"
DISCO_TAMANO_BYTES="$(lsblk --bytes --nodeps --noheadings --raw --output SIZE -- "$DISCO")" \
    || error "no se pudo consultar el tamano de $DISCO"
DISCO_TAMANO_BYTES="$(trim "$DISCO_TAMANO_BYTES")"
[[ "$DISCO_TAMANO_BYTES" =~ ^[0-9]+$ && "$DISCO_TAMANO_BYTES" -gt 0 ]] \
    || error "el tamano del disco no es un valor valido en bytes"
tamano_disco="$DISCO_TAMANO_BYTES bytes"
DISCO_SERIAL="$(trim "$DISCO_SERIAL")"
DISCO_WWN="$(trim "$DISCO_WWN")"
[[ "$DISCO_SERIAL" != "-" ]] || DISCO_SERIAL=""
[[ "$DISCO_WWN" != "-" ]] || DISCO_WWN=""
identificador_ruta="${DISCO_ENTRADA##*/}"
if [[ -n "$DISCO_SERIAL" && "$DISCO_SERIAL" != "-" \
    && "$identificador_ruta" == *"$DISCO_SERIAL"* ]]; then
    IDENTIDAD_DISCO="SERIAL:$DISCO_SERIAL"
elif [[ -n "$DISCO_WWN" && "$DISCO_WWN" != "-" \
    && "$identificador_ruta" == *"$DISCO_WWN"* ]]; then
    IDENTIDAD_DISCO="WWN:$DISCO_WWN"
else
    error "la ruta by-id no coincide con un serial o WWN verificable de $DISCO; revise manualmente la identidad del disco antes de continuar"
fi
if [[ -n "$DISCO_SERIAL" ]]; then
    coincidencias="$(contar_identidad_disco SERIAL "$DISCO_SERIAL")" \
        || error "no se pudo comprobar la unicidad del serial de $DISCO"
    [[ "$coincidencias" == 1 ]] || error "el serial de $DISCO no es unico entre los discos completos"
fi
if [[ -n "$DISCO_WWN" ]]; then
    coincidencias="$(contar_identidad_disco WWN "$DISCO_WWN")" \
        || error "no se pudo comprobar la unicidad del WWN de $DISCO"
    [[ "$coincidencias" == 1 ]] || error "el WWN de $DISCO no es unico entre los discos completos"
fi

resolver_bloque() {
    local origen="$1"
    origen="${origen%%\[*}"
    if [[ -b "$origen" ]]; then
        readlink -e -- "$origen"
    else
        findfs "$origen" 2>/dev/null
    fi
}

usa_disco() {
    local dispositivo="$1"
    local ascendientes
    local ascendiente real
    local -a lista

    [[ -b "$dispositivo" ]] || return 1
    ascendientes="$(lsblk --inverse --noheadings --paths --raw --output NAME -- "$dispositivo")" \
        || error "no se pudo inspeccionar la cadena de dispositivos de $dispositivo"
    mapfile -t lista <<< "$ascendientes"
    for ascendiente in "${lista[@]}"; do
        real="$(readlink -e -- "$ascendiente")" || continue
        if [[ "$real" == "$DISCO" ]]; then
            return 0
        fi
    done
    return 1
}

verificar_no_es_disco_sistema() {
    local punto origen dispositivo
    for punto in / /boot /boot/efi; do
        [[ "$punto" == "/" || -e "$punto" ]] || continue
        origen="$(findmnt --noheadings --raw --target "$punto" --output SOURCE)" \
            || error "no se pudo identificar el dispositivo que contiene $punto"
        dispositivo="$(resolver_bloque "$origen")" \
            || error "no se pudo resolver el dispositivo de $punto; por seguridad se detiene"
        if usa_disco "$dispositivo"; then
            error "$DISCO contiene el sistema o el arranque ($punto)"
        fi
    done
    return 0
}

verificar_usos_del_disco() {
    local filas fuente punto dispositivo swap
    local -a montajes swaps

    filas="$(findmnt --noheadings --raw --output SOURCE,TARGET)" \
        || error "no se pudieron inspeccionar los montajes actuales"
    mapfile -t montajes <<< "$filas"
    for fila in "${montajes[@]}"; do
        read -r fuente punto <<< "$fila"
        [[ -n "${fuente:-}" && -n "${punto:-}" ]] || continue
        dispositivo="$(resolver_bloque "$fuente" 2>/dev/null || true)"
        [[ -n "$dispositivo" ]] || continue
        if usa_disco "$dispositivo"; then
            [[ "$punto" == "$PUNTO" ]] || error "$DISCO ya participa en el montaje $punto; no se modificara"
        fi
    done

    filas="$(swapon --noheadings --raw --show=NAME)" || error "no se pudo inspeccionar el uso de swap"
    mapfile -t swaps <<< "$filas"
    for swap in "${swaps[@]}"; do
        [[ -n "$swap" ]] || continue
        dispositivo="$(resolver_bloque "$swap" 2>/dev/null || true)"
        [[ -n "$dispositivo" ]] || continue
        if usa_disco "$dispositivo"; then
            error "$DISCO se utiliza como swap; no se modificara"
        fi
    done
    return 0
}

verificar_archivo_instalable() {
    local origen="$1"
    local destino="$2"
    local modo_esperado="$3"
    local modo_actual propietario
    [[ -f "$origen" && ! -L "$origen" ]] || error "falta el archivo de proyecto $origen"
    if [[ -e "$destino" || -L "$destino" ]]; then
        [[ -f "$destino" && ! -L "$destino" ]] \
            || error "$destino existe y no es un archivo regular; no se reemplazara"
        cmp -s -- "$origen" "$destino" \
            || error "$destino ya existe con contenido distinto; no se reemplazara"
        modo_actual="$(stat -c '%a' -- "$destino")" || error "no se pudieron comprobar los permisos de $destino"
        propietario="$(stat -c '%u:%g' -- "$destino")" || error "no se pudo comprobar el propietario de $destino"
        [[ "$modo_actual" == "$modo_esperado" && "$propietario" == 0:0 ]] \
            || error "$destino coincide en contenido, pero sus permisos o propietario no coinciden; no se cambiara"
    fi
}

instalar_si_falta() {
    local origen="$1"
    local destino="$2"
    local modo="$3"
    if [[ ! -e "$destino" && ! -L "$destino" ]]; then
        instalar "$origen" "$destino" "$modo"
    else
        ok "$destino ya existe y coincide; se conserva"
    fi
}

confirmar_disco_nuevo() {
    local confirmacion
    verificar_identidad_disco
    paso "Confirme que el disco virtual se creo exclusivamente para este proyecto"
    printf 'Ruta estable: %s\nDispositivo: %s\nModelo: %s\nTamano: %s\nSerial: %s\nWWN: %s\n' \
        "$DISCO_ENTRADA" "$DISCO" "$modelo_disco" "$tamano_disco" \
        "${DISCO_SERIAL:--}" "${DISCO_WWN:--}"
    aviso "wipefs solo detecta firmas reconocibles; no demuestra que el disco este libre de datos."
    printf 'Se creara LVM y se formateara un volumen. Todo el contenido de %s debe poder destruirse.\n' "$DISCO" >&2
    FRASE_CONFIRMACION="DESECHABLE|$identificador_ruta|bytes=$DISCO_TAMANO_BYTES|$IDENTIDAD_DISCO|DECLARO_DISCO_CREADO_EXCLUSIVAMENTE_PARA_ESTE_PROYECTO_Y_QUE_TODO_SU_CONTENIDO_PUEDE_DESTRUIRSE"
    read -r -p "Escriba exactamente '$FRASE_CONFIRMACION' solo si lo confirma: " confirmacion \
        || error "no se recibio confirmacion; no se modifico el disco"
    [[ "$confirmacion" == "$FRASE_CONFIRMACION" ]] || error "confirmacion incorrecta; no se modifico el disco"
    DISCO_CONFIRMADO=1
}

validar_lv_existente() {
    local pvs_salida lvs_salida vgs_salida
    local pv_filas lv_filas vg_filas
    local pv vg nombre ruta tipo attr pv_faltante
    local attr_vg faltantes_pv cantidad_pv cantidad_lv
    local total libres usados diferencia
    local tipo_fs etiqueta uuid
    local firmas modo_fs="${1:-existente}"
    local -a filas_pv filas_lv filas_vg tipos_firma
    local -a filas_disco

    pvs_salida="$(pvs --binary --noheadings --separator '|' \
        --options pv_name,vg_name,pv_missing "$VG")" \
        || error "no se pudo consultar los PV de $VG"
    mapfile -t filas_pv <<< "$pvs_salida"
    pv_filas=()
    for pv in "${filas_pv[@]}"; do
        if [[ -n "$(trim "$pv")" ]]; then
            pv_filas+=("$pv")
        fi
    done
    ((${#pv_filas[@]} == 1)) || error "el VG $VG no tiene exactamente un PV; no se modificara"
    IFS='|' read -r pv vg pv_faltante <<< "${pv_filas[0]}"
    pv="$(trim "$pv")"
    vg="$(trim "$vg")"
    pv_faltante="$(trim "$pv_faltante")"
    [[ "$vg" == "$VG" ]] || error "el PV existente no pertenece al VG esperado $VG"
    [[ "$pv_faltante" == 0 ]] || error "$pv de $VG esta marcado como faltante"
    pv="$(readlink -e -- "$pv")" || error "no se pudo resolver el PV de $VG"
    [[ "$pv" == "$DISCO" ]] || error "el VG $VG utiliza $pv y no el disco seleccionado $DISCO"

    lvs_salida="$(lvs --all --noheadings --separator '|' \
        --options vg_name,lv_name,lv_path,segtype,lv_attr "$VG")" \
        || error "no se pudo consultar el LV de $VG"
    mapfile -t filas_lv <<< "$lvs_salida"
    lv_filas=()
    for ruta in "${filas_lv[@]}"; do
        if [[ -n "$(trim "$ruta")" ]]; then
            lv_filas+=("$ruta")
        fi
    done
    ((${#lv_filas[@]} == 1)) || error "$VG debe contener solamente el LV esperado; no se modificara"
    IFS='|' read -r vg nombre ruta tipo attr <<< "${lv_filas[0]}"
    vg="$(trim "$vg")"
    nombre="$(trim "$nombre")"
    ruta="$(trim "$ruta")"
    tipo="$(trim "$tipo")"
    attr="$(trim "$attr")"
    [[ "$vg" == "$VG" && "$nombre" == "$LV_NOMBRE" && "$tipo" == linear ]] \
        || error "el LV existente no coincide con el diseño esperado; no se modificara"
    [[ "${#attr}" -eq 10 && "${attr:0:1}" == "-" && "${attr:1:1}" == "w" \
        && "${attr:2:1}" =~ ^[aciln]$ && "${attr:3:1}" == "-" \
        && ( "${attr:4:1}" == "a" || "${attr:4:1}" == "-" ) \
        && "${attr:6:1}" == "-" && ( "${attr:7:1}" == "z" || "${attr:7:1}" == "-" ) \
        && "${attr:8:1}" == "-" && "${attr:9:1}" == "-" ]] \
        || error "el LV $LV esta parcial o tiene un estado de salud inesperado"
    [[ "$ruta" == "$LV" && -b "$LV" ]] || error "no existe el dispositivo logico esperado $LV"
    LV_REAL="$(readlink -e -- "$LV")" || error "no se pudo resolver $LV"

    vgs_salida="$(vgs --noheadings --separator '|' \
        --options vg_name,vg_attr,vg_missing_pv_count,pv_count,lv_count,vg_extent_count,vg_free_count "$VG")" \
        || error "no se pudo consultar el estado completo del VG $VG"
    mapfile -t filas_vg <<< "$vgs_salida"
    vg_filas=()
    for fila in "${filas_vg[@]}"; do
        if [[ -n "$(trim "$fila")" ]]; then
            vg_filas+=("$fila")
        fi
    done
    ((${#vg_filas[@]} == 1)) || error "no se pudo validar el estado de $VG"
    IFS='|' read -r vg attr_vg faltantes_pv cantidad_pv cantidad_lv total libres <<< "${vg_filas[0]}"
    vg="$(trim "$vg")"
    attr_vg="$(trim "$attr_vg")"
    faltantes_pv="$(trim "$faltantes_pv")"
    cantidad_pv="$(trim "$cantidad_pv")"
    cantidad_lv="$(trim "$cantidad_lv")"
    total="$(trim "$total")"
    libres="$(trim "$libres")"
    [[ "$vg" == "$VG" && ( "${#attr_vg}" -eq 6 || "${#attr_vg}" -eq 7 ) \
        && "${attr_vg:0:1}" == "w" && "${attr_vg:1:1}" == "z" \
        && "${attr_vg:2:1}" == "-" && "${attr_vg:3:1}" == "-" \
        && "${attr_vg:4:1}" == "n" && "${attr_vg:5:1}" == "-" ]] \
        || error "el VG $VG esta parcial o tiene atributos inesperados"
    if [[ "${#attr_vg}" -eq 7 && "${attr_vg:6:1}" != "-" ]]; then
        error "el VG $VG tiene un estado de reserva persistente inesperado"
    fi
    [[ "$faltantes_pv" =~ ^[0-9]+$ && "$faltantes_pv" -eq 0 \
        && "$cantidad_pv" =~ ^[0-9]+$ && "$cantidad_pv" -eq 1 \
        && "$cantidad_lv" =~ ^[0-9]+$ && "$cantidad_lv" -eq 1 ]] \
        || error "$VG no tiene exactamente un PV presente, ningun PV faltante y un LV"
    [[ "$total" =~ ^[0-9]+$ && "$libres" =~ ^[0-9]+$ && "$total" -gt 0 && "$libres" -le "$total" ]] \
        || error "los extents informados para $VG no son validos"
    usados=$((total - libres))
    diferencia=$((usados * 2 - total))
    if ((diferencia < 0)); then
        diferencia=$((-diferencia))
    fi
    ((diferencia <= 1)) || error "el LV no ocupa aproximadamente el 50% de $VG como define el diseño"

    firmas="$(wipefs --no-act --noheadings --output TYPE -- "$LV_REAL")" \
        || error "no se pudieron inspeccionar las firmas de $LV"
    if [[ "$modo_fs" == antes-mkfs ]]; then
        [[ -z "$(trim "$firmas")" ]] || error "$LV tiene una firma antes de mkfs.ext4"
    elif [[ "$modo_fs" == existente ]]; then
        mapfile -t tipos_firma <<< "$firmas"
        tipos_firma=()
        while IFS= read -r tipo_fs; do
            if [[ -n "$(trim "$tipo_fs")" ]]; then
                tipos_firma+=("$(trim "$tipo_fs")")
            fi
        done <<< "$firmas"
        ((${#tipos_firma[@]} == 1)) && [[ "${tipos_firma[0]}" == ext4 ]] \
            || error "$LV no tiene exclusivamente la firma ext4 esperada"
        tipo_fs="$(blkid -p -s TYPE -o value "$LV_REAL")" || error "no se pudo leer el sistema de archivos de $LV"
        etiqueta="$(blkid -p -s LABEL -o value "$LV_REAL")" || error "no se pudo leer la etiqueta de $LV"
        uuid="$(blkid -p -s UUID -o value "$LV_REAL")" || error "no se pudo leer el UUID de $LV"
        [[ "$tipo_fs" == ext4 && "$etiqueta" == respaldos && -n "$uuid" ]] \
            || error "$LV no coincide con ext4, la etiqueta respaldos y un UUID valido"
        LV_UUID="$uuid"
    else
        error "modo de validacion LVM desconocido: $modo_fs"
    fi

    filas_disco="$(lsblk --noheadings --paths --raw --output NAME,TYPE -- "$DISCO")" \
        || error "no se pudo volver a inspeccionar $DISCO"
    mapfile -t filas_disco <<< "$filas_disco"
    ((${#filas_disco[@]} == 2)) || error "$DISCO tiene particiones u otros dispositivos asociados"
    read -r ruta tipo <<< "${filas_disco[1]}"
    [[ "$tipo" == lvm ]] || error "$DISCO tiene un dispositivo hijo inesperado"
    ruta="$(readlink -e -- "$ruta")" || error "no se pudo resolver el dispositivo hijo de $DISCO"
    [[ "$ruta" == "$LV_REAL" ]] || error "$DISCO contiene un volumen distinto de $LV"

    firmas="$(wipefs --no-act --noheadings --output TYPE -- "$DISCO")" \
        || error "no se pudieron inspeccionar las firmas de $DISCO"
    mapfile -t tipos_firma <<< "$firmas"
    tipos_firma=()
    while IFS= read -r tipo_fs; do
        if [[ -n "$(trim "$tipo_fs")" ]]; then
            tipos_firma+=("$(trim "$tipo_fs")")
        fi
    done <<< "$firmas"
    ((${#tipos_firma[@]} == 1)) && [[ "${tipos_firma[0]}" == LVM2_member ]] \
        || error "$DISCO tiene firmas adicionales o inesperadas"
}

validar_fstab() {
    local uuid="$1"
    local lv_real="$2"
    local linea limpia origen destino tipo opciones dump pass resuelto
    local entradas_punto=0 entradas_uuid=0
    local -a lineas campos

    mapfile -t lineas < "$FSTAB"
    for linea in "${lineas[@]}"; do
        limpia="${linea%%#*}"
        [[ "$limpia" =~ [^[:space:]] ]] || continue
        read -r -a campos <<< "$limpia"
        ((${#campos[@]} >= 2)) || continue
        origen="${campos[0]}"
        destino="${campos[1]}"

        if [[ "$origen" == "UUID=$uuid" ]]; then
            ((entradas_uuid += 1))
            [[ "$destino" == "$PUNTO" ]] \
                || error "el UUID esperado ya aparece en fstab para otro punto: $destino"
        elif [[ "$origen" == /dev/* ]]; then
            resuelto="$(readlink -e -- "$origen" 2>/dev/null || true)"
            if [[ "$resuelto" == "$lv_real" && "$destino" != "$PUNTO" ]]; then
                error "$LV ya aparece en fstab para otro punto: $destino"
            fi
        elif [[ "$origen" == UUID=* || "$origen" == LABEL=* || "$origen" == PARTUUID=* || "$origen" == PARTLABEL=* ]]; then
            resuelto="$(findfs "$origen" 2>/dev/null || true)"
            resuelto="$(readlink -e -- "$resuelto" 2>/dev/null || true)"
            if [[ "$resuelto" == "$lv_real" && "$destino" != "$PUNTO" ]]; then
                error "$LV ya aparece en fstab para otro punto: $destino"
            fi
        fi

        if [[ "$destino" == "$PUNTO" ]]; then
            ((entradas_punto += 1))
            ((${#campos[@]} == 6)) \
                || error "la entrada existente de $PUNTO en fstab tiene un formato inesperado"
            origen="${campos[0]}"
            tipo="${campos[2]}"
            opciones="${campos[3]}"
            dump="${campos[4]}"
            pass="${campos[5]}"
            [[ "$origen" == "UUID=$uuid" && "$tipo" == ext4 \
                && "$opciones" == defaults,nodev,nosuid,noexec && "$dump" == 0 && "$pass" == 2 ]] \
                || error "la entrada existente de $PUNTO no coincide con el LV y opciones esperadas"
        fi
    done

    ((entradas_punto <= 1 && entradas_uuid <= 1)) \
        || error "hay entradas duplicadas para el volumen o $PUNTO en fstab"
    FSTAB_ENTRY_PRESENT=$entradas_punto
}

validar_montaje_actual() {
    local fuente uuid tipo_fs opciones dispositivo modo
    mountpoint -q -- "$PUNTO" || return 1
    fuente="$(findmnt --noheadings --raw --mountpoint "$PUNTO" --output SOURCE)" \
        || error "no se pudo identificar el origen montado en $PUNTO"
    dispositivo="$(resolver_bloque "$fuente")" || error "no se pudo resolver el origen montado en $PUNTO"
    [[ "$dispositivo" == "$LV_REAL" ]] || error "$PUNTO esta montado desde un dispositivo inesperado"
    uuid="$(findmnt --noheadings --raw --mountpoint "$PUNTO" --output UUID)" \
        || error "no se pudo identificar el UUID montado en $PUNTO"
    tipo_fs="$(findmnt --noheadings --raw --mountpoint "$PUNTO" --output FSTYPE)" \
        || error "no se pudo identificar el sistema de archivos montado en $PUNTO"
    opciones="$(findmnt --noheadings --raw --mountpoint "$PUNTO" --output OPTIONS)" \
        || error "no se pudieron identificar las opciones del montaje en $PUNTO"
    [[ "$uuid" == "$LV_UUID" && "$tipo_fs" == ext4 ]] \
        || error "el dispositivo, UUID o sistema de archivos montado en $PUNTO no coincide con $LV"
    [[ ",$opciones," == *,rw,* && ",$opciones," != *,ro,* \
        && ",$opciones," == *,nodev,* && ",$opciones," == *,nosuid,* \
        && ",$opciones," == *,noexec,* ]] \
        || error "$PUNTO no esta montado rw con todas las opciones nodev,nosuid,noexec; no se remontara automaticamente"
    if [[ "${1:-1}" == 1 ]]; then
        modo="$(stat -c '%a' -- "$PUNTO")" || error "no se pudieron comprobar los permisos de $PUNTO"
        [[ "$modo" == 700 ]] || error "la raiz montada de $PUNTO no tiene permisos 700; no se cambiara automaticamente"
    fi
    return 0
}

verificar_no_es_disco_sistema

arbol="$(lsblk --noheadings --paths --raw --output NAME,TYPE -- "$DISCO")" \
    || error "no se pudo inspeccionar el arbol de $DISCO"
mapfile -t filas_arbol <<< "$arbol"
((${#filas_arbol[@]} >= 1)) || error "lsblk no devolvio informacion de $DISCO"
read -r raiz tipo <<< "${filas_arbol[0]}"
raiz="$(readlink -e -- "$raiz")" || error "no se pudo resolver el disco seleccionado"
[[ "$raiz" == "$DISCO" && "$tipo" == disk ]] || error "el arbol de $DISCO no identifica un disco completo"
for ((i = 1; i < ${#filas_arbol[@]}; i++)); do
    read -r _ tipo <<< "${filas_arbol[$i]}"
    [[ "$tipo" == lvm ]] || error "$DISCO tiene particiones o dispositivos hijos no esperados"
done

firmas_disco="$(wipefs --no-act --noheadings --output TYPE -- "$DISCO")" \
    || error "no se pudieron inspeccionar las firmas de $DISCO"
mapfile -t firmas_raw <<< "$firmas_disco"
firmas=()
for firma in "${firmas_raw[@]}"; do
    if [[ -n "$(trim "$firma")" ]]; then
        firmas+=("$(trim "$firma")")
    fi
done
DISCO_LVM=0
if ((${#firmas[@]} > 0)); then
    ((${#firmas[@]} == 1)) && [[ "${firmas[0]}" == LVM2_member ]] \
        || error "$DISCO contiene una tabla de particiones, sistema de archivos u otras firmas; se detiene sin borrarlas"
    DISCO_LVM=1
fi
if ((${#filas_arbol[@]} > 1)) && ((DISCO_LVM == 0)); then
    error "$DISCO tiene dispositivos hijos pero no una firma LVM coherente"
fi

verificar_usos_del_disco

[[ -d /srv && ! -L /srv ]] || error "/srv no existe o no es un directorio real"
if [[ -e "$PUNTO" || -L "$PUNTO" ]]; then
    [[ -d "$PUNTO" && ! -L "$PUNTO" ]] || error "$PUNTO existe y no es un directorio real"
    if ! mountpoint -q -- "$PUNTO"; then
        contenido="$(find "$PUNTO" -mindepth 1 -maxdepth 1 -print -quit)" \
            || error "no se pudo inspeccionar $PUNTO"
        [[ -z "$contenido" ]] || error "$PUNTO contiene datos sin montar; no se ocultaran"
        modo_punto="$(stat -c '%a' -- "$PUNTO")" || error "no se pudieron comprobar los permisos de $PUNTO"
        [[ "$modo_punto" == 700 ]] || error "$PUNTO ya existe con permisos distintos de 700; no se cambiara"
    fi
fi

[[ -f "$FSTAB" && ! -L "$FSTAB" ]] || error "$FSTAB no existe como archivo regular"
findmnt --verify --tab-file "$FSTAB" || error "$FSTAB tiene errores; se detiene sin modificarlo"
FSTAB_HASH_INICIAL="$(hash_archivo "$FSTAB")" || error "no se pudo calcular la huella inicial de $FSTAB"
FSTAB_META_INICIAL="$(metadatos_fstab)" || error "no se pudieron leer los metadatos iniciales de $FSTAB"
mapfile -t lineas_fstab < "$FSTAB"
for linea in "${lineas_fstab[@]}"; do
    limpia="${linea%%#*}"
    [[ "$limpia" =~ [^[:space:]] ]] || continue
    read -r -a campos <<< "$limpia"
    if ((${#campos[@]} >= 2)) && [[ "${campos[1]}" == "$PUNTO" ]] && ((DISCO_LVM == 0)); then
        error "ya existe una entrada para $PUNTO, pero el disco no tiene un PV validado"
    fi
done

verificar_archivo_instalable "$REPO/scripts/respaldo.sh" /usr/local/sbin/respaldo.sh 755
verificar_archivo_instalable "$REPO/scripts/restaurar.sh" /usr/local/sbin/restaurar.sh 755
verificar_archivo_instalable "$CONFIG/systemd/respaldo.service" /etc/systemd/system/respaldo.service 644
verificar_archivo_instalable "$CONFIG/systemd/respaldo.timer" /etc/systemd/system/respaldo.timer 644
grep -Eq '^[[:space:]]*ReadWritePaths=.*([[:space:]]|=)/run/lock([[:space:]]|$)' \
    "$CONFIG/systemd/respaldo.service" \
    || error "la unidad de respaldo no permite escribir el bloqueo requerido en /run/lock"

for comando in vgs pvs lvs; do
    command -v "$comando" >/dev/null 2>&1 \
        || error "no esta disponible $comando; instale lvm2 y revise el estado del almacenamiento manualmente antes de volver a ejecutar"
done

vg_salida="$(vgs --noheadings --options vg_name)" || error "fallo la consulta de grupos LVM; no se asumira que $VG no existe"
VG_EXISTE=0
mapfile -t nombres_vg <<< "$vg_salida"
for nombre_vg in "${nombres_vg[@]}"; do
    if [[ "$(trim "$nombre_vg")" == "$VG" ]]; then
        VG_EXISTE=1
    fi
done

if ((VG_EXISTE)); then
    ((DISCO_LVM == 1)) || error "el VG $VG ya existe, pero $DISCO no tiene la firma PV esperada"
    validar_lv_existente
else
    ((DISCO_LVM == 0 && ${#filas_arbol[@]} == 1 && ${#firmas[@]} == 0)) \
        || error "$DISCO contiene un PV o uso previo sin el VG esperado; no se intentara repararlo"
    [[ ! -e "$LV" && ! -L "$LV" ]] || error "$LV existe sin un VG validado; se detiene"
    if mountpoint -q -- "$PUNTO"; then
        error "$PUNTO ya esta montado pero $VG no existe; no se tocara el montaje"
    fi
    NUEVO_LV=1
fi

if ((NUEVO_LV && DISCO_CONFIRMADO == 0)); then
    confirmar_disco_nuevo
fi

if ((NUEVO_LV == 0)); then
    validar_fstab "$LV_UUID" "$LV_REAL"
    if mountpoint -q -- "$PUNTO"; then
        validar_montaje_actual
    fi
else
    (( $(grep -cE "^[[:space:]]*[^#[:space:]][^[:space:]]*[[:space:]]+$PUNTO([[:space:]]|$)" "$FSTAB" || true) == 0 )) \
        || error "ya hay una entrada de $PUNTO en fstab; no se creara un volumen nuevo"
fi

if ! command -v rsync >/dev/null 2>&1 \
    || ! command -v setfacl >/dev/null 2>&1 \
    || ! command -v getfacl >/dev/null 2>&1; then
    apt-get install -y rsync acl || error "no se pudieron instalar rsync y acl despues de validar el almacenamiento"
fi
for comando in rsync setfacl getfacl; do
    command -v "$comando" >/dev/null 2>&1 || error "$comando no quedo disponible despues de instalar dependencias"
done

if ((NUEVO_LV)); then
    paso "Creando LVM nuevo en $DISCO"
    [[ "$DISCO_CONFIRMADO" == 1 ]] || error "falta la confirmacion humana de disco descartable"
    verificar_identidad_disco
    firmas_disco="$(wipefs --no-act --noheadings --output TYPE -- "$DISCO")" \
        || error "no se pudo repetir la inspeccion de $DISCO antes de pvcreate"
    [[ -z "$(trim "$firmas_disco")" ]] || error "se detectaron firmas en $DISCO; se cancela antes de pvcreate"
    verificar_no_es_disco_sistema
    verificar_usos_del_disco
    verificar_vg_ausente
    verificar_identidad_disco
    pvcreate "$DISCO" || error "pvcreate fallo; no se limpiara ni reparara el estado parcial"
    verificar_identidad_disco
    verificar_vg_ausente
    verificar_identidad_disco
    vgcreate "$VG" "$DISCO" || error "vgcreate fallo; el PV se conserva para inspeccion manual"
    verificar_identidad_disco
    lvcreate -n "$LV_NOMBRE" -l 50%VG "$VG" \
        || error "lvcreate fallo; el VG se conserva para inspeccion manual"
    [[ -b "$LV" ]] || error "lvcreate no produjo el dispositivo esperado $LV"
    LV_REAL="$(readlink -e -- "$LV")" || error "no se pudo resolver el LV recien creado"
    validar_lv_existente antes-mkfs
    [[ "$DISCO_CONFIRMADO" == 1 ]] || error "falta la confirmacion humana de disco descartable"
    verificar_identidad_disco
    mkfs.ext4 -q -L respaldos "$LV_REAL" || error "mkfs.ext4 fallo; el LV se conserva sin intentar repararlo"
    LV_UUID="$(blkid -p -s UUID -o value "$LV_REAL")" || error "no se pudo confirmar el UUID del LV formateado"
    [[ -n "$LV_UUID" ]] || error "el LV formateado no tiene UUID"
    tipo_fs="$(blkid -p -s TYPE -o value "$LV_REAL")" || error "no se pudo confirmar el sistema de archivos creado"
    etiqueta="$(blkid -p -s LABEL -o value "$LV_REAL")" || error "no se pudo confirmar la etiqueta creada"
    [[ "$tipo_fs" == ext4 && "$etiqueta" == respaldos ]] \
        || error "el sistema de archivos recien creado no coincide con ext4/respaldos"
fi

paso "Validando fstab y el punto de montaje"
validar_fstab "$LV_UUID" "$LV_REAL"

if [[ ! -e "$PUNTO" ]]; then
    mkdir -m 700 -- "$PUNTO" || error "no se pudo crear $PUNTO"
fi

if ((FSTAB_ENTRY_PRESENT == 0)); then
    verificar_fstab_sin_cambios
    temporal_fstab="$(mktemp --tmpdir=/etc .fstab-respaldos.XXXXXXXX)" \
        || error "no se pudo preparar una copia temporal de fstab"
    cp -p -- "$FSTAB" "$temporal_fstab" || {
        rm -f -- "$temporal_fstab"
        error "no se pudo copiar fstab para validarlo"
    }
    printf '\nUUID=%s %s ext4 defaults,nodev,nosuid,noexec 0 2\n' "$LV_UUID" "$PUNTO" >> "$temporal_fstab" \
        || { rm -f -- "$temporal_fstab"; error "no se pudo añadir la entrada candidata a fstab"; }
    findmnt --verify --tab-file "$temporal_fstab" || {
        rm -f -- "$temporal_fstab"
        error "la entrada candidata no valida; fstab original permanece intacto"
    }
    verificar_fstab_sin_cambios
    respaldo_fstab="$FSTAB.backup-respaldos-$(date +%Y%m%d-%H%M%S)-$$"
    [[ ! -e "$respaldo_fstab" && ! -L "$respaldo_fstab" ]] \
        || { rm -f -- "$temporal_fstab"; error "ya existe la copia prevista $respaldo_fstab"; }
    cp -a -- "$FSTAB" "$respaldo_fstab" \
        || { rm -f -- "$temporal_fstab"; error "no se pudo respaldar fstab; no se modificara"; }
    [[ -f "$respaldo_fstab" && ! -L "$respaldo_fstab" ]] \
        || error "la copia previa de fstab no es un archivo regular; no se publicara el candidato"
    cmp -s -- "$FSTAB" "$respaldo_fstab" \
        || error "la copia previa de fstab no coincide con el original; no se publicara el candidato"
    verificar_fstab_sin_cambios
    mv -f -- "$temporal_fstab" "$FSTAB" \
        || error "no se pudo publicar el fstab validado; se conserva $respaldo_fstab"
    temporal_fstab=""
    systemctl daemon-reload || error "systemd no pudo recargar la configuracion de montajes"
fi

if ! mountpoint -q -- "$PUNTO"; then
    mount "$PUNTO" || error "no se pudo montar $PUNTO; no se intentara otro dispositivo ni opciones"
fi

validar_montaje_actual "$((1 - NUEVO_LV))" || error "$PUNTO no quedo montado como se esperaba"
if ((NUEVO_LV)); then
    chmod 700 -- "$PUNTO" || error "no se pudieron fijar los permisos 700 en el volumen nuevo"
    [[ "$(stat -c '%a' -- "$PUNTO")" == 700 ]] || error "no se confirmaron los permisos 700 del volumen nuevo"
    validar_montaje_actual 0
fi

paso "Instalando respaldo automatico sin reemplazar archivos existentes"
instalar_si_falta "$REPO/scripts/respaldo.sh" /usr/local/sbin/respaldo.sh 755
instalar_si_falta "$REPO/scripts/restaurar.sh" /usr/local/sbin/restaurar.sh 755
instalar_si_falta "$CONFIG/systemd/respaldo.service" /etc/systemd/system/respaldo.service 644
instalar_si_falta "$CONFIG/systemd/respaldo.timer" /etc/systemd/system/respaldo.timer 644
systemctl daemon-reload || error "systemd no pudo recargar las unidades"
systemctl enable --now respaldo.timer || error "no se pudo habilitar el temporizador"
systemctl list-timers respaldo.timer --no-pager
findmnt --noheadings --mountpoint "$PUNTO" --output SOURCE,UUID,FSTYPE,OPTIONS
lvs "$VG"
vgs "$VG"
