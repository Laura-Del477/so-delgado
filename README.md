# Mi servidor en producción

Proyecto de Infraestructura de Sistemas Operativos.

## 1. Objetivo

Implementar y comprobar en Ubuntu Server un entorno de servidor con usuarios y permisos, servicios administrados por systemd, almacenamiento para respaldos, un componente aislado con Docker y medidas básicas de endurecimiento.

Este documento describe el estado real alcanzado en la máquina virtual. No todos los scripts del proyecto deben ejecutarse nuevamente: algunos pasos ya están configurados manualmente y otros requieren precauciones antes de aplicarse.

## 2. Entorno de trabajo

- Sistema operativo: Ubuntu Server 26.04.1 LTS.
- Nombre del equipo: laura-server.
- Usuario administrador de trabajo: laura.
- Entorno virtualizado: VirtualBox.
- Contenedores: Docker.
- Servicios principales: SSH, Apache y estado.

## 3. Usuarios, grupos y permisos

Se configuraron usuarios con responsabilidades diferenciadas:

- Carla: pertenece a los grupos equipo y auditoria.
- Dario: pertenece a los grupos equipo y users.
- Beto: usuario operador con permisos sudo limitados.
- estado: usuario de sistema utilizado por el servicio correspondiente.

El usuario Beto tiene autorizado únicamente el reinicio del servicio SSH mediante:

    /usr/bin/systemctl restart ssh

El directorio compartido /srv/proyecto pertenece a root y al grupo equipo, con permisos de grupo heredables mediante SGID y controles ACL.

Se comprobó la configuración de permisos y el acceso asignado a los usuarios. También se revisaron los archivos con bit SUID como parte de la evaluación de seguridad.

## 4. Servicio administrado con systemd

Se configuró el servicio estado para ejecutarse como usuario de sistema sin privilegios administrativos.

Se revisaron sus condiciones de ejecución y límites de recursos, incluidos MemoryMax y TasksMax. Se comprobó el estado del servicio mediante systemctl.

Comando de consulta:

    systemctl status estado --no-pager

## 5. Servicio web

Apache está instalado y activo.

Se verificó la respuesta local del servidor web con:

    curl -I http://127.0.0.1

La respuesta obtenida fue HTTP 200 OK. La versión comprobada después de las actualizaciones fue Apache 2.4.66.

## 6. Almacenamiento y respaldos

El servidor utiliza volúmenes LVM para separar el almacenamiento de respaldos del sistema principal.

Configuración comprobada:

- Grupo de volúmenes datos.
- Volumen lógico respaldos de 2 GB, montado en /srv/respaldos.
- Snapshot snap_respaldos de 500 MB.
- Grupo de volúmenes respaldo.
- Volumen lógico copias de 2 GB, montado en /srv/copias.

Los puntos de montaje se configuraron con las opciones nosuid, nodev y noexec.

Se configuró y comprobó el mecanismo automático de respaldos mediante un temporizador de systemd. También se realizaron comprobaciones del procedimiento de restauración.

## 7. Componente aislado con Docker

Se configuró un contenedor de servicio llamado estado-c con restricciones de ejecución y recursos.

Durante las comprobaciones se verificó que el proceso dentro del contenedor se ejecutara con el usuario no privilegiado correspondiente.

También se realizaron pruebas de acceso local al servicio.

Existe además un contenedor de pruebas llamado pruebas-restaurar utilizado para las validaciones del procedimiento de restauración. No debe eliminarse ni detenerse durante las comprobaciones actuales.

## 8. Endurecimiento del sistema

Se realizó una auditoría inicial con Lynis y se guardó el resultado en:

    docs/lynis-linea-base.txt

Posteriormente se aplicaron tres parámetros de endurecimiento del kernel mediante:

    config/sysctl.d/90-endurecimiento.conf

Los parámetros aplicados fueron:

- kernel.kptr_restrict = 2
- kernel.dmesg_restrict = 1
- fs.suid_dumpable = 0

Se verificaron sus valores después de aplicar la configuración.

La auditoría final de Lynis registró un índice de endurecimiento de 59, frente a 58 en la auditoría inicial. El resultado final se conserva en:

    docs/lynis-final.txt

La auditoría todavía reportó la advertencia PKGS-7392, relacionada con paquetes vulnerables. Se actualizaron selectivamente los paquetes para los que había versiones candidatas disponibles. Al terminar las comprobaciones, la simulación de actualización indicó que quedaban tres paquetes de kernel sin actualizar:

- linux-generic
- linux-headers-generic
- linux-image-generic

No se forzó su instalación ni se realizó un reinicio como parte de estas tareas.

También permaneció la advertencia NAME-4210, relacionada con la información de versión de BIND visible en su banner.

## 9. Aspectos pendientes y precauciones

La configuración del servidor no debe confundirse con una instalación desde cero. Antes de repetir cualquier procedimiento hay que revisar el estado actual de la máquina virtual.

Aspectos que permanecen pendientes o que no deben darse por aplicados:

- SSH todavía permite autenticación por contraseña. No se debe deshabilitar hasta instalar y probar una clave SSH en una segunda conexión.
- UFW permanece inactivo. No se debe activar una configuración de firewall sin revisar las reglas y comprobar que no se pierda el acceso SSH.
- El archivo de configuración de endurecimiento SSH del proyecto no debe considerarse aplicado solo por existir.
- No se ha aplicado de forma completa el script general de endurecimiento.
- Los tres paquetes de kernel indicados anteriormente quedaron pendientes de actualización.

### Precauciones con los scripts

No ejecutar todos los scripts en orden ni repetirlos sin revisar su contenido.

- scripts/01-ssh.sh: puede cambiar la autenticación SSH. No ejecutarlo hasta tener una clave probada y una segunda conexión disponible.
- scripts/04-servicio.sh: puede modificar reglas del firewall. Revisar antes de ejecutarlo.
- scripts/05-almacenamiento.sh: no ejecutarlo en esta máquina virtual. Su configuración de discos no corresponde a los volúmenes LVM que ya están montados y podría afectar los datos.
- scripts/07-hardening.sh: no ejecutarlo completo sin revisar cada cambio, especialmente los relacionados con SSH.
- Los demás scripts también deben revisarse antes de repetir una configuración que ya está implementada.

## 10. Comprobaciones útiles

Consultar los servicios principales:

    systemctl is-active estado apache2 ssh docker respaldo.timer

Consultar el almacenamiento:

    sudo lvs
    sudo vgs
    findmnt /srv/respaldos
    findmnt /srv/copias

Consultar la respuesta del servidor web:

    curl -I http://127.0.0.1

Consultar los parámetros de endurecimiento:

    sysctl kernel.kptr_restrict
    sysctl kernel.dmesg_restrict
    sysctl fs.suid_dumpable

Consultar el estado de Lynis:

    sudo lynis audit system

## 11. Documentación

Los archivos de documentación y resultados de auditoría se encuentran en la carpeta docs.

Los archivos de configuración están en config y los procedimientos automatizados están en scripts.

Antes de entregar el proyecto se debe revisar que la documentación coincida con las comprobaciones realizadas en la máquina virtual y que no se incluyan contraseñas, claves privadas ni archivos de respaldo que no deban compartirse.
