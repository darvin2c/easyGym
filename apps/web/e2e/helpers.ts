import { expect, type Locator, type Page } from "@playwright/test"

export const OWNER = { email: "dueno@demo.pe", password: "demo1234" }

export async function signIn(page: Page, { email, password } = OWNER) {
  await page.goto("/entrar")
  await page.getByLabel("Correo").fill(email)
  await page.getByLabel("Contraseña").fill(password)
  await page.getByRole("button", { name: "Entrar" }).click()
  await expectInside(page)
}

/** Ya dentro del panel: el dueño de un gym ve «Reportes»; el resto, su inicio («Hola, …»). */
export async function expectInside(page: Page, timeout?: number) {
  await expect(page.getByRole("heading", { level: 1, name: /^(Reportes|Hola, .+)$/ })).toBeVisible({ timeout })
}

/** La imagen cargó de verdad (no es un enlace roto). */
export async function expectImageLoaded(img: Locator) {
  await expect(img).toBeVisible()
  await expect.poll(() => img.evaluate((el: HTMLImageElement) => el.complete && el.naturalWidth > 0)).toBe(true)
}

export async function invite(page: Page, email: string, role?: "Entrenador" | "Nutricionista" | "Administrador") {
  const dialog = page.getByRole("dialog")
  await dialog.getByLabel("Correo").fill(email)
  if (role) await dialog.getByLabel("Rol").selectOption({ label: role })
  await dialog.getByRole("button", { name: "Enviar invitación" }).click()
  const link = dialog.getByLabel("Enlace de la invitación")
  await expect(link).toHaveValue(/\/invitacion\/.+/)
  return link.inputValue()
}

/**
 * Recién registrado (en «¿Cómo trabajas?»): crea un gym con el asistente y salta la marca y el equipo hasta Reportes.
 */
export async function createGymInWizard(page: Page, name: string, district = "Miraflores") {
  await page.getByRole("link", { name: /Tengo un gym/ }).click()
  await page.getByLabel("Nombre del gym").fill(name)
  await page.getByRole("combobox", { name: "Distrito" }).fill(district)
  await page.getByRole("button", { name: /Crear mi gym/ }).click()
  await page.getByRole("button", { name: "Omitir por ahora" }).click()
  await page.getByRole("button", { name: "Lo hago después" }).click()
  await expect(page.getByRole("heading", { level: 1, name: "Reportes" })).toBeVisible({ timeout: 15_000 })
}

export const uniqueEmail = (prefix: string) => `${prefix}+${Date.now()}@demo.pe`

/** La API simulada vive dentro de cada página: no sirve para varios navegadores ni para recargar. */
export const MOCK = process.env.E2E_MOCK === "1"

export const API = process.env.VITE_API_URL ?? "http://localhost:8787"

/** El panel. Otro puerto (si el 3000 está ocupado): E2E_WEB_URL=http://localhost:3007, con WEB_ORIGIN igual en la API. */
export const WEB = (process.env.E2E_WEB_URL || "http://localhost:3000").replace(/\/$/, "")

/**
 * Invita a un cliente con la sesión de la página (como lo haría la app: el panel ya no invita clientes) y devuelve
 * el id de la invitación.
 */
export async function inviteClientFromApp(page: Page, email: string) {
  const headers = { Origin: WEB }
  const me = await (await page.request.get(`${API}/api/me`, { headers })).json()
  const orgId = me.memberships[0].org.id as string
  const res = await page.request.post(`${API}/api/invitations`, {
    headers: { ...headers, "X-Org-Id": orgId },
    data: { email, role: "client" },
  })
  if (!res.ok()) throw new Error(`No se pudo invitar: ${res.status()} ${await res.text()}`)
  return { orgId, invitationId: (await res.json()).invitation.id as string }
}

/** Una sesión de la API (como la app del cliente), con cookie. Crea la cuenta si se da `name`. */
export async function apiAs(email: string, password = "demo1234", name?: string) {
  const { request } = await import("@playwright/test")
  const ctx = await request.newContext({ baseURL: API, extraHTTPHeaders: { Origin: WEB } })
  let r = name
    ? await ctx.post("/api/auth/sign-up/email", { data: { email, password, name } })
    : await ctx.post("/api/auth/sign-in/email", { data: { email, password } })
  if (!r.ok() && name) r = await ctx.post("/api/auth/sign-in/email", { data: { email, password } })
  if (!r.ok()) throw new Error(`No entra ${email}: ${r.status()} ${await r.text()}`)
  return ctx
}
