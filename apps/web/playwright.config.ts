import { defineConfig, devices } from "@playwright/test"

/**
 * Contra la API real con la semilla demo (`pnpm db:seed --demo` antes):
 *   pnpm e2e
 * levanta la API (con AUTH_RATE_LIMIT=off: el e2e crea muchas cuentas desde la misma IP) y el
 * panel, o usa los que ya estén corriendo. Otra API: VITE_API_URL=http://localhost:8797 pnpm e2e
 * Contra la API simulada en el navegador (MSW), sin API:
 *   E2E_MOCK=1 pnpm e2e
 */
const mock = process.env.E2E_MOCK === "1"
const api = (process.env.VITE_API_URL || "http://localhost:8787").replace(/\/$/, "")
const apiPort = new URL(api).port || "8787"
/** El panel: E2E_WEB_URL si el 3000 está ocupado (la API recibe el mismo origen). */
const web = (process.env.E2E_WEB_URL || "http://localhost:3000").replace(/\/$/, "")
const webPort = new URL(web).port || "3000"

export default defineConfig({
  testDir: "./e2e",
  testIgnore: ["revision/**"],
  fullyParallel: false,
  workers: 1,
  retries: process.env.CI ? 1 : 0,
  reporter: process.env.CI ? "github" : "list",
  use: {
    baseURL: web,
    locale: "es-PE",
    timezoneId: "America/Lima",
    trace: "retain-on-failure",
  },
  expect: { timeout: process.env.CI ? 10_000 : 5_000 },
  projects: [{ name: "chromium", use: { ...devices["Desktop Chrome"] } }],
  webServer: [
    ...(mock
      ? []
      : [
          {
            command: "pnpm --filter @easygym/api exec tsx src/index.ts",
            url: `${api}/api/health`,
            reuseExistingServer: !process.env.CI,
            env: { PORT: apiPort, AUTH_RATE_LIMIT: "off", WEB_ORIGIN: web, AI_MODE: "simulado" },
            timeout: 120_000,
          },
        ]),
    {
      command: `pnpm exec vite --port ${webPort} --strictPort`,
      url: web,
      reuseExistingServer: !process.env.CI,
      env: { VITE_MOCK: mock ? "1" : "0", VITE_API_URL: api },
      timeout: 120_000,
    },
  ],
})
