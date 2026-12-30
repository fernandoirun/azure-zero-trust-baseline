**[Read in English](README.md)**

# azure-zero-trust-baseline

[![ci](https://github.com/fernandoirun/azure-zero-trust-baseline/actions/workflows/ci.yml/badge.svg)](https://github.com/fernandoirun/azure-zero-trust-baseline/actions/workflows/ci.yml)

Terraform para una empresa de 25 personas en Azure, para que una contraseña robada no lo entregue todo. Estar conectado a la red de la empresa no basta para entrar. Cada persona, cada pipeline y cada programa tiene que identificarse y recibe solo lo que necesita, y los administradores lo tienen solo unas horas.

> [!IMPORTANT]
> Esto no se ha aplicado nunca en un tenant real (el espacio propio de una empresa en Microsoft), y Lumen Electrical, la empresa, es inventada. Las [pruebas](#pruebas) se ejecutan con cada cambio, sin cuenta de Azure, y en ese apartado está también lo que no demuestran.

<picture>
  <source media="(min-width: 601px) and (prefers-color-scheme: dark)" srcset="docs/images/access-es-dark.png">
  <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="docs/images/access-es-dark-mobile.png">
  <source media="(max-width: 600px)" srcset="docs/images/access-es-light-mobile.png">
  <img src="docs/images/access-es-light.png" alt="Alguien de la empresa, desde cualquier red, pasa por Entra ID, el servicio de Microsoft para identificarse, para llegar al portal. El portal llega a los documentos y a los secretos por una red privada sin dirección pública. Solo puede llamar a otra empresa a través de un cortafuegos que tiene su nombre en una lista. Los registros van a Microsoft Sentinel, que lanza seis alertas, y decide una persona.">
</picture>

[Capas](#capas) · [Decisiones](#decisiones) · [Pruebas](#pruebas) · [Pruébalo](#pruébalo-sin-cuenta-de-azure) · [Cuánto cuesta](#cuánto-cuesta) · [Límites](#límites)

## Capas

<picture>
  <source media="(min-width: 601px) and (prefers-color-scheme: dark)" srcset="docs/images/layers-es-dark.png">
  <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="docs/images/layers-es-dark-mobile.png">
  <source media="(max-width: 600px)" srcset="docs/images/layers-es-light-mobile.png">
  <img src="docs/images/layers-es-light.png" alt="Un administrador aplica 1-foundation a mano mientras otro lee el plan. Un administrador aprueba cada despliegue de 2-security y quien lleva el portal aprueba cada despliegue de 3-portal. Las dos se despliegan desde GitHub sin contraseña.">
</picture>

- [`1-foundation`](1-foundation): quién puede ser administrador y durante cuánto tiempo, qué puede tocar cada pipeline, las reglas de Azure Policy y los registros. Esta capa no la ejecuta ningún pipeline.
- [`2-security`](2-security): las alertas y las reglas de acceso, que Microsoft llama acceso condicional. Su pipeline puede apagar las dos cosas, así que hay que protegerlo como a un administrador.
- [`3-portal`](3-portal): el portal, sus documentos y su red. Su pipeline puede romper el portal y leer sus documentos. También puede cortar sus registros, pero entonces llega un correo. No puede quitar una regla de Azure Policy ni borrar los registros ya guardados.

Ninguno de los dos pipelines puede darse un rol. El flujo de despliegue todavía no está escrito: de momento solo existe la identidad que usaría cada uno, con lo que puede hacer.

## Decisiones

### Administradores temporales

Por defecto, los administradores no tienen el rol. Lo tiene un grupo vacío, y para entrar en él hay que pedírselo a PIM, la herramienta de Microsoft para prestar un rol un rato. PIM exige un segundo factor (MFA) y un motivo, y cuanto más permite hacer el rol, menos dura el préstamo. El de Global Administrator dura una hora como mucho:

```hcl
tier0 = {
  what        = "Identity and the whole subscription"
  max         = "PT1H"
  approval    = true # by another tier 0 administrator
  entra_roles = ["Global Administrator"]
  # …
}
```

Cada administrador debería tener una cuenta aparte para esto. Así, con la que usa para leer el correo no se puede llegar a administrador.

[`1-foundation/admins.tf`](1-foundation/admins.tf)

### Cuentas de emergencia

Dos cuentas de emergencia quedan fuera de todas las reglas de acceso, porque algún día una regla estará mal. Las crea una persona a mano: si las gestionara Terraform, quien controlara Terraform las tendría también. Terraform solo las mira, y se niega a encender una regla si no están listas:

```hcl
precondition {
  condition     = var.rollout[each.key] == "off" || length(local.emergency.members) >= 2
  error_message = "The emergency group needs at least two accounts."
}
```

Con el `"off" ||`, una regla se puede apagar aunque las cuentas no estén listas.

[`2-security/conditional-access.tf`](2-security/conditional-access.tf)

### Reglas de acceso

Una regla de acceso puede dejar fuera a toda una empresa en un segundo, así que un despliegue nuevo no enciende ninguna. Cada una de las seis tiene su fase (`off`, `report_only`, `pilot` o `everyone`) y empieza en una de las dos primeras. El plan es moverlas paso a paso, con una pull request para cada uno. Hay una que no se puede ensayar, porque Entra ID no evalúa ese tipo de regla en modo de solo informe, y el código no admite esa fase para ella.

[Cómo desplegarlo sin dejar a todo el mundo fuera](docs/rollout.es.md)

### Cortafuegos

Los datos del portal no tienen dirección pública, y el portal solo puede hablar con ellos y con Entra ID. Azure mantiene la lista de direcciones de Entra ID, así que basta una regla de red gratuita. Si un día el portal tiene que llamar a un proveedor, hará falta un cortafuegos, que lee nombres además de direcciones. Solo se crea cuando hay un nombre en esta lista:

```hcl
allowed_hosts = ["api.supplier.example"]
```

Esa línea cuesta unos 270 € al mes. Por defecto, la lista está vacía.

[`3-portal/network.tf`](3-portal/network.tf)

### Contraseñas y claves

GitHub despliega con un token, sin contraseña. Entra ID solo lo acepta de un entorno y de la rama principal de un repositorio, al que reconoce por sus números permanentes. Quedarse con el nombre del repositorio no sirve para entrar. El estado de Terraform no se abre con ninguna clave, y cada pipeline solo puede abrir su propio contenedor.

El portal se identifica con su identidad administrada, una cuenta que cuida Azure, así que no hay ningún secreto que renovar. El Key Vault está vacío a propósito: está para el primer proveedor que mande una contraseña.

[`1-foundation/pipelines.tf`](1-foundation/pipelines.tf) · [`1-foundation/portal-identity.tf`](1-foundation/portal-identity.tf)

## Las seis alertas

Son seis reglas en Sentinel, para cosas que no deberían pasar nunca en un día normal. El texto de cada alerta dice qué hacer primero.

| Alerta | Qué ve |
|---|---|
| [Cuenta de emergencia usada](detections/emergency-account-used) | Alguien ha entrado, o lo ha intentado, con una de las dos cuentas de emergencia |
| [Reglas de acceso cambiadas](detections/conditional-access-changed) | Cualquier cambio en una política de acceso condicional, aunque lo haga el pipeline |
| [Privilegio dado fuera de PIM](detections/privilege-outside-pim) | Alguien es administrador sin haberlo pedido |
| [Poder repartido](detections/power-handed-out) | Un rol dado con PIM sin que nadie lo pida, un cambio en las reglas del propio PIM, alguien que toma el control de todas las suscripciones o una entrada nueva a una aplicación |
| [Entrada con código de dispositivo](detections/device-code-sign-in) | El truco de «escribe este código para entrar en la reunión» |
| [Un control cambiado en Azure](detections/controls-changed-in-azure) | Roles, reglas de Azure Policy, red o registros tocados fuera de los pipelines, o borrados por quien sea |

En cada carpeta están la consulta, la regla y los eventos con los que se prueba, tanto de ataques como de días normales. Sentinel abre un incidente pero no avisa a nadie, así que otra regla manda un correo cada vez que salta una de las seis.

Como alguien podría apagar también estas alertas, hay once más que no pasan por Sentinel. Mandan un correo si alguien toca una exportación de registros, una de las seis reglas o la que manda los correos, borra el área de trabajo o una de estas alertas, desconecta Sentinel o silencia sus incidentes, aunque lo haga un pipeline. La exportación de Entra ID no la ven. Para esa hay una última regla, que salta cuando pasan 24 horas sin una sola entrada ni un solo cambio.

## Pruebas

Se ejecutan con cada cambio, en una máquina limpia, **sin cuenta ni credenciales de Azure**. Contando los errores a propósito y los scripts, aquí hay más líneas de comprobaciones que de configuración.

| Qué se comprueba | Cómo |
|---|---|
| La configuración | `terraform test`, con las tres capas planificadas contra proveedores simulados |
| Todos los tipos de recurso | [Reglas](scripts/plan_rules.py) sobre el plan entero. Cada tipo de recurso tiene su regla o está en una lista corta de inofensivos, y uno nuevo cuenta como fallo |
| Las propias pruebas | [145 errores hechos a propósito](testing/mutations), de uno en uno, como una exclusión que falta o un rol demasiado grande. Con cada uno tiene que fallar alguna comprobación, y con el error que se esperaba |
| Las alertas | El [motor de Kusto de la propia Microsoft](scripts/run_detections.py), que ejecuta el lenguaje de consultas de Sentinel, con 64 eventos inventados: 50 tienen que dar alerta y 14 no. Después se estropea cada regla a propósito, y se quita cada nombre de sus listas, y la prueba tiene que fallar |
| Las reglas de Azure Policy | Comparadas con [las definiciones de Microsoft](scripts/check_policies.py), fijadas a un commit. Tienen que existir y aceptar los valores que se usan aquí |
| Los errores habituales | TFLint y Trivy. Los avisos que no se atienden están [escritos con su motivo](.trivyignore.yaml) |

Los proveedores simulados aceptan cosas que Azure rechazaría, como un nombre ya cogido o una región sin ese servicio, y no se enteran de que falta un permiso. Los eventos inventados tienen la forma que dice la documentación de Microsoft, pero no están copiados de un registro real. El primer `apply` de verdad encontrará algo, así que la [guía de despliegue](docs/rollout.es.md) va despacio.

## Pruébalo sin cuenta de Azure

Hacen falta Terraform 1.17 y Python 3.11 o posterior (`python3` en Linux y macOS). No crea nada ni pide ninguna contraseña. La primera vez descarga unos 70 MB, que ocupan unos 300 MB en el disco.

```bash
git clone https://github.com/fernandoirun/azure-zero-trust-baseline
cd azure-zero-trust-baseline
terraform -chdir=2-security init -backend=false
terraform -chdir=2-security test
python scripts/plan_rules.py 2-security
python scripts/mutate.py 2-security
```

Las alertas necesitan Docker, para el emulador de Microsoft:

```bash
docker run -d -e ACCEPT_EULA=Y -m 4G -p 127.0.0.1:8080:8080 mcr.microsoft.com/azuredataexplorer/kustainer-linux
python scripts/run_detections.py
```

## Cuánto cuesta

Precios de lista en France Central a 24 de diciembre de 2026, sin IVA, calculados y no facturados:

| | Al mes |
|---|---|
| Portal, red privada, documentos y Key Vault | unos 27 € |
| Lo mismo, cuando tenga que llamar a otra empresa | unos 297 € |
| Registros y alertas, para 25 personas | unos 3 €, estimado |

La estimación de los registros es sin el cortafuegos, que escribe mucho más. Las licencias no están incluidas. El acceso condicional necesita Entra ID P1, que viene en Microsoft 365 Business Premium. PIM necesita P2, solo para las cuatro o cinco personas que administran o aprueban.

## Límites

- No hay ninguna aplicación dentro del portal. Esto monta la aplicación web vacía y lo que la protege. Cómo publicar algo en ella no está resuelto, porque su sitio de publicación está cerrado para todos.
- Comprueba quién eres, pero no puede saber si tu portátil está infectado. De eso se encarga Intune, y es el hueco más grande que hay aquí.
- No hay reglas para el riesgo de usuario ni para el de inicio de sesión. Esas políticas necesitan P2 para todos.
- Una sesión robada sigue sirviendo hasta que caduca o alguien la anula. Para atarla al dispositivo hacen falta dispositivos registrados, y eso es otro proyecto.
- No se leen las entradas de fondo, las que hace una aplicación para renovar una sesión. Para 25 personas ese registro costaría unos 13 € al mes. Una sesión robada de una cuenta de emergencia que solo se renueva no haría saltar ninguna alerta.
- Un Global Administrator puede deshacerlo todo, aunque el rol se presta solo una hora y las dos cuentas de emergencia hacen saltar una alerta cuando entran.
- El portal no tiene cortafuegos de aplicación web. Solo llega a él gente de la empresa, después de identificarse.

En [Amenazas](docs/threats.es.md) hay siete casos, con lo que frena a cada uno y lo que no.

## Quién ha hecho esto

[Fernando Irún](https://github.com/fernandoirun). Hice siete meses de prácticas en seguridad en la nube, con identidad y Zero Trust, y construyo agentes y automatizaciones para pequeñas empresas en [Legium](https://legium.studio). Nada de lo que hay aquí sale de esas prácticas: todo viene de documentación pública, casi toda de Microsoft.

Licencia MIT.
