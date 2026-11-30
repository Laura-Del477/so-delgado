# so-delgado — Mi servidor en producción

## Qué es

Este proyecto corresponde a la implementación y administración de un servidor Ubuntu Server para la asignatura de Infraestructura de Sistemas Operativos. El servidor se ejecuta en una máquina virtual de VirtualBox y permite trabajar con usuarios y grupos, permisos de acceso, un servicio de estado, almacenamiento con LVM, respaldos, Docker y medidas de hardening.

El servidor se identifica como `laura-server` y utiliza la dirección privada `10.10.10.2`. El acceso administrativo se realiza desde Windows mediante SSH:

```bash
ssh laura@10.10.10.2
```

La conexión se realiza por el puerto 22. La página de estado y el contenedor se consultan mediante sus puertos configurados. El proyecto incluye scripts para facilitar la instalación y administración de los componentes.

Repositorio: https://github.com/Laura-Del477/so-delgado.git

## Reconstruir desde cero

Los scripts se encuentran en la carpeta `scripts/` y las configuraciones en `config/`. Antes de ejecutar un script, se debe leer y verificar su contenido. Algunos scripts realizan cambios administrativos y otros pueden modificar discos o servicios.

### 1. Instalación y SSH con llaves

El acceso al servidor se realiza mediante SSH. La configuración prevista para utilizar el alias `srv` se encuentra en:

- `config/ssh/ssh_config.equipo`
- `config/ssh/sshd_config.d/00-llaves.conf`

El script relacionado es:

```bash
scripts/01-ssh.sh
```

Este script prepara la configuración de SSH para autenticación mediante llaves. Antes de aplicarlo, se debe instalar y comprobar una llave pública desde el equipo cliente.

**Estado:** la conexión SSH por contraseña está comprobada. El acceso exclusivo mediante llaves no se considera confirmado.

### 2. Usuarios, grupos, `/srv/proyecto`, sudo y SSH sin contraseña

El script encargado de preparar los usuarios, grupos y permisos es:

```bash
scripts/02-usuarios.sh
```

La configuración de sudo para el usuario operador se encuentra en:

```text
config/sudoers.d/beto
```

El proyecto contempla una carpeta compartida `/srv/proyecto`, con permisos de grupo y ACL para controlar el acceso de los usuarios.

La configuración busca que el usuario administrador pueda realizar las tareas administrativas y que el usuario operador tenga permisos limitados.

### 3. Límite de procesos

El script relacionado con los límites de procesos es:

```bash
scripts/03-limites.sh
```

La configuración se encuentra en:

```text
config/limits.d/90-equipo.conf
```

Esta configuración establece límites para los procesos de los usuarios del equipo.

### 4. Servicio `estado`, unidad y drop-in, UFW y actualizaciones automáticas

El script de configuración es:

```bash
scripts/04-servicio.sh
```

Los archivos relacionados son:

```text
config/systemd/estado.service
config/systemd/estado.service.d/limites.conf
config/apt/20auto-upgrades
app/estado.py
```

El servicio `estado` permite consultar información del servidor mediante una página web. La unidad de systemd define cómo se ejecuta el servicio y el archivo drop-in complementa sus límites.

El script también contiene la configuración de UFW y de las actualizaciones automáticas.

**Estado:** el servicio `estado` y Apache se encuentran activos. UFW permanece inactivo, por lo que no se afirma que el firewall esté habilitado.

### 5. Discos, LVM, fstab, respaldo y restauración

El script de almacenamiento es:

```bash
scripts/05-almacenamiento.sh
```

Los archivos relacionados con los respaldos son:

```text
scripts/respaldo.sh
scripts/restaurar.sh
config/systemd/respaldo.service
config/systemd/respaldo.timer
```

El servidor cuenta con volúmenes LVM y almacenamiento destinado a respaldos. El servicio y el temporizador permiten automatizar la tarea de respaldo.

**Precaución:** el script `05-almacenamiento.sh` contiene operaciones sobre discos y LVM. No debe ejecutarse nuevamente sobre el servidor actual sin identificar previamente el disco y revisar las operaciones, ya que podría modificar o eliminar datos.

### 6. Docker y `scripts/contenedor.sh`

El script de instalación de Docker es:

