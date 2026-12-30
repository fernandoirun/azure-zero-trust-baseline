**[Read in English](threats.md)** · [Volver al README](../README.es.md)

# Amenazas

Son siete casos, con las seis reglas de acceso ya en `everyone`. Antes de eso solo protegen a algunos.

## Contraseña robada de un empleado

Con la contraseña sola no se entra, porque se pide MFA siempre, también desde la oficina (CA02). Los protocolos que no saben pedirlo están bloqueados (CA01) y para registrar otro móvil hace falta MFA (CA06).

Lo malo es que la persona acepte un aviso que no es suyo. Entonces el ladrón entra como ella, eso sí, sin Azure (CA04) y sin roles de administrador.

## Engaño con un código de dispositivo

Alguien llama y dice «escribe este código para entrar en la reunión». Entrar así está bloqueado (CA05) y además salta una alerta.

Contra un empleado normal sí funciona una página falsa que se lo pasa todo a la verdadera y se queda con la sesión. Los administradores usan passkeys, que en otra dirección no van (CA03). Lo siguiente sería ponérselas a todos.

## Sesión robada de un administrador

La cuenta no puede hacer nada hasta que pide el rol. En el nivel 0 lo aprueba otro administrador y dura una hora. En los niveles 1 y 2 dura cuatro u ocho y no lo aprueba nadie. El ladrón lo puede activar él solo y a ti te llega un correo. Si está dentro mientras hay un rol activo, también lo tiene.

Dar un rol a mano hace saltar una alerta, aunque sea con PIM.

## Control del repositorio

Es el caso más serio. El pipeline `security` lleva las reglas de acceso y las alertas, y las puede apagar. El correo llega cuando ya está hecho. Quien aprueba en ese entorno o administra el repositorio es nivel 0.

El del portal puede ejecutar código como si fuera el portal y leer todos sus documentos. También puede cortar sus registros, aunque entonces llega un correo. Los que ya están guardados no los puede borrar.

No hay ninguna contraseña que robar, y subir otra rama no vale porque Entra ID solo acepta tokens de `main`.

## Acceso al código del portal

El ladrón se lleva los documentos, porque el portal los necesita. Al resto de Azure no llega.

Para sacar datos hay dos caminos lentos. Uno es `login.microsoftonline.com`, que es la misma dirección para todas las empresas del mundo. El otro es el DNS, que no lo filtra nadie.

## Borrado masivo

Lo borrado del almacenamiento y del Key Vault se puede recuperar durante un tiempo, y el pipeline del portal no puede borrar los registros ya guardados. Lo que no hay es copia fuera de la suscripción. Un propietario con tiempo lo borra todo, y con el grupo de recursos de seguridad se van a la vez los registros, las reglas y las últimas alertas.

## Quedarse fuera por una regla

Hay dos cuentas de emergencia fuera de todas las reglas, y sin ellas Terraform no enciende ninguna. Sus llaves hay que [probarlas cada 90 días](rollout.es.md), porque si no puede que un día no funcionen. Las políticas que Microsoft añade por su cuenta no las conocen.

## Lo que no sé sin un tenant real

Si borrar la exportación de registros de Entra ID queda escrito en algún sitio que se pueda vigilar. No he encontrado ningún documento que lo diga. Tampoco sé si el límite de Microsoft Graph para el acceso condicional, una petición por segundo, hace fallar el primer despliegue o solo lo frena.
