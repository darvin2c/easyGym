import { expect, type Page, test } from "@playwright/test"
import { API, apiAs, MOCK, uniqueEmail, WEB } from "./helpers"

const PASSWORD = "demo1234"
const NO_MONEY = /S\/|precio|monto|soles/i

async function signUp(page: Page, name: string, prefix: string) {
  const email = uniqueEmail(prefix)
  await page.goto("/crear-cuenta")
  await page.getByLabel("Nombre y apellido").fill(name)
  await page.getByLabel("Correo").fill(email)
  await page.getByLabel("Contraseña").fill(PASSWORD)
  await page.getByRole("button", { name: "Crear cuenta" }).click()
  await expect(page).toHaveURL(/\/crear-organizacion/)
  await expect(page.getByRole("heading", { level: 1, name: "¿Cómo trabajas?" })).toBeVisible()
  return email
}

/** `/api/me` con la sesión de la página. */
async function me(page: Page) {
  const r = await page.request.get(`${API}/api/me`, { headers: { Origin: WEB } })
  return (await r.json()) as {
    memberships: { role: string; org: { id: string; name: string; kind: string; district: string | null } }[]
  }
}

test("gym: registro, datos, marca y dos profesionales; Reportes muestra los primeros pasos", async ({ page }) => {
  await signUp(page, "Lucía Fernández", "alta-gym")
  const gym = `Gym Lucía ${Date.now()}`
  await page.getByRole("link", { name: /Tengo un gym/ }).click()
  await expect(page).toHaveURL(/paso=1/)
  await expect(page.getByRole("heading", { level: 1, name: "Cuéntanos de tu gym" })).toBeVisible()

  // Sin datos no avanza.
  await page.getByRole("button", { name: /Crear mi gym/ }).click()
  await expect(page.getByText("Escribe el nombre de tu gym.")).toBeVisible()

  await page.getByLabel("Nombre del gym").fill(gym)
  const district = page.getByRole("combobox", { name: "Distrito" })
  await district.fill("surco")
  await page.getByRole("option", { name: /Santiago de Surco/ }).click()
  await expect(district).toHaveValue("Santiago de Surco")
  await expect(page.getByText("Santiago de Surco, Lima")).toBeVisible()
  await page.getByRole("button", { name: /Crear mi gym/ }).click()

  // Marca: color, fondo oscuro y la vista previa al lado.
  await expect(page.getByRole("heading", { level: 1, name: "Ponle tu marca" })).toBeVisible()
  await expect(page).toHaveURL(/paso=2/)
  const created = (await me(page)).memberships.find((m) => m.org.name === gym)
  expect(created).toMatchObject({ role: "owner", org: { kind: "gym", district: "Santiago de Surco" } })
  await page.getByRole("button", { name: "Azul", exact: true }).click()
  await page.getByRole("button", { name: "Oscuro" }).click()
  await page.getByRole("button", { name: /Guardar y seguir/ }).click()

  // Equipo: arranca con una fila; «Agregar otra persona» suma la segunda. Un error por fila y la lista de enviadas.
  await expect(page.getByRole("heading", { level: 1, name: "Invita a tu equipo" })).toBeVisible()
  await expect(page.getByRole("button", { name: "Lo hago después" })).toBeVisible()
  await expect(page.getByLabel("Correo de la persona 2")).toHaveCount(0)
  const trainer = uniqueEmail("alta-entrenador")
  const nutri = uniqueEmail("alta-nutri")
  await page.getByLabel("Correo de la persona 1").fill(trainer)
  await page.getByRole("button", { name: "Agregar otra persona" }).click()
  await page.getByLabel("Correo de la persona 2").fill("no-es-correo")
  await page.getByRole("button", { name: /Enviar invitaciones/ }).click()
  await expect(page.getByText("Escribe un correo válido.")).toBeVisible()
  await page.getByLabel("Correo de la persona 2").fill(nutri)
  await page.getByRole("group", { name: "Rol de la persona 2" }).getByText("Nutricionista").click()
  await page.getByRole("button", { name: /Enviar invitaciones/ }).click()
  const sent = page.getByRole("list", { name: "Invitaciones enviadas" })
  await expect(sent.getByRole("listitem")).toHaveCount(2)
  await expect(sent.getByText(trainer)).toBeVisible()
  await expect(sent.getByText(nutri)).toBeVisible()
  if (!MOCK) await expect(sent.getByRole("button", { name: /Copiar el enlace/ })).toHaveCount(2)
  // Los avisos del alta se reemplazan: «2 invitaciones enviadas» ocupa el lugar de «Marca guardada», sin apilarse.
  await expect(page.locator("[data-sonner-toast]")).toHaveCount(1)
  await expect(page.locator("[data-sonner-toast]")).toContainText("2 invitaciones enviadas")

  await page.getByRole("button", { name: /Ir a mis reportes/ }).click()
  await expect(page.getByRole("heading", { level: 1, name: "Reportes" })).toBeVisible()
  const steps = page.getByRole("region", { name: "Primeros pasos" })
  await expect(steps.getByText("3 de 5 listos")).toBeVisible()
  await expect(steps.getByRole("heading", { name: "Listo: Ponle tu marca" })).toBeVisible()
  await expect(steps.getByRole("heading", { name: "Listo: Invita a tus profesionales" })).toBeVisible()
  await expect(steps.getByText(`Esperando que acepten: ${trainer}, ${nutri}.`)).toBeVisible()
  await expect(page.getByText("Lo que verás aquí")).toBeVisible()
  // Sin KPIs en cero ni gráficos vacíos.
  await expect(page.getByText("Usuarios activos", { exact: true }).first()).toBeVisible()
  await expect(page.getByRole("list", { name: "Cumplimiento por semana" })).toHaveCount(0)
  expect(await page.locator("main").textContent()).not.toMatch(NO_MONEY)

  if (MOCK) return
  // La entrenadora acepta: el paso de unirse se marca.
  const orgId = created?.org.id as string
  const list = await page.request.get(`${API}/api/invitations`, {
    headers: { Origin: WEB, "X-Org-Id": orgId },
  })
  const invitation = ((await list.json()) as { id: string; email: string }[]).find((i) => i.email === trainer)
  const pro = await apiAs(trainer, PASSWORD, "Diana Ríos")
  expect((await pro.post(`/api/invitations/${invitation?.id}/accept`)).ok()).toBe(true)
  await page.reload()
  await expect(steps.getByText("4 de 5 listos")).toBeVisible()
  await expect(steps.getByText("Diana ya está en tu equipo. Falta 1.")).toBeVisible()

  // Equipo de la organización nueva.
  await page.getByRole("link", { name: "Equipo", exact: true }).first().click()
  await expect(page.getByRole("heading", { level: 1, name: "Equipo" })).toBeVisible()
  await expect(page.getByText("Diana Ríos").filter({ visible: true }).first()).toBeVisible()
})

