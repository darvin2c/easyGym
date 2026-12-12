import base from "./playwright.config"

/**
 * La e2e contra el build con las cabeceras de producción (CSP incluida, ver vite.cabeceras.ts): `vite preview`
 * manda las de dist/_headers e imprime «CSP bloqueó: …» por cada violación. Build con la misma API:
 *   VITE_API_URL=http://localhost:8797 pnpm build
 *   VITE_API_URL=http://localhost:8797 pnpm e2e:csp        (y E2E_WEB_URL si el 3000 está ocupado)
 * No debe salir ninguna línea «CSP bloqueó».
 */
const web = new URL(process.env.E2E_WEB_URL || "http://localhost:3000")
const [api] = base.webServer as object[]

export default {
  ...base,
  webServer: [
    { ...api, reuseExistingServer: false },
    {
      command: `pnpm exec vite preview --port ${web.port || "3000"} --strictPort`,
      url: web.origin,
      reuseExistingServer: false,
      timeout: 60_000,
      stdout: "pipe",
      stderr: "pipe",
    },
  ],
}
