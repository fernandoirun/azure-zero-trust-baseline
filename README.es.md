**[Read in English](README.md)**

# azure-zero-trust-baseline

[![ci](https://github.com/fernandoirun/azure-zero-trust-baseline/actions/workflows/ci.yml/badge.svg)](https://github.com/fernandoirun/azure-zero-trust-baseline/actions/workflows/ci.yml)

El Azure de una empresa de 25 personas hecho con Terraform, para que quien robe una contraseña no llegue muy lejos con ella. Estar en la red de la oficina no abre nada, todo el mundo entra con MFA, y el que necesita ser administrador pide el rol, dice para qué y a las pocas horas lo pierde.

Lumen Electrical, la empresa, es inventada, y esto nunca lo he aplicado en un tenant real.

<picture>
  <source media="(min-width: 601px) and (prefers-color-scheme: dark)" srcset="docs/images/access-es-dark.png">
  <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="docs/images/access-es-dark-mobile.png">
  <source media="(max-width: 600px)" srcset="docs/images/access-es-light-mobile.png">
  <img src="docs/images/access-es-light.png" alt="Alguien de la empresa se identifica con Entra ID para llegar al portal, que lee sus documentos y secretos por una red privada y manda sus registros a Microsoft Sentinel.">
</picture>

## Quién entra

Salvo dos cuentas de emergencia, nadie es administrador todo el día. El rol lo tiene un grupo vacío, y cuando te hace falta te metes en él por PIM, con MFA y un motivo. Si es Global Administrator lo tiene que aprobar otro administrador y dura una hora como mucho.

Esas dos cuentas quedan también fuera de las seis políticas de acceso condicional, por si un día una está mal. Se crean a mano, porque si las llevara Terraform las tendría también quien lo controlase. El código solo las mira antes de encender una política:

```hcl
precondition {
  condition     = var.rollout[each.key] == "off" || length(local.emergency.members) >= 2
  error_message = "The emergency group needs at least two accounts."
}
```

El `"off" ||` es para poder apagarla aunque esas cuentas estén mal.

Una política mal puesta deja fuera a toda la empresa en un segundo, y por eso un despliegue nuevo no enciende ninguna. Las vas pasando por `off`, `report_only`, `pilot` y `everyone` en el orden de la [guía de despliegue](docs/rollout.es.md). La de registrar métodos de MFA se salta `report_only`, que Entra ID ahí no la evalúa.

De un portátil infectado aquí no se entera nadie. Es el hueco más grande, y haría falta Intune. En [Amenazas](docs/threats.es.md) hay otros siete casos y por dónde se cuela cada uno.

## El portal

Es una aplicación web vacía, y con el sitio de publicación cerrado para todos no he resuelto cómo meter algo dentro. La página está en internet con Entra ID delante, y los documentos y los secretos no tienen dirección pública. El portal solo puede hablar con ellos y con Entra ID, que con una regla de red sale gratis. Lo caro viene si un día tiene que llamar a un proveedor y hay que filtrar por nombre:

```hcl
allowed_hosts = ["api.supplier.example"]
```

Con esa línea se crea un Azure Firewall de unos 270 € al mes. De serie la lista está vacía, igual que el Key Vault, que es para cuando un proveedor mande una contraseña. El portal usa una identidad administrada.

## Alertas

Son seis reglas de Sentinel, y el texto de cada una dice qué hacer primero:

- [Alguien usa una cuenta de emergencia](detections/emergency-account-used), o lo intenta
- [Cambian las políticas de acceso condicional](detections/conditional-access-changed)
- [Hay un administrador que no ha pasado por PIM](detections/privilege-outside-pim)
- [Se reparten roles o entradas a una aplicación](detections/power-handed-out)
- [Alguien entra con un código de dispositivo](detections/device-code-sign-in)
- [Tocan roles, red o registros en Azure](detections/controls-changed-in-azure) sin pasar por los pipelines, o alguien los borra

Ninguna ve las entradas de fondo que solo renuevan una sesión, ni las de una cuenta de emergencia. Como también se podrían apagar, hay once más fuera de Sentinel que mandan un correo si alguien toca las exportaciones de registros o las reglas, o borra el área de trabajo, aunque sea un pipeline. La exportación de Entra ID no la ven. Para esa llega un aviso si pasan 24 horas sin entradas ni cambios.

## Las tres capas

<picture>
  <source media="(min-width: 601px) and (prefers-color-scheme: dark)" srcset="docs/images/layers-es-dark.png">
  <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="docs/images/layers-es-dark-mobile.png">
  <source media="(max-width: 600px)" srcset="docs/images/layers-es-light-mobile.png">
  <img src="docs/images/layers-es-light.png" alt="1-foundation se aplica a mano mientras otro administrador lee el plan, y 2-security y 3-portal se despliegan desde GitHub después de una aprobación.">
</picture>

- [`1-foundation`](1-foundation): los administradores, los registros, las reglas de Azure Policy y la identidad de cada pipeline. Se aplica a mano, con otra persona leyendo el plan.
- [`2-security`](2-security): el acceso condicional y las alertas. Su pipeline puede apagar las dos cosas y hay que protegerlo como a un administrador.
- [`3-portal`](3-portal): la aplicación web, sus documentos y su red.

El flujo de GitHub que despliega las dos últimas no está escrito. Está la identidad que usaría cada pipeline, sin contraseña, porque Entra ID se fía de un token de GitHub si viene de un entorno concreto y de `main`. El repositorio lo reconoce por su número, que el nombre se lo podría quedar otro.

## Pruebas

Se pasan en cada cambio y no hace falta cuenta de Azure. `terraform test` planifica las tres capas con proveedores simulados, que no se enteran si falta un permiso o si un nombre ya está cogido, y el primer `apply` de verdad encontrará algo. Luego [un script](scripts/plan_rules.py) revisa todos los recursos del plan y otro mete [145 errores](testing/mutations), de uno en uno, por ejemplo una exclusión que falta. Si se cuela uno, falla la CI.

Para probar una capa, con Terraform 1.17 y Python 3.11 o posterior:

```bash
git clone https://github.com/fernandoirun/azure-zero-trust-baseline
cd azure-zero-trust-baseline
terraform -chdir=2-security init -backend=false
terraform -chdir=2-security test
python scripts/plan_rules.py 2-security
python scripts/mutate.py 2-security
```

Las alertas se prueban en el [motor de Kusto de Microsoft](scripts/run_detections.py), que necesita Docker, con eventos inventados de ataques y de días normales:

```bash
docker run -d -e ACCEPT_EULA=Y -m 4G -p 127.0.0.1:8080:8080 mcr.microsoft.com/azuredataexplorer/kustainer-linux
python scripts/run_detections.py
```

## Cuánto cuesta

Calculado con los precios de lista de France Central del 24 de diciembre de 2026, sin IVA:

| | Al mes |
|---|---|
| Portal, red privada, documentos y Key Vault | unos 27 € |
| Lo mismo con el cortafuegos | unos 297 € |
| Registros y alertas para 25 personas, sin el cortafuegos | unos 3 €, estimado |

Las licencias van aparte. El acceso condicional necesita Entra ID P1, que viene en Microsoft 365 Business Premium, y PIM pide P2 para las cuatro o cinco personas que administran o aprueban.

## Autor

[Fernando Irún](https://github.com/fernandoirun). Hago agentes y automatizaciones para pequeñas empresas en [Legium](https://legium.studio). Antes hice siete meses de prácticas entre seguridad en la nube y el SOC, y de ahí no hay nada aquí. Todo sale de documentación pública, casi toda de Microsoft.

Licencia MIT.
