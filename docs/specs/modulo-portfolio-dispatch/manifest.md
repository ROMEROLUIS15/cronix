# Despacho de métricas de Cronix al portafolio

El workflow `.github/workflows/notify-portfolio.yml` mide los totales de Cronix y los envía al portafolio. El portafolio sigue siendo dueño de la publicación de sus estadísticas.

## Cuándo se ejecuta

Solo en `ROMEROLUIS15/cronix` (no en forks) y siempre sobre la rama `main`:

- al completarse con éxito el workflow `Tests` de un push a `main`;
- una vez al día (`schedule`);
- manualmente (`workflow_dispatch`), con la entrada `dry_run`, activada por defecto: imprime el envío en el resumen del paso y no envía nada.

## Qué se exporta

Evento `cronix-stats-update` hacia `ROMEROLUIS15/portafolio-luis-romero`. Todos los totales son enteros mayores que cero.

| Campo | Origen | Definición |
| --- | --- | --- |
| `version` | `cronix-stats.json` de `main` del portafolio | Versión pública vigente, reutilizada sin cambios (tres componentes numéricos, máximo 32 caracteres). |
| `appointments_total` | Base de producción | Todas las citas, en cualquier estado (incluidas cerradas y canceladas), salvo las del negocio fixture de E2E (slug `e2e-test`). |
| `active_tenants` | Base de producción | Negocios, salvo el fixture, con al menos una cita creada en los últimos 30 días. |
| `rls_policies` | Base local efímera | Filas de `pg_policies` del esquema `public`. |
| `rls_tables` | Base local efímera | Tablas ordinarias o particionadas de `public` con `relrowsecurity`. |
| `pgtap_asserts` | `supabase test db` sobre la base efímera | Aserciones pgTAP aprobadas. |
| `edge_functions` | Repositorio | Directorios de `supabase/functions` con `index.ts`, sin los que empiezan por `_`. |

Solo cuando la ejecución proviene de `Tests` se añaden `last_commit_msg` (texto fijo `Cronix update`) y `commit_type` (valor fijo `chore`). El total de pruebas unitarias no se envía: el portafolio lo lee de la evidencia de CI de este repositorio. No se exportan nombres, identificadores, mensajes de commit, código, datos de clientes ni credenciales.

## Ejecución de pgTAP

Ningún otro workflow ejecutaba las pruebas pgTAP. Este las ejecuta sobre una base creada desde las migraciones y `seed.sql`; con ello la afirmación del portafolio de que corren en CI pasa a ser cierta. El trabajo falla si alguna aserción falla, si la cantidad aprobada difiere de la suma de los `plan(n)` o si alguna prueba usa `skip` o `todo`.

## Contrato e invariantes

- El workflow declara `contents: read` y desactiva la persistencia de credenciales del checkout.
- `NEXT_PUBLIC_SUPABASE_URL` y `SUPABASE_SERVICE_ROLE_KEY` se exponen únicamente al paso que cuenta en producción. Los totales se obtienen con peticiones `HEAD` a PostgREST con `Prefer: count=exact`, leyendo `Content-Range`; el único dato de fila que se lee es el identificador del negocio fixture. La clave no aparece en los argumentos, en los registros ni en archivos.
- `PORTFOLIO_PAT` se expone como `GH_TOKEN` únicamente en el paso de despacho.
- Si falta cualquier total, no es un entero o es cero, el trabajo falla sin enviar nada. Las lecturas de producción se reintentan una vez ante un error de red o un 5xx; el despacho no se reintenta.
- Los errores de lectura registran solo la tabla y el código HTTP (o el de `curl`), sin imprimir respuestas remotas.
- Las acciones externas están fijadas por SHA, porque el trabajo maneja la clave de producción.

## Verificación y activación

- Ejecutar localmente `bash scripts/ci/notify-portfolio.test.sh` y `bash scripts/ci/portfolio-metrics.test.sh`, que usan dobles y no realizan llamadas remotas.
- Integrar primero el receptor del portafolio y después este workflow en `main` de Cronix. La primera ejecución recomendada es manual con `dry_run` activado.
- El archivo `notify-portfolio.yml` en la raíz del repositorio es un borrador inactivo, no un workflow registrado en GitHub Actions.
