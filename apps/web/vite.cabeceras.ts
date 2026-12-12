// Cabeceras del panel en Cloudflare Pages (dist/_headers), escritas al final de cada build: caché de /assets y las
// de seguridad, con una Content-Security-Policy estricta. El script en línea de index.html (el tema antes de pintar)
// entra por su hash sha256, calculado sobre el index.html armado; la API (VITE_API_URL) entra en connect-src (fetch,
// Better Auth y el SSE de tiempo real) y en img-src/media-src (logos y fotos que sirve la API).
// `vite preview` manda las mismas cabeceras, para probar la CSP con la e2e del panel como en producción.
import { createHash } from "node:crypto"
import { existsSync, readFileSync, writeFileSync } from "node:fs"
import { join } from "node:path"
import { loadEnv, type Plugin } from "vite"

const HEADERS = "_headers"

export function politica(indexHtml: string, api: string) {
  const hashes = [...indexHtml.matchAll(/<script(?![^>]*\bsrc=)[^>]*>([\s\S]*?)<\/script>/g)].map(
    ([, cuerpo]) =>
      `'sha256-${createHash("sha256")
        .update(cuerpo ?? "")
        .digest("base64")}'`,
  )
  const origen = new URL(api).origin
  return [
    "default-src 'self'",
    `script-src 'self' ${hashes.join(" ")}`.trim(),
    // Sonner y Base UI ponen estilos en línea.
    "style-src 'self' 'unsafe-inline'",
    `img-src 'self' data: blob: ${origen}`,
    `media-src 'self' blob: ${origen}`,
    // Vite deja en línea (data:) las fuentes chicas.
    "font-src 'self' data:",
    `connect-src 'self' ${origen}`,
    "object-src 'none'",
    "base-uri 'self'",
    "form-action 'self'",
    "frame-ancestors 'none'",
    ...(origen.startsWith("https:") ? ["upgrade-insecure-requests"] : []),
  ].join("; ")
}

/** Las cabeceras de `/*` de un archivo _headers, para que `vite preview` las mande. */
function deTodo(archivo: string) {
  const bloque = readFileSync(archivo, "utf8").split(/^\/\*\s*$/m)[1] ?? ""
  return bloque
    .split("\n")
    .map((l) => l.match(/^\s+([\w-]+):\s*(.+)$/))
    .filter((m): m is RegExpMatchArray => m !== null)
    .map(([, nombre = "", valor = ""]) => [nombre, valor] as const)
}

export function cabeceras(): Plugin {
  let outDir = "dist"
  let api = "http://localhost:8787"
  return {
    name: "rutina-club-cabeceras",
    configResolved(config) {
      outDir = join(config.root, config.build.outDir)
      const env = loadEnv(config.mode, config.envDir || config.root, "VITE_")
      api = (env.VITE_API_URL || process.env.VITE_API_URL || api).replace(/\/$/, "")
    },
    closeBundle() {
      const index = join(outDir, "index.html")
      if (!existsSync(index)) return
      const csp = politica(readFileSync(index, "utf8"), api)
      writeFileSync(
        join(outDir, HEADERS),
        `/assets/*
  Cache-Control: public, max-age=31536000, immutable
/*
  Content-Security-Policy: ${csp}
  Strict-Transport-Security: max-age=63072000; includeSubDomains; preload
  X-Content-Type-Options: nosniff
  Referrer-Policy: strict-origin-when-cross-origin
  X-Frame-Options: DENY
  Permissions-Policy: camera=(), microphone=(), geolocation=(), payment=(), usb=()
  Cross-Origin-Opener-Policy: same-origin
`,
      )
    },
    configurePreviewServer(server) {
      const archivo = join(outDir, HEADERS)
      if (!existsSync(archivo)) return
      // En preview, cada violación de la CSP llega a /__csp y se imprime: la e2e contra preview las deja a la vista.
      const lista = deTodo(archivo)
        .filter(([n]) => n !== "Strict-Transport-Security")
        .map(([n, v]) => [n, n === "Content-Security-Policy" ? `${v}; report-uri /__csp` : v] as const)
      server.middlewares.use((req, res, next) => {
        if (req.url === "/__csp" && req.method === "POST") {
          let cuerpo = ""
          req.on("data", (c) => {
            cuerpo += c
          })
          req.on("end", () => {
            const r = (JSON.parse(cuerpo || "{}") as { "csp-report"?: Record<string, string> })["csp-report"] ?? {}
            console.error(`CSP bloqueó: ${r["violated-directive"]} ${r["blocked-uri"]} en ${r["document-uri"]}`)
            res.statusCode = 204
            res.end()
          })
          return
        }
        for (const [n, v] of lista) res.setHeader(n, v)
        next()
      })
    },
  }
}
