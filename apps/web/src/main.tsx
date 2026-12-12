// Primero: Zod sin eval, antes de que otro módulo arme o use un esquema.
import "./lib/zod-sin-eval"
import { MutationCache, QueryCache, QueryClient, QueryClientProvider } from "@tanstack/react-query"
import { createRouter, RouterProvider } from "@tanstack/react-router"
import { StrictMode } from "react"
import { createRoot } from "react-dom/client"
import { ApiError } from "./lib/api"
import { meQueryKey } from "./lib/session"
import { applyTheme, watchSystemTheme } from "./lib/theme"
import { routeTree } from "./routeTree.gen"
import "./styles.css"

/** Si la sesión vence a mitad de uso, se vuelve a "Entrar" y luego a donde estaba. */
function onSessionError(error: unknown) {
  if (!(error instanceof ApiError) || error.status !== 401) return
  const here = router.state.location
  if (here.pathname === "/entrar" || here.pathname.startsWith("/invitacion")) return
  queryClient.setQueryData(meQueryKey, null)
  router.navigate({ to: "/entrar", search: { redirect: here.href }, replace: true })
}

const queryClient = new QueryClient({
  queryCache: new QueryCache({ onError: onSessionError }),
  mutationCache: new MutationCache({ onError: onSessionError }),
  defaultOptions: {
    queries: {
      staleTime: 15_000,
      refetchOnWindowFocus: false,
      retry: (count, error) => !(error instanceof ApiError && error.status >= 400 && error.status < 500) && count < 2,
    },
  },
})

const router = createRouter({
  routeTree,
  context: { queryClient },
  defaultPreload: "intent",
  defaultPreloadStaleTime: 0,
  scrollRestoration: true,
})

declare module "@tanstack/react-router" {
  interface Register {
    router: typeof router
  }
}

async function start() {
  applyTheme()
  // Sin organización todavía, manda el primario de la plataforma (styles.css); el gym lo cambia al cargar.
  watchSystemTheme()
  if (import.meta.env.VITE_MOCK === "1") {
    const { startMockWorker } = await import("./mocks/browser")
    await startMockWorker()
  }
  const root = document.getElementById("root")
  if (!root) throw new Error("Falta #root")
  createRoot(root).render(
    <StrictMode>
      <QueryClientProvider client={queryClient}>
        <RouterProvider router={router} />
      </QueryClientProvider>
    </StrictMode>,
  )
}

start()
