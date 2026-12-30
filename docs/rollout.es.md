**[Read in English](rollout.md)** · [Volver al README](../README.es.md)

# Cómo desplegarlo sin dejar a todo el mundo fuera

En marzo de 2026 una empresa encendió una regla de acceso y [dejó fuera a todos sus administradores](https://learn.microsoft.com/en-us/answers/questions/5810621/locked-out-due-conditional-access-policy). Tardaron unas dos semanas en volver a entrar. Yo seguiría este orden, aunque en un tenant real no lo he hecho.

El nivel 0 es quien controla la identidad de todos o la suscripción entera.

## 1. A mano, antes de Terraform

1. **Passkeys y Temporary Access Pass.** Actívalos tú en Entra ID, que el código no lo hace. Sin el segundo, los empleados nuevos no se podrán registrar con CA06 encendida.
2. **Dos cuentas de emergencia.** Solo en la nube, en `*.onmicrosoft.com` y con Global Administrator siempre activo. Cada una con su llave FIDO2, guardada en un sitio distinto y de un tipo que los administradores no usen a diario. Sus identificadores son `emergency_account_ids`.
3. **Su grupo.** Asignable a roles, que solo se puede elegir al crearlo. Dentro van las dos cuentas y nadie más. Su identificador es `emergency_group_id`.
4. **Entra con las dos** y mira que sean Global Administrator. Repítelo cada 90 días.
5. **Una cuenta aparte para cada administrador**, con una passkey o Windows Hello ya registrado. Para CA03 y CA04 no vale un Temporary Access Pass.
6. **Dos grupos más**: quién puede abrir el portal, y los pocos que prueban cada regla antes que el resto.

Terraform no enciende ninguna regla si hay menos de dos cuentas de emergencia, si una está deshabilitada o si el grupo lo podría cambiar un administrador menor. El rol y la llave no los mira. Eso es el paso 4.

## 2. Los cimientos

Los aplica una persona con otra leyendo el plan. Tiene que ser Global Administrator, propietaria de la suscripción y estar en la lista del nivel 0.

La mitad de Azure va con `az login`. Si sale `AuthorizationFailed` sobre `microsoft.aadiam`, [eleva tu acceso](https://learn.microsoft.com/en-us/azure/role-based-access-control/elevate-access-global-admin) y date este rol. Al acabar, quita las dos cosas.

```bash
az role assignment create --role Contributor --scope /providers/Microsoft.aadiam --assignee <tu cuenta>
```

La mitad de Entra ID necesita una aplicación propia, porque la CLI de Azure [no puede gestionar PIM para grupos](https://github.com/Azure/azure-cli/issues/22775):

```bash
cd 1-foundation
openssl req -x509 -newkey rsa:2048 -nodes -days 7 -subj "/CN=setup-foundation" -keyout setup.key -out setup.crt
openssl pkcs12 -export -inkey setup.key -in setup.crt -out setup.pfx -passout pass:
```

Regístrala, sube `setup.crt` y dale estos permisos de **aplicación** de Microsoft Graph, con consentimiento de administrador:

- `Application.ReadWrite.All`
- `AppRoleAssignment.ReadWrite.All`
- `DelegatedPermissionGrant.ReadWrite.All`
- `Directory.Read.All`
- `Group.ReadWrite.All`
- `PrivilegedEligibilitySchedule.ReadWrite.AzureADGroup`
- `RoleManagement.ReadWrite.Directory`
- `RoleManagementPolicy.ReadWrite.AzureADGroup`

La primera vez el estado se queda en tu ordenador:

```bash
cp terraform.tfvars.example terraform.tfvars   # y rellénalo
printf 'terraform {\n  backend "local" {}\n}\n' > backend_override.tf
terraform init
terraform apply
```

Repite `terraform apply` hasta que diga `No changes`. A veces Entra ID [se queda con sus reglas de PIM](https://github.com/hashicorp/terraform-provider-azuread/issues/1517) en un grupo nuevo.

Después se mueve el estado. Pide el rol en PIM, que lo apruebe el otro administrador, vuelve a entrar y espera hasta diez minutos.

```bash
az login
rm backend_override.tf
terraform init -migrate-state -backend-config="storage_account_name=EL NOMBRE QUE SALE EN EL PLAN" \
  && terraform state list \
  && rm terraform.tfstate terraform.tfstate.backup
```

Queda limpiar:

1. Borra la aplicación, que puede hacer administrador a cualquiera, y vuelve a borrarla en *Aplicaciones eliminadas*. Borra también los tres archivos `setup`.
2. Quítate los roles permanentes de Global Administrator y de propietario.
3. Mira quién es dueño de los grupos de administradores, porque puede meter gente. Tienen que salir las dos cuentas de emergencia y nadie más:

```bash
for g in sg-tier0 sg-tier1 sg-tier2 sg-tier0-approvers sg-admin-accounts; do
  id=$(az ad group show --group "$g" --query id -o tsv)
  az rest --url "https://graph.microsoft.com/beta/groups/$id/owners" --query "value[].displayName" -o tsv # la v1.0 no enseña las aplicaciones
done
```

Cada cambio posterior necesita otra aplicación como esa. Es una molestia.

## 3. GitHub

Crea los entornos `security` y `portal`. Los dos solo desde `main`, con revisores obligatorios, sin que nadie se apruebe lo suyo y **sin que los administradores se salten las reglas**, que GitHub lo permite si no lo quitas.

Un trabajo de cualquier rama puede decir que está en un entorno. Con esto el token lleva también la rama. Hasta entonces no se despliega nada:

```bash
gh api -X PUT repos/OWNER/REPO/actions/oidc/customization/sub -F use_default=false \
  -f 'include_claim_keys[]=repo' -f 'include_claim_keys[]=context' -f 'include_claim_keys[]=ref'
```

Si el repositorio es de antes del 15 de julio de 2026, hay que [activar los identificadores permanentes](https://docs.github.com/en/actions/reference/security/oidc#immutable-subject-claims).

En un repositorio privado, los revisores obligatorios piden GitHub Enterprise. Con Team, exige al menos una revisión en `main`. Con el gratuito no lances esa orden, porque quien suba a `main` podría desplegar. Aplica `3-portal` a mano y `2-security` con una aplicación como la del apartado 2, porque `az login` no puede escribir el acceso condicional. Quien administra el repositorio también es nivel 0.

El flujo de despliegue hay que escribirlo. Los valores de cada capa salen de `terraform output for_security` y `for_portal`. `2-security` empieza con las seis alertas encendidas, cinco reglas en `report_only` y CA06 en `off`.

## 4. Las reglas de acceso, fase a fase

Cada paso es una pull request. El código te deja saltarte fases.

1. **`report_only`, una semana como mínimo.** En CA01 y CA05 busca `Report-only: Failure`. En las que piden MFA, `Report-only: User action required`. Pregunta quiénes son.
2. **`pilot`, una semana sin llamadas.** Pocas personas, con un administrador y alguien que no sea técnico.
3. **`everyone`.** Avisa el día antes.

**CA01 (protocolos antiguos) y CA02 (MFA para todos) van primero, el mismo día.** Con los *security defaults* activos no se puede encender ninguna política. Apágalos justo antes del piloto, y que dure horas, porque hasta que CA02 llegue a todos hay gente sin MFA.

Luego **CA05** (códigos de dispositivo) y **CA06** (registrar MFA), que no tiene `report_only` y pasa de `off` a `pilot`.

**CA03 (administradores) y CA04 (administrar Azure), al final**, cuando todos hayan entrado ya con una passkey. Si el Azure lo lleva un proveedor externo, CA04 lo deja fuera hasta que confíes en su MFA.

Microsoft también crea políticas en tu tenant, que avisan y se encienden solas, y Terraform no las ve. Excluye ahí también al grupo de emergencia.

**Para volver atrás**, pon la política en `off` y despliega, que al pipeline no le afecta. Si no hay tiempo, entra con una cuenta de emergencia, apágala en el portal y ponla también en `off` aquí, o el siguiente despliegue la enciende otra vez.

## 5. Las reglas de Azure Policy

Empiezan solo informando. Cuando una lleve una semana limpia, añade su nombre a `enforced_guardrails` y Azure rechazará lo que la incumpla. `vault-logs` solo puede informar.

## 6. El portal

Despliega `3-portal` y ábrelo en una ventana privada antes de dejar entrar a nadie. Tiene que preguntar quién eres, dejar pasar a una cuenta del grupo y rechazar a otra de fuera. No pruebes con un Global Administrator, que Entra ID los deja entrar siempre.

Publica la aplicación después, en otro paso. El sitio de publicación rechaza a todos y tendrás que abrirlo un momento a una sola dirección. El primer despliegue crea la web un momento antes de cerrarle la puerta.
