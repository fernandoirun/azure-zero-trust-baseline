**[Read in English](threats.md)** · [Volver al README](../README.es.md)

# Amenazas

Cada caso empieza cuando algo ya ha salido mal y termina con lo que no está cubierto.

Se da por hecho que las seis reglas de acceso están ya en `everyone`. Hasta entonces, cada una protege solo a las personas a las que ha llegado.

## Contraseña robada de un empleado

Con la contraseña no basta, porque toda entrada pide MFA, también desde la oficina (CA02). Los protocolos antiguos, que no saben pedir MFA, están cerrados (CA01). El ladrón tampoco puede registrar su propio móvil como segundo factor, porque eso también pide MFA (CA06).

Si la persona acepta un aviso que no es suyo, el ladrón entra como ella y llega adonde llega ella. Eso no incluye Azure (CA04) ni ningún rol de administrador.

## Engaño con un código de dispositivo

El ladrón llama y dice «escribe este código para entrar en la reunión». Entrar con un código de otro dispositivo está bloqueado (CA05), e intentarlo hace saltar una alerta.

Sí funcionaría una página falsa que se lo pasa todo a la verdadera y se queda con la sesión. Los administradores están cubiertos, porque una passkey no funciona en una página con otra dirección (CA03), pero los demás no. El siguiente paso serían passkeys para todos.

## Sesión robada de un administrador

- Esa cuenta no puede hacer nada hasta que pide el rol. En el nivel 0, además, lo tiene que aprobar otro administrador.
- El rol se quita solo al cabo de una, cuatro u ocho horas. Cuanto más se puede hacer con él, menos dura.
- Dar un rol a mano hace saltar una alerta, aunque sea con PIM y con fecha de fin. También salta con una contraseña nueva para una aplicación, o si alguien toca las reglas de acceso, las de Azure Policy o los registros.

Si el ladrón está dentro mientras el rol está activo, lo tiene él también, el tiempo que dure. En los niveles 1 y 2 no tiene que aprobarlo nadie, así que puede activarlo él solo, y lo único que recibes es un correo.

## Control del repositorio

- Ningún pipeline tiene una contraseña que robar. Entra ID solo acepta el token de un entorno y de la rama principal de este repositorio, así que subir otra rama no basta.
- El pipeline del portal llega al grupo de recursos del portal, a su identidad y a su propio estado. Puede mandar registros al área de trabajo, pero no leerlos ni borrarlos. Ninguno de los dos pipelines puede darse roles de Entra ni permisos de aplicación.
- Cualquier cambio en una regla de acceso o en una alerta manda un correo después, aunque lo haga el pipeline.

Es el caso más serio de todos. El pipeline `security` puede apagar las reglas de acceso y las alertas, porque las gestiona él. Quien aprueba en ese entorno, o administra el repositorio, es nivel 0 y hay que protegerlo como tal. El pipeline del portal puede ejecutar código como si fuera el portal, así que puede leer todos sus documentos.

## Acceso al código del portal

La identidad del portal lee y escribe sus archivos y lee sus secretos. No tiene ningún rol en Entra ID ni puede tocar nada más en Azure. Tampoco tiene salida a internet, salvo a Entra ID y a los nombres de la lista.

El ladrón se queda con los documentos del portal, porque el portal los necesita. Además hay dos formas lentas de sacar datos, poco a poco: `login.microsoftonline.com` es la misma dirección para todas las empresas del mundo, y nadie filtra los nombres que el portal pregunta al DNS.

## Borrado masivo

- Los archivos y el Key Vault guardan un tiempo lo borrado, y el Key Vault no se puede purgar antes.
- Los registros están en otro grupo de recursos, fuera del alcance del pipeline del portal.
- Las reglas de Azure Policy no dejan crear almacenamiento público, claves compartidas o recursos en otra región, cuando cada una ya ha pasado de informar a bloquear.

No hay copia fuera de esta suscripción. Un propietario con tiempo puede borrarlo todo, y borrar el grupo de recursos de seguridad se lleva de una vez los registros, las reglas y las últimas alertas.

## Quedarse fuera por una regla

Dos cuentas de emergencia quedan al margen de todas las reglas, y Terraform se niega a encender una regla sin ellas. Un despliegue nuevo no enciende nada, y el [plan](rollout.es.md) mueve cada regla fase a fase. Apagar una regla siempre está permitido.

Las llaves de esas cuentas hay que probarlas cada 90 días. Si nadie lo hace, puede que no funcionen cuando hagan falta. Además, Microsoft puede añadir sus propias políticas a un tenant, y esas no conocen las excepciones que se ponen aquí.

## Límites

Hay tres cosas que solo puedo saber aplicando esto en un tenant real:

- Si borrar la exportación de registros de Entra ID queda escrito en algún sitio que se pueda vigilar. No he encontrado ningún documento que lo diga. Lo que sí hay es un correo cuando esos registros llevan un día entero callados.
- Cuánto tardan en llegar los primeros eventos en un tenant nuevo. Microsoft dice que hasta tres días.
- Si el límite de Microsoft Graph para el acceso condicional, una petición por segundo, hace lento el primer despliegue o lo hace fallar.
