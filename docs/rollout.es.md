**[Read in English](rollout.md)** · [Volver al README](../README.es.md)

# Cómo desplegarlo sin dejar a todo el mundo fuera

Lo peligroso de este proyecto no es el atacante. Es encender una regla de acceso un lunes y descubrir que nadie puede entrar a apagarla. Pasa: en marzo de 2026 una empresa [dejó fuera a todos sus administradores](https://learn.microsoft.com/en-us/answers/questions/5810621/locked-out-due-conditional-access-policy) así, y tardó unas dos semanas en volver a entrar.

Por eso el orden importa más que el código. Nada de esto se ha aplicado en un tenant real: es el plan, no un diario.

Estas son las seis reglas de acceso, con los nombres que se usan abajo:

| Regla | Qué hace |
|---|---|
| CA01 | Bloquea los protocolos antiguos, que no saben pedir MFA |
| CA02 | MFA para todos, desde cualquier sitio |
| CA03 | Administradores: un MFA que no se puede robar con una página falsa, y otra vez cada 4 horas |
| CA04 | Administrar Azure: ese mismo MFA, seas quien seas |
| CA05 | Bloquea entrar con un código de otro dispositivo |
| CA06 | Registrar un método de MFA nuevo pide MFA |

El nivel 0 es quien puede controlar la identidad de todos o la suscripción entera.

## 1. A mano, antes de Terraform

1. **Activa las passkeys y el Temporary Access Pass** en los métodos de autenticación de Entra ID. Este código no lo hace, y sin el segundo CA06 deja a los empleados nuevos sin poder registrarse.
2. **Dos cuentas de emergencia.** Solo en la nube, con el dominio `*.onmicrosoft.com` y Global Administrator siempre activo. Cada una entra con su propia llave FIDO2, guardada en un sitio distinto y de un tipo que los administradores no usen a diario. Sus identificadores son `emergency_account_ids`.
3. **Su grupo.** Asignable a roles, que solo se puede elegir al crearlo. Mete las dos cuentas y a nadie más. Su identificador es `emergency_group_id`.
4. **Entra con las dos** y comprueba que las dos son Global Administrator. Una cuenta de emergencia que nadie ha probado puede no funcionar. Repítelo cada 90 días.
5. **Una cuenta aparte para cada administrador**, con una passkey o Windows Hello ya registrado. Un Temporary Access Pass no basta para CA03 y CA04.
6. **Dos grupos más**: quién puede abrir el portal, y las pocas personas que probarán cada regla antes que los demás.

Terraform lee el grupo de emergencia y se niega a encender una política si hay menos de dos cuentas, si alguna está deshabilitada o si un administrador menor podría cambiar el grupo. No comprueba si son Global Administrator ni si la llave funciona. Para eso está el paso 4.

## 2. Los cimientos

Esta capa la aplica una persona desde su ordenador, con otra leyendo el plan a su lado. Tiene que ser Global Administrator y propietaria de la suscripción, y estar en la lista del nivel 0.

**La mitad de Azure** usa su propio `az login`. Para la exportación de registros de Entra ID debería bastar con ser Global Administrator: el proveedor pide un rol más solo cuando entra una aplicación. Si Azure responde `AuthorizationFailed` sobre `microsoft.aadiam`, date ese rol, y cuenta con necesitarlo otra vez en cada cambio posterior:

```bash
az role assignment create --role Contributor --scope /providers/Microsoft.aadiam --assignee <tu cuenta>
```

Para poder darlo hay que [elevar el acceso](https://learn.microsoft.com/en-us/azure/role-based-access-control/elevate-access-global-admin). Quita las dos cosas en cuanto acabes: desde ese momento, es una de las que vigilan las alertas.

**La mitad de Entra ID** necesita una aplicación propia, porque la CLI de Azure [no puede gestionar PIM para grupos](https://github.com/Azure/azure-cli/issues/22775), entre quien entre. Hazle un certificado que dure una semana:

```bash
cd 1-foundation
openssl req -x509 -newkey rsa:2048 -nodes -days 7 -subj "/CN=setup-foundation" -keyout setup.key -out setup.crt
openssl pkcs12 -export -inkey setup.key -in setup.crt -out setup.pfx -passout pass:
```

En Entra ID, registra una aplicación, sube `setup.crt` y dale estos permisos de **aplicación** de Microsoft Graph, con el consentimiento de administrador:

- `Application.ReadWrite.All`
- `AppRoleAssignment.ReadWrite.All`
- `DelegatedPermissionGrant.ReadWrite.All`
- `Directory.Read.All`
- `Group.ReadWrite.All`
- `PrivilegedEligibilitySchedule.ReadWrite.AzureADGroup`
- `RoleManagement.ReadWrite.Directory`
- `RoleManagementPolicy.ReadWrite.AzureADGroup`

Mientras exista, esa aplicación puede hacer administrador a cualquiera. Vive lo que se tarda en acabar este apartado.

**Aplícala.** La cuenta que guardará el estado todavía no existe, así que la primera vez se queda en tu ordenador:

```bash
cp terraform.tfvars.example terraform.tfvars   # y rellénalo
printf 'terraform {\n  backend "local" {}\n}\n' > backend_override.tf
terraform init
terraform apply
```

Repite `terraform apply` hasta que diga `No changes`. Entra ID a veces [se queda con sus propias reglas de PIM](https://github.com/hashicorp/terraform-provider-azuread/issues/1517) en un grupo recién creado; entonces Terraform se para y lo dice.

**Mueve el estado.** Ser propietario no te deja leerlo ni escribirlo: solo puede el nivel 0. Con tu cuenta de nivel 0, pide el rol en PIM y que lo apruebe el otro administrador. Después vuelve a entrar y dale hasta diez minutos. Si esto no funciona, mejor saberlo hoy. La copia de tu ordenador solo se borra cuando la nueva ya se puede leer.

```bash
az login
rm backend_override.tf
terraform init -migrate-state -backend-config="storage_account_name=EL NOMBRE QUE SALE EN EL PLAN" \
  && terraform state list \
  && rm terraform.tfstate terraform.tfstate.backup
```

**Cierra la puerta al salir.**

1. Borra la aplicación y bórrala otra vez en *Aplicaciones eliminadas*: hasta entonces se puede recuperar durante 30 días. Borra también los tres archivos `setup`.
2. Quítate los roles permanentes de Global Administrator y de propietario. Desde ahora solo las dos cuentas de emergencia son Global Administrator para siempre, y los demás se lo piden a PIM.
3. Mira quién es dueño de los grupos de administradores, porque un dueño puede meter gente. Tienen que salir las dos cuentas de emergencia y nadie más:

```bash
for g in sg-tier0 sg-tier1 sg-tier2 sg-tier0-approvers sg-admin-accounts; do
  id=$(az ad group show --group "$g" --query id -o tsv)
  az rest --url "https://graph.microsoft.com/beta/groups/$id/owners" --query "value[].displayName" -o tsv # la v1.0 no enseña las aplicaciones
done
```

Cada cambio posterior en esta capa necesita otra aplicación como esa. Es una molestia, y a cambio nadie cambia quién manda por su cuenta y con prisas.

`terraform output for_security` y `terraform output for_portal` dan lo que piden las otras dos capas.

## 3. Los dos entornos de GitHub

Crea `security` y `portal` en los ajustes del repositorio. En cada uno: solo desde la rama `main`, con revisores obligatorios, sin que nadie se apruebe a sí mismo y **sin dejar que los administradores se salten las reglas**, que GitHub permite si no dices lo contrario.

Después pide a GitHub que escriba también la rama en el token. De serie solo escribe el entorno, y un trabajo de cualquier rama puede decir que está en uno:

```bash
gh api -X PUT repos/OWNER/REPO/actions/oidc/customization/sub -F use_default=false \
  -f 'include_claim_keys[]=repo' -f 'include_claim_keys[]=context' -f 'include_claim_keys[]=ref'
```

Hasta que lo hagas, ningún token coincide y no se despliega nada, que es la forma correcta de fallar. Un repositorio creado antes del 15 de julio de 2026 tiene que [activar además los identificadores permanentes](https://docs.github.com/en/actions/reference/security/oidc#immutable-subject-claims).

En un repositorio privado, los revisores obligatorios necesitan GitHub Enterprise. Con el plan Team puedes al menos proteger `main` con una revisión obligatoria. Con el plan gratuito no, y entonces quien puede subir código a `main` puede desplegar: no lances la orden de arriba, para que ningún token coincida. `3-portal` se puede aplicar entonces a mano. `2-security` no funciona con `az login`, porque la CLI de Azure [tampoco puede escribir el acceso condicional](https://github.com/Azure/azure-cli/issues/33062): necesita una aplicación con certificado, como la del apartado 2, con los permisos y los roles del pipeline `security`.

Quien administra el repositorio puede cambiar todo esto. Cuéntalo como nivel 0.

Este repositorio no incluye el flujo de despliegue, porque nunca ha desplegado nada. Escríbelo antes de seguir, con un trabajo para cada entorno. El primer despliegue de `2-security` necesita los valores de `for_security`. Deja las seis alertas encendidas, cinco reglas en `report_only` y CA06 en `off`.

## 4. Las reglas de acceso, fase a fase

Cada política pasa por `off`, `report_only`, `pilot` y `everyone`, con una pull request para cada paso. El código no te obliga: deja elegir cualquier fase, y seguir este orden depende de ti.

1. **`report_only`, una semana como mínimo.** Entra ID apunta lo que habría pasado. En las dos reglas que bloquean, CA01 y CA05, busca `Report-only: Failure`. En las que piden MFA, busca `Report-only: User action required`. Pregunta quiénes son esas personas.
2. **`pilot`.** Unas pocas personas, con un administrador y alguien que no sea técnico. Una semana sin llamadas, salvo CA01 y CA02.
3. **`everyone`.** Avisa el día anterior.

El orden que menos duele:

- **CA01 y CA02 el mismo día.** Entra ID no deja encender una política mientras estén activos los *security defaults* de Microsoft, así que apágalos justo antes del piloto. Que ese piloto dure horas, no una semana: hasta que CA02 llegue a todos, quien esté fuera del piloto no tiene MFA.
- **CA05**, y después **CA06**. CA06 no tiene ensayo, porque Entra ID no evalúa ese tipo de política en modo de solo informe. Va de `off` directa a `pilot`.
- **CA03 y CA04 al final**, cuando todos los administradores hayan entrado con una passkey. Si tu Azure lo lleva un proveedor externo, CA04 lo deja fuera hasta que confíes en el MFA de su empresa.

Mira también las políticas que Microsoft crea en tu tenant. Se encienden solas después de un aviso y Terraform no las ve: excluye ahí también al grupo de emergencia.

**La vuelta atrás.** Pon la política en `off` y despliega. Las políticas para personas no afectan al pipeline, así que esa puerta sigue abierta. Si no hay tiempo, entra con una cuenta de emergencia, apaga la política en el portal y ponla después en `off` también aquí, o el siguiente despliegue la volverá a encender.

## 5. Las reglas de Azure Policy, una a una

Empiezan informando. Al cabo de un día, mira qué dice Azure que no cumple. Cuando una lleve una semana limpia, añade su nombre a `enforced_guardrails`. Desde entonces Azure rechaza lo que la incumpla, lo pida quien lo pida. La que se llama `vault-logs` solo puede informar.

## 6. El portal

Despliega `3-portal` con los valores de `for_portal`. Antes de dejar entrar a nadie, abre el portal en una ventana privada: tiene que preguntar quién eres. Prueba con una cuenta normal del grupo: tiene que dejarte pasar. Y con una que no esté en el grupo: tiene que decir que no. No pruebes con un Global Administrator, porque a ellos Entra ID los deja entrar igual.

El primer despliegue crea la aplicación web un momento antes de cerrarle la puerta. Todavía no hay nada dentro. Publicar una aplicación no está resuelto aquí: el sitio de publicación rechaza a todos, y alguien tendrá que abrirlo un momento a una sola dirección. Hazlo después, nunca en el mismo paso.
