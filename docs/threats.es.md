**[Read in English](threats.md)** · [Volver al README](../README.es.md)

# Qué puede salir mal, qué lo frena y qué queda

El punto de partida es que ya hay alguien dentro. Cada caso dice qué tiene el ladrón, qué lo frena y, al final, qué no lo frena.

Se da por hecho que las seis reglas de acceso están ya en `everyone`. Hasta entonces, cada una protege solo a las personas a las que ha llegado.

## Tiene la contraseña de un empleado

- No le basta: toda entrada pide MFA, también desde la oficina (CA02).
- Los protocolos antiguos, que no saben pedir MFA, están cerrados (CA01).
- No puede registrar su propio móvil como segundo factor: eso también pide MFA (CA06).

**Qué queda.** Si la persona acepta un aviso que no es suyo, el ladrón entra como ella. Llega adonde llega esa persona: no a Azure (CA04), ni a ningún rol de administrador.

## Llama y dice «escribe este código para entrar en la reunión»

- Entrar con un código de otro dispositivo está bloqueado (CA05), e intentarlo hace saltar una alerta.

**Qué queda.** Una página falsa que se lo pasa todo a la verdadera y se queda con la sesión. Los administradores están cubiertos, porque una passkey no funciona en una página con otra dirección (CA03). Los demás, no. El siguiente paso serían passkeys para todos.

## Tiene la sesión de un administrador

- Esa cuenta no puede hacer nada hasta que pide el rol. En el nivel 0, además, lo tiene que aprobar otro administrador.
- El rol se va solo al cabo de una, cuatro u ocho horas, menos cuanto más se puede hacer con él.
- Dar un rol a mano a quien sea hace saltar una alerta, aunque sea con PIM y con fecha de fin. También una contraseña nueva para una aplicación, o tocar las reglas de acceso, las de Azure Policy o los registros.

**Qué queda.** Si está dentro mientras el rol está activo, lo tiene él también, el tiempo que dure. En los niveles 1 y 2 no aprueba nadie, así que un ladrón con la sesión puede activarlo solo: te avisa un correo. Una alerta no impide nada.

## Controla el repositorio

- Ningún pipeline tiene una contraseña que robar. Entra ID solo acepta el token de un entorno y de la rama principal de este repositorio, así que subir otra rama no basta.
- El pipeline del portal llega al grupo de recursos del portal, a su identidad y a su propio estado, y puede mandar registros al área de trabajo, no leerlos ni borrarlos. Ninguno de los dos puede darse roles de Entra ni permisos de aplicación.
- Cualquier cambio en una regla de acceso o en una alerta manda un correo, aunque lo haga el pipeline.

**Qué queda.** Es el caso más serio de todos. El pipeline `security` puede apagar las reglas de acceso y las alertas: tiene que poder, porque las gestiona. Quien aprueba en ese entorno, o administra el repositorio, es nivel 0 y hay que protegerlo como tal. El pipeline del portal puede ejecutar código como si fuera el portal, así que puede leer todos sus documentos. El correo avisa después.

## Entra en el código del portal

- La identidad del portal lee y escribe sus archivos y lee sus secretos. No tiene ningún rol en Entra ID ni puede tocar nada más en Azure.
- No tiene salida a internet, salvo a Entra ID y a los nombres de la lista.

**Qué queda.** Tiene los documentos del portal, porque el portal los necesita. Y dos salidas lentas: `login.microsoftonline.com` es la misma dirección para todas las empresas del mundo, y nadie filtra los nombres que el portal pregunta al DNS. Un ladrón con paciencia puede usar cualquiera de las dos para sacar datos poco a poco.

## Alguien lo borra todo

- Los archivos y el Key Vault guardan un tiempo lo borrado, y el Key Vault no se puede purgar antes.
- Los registros están en otro grupo de recursos, fuera del alcance del pipeline del portal.
- Las reglas de Azure Policy se niegan a crear almacenamiento público, claves compartidas o recursos en otra región, cuando cada una haya pasado de informar a bloquear.

**Qué queda.** No hay copia fuera de esta suscripción. Un propietario con tiempo puede terminar el trabajo, y borrar el grupo de recursos de seguridad se lleva de una vez los registros, las reglas y las últimas alertas.

## Nos dejamos fuera nosotros

- Dos cuentas de emergencia quedan al margen de todas las reglas, y Terraform se niega a encender una regla sin ellas.
- Un despliegue nuevo no enciende nada, y el [plan](rollout.es.md) mueve cada regla fase a fase.
- Apagar una regla siempre está permitido.

**Qué queda.** Si nadie prueba las llaves cada 90 días, un día no funcionarán. Microsoft puede añadir sus propias políticas a un tenant, y esas no conocen nuestras excepciones.

## Lo que no sabemos

- Si borrar la exportación de registros de Entra ID queda escrito en algún sitio que podamos vigilar. No encontramos ningún documento que lo diga. Lo que sí hay es un correo cuando esos registros llevan un día entero callados.
- Cuánto tardan en llegar los primeros eventos en un tenant nuevo. Microsoft dice que hasta tres días.
- Si el límite de Microsoft Graph para el acceso condicional, una petición por segundo, hace lento el primer despliegue o lo hace fallar.

Esto solo se sabe con un tenant real.