```bash
scripts/06-docker.sh
```

La creación del contenedor se realiza mediante:

```bash
scripts/contenedor.sh
```

La página utilizada por el contenedor se encuentra en:

```text
config/contenedor/index.html
```

El contenedor principal del proyecto se llama `estado-c`. También se utilizó un contenedor aislado llamado `pruebas-restaurar` para realizar pruebas de restauración con datos ficticios.

El archivo `scripts/lib.sh` contiene funciones comunes utilizadas por otros scripts.

## Comprobar que funciona

Las siguientes comprobaciones se utilizan para verificar los componentes del servidor. Los resultados indicados corresponden a las verificaciones realizadas durante el desarrollo del proyecto.

### Acceso y servicios

| Comando | Resultado esperado o comprobado |
|---|---|
| `ssh laura@10.10.10.2` | Acceso al servidor mediante SSH |
| `hostname` | `laura-server` |
| `systemctl is-active ssh` | `active` |
| `systemctl is-active estado` | `active` |
| `systemctl is-active apache2` | `active` |
| `systemctl is-active docker` | `active` |
| `systemctl is-active respaldo.timer` | `active` |

### Página de estado

La página de estado se comprueba desde el navegador o mediante una petición HTTP.

```bash
curl -I http://127.0.0.1:8080
```

La respuesta HTTP debe indicar que el servicio responde correctamente.

### Almacenamiento y respaldos

Para revisar los volúmenes:

```bash
sudo lvs
sudo vgs
```

Para comprobar el montaje:

```bash
findmnt /srv/respaldos
```

Para revisar el temporizador:

```bash
systemctl list-timers respaldo.timer
```

El temporizador de respaldo se encuentra activo y habilitado.

### Docker

Para comprobar el contenedor:

```bash
sudo docker ps
```

Para revisar el usuario con el que se ejecuta:

```bash
sudo docker exec estado-c id
```

El contenedor utiliza el usuario sin privilegios `nobody`, con UID y GID 65534.

Para revisar sus recursos:

```bash
sudo docker stats --no-stream estado-c
```

El contenedor tiene un límite de memoria configurado de 128 MiB.

### Restauración

Se realizaron pruebas de `scripts/restaurar.sh` dentro del contenedor aislado `pruebas-restaurar`, utilizando Ubuntu 24.04 y datos ficticios.

Durante las pruebas:

- Se verificó la sintaxis del script.
- Se listaron las instantáneas disponibles.
- Se restauró un archivo desde una instantánea específica.
- Se probó la restauración utilizando el enlace `ultimo`.
- Se comprobó que un archivo fuera de la ruta de prueba permaneciera intacto.

Estas pruebas validan el funcionamiento del script de restauración en el entorno aislado. No equivalen a una prueba completa de recuperación del almacenamiento real del servidor.

## SUID encontrados

Se realizó el inventario de archivos con permiso SUID mediante:

```bash
sudo find / -xdev -type f -perm -4000 -print 2>/dev/null | sort
```

Entre los archivos encontrados fuera de las rutas habituales `/usr/bin` y `/usr/lib` se identificaron:

| Ruta | Observación |
|---|---|
| `/usr/lib/cargo/bin/su` | Binario ubicado en la ruta de herramientas de Cargo |
| `/usr/lib/cargo/bin/sudo` | Binario ubicado en la ruta de herramientas de Cargo |
| `/var/lib/containerd/io.containerd.snapshotter.v1.overlayfs/snapshots/5/fs/usr/bin/chfn` | Archivo dentro de una capa de contenedor |
| `/var/lib/containerd/io.containerd.snapshotter.v1.overlayfs/snapshots/5/fs/usr/bin/chsh` | Archivo dentro de una capa de contenedor |
| `/var/lib/containerd/io.containerd.snapshotter.v1.overlayfs/snapshots/5/fs/usr/bin/gpasswd` | Archivo dentro de una capa de contenedor |
| `/var/lib/containerd/io.containerd.snapshotter.v1.overlayfs/snapshots/5/fs/usr/bin/mount` | Archivo dentro de una capa de contenedor |
| `/var/lib/containerd/io.containerd.snapshotter.v1.overlayfs/snapshots/5/fs/usr/bin/newgrp` | Archivo dentro de una capa de contenedor |
| `/var/lib/containerd/io.containerd.snapshotter.v1.overlayfs/snapshots/5/fs/usr/bin/passwd` | Archivo dentro de una capa de contenedor |
| `/var/lib/containerd/io.containerd.snapshotter.v1.overlayfs/snapshots/5/fs/usr/bin/su` | Archivo dentro de una capa de contenedor |
| `/var/lib/containerd/io.containerd.snapshotter.v1.overlayfs/snapshots/5/fs/usr/bin/umount` | Archivo dentro de una capa de contenedor |

