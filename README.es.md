**[Read in English](README.md)**

# azure-zero-trust-baseline

[![ci](https://github.com/fernandoirun/azure-zero-trust-baseline/actions/workflows/ci.yml/badge.svg)](https://github.com/fernandoirun/azure-zero-trust-baseline/actions/workflows/ci.yml)

Terraform para una empresa de 25 personas en Azure, para que una contraseña robada no lo entregue todo. **Aquí estar dentro de la red no demuestra nada.** Cada persona, cada pipeline y cada programa tiene que decir quién es y recibe solo lo que necesita. Los administradores, además, solo durante unas horas.

> [!IMPORTANT]
> Esto no se ha aplicado nunca en un tenant real (el espacio propio de una empresa en Microsoft), y Lumen Electrical, la empresa, es inventada. Lo que se comprueba en cada cambio, sin cuenta de Azure, está [más abajo](#qué-se-comprueba), junto a lo que eso no demuestra.

<picture>
  <source media="(min-width: 601px) and (prefers-color-scheme: dark)" srcset="docs/images/access-es-dark.png">
  <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="docs/images/access-es-dark-mobile.png">
  <source media="(max-width: 600px)" srcset="docs/images/access-es-light-mobile.png">
  <img src="docs/images/access-es-light.png" alt="Alguien de la empresa, desde cualquier red, pasa por Entra ID, el servicio de Microsoft para identificarse, para llegar al portal. El portal llega a los documentos y a los secretos por una red privada sin dirección pública. Solo puede llamar a otra empresa a través de un cortafuegos que tiene su nombre en una lista. Los registros van a Microsoft Sentinel, que lanza seis alertas, y decide una persona.">
</picture>

[Tres capas](#tres-capas-y-ningún-pipeline-se-da-más-poder) · [Cinco decisiones](#cinco-decisiones-y-por-qué) · [Qué se comprueba](#qué-se-comprueba) · [Pruébalo](#pruébalo-sin-cuenta-de-azure) · [Cuánto cuesta](#cuánto-cuesta) · [Límites](#lo-que-no-hace)

## Tres capas, y ningún pipeline se da más poder

<picture>
  <source media="(min-width: 601px) and (prefers-color-scheme: dark)" srcset="docs/images/layers-es-dark.png">
  <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="docs/images/layers-es-dark-mobile.png">
  <source media="(max-width: 600px)" srcset="docs/images/layers-es-light-mobile.png">
  <img src="docs/images/layers-es-light.png" alt="Un administrador aplica 1-foundation a mano mientras otro lee el plan. Un administrador aprueba cada despliegue de 2-security y quien lleva el portal aprueba cada despliegue de 3-portal. Las dos se despliegan desde GitHub sin contraseña.">
</picture>

- **[`1-foundation`](1-foundation)** reparte el poder: quién puede ser administrador y cuánto tiempo, qué puede tocar cada pipeline, las reglas de Azure Policy y los registros. No la ejecuta ningún pipeline.
- **[`2-security`](2-security)** decide quién entra y qué nos despierta: las reglas de acceso, que Microsoft llama acceso condicional, y las alertas. Su pipeline puede apagar las dos cosas, así que hay que protegerlo como a un administrador.
- **[`3-portal`](3-portal)** es el portal, sus documentos y su red. Su pipeline puede romper el portal y leer sus documentos, y puede cortar sus registros, aunque entonces llega un correo. No puede darse un rol, quitar una regla de Azure Policy ni borrar los registros ya guardados.

El flujo de despliegue no está escrito todavía. Lo que existe es la identidad que usaría cada pipeline, y lo que puede hacer.

## Cinco decisiones, y por qué

### 1. Administrador durante una hora

Nadie es administrador cuando llega por la mañana. El rol es de un grupo vacío, y en él se entra pidiéndoselo a PIM, la herramienta de Microsoft para prestar un rol un rato. Pide un segundo factor (MFA) y un motivo, y lo presta menos tiempo cuanto más se puede hacer.

```hcl
tier0 = {
  what        = "Identity and the whole subscription"
  max         = "PT1H"
  approval    = true # by another tier 0 administrator
  entra_roles = ["Global Administrator"]
  # …
}
```

Cada administrador debería tener una cuenta aparte para esto, para que la que usa para leer el correo no pueda llegar a administrador.

[`1-foundation/admins.tf`](1-foundation/admins.tf)

### 2. La última llave no está en Terraform

Dos cuentas de emergencia quedan fuera de todas las reglas de acceso, porque algún día una regla estará mal. Las crea una persona a mano: si las gestionara Terraform, quien controlara Terraform tendría también la última llave. Lo que sí hace Terraform es mirarlas, y negarse a encender nada si no están listas:

```hcl
precondition {
  condition     = var.rollout[each.key] == "off" || length(local.emergency.members) >= 2
  error_message = "The emergency group needs at least two accounts."
}
```

El `"off" ||` importa tanto como el resto. El día malo, lo que necesitas es apagar una regla.

[`2-security/conditional-access.tf`](2-security/conditional-access.tf)

### 3. Un despliegue nuevo no enciende nada

Una regla de acceso puede dejar fuera a toda una empresa en un segundo. Cada una de las seis tiene su fase, `off`, `report_only`, `pilot` o `everyone`, y empieza en una de las dos primeras. El plan es moverlas paso a paso, con una pull request para cada uno. Una de ellas no se puede ensayar, porque Entra ID no evalúa ese tipo de regla en modo de solo informe, y el código rechaza esa fase para ella.

[Cómo desplegarlo sin dejar a todo el mundo fuera](docs/rollout.es.md)

### 4. Sin cortafuegos hasta que haya un nombre que leer

Los datos del portal no tienen dirección pública, y el portal solo puede hablar con ellos y con Entra ID. Azure mantiene la lista de direcciones de Entra ID, así que basta una regla de red gratuita. El día que tenga que llamar a un proveedor, las direcciones ya no bastan y hay que leer nombres. Entonces, y solo entonces, aparece el cortafuegos:

```hcl
allowed_hosts = ["api.supplier.example"]
```

Esa línea cuesta unos 270 € al mes. Por defecto, la lista está vacía.

[`3-portal/network.tf`](3-portal/network.tf)

### 5. Ninguna contraseña que robar

- GitHub despliega con un token que Entra ID solo acepta de un entorno y de la rama principal de un repositorio, por sus números permanentes. Quedarse con el nombre del repositorio no sirve para entrar.
- El estado de Terraform no se abre con ninguna clave. Cada pipeline abre su propio contenedor y ningún otro.
- El portal demuestra quién es con su identidad administrada, una cuenta que cuida Azure, así que no hay ningún secreto que renovar.
- El Key Vault está vacío a propósito. Está para el primer proveedor que mande una contraseña.

[`1-foundation/pipelines.tf`](1-foundation/pipelines.tf) · [`1-foundation/portal-identity.tf`](1-foundation/portal-identity.tf)

## Las seis alertas

Seis reglas en Sentinel, para lo que nunca debería pasar un día normal. Cada una dice en su propio texto qué hacer primero, porque quien la lea a las tres de la mañana no va a buscar un documento.

| Alerta | Qué ve |
|---|---|
| [Cuenta de emergencia usada](detections/emergency-account-used) | Alguien ha entrado, o lo ha intentado, con una de las últimas llaves |
| [Reglas de acceso cambiadas](detections/conditional-access-changed) | Cualquier cambio en una política de acceso condicional, aunque lo haga el pipeline |
| [Privilegio dado fuera de PIM](detections/privilege-outside-pim) | Un administrador que no lo ha pedido |
| [Poder repartido](detections/power-handed-out) | Un rol dado con PIM sin que nadie lo pida, un cambio en las reglas del propio PIM, alguien que toma el control de todas las suscripciones o una entrada nueva a una aplicación |
| [Entrada con código de dispositivo](detections/device-code-sign-in) | El truco de «escribe este código para entrar en la reunión» |
| [Un control cambiado en Azure](detections/controls-changed-in-azure) | Roles, reglas de Azure Policy, red o registros tocados fuera de los pipelines, o borrados por quien sea |

Cada carpeta tiene la consulta, la regla y los eventos con los que se prueba: ataques que tienen que hacerla saltar y días normales que no. Sentinel abre un incidente y no avisa a nadie, así que otra regla manda un correo cada vez que salta una de las seis.

¿Y quién vigila la alarma? Hay once alertas más que no pasan por Sentinel. Mandan un correo si alguien toca una exportación de registros, una de las seis reglas o la que manda los correos, borra el área de trabajo o una de estas alertas, desconecta Sentinel o silencia sus incidentes, aunque lo haga un pipeline. La exportación de Entra ID queda fuera de su alcance, así que una última regla nota el silencio, un día después: 24 horas sin una sola entrada ni un solo cambio.

## Qué se comprueba

En cada cambio, en una máquina limpia, **sin cuenta ni credenciales de Azure**:

| Lo que se dice aquí | Cómo se comprueba |
|---|---|
| La configuración es lo que dice ser | `terraform test`, con las tres capas planificadas contra proveedores simulados |
| Ningún tipo de recurso se queda sin revisar | [Reglas](scripts/plan_rules.py) sobre el plan entero. Cada tipo de recurso tiene su regla o está en una lista corta de inofensivos, y un tipo nuevo es un fallo |
| Las pruebas sirven de algo | [145 errores hechos a propósito](testing/mutations), de uno en uno: una exclusión que falta, un rol demasiado grande, una puerta abierta. Hay que cazarlos todos, y por el motivo correcto |
| Las alertas saltan cuando deben | El [motor de Kusto de la propia Microsoft](scripts/run_detections.py), que ejecuta el lenguaje de consultas de Sentinel, con 64 eventos inventados: 50 tienen que dar alerta y 14 no. Después se estropea cada regla a propósito, y se quita cada nombre de sus listas, y tiene que dejar de pasar |
| Las reglas de Azure Policy existen y aceptan nuestros valores | Comparadas con [las definiciones de Microsoft](scripts/check_policies.py), fijadas a un commit |
| Se buscan los errores habituales | TFLint y Trivy. Los avisos que decidimos no atender están [escritos con su motivo](.trivyignore.yaml) |

**Lo que esto no demuestra.** Un proveedor simulado acepta cosas que Azure rechazaría: un nombre ya cogido, un permiso que aún falta, una región sin ese servicio. Los eventos inventados tienen la forma que dice la documentación de Microsoft, no están copiados de un registro real. El primer `apply` de verdad encontrará algo, y por eso la [guía de despliegue](docs/rollout.es.md) va despacio.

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

## Lo que no hace

- **No hay ninguna aplicación dentro del portal.** Esto monta la aplicación web vacía y lo que la protege. Cómo publicar algo en ella no está resuelto: su sitio de publicación está cerrado para todos.
- **No mira el ordenador.** Sabe quién eres, no si tu portátil está infectado. Eso es Intune, y es el hueco más grande que hay aquí.
- **No reacciona al riesgo.** Las políticas de riesgo de usuario y de inicio de sesión necesitan P2 para todos.
- **Una sesión robada sigue sirviendo** hasta que caduca o alguien la anula. Atarla al dispositivo necesita dispositivos registrados, que es otro proyecto.
- **No lee las entradas de fondo**, las que hace una aplicación para renovar una sesión. Para 25 personas ese registro costaría unos 13 € al mes. Una sesión robada de una cuenta de emergencia que solo se renueva no haría saltar ninguna alerta.
- **Un Global Administrator puede deshacerlo todo.** Por eso el rol se presta una hora, y por eso las dos cuentas de emergencia hacen saltar una alerta cuando entran.
- **El portal no tiene cortafuegos de aplicación web.** Solo llega a él gente de la empresa, después de identificarse.

[Qué puede salir mal, qué lo frena y qué queda](docs/threats.es.md)

## Quién ha hecho esto

[Fernando Irún](https://github.com/fernandoirun). Hice siete meses de prácticas en seguridad en la nube, con identidad y Zero Trust, y construyo agentes y automatizaciones para pequeñas empresas en [Legium](https://legium.studio). Nada de lo que hay aquí sale de esas prácticas: todo viene de documentación pública, casi toda de Microsoft.

Está escrito con Claude Code. Yo decido qué tiene que hacer y qué no debe hacer nunca. Lo que escribe una IA parece correcto antes de serlo, y por eso aquí hay más líneas de comprobaciones (pruebas, errores a propósito y scripts) que de configuración.

Licencia MIT.
