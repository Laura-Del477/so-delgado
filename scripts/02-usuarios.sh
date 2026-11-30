#!/usr/bin/env bash
# Paso 2: usuarios, grupos, /srv/proyecto con SGID + ACL, sudo mínimo, SSH sin contraseña.
# Idempotente: se puede correr varias veces.
#
# Roles:
#   $ADMIN  administrador (grupo sudo) y miembro del equipo
#   carla   desarrolladora (grupo equipo): lee y escribe en /srv/proyecto
#   dario   desarrollador  (grupo equipo)
#   beto    operador: solo "sudo systemctl restart ssh" y LECTURA de /srv/proyecto por ACL
#   estado  usuario de sistema, sin shell, para el servicio de la página de estado
source "$(dirname "$0")/lib.sh"
requiere_root

apt-get install -y acl >/dev/null

paso "Grupos y usuarios"
getent group equipo >/dev/null || groupadd equipo
for u in carla dario beto; do
    if ! id "$u" &>/dev/null; then
        # Sin contraseña: la cuenta solo entra por llave SSH
        adduser --disabled-password --gecos "" "$u" >/dev/null
    fi
    ok "usuario $u"
done
usermod -aG equipo carla
usermod -aG equipo dario
usermod -aG equipo "$ADMIN"

if ! id estado &>/dev/null; then
    useradd --system --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin estado
fi
ok "usuario de sistema estado ($(id estado))"

paso "Llaves SSH de cada usuario (config/llaves/<usuario>.pub, si existen)"
for u in carla dario beto; do
    pub="$CONFIG/llaves/$u.pub"
    [[ -f $pub ]] || { aviso "sin $pub: $u no podrá entrar por SSH hasta que agregue su llave"; continue; }
    home="$(getent passwd "$u" | cut -d: -f6)"
    install -d -m 700 -o "$u" -g "$u" "$home/.ssh"
    install -m 600 -o "$u" -g "$u" "$pub" "$home/.ssh/authorized_keys"
    ok "$u: authorized_keys"
done

paso "sudo con privilegio mínimo para beto"
visudo -cf "$CONFIG/sudoers.d/beto" >/dev/null || error "sudoers inválido"
instalar "$CONFIG/sudoers.d/beto" /etc/sudoers.d/beto 440
sudo -l -U beto | tail -n 2

paso "/srv/proyecto: grupo equipo, SGID (2770) y ACL"
# SGID en el directorio: todo lo que se cree adentro hereda el grupo "equipo",
# no el grupo primario de quien lo creó. Así el equipo siempre puede leerlo.
install -d -m 2770 -o root -g equipo /srv/proyecto
for d in codigo docs; do
    install -d -m 2770 -o root -g equipo "/srv/proyecto/$d"
done
# ACL de acceso: beto lee (r-x) sin pertenecer al grupo. Default ACL: lo nuevo hereda
# rwx para el equipo y r-x para beto, aunque quien lo cree tenga umask 022/077.
setfacl -R -m g:equipo:rwX,u:beto:rX /srv/proyecto
setfacl -R -d -m g:equipo:rwX,u:beto:rX,o::--- /srv/proyecto
[[ -f /srv/proyecto/docs/LEAME.txt ]] || {
    echo "Carpeta compartida del equipo. Creada por 02-usuarios.sh" > /srv/proyecto/docs/LEAME.txt
    chgrp equipo /srv/proyecto/docs/LEAME.txt
}
ls -ld /srv/proyecto /srv/proyecto/codigo
getfacl -p /srv/proyecto
