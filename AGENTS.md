# Cronix — Gobernanza para Agentes (estándar portable)

Archivo de instrucciones multi-agente (leído por opencode y clientes compatibles con `AGENTS.md`, incluidos los que corren modelos vía OpenRouter). Equivalente a `CLAUDE.md` (Claude Code), `.agent/rules/` (Antigravity), `.cursor/rules/` (Cursor) y `.github/copilot-instructions.md` (VS Code / Copilot). **La fuente canónica del protocolo es `docs/specs/INDEX.md`.**

## 🚦 LEY CERO — Gate SDD (antes de tocar código)

Antes de generar, modificar o refactorizar código, sigue el [Protocolo de Arranque SDD](docs/specs/INDEX.md), incluso para cambios de una línea.

## Reglas de estilo y arquitectura

Las reglas detalladas de código (capas DDD, tipado estricto, manejo de errores, multi-tenant, testing) viven en `.agent/rules/good-development-practices.md` y también son vinculantes.

- **Paridad Node/Deno.** Al cambiar lógica de IA que existe en ambos runtimes, actualiza las dos copias en `lib/ai/` y `supabase/functions/_shared/` y ejecuta los tests de paridad del módulo. [Guía de paridad](docs/internal/TESTING.md#6-patrones-de-testing).
- **Tests de componentes.** Ejecuta `npm run test:components` para `__tests__/components/`. La suite de `npm test` excluye ese directorio. [Configuración de componentes](vitest.components.config.ts).
- **Flujos conversacionales de WhatsApp.** Si cambias su comportamiento, ejecuta `npm run test:evals:agent`. La suite es determinista y simula la base de datos y el LLM.
- **Pruebas de voz y simuladores.** `npm run check:voice`, Playwright con `--project=voice`, `npm run sim:whatsapp` y `npm run trigger:voice` usan el Supabase configurado y pueden alcanzar un entorno desplegado. Verifica el destino y obtén autorización explícita para el destino, la operación y la credencial o sesión antes de ejecutarlos en remoto. [Entorno y efectos de las pruebas de voz](docs/internal/TESTING.md#contra-qué-corre-y-qué-deja).

<!-- BEGIN:nextjs-agent-rules -->

## This is NOT the Next.js you know

This version has breaking changes — APIs, conventions, and file structure may all differ from your training data. Read the relevant guide in `node_modules/next/dist/docs/` (resolved from this file's directory; in monorepos the `next` package may not be visible from the repo root) before writing any code. Heed deprecation notices.

This block is written and re-added by `next dev` — verify at `node_modules/next/dist/server/lib/generate-agent-files.js`. Removing it from a diff only re-creates the uncommitted change; committing it with your work keeps the tree clean.

<!-- END:nextjs-agent-rules -->