Los archivos ubicados en las rutas de `containerd` pertenecen a una capa del sistema de archivos de un contenedor. No corresponden directamente a los binarios instalados en las rutas principales del sistema anfitrión.

Los permisos SUID deben analizarse según el paquete y su función. No se modificaron únicamente por aparecer en el inventario.

## Hardening

Se realizó una auditoría de seguridad con Lynis para comparar el estado inicial del servidor con el estado final después de las medidas aplicadas.

- Índice de hardening de línea base: **58**
- Índice de hardening final: **59**

El resultado muestra una mejora de un punto en el índice de hardening.

En el informe final permanece la advertencia `PKGS-7392`, relacionada con paquetes vulnerables. También se identificó que algunos paquetes del kernel quedaron retenidos por el sistema de actualizaciones. No se forzó su actualización ni se realizó un reinicio innecesario.

Los informes se encuentran en:

```text
docs/lynis-linea-base.txt
docs/lynis-final.txt
```

### Cambio 1: Parámetros de seguridad del kernel

- **Qué se cambió:** se aplicaron parámetros de seguridad mediante `config/sysctl.d/90-endurecimiento.conf`:
  - `kernel.kptr_restrict=2`
  - `kernel.dmesg_restrict=1`
  - `fs.suid_dumpable=0`
- **Por qué:** limitar la exposición de información del kernel y evitar la generación de archivos de volcado SUID.
- **Cómo se comprobó:** se revisaron los valores de los parámetros y se incluyeron en la configuración de hardening del proyecto.

### Cambio 2: Actualización selectiva de paquetes

- **Qué se cambió:** se realizaron actualizaciones selectivas de paquetes disponibles, sin forzar la actualización de los paquetes del kernel retenidos.
- **Por qué:** mantener el sistema actualizado y reducir riesgos conocidos sin realizar cambios innecesarios que pudieran afectar el funcionamiento del servidor.
- **Cómo se comprobó:** se revisó la política de paquetes y se ejecutó una simulación de actualización con `apt-get -s upgrade`. La simulación mostró que no quedaban actualizaciones ordinarias pendientes, aunque los paquetes del kernel continuaban retenidos.

### Cambio 3: Endurecimiento adicional de SSH

- **Qué se preparó:** el archivo `config/ssh/sshd_config.d/10-endurecimiento.conf` contiene opciones de endurecimiento para SSH.
- **Por qué:** reducir intentos de autenticación y desactivar funciones de SSH que no son necesarias para el uso previsto.
- **Cómo se comprobó:** se revisó el archivo de configuración y su sintaxis prevista. La configuración completa no se considera aplicada ni confirmada en el servidor.

Este último cambio queda documentado como preparado, no como una medida completamente implementada. La autenticación por contraseña continúa siendo el acceso confirmado y no se debe desactivar hasta verificar el acceso por llaves.

## Estado final del proyecto

El servidor cuenta con servicios activos, almacenamiento LVM, respaldos automatizados, Docker y resultados de auditoría Lynis documentados.

Se mantienen identificadas las siguientes precauciones:

- UFW permanece inactivo.
- El acceso SSH por llaves no está confirmado.
- El endurecimiento completo de SSH no está aplicado.
- El script de almacenamiento no debe ejecutarse nuevamente sin revisar el disco.
- La advertencia de paquetes vulnerables de Lynis continúa pendiente.
- Las pruebas de restauración realizadas en el contenedor no sustituyen una prueba completa de recuperación del servidor.

El proyecto se documenta con base en los archivos, comandos y resultados revisados durante su desarrollo. La documentación distingue entre los componentes que funcionan, las configuraciones preparadas y las tareas que permanecen pendientes.