test("volver a los datos corrige la organización: no se crea otra", async ({ page }) => {
  await signUp(page, "Rosa Paredes", "alta-vuelve")
  await page.getByRole("link", { name: /Tengo un gym/ }).click()
  await page.getByLabel("Nombre del gym").fill("Gym Rosa")
  await page.getByRole("combobox", { name: "Distrito" }).fill("Arequipa")
  await page.getByRole("button", { name: /Crear mi gym/ }).click()
  await expect(page.getByRole("heading", { level: 1, name: "Ponle tu marca" })).toBeVisible()

  await page.getByRole("link", { name: "Atrás" }).click()
  await expect(page.getByRole("heading", { level: 1, name: "Los datos de tu gym" })).toBeVisible()
  await page.getByLabel("Nombre del gym").fill("Gym Rosa Sur")
  await page.getByRole("button", { name: /Guardar y seguir/ }).click()
  await expect(page.getByRole("heading", { level: 1, name: "Ponle tu marca" })).toBeVisible()
  // Recargar en medio del alta no la pierde.
  await page.reload()
  await expect(page.getByRole("heading", { level: 1, name: "Ponle tu marca" })).toBeVisible()
  if (MOCK) return
  const mine = (await me(page)).memberships.filter((m) => m.role === "owner")
  expect(mine).toHaveLength(1)
  expect(mine[0]?.org).toMatchObject({ name: "Gym Rosa Sur", district: "Arequipa" })
})

test("profesional independiente: su espacio en dos pasos y su inicio con la app", async ({ page }) => {
  await signUp(page, "Karla Mendoza", "alta-pro")
  await page.getByRole("link", { name: /Trabajo por mi cuenta/ }).click()
  await expect(page.getByRole("heading", { level: 1, name: "Tu espacio de trabajo" })).toBeVisible()
  await expect(page.getByText("Paso 1 de 2").filter({ visible: true })).toBeVisible()
  await page.getByLabel("Nombre de tu espacio").fill("Coach Karla")
  await page.getByText("Entrenamiento", { exact: true }).click()
  await page.getByText("Nutrición", { exact: true }).click()
  await page.getByRole("button", { name: /Crear mi espacio/ }).click()

  await expect(page.getByRole("heading", { level: 1, name: "Ponle tu marca" })).toBeVisible()
  await expect(page.getByText("Paso 2 de 2").filter({ visible: true })).toBeVisible()
  await page.getByRole("button", { name: "Rosa", exact: true }).click()
  await page.getByRole("button", { name: /Guardar y terminar/ }).click()

  await expect(page.getByRole("heading", { level: 1, name: "Hola, Karla" })).toBeVisible()
  await expect(page.getByText("Coach Karla · Dueño")).toBeVisible()
  await expect(page.getByText(/desde ahí invitas a tus clientes/)).toBeVisible()
  // Su espacio no tiene Reportes ni Equipo.
  await expect(page.getByRole("link", { name: "Equipo", exact: true })).toHaveCount(0)
  if (MOCK) return
  const own = (await me(page)).memberships.find((m) => m.org.name === "Coach Karla")
  expect(own).toMatchObject({ role: "owner", org: { kind: "trainer" } })
})
