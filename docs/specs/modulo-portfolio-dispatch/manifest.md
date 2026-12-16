# Despacho de actualizaciones de Cronix al portafolio

El workflow `.github/workflows/notify-portfolio.yml` notifica al portafolio después de un push a la rama confiable `main` de `ROMEROLUIS15/cronix` (no en forks). El portafolio sigue siendo dueño del cálculo y la publicación de sus estadísticas.

## Contrato e invariantes

- El único destino es `ROMEROLUIS15/portafolio-luis-romero` en GitHub. El workflow declara `contents: read`, desactiva la persistencia de credenciales del checkout y expone `PORTFOLIO_PAT` como `GH_TOKEN` únicamente en el paso de despacho.
- Antes de enviar, el emisor lee `cronix-stats.json` de la rama `main` del portafolio y reutiliza su versión pública sin modificarla. Acepta únicamente versiones de lanzamiento con tres componentes numéricos separados por puntos y una longitud máxima de 32 caracteres. Para esta integración se acordó conservar la versión pública sin exponer la interna del paquete, a cambio de una petición adicional.
- El evento `cronix-stats-update` solo incluye `version`, `last_commit_msg` con el texto fijo `Cronix update` y `commit_type` con el valor fijo `chore`. No exporta métricas, mensajes ni identificadores de commits, código, datos de clientes ni credenciales.
- Si falta el token, falla la lectura o la versión es inválida, el paso falla sin enviar el evento. Un error de despacho hace fallar el paso sin reintento automático. Los fallos se registran con mensajes fijos, sin imprimir respuestas remotas ni diagnósticos sin filtrar.

## Verificación y activación

- Ejecutar localmente `bash scripts/ci/notify-portfolio.test.sh`, que sustituye `gh` por un doble y no realiza llamadas a GitHub.
- Integrar primero el receptor del portafolio y luego habilitar el emisor mediante la integración del workflow en `main` de Cronix. No despachar eventos durante el desarrollo ni la revisión.
- El archivo `notify-portfolio.yml` en la raíz del repositorio es un borrador inactivo, no un workflow registrado en GitHub Actions.
