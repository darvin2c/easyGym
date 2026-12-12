import { type Browser, expect, type Page, test } from "@playwright/test"
import { invite, inviteClientFromApp, MOCK, signIn, uniqueEmail, WEB } from "./helpers"

// Una persona nueva entra por el enlace, crea su cuenta y queda en la organización;
// luego el dueño le cambia el rol y la quita. Va en orden.
test.describe.configure({ mode: "serial" })
test.skip(MOCK, "Necesita la API real: la invitación se acepta en otro navegador.")

const name = `Entrenador E2E ${Date.now()}`
const email = uniqueEmail("entrenador")
const password = "clave-e2e-123"
let owner: Page

async function acceptAsNewUser(browser: Browser, link: string, person: { name: string; password: string }) {
  const context = await browser.newContext({ locale: "es-PE", timezoneId: "America/Lima" })
  const page = await context.newPage()
  await page.goto(link)
  await expect(page.getByText("Gym Titan").first()).toBeVisible()
  await page.getByLabel("Nombre y apellido").fill(person.name)
  await page.getByLabel("Contraseña").fill(person.password)
  await page.getByRole("button", { name: "Crear cuenta y aceptar" }).click()
  return { context, page }
}

test.beforeAll(async ({ browser }) => {
  owner = await browser.newPage()
  await signIn(owner)
})
test.afterAll(async () => {
  await owner.close()
})

test("acepta una invitación de entrenador creando su cuenta: su trabajo está en la app", async ({ browser }) => {
  await owner.getByRole("link", { name: "Equipo", exact: true }).click()
  await owner.locator("header").getByRole("button", { name: "Invitar profesional" }).click()
  const link = await invite(owner, email, "Entrenador")
  await owner.keyboard.press("Escape")
  await expect(owner.getByText(email)).toBeVisible()

  const { context, page } = await acceptAsNewUser(browser, link, { name, password })
  await expect(page.getByRole("heading", { level: 1, name: /^Hola, / })).toBeVisible()
  await expect(page.getByText("Tu trabajo con clientes está en la app Rutina Club")).toBeVisible()
  await expect(page.getByRole("link", { name: "Mi cuenta" })).toBeVisible()
  const sidebar = page.locator("[data-sidebar=sidebar]").first()
  await expect(sidebar.getByText("Gym Titan")).toBeVisible()
  await expect(sidebar.getByText(name)).toBeVisible()
  await expect(sidebar.getByText("Entrenador", { exact: true })).toBeVisible()
  // No ve Reportes, Equipo ni Marca; si entra por la dirección, tiene salida (sin 403 crudo).
  for (const gone of ["Reportes", "Equipo", "Marca", "Clientes"])
    await expect(sidebar.getByRole("link", { name: gone, exact: true })).toHaveCount(0)
  await page.goto("/equipo")
  await expect(page.getByText("Esta sección es para el dueño y los administradores.")).toBeVisible()
  await expect(page.getByRole("link", { name: "Ir al inicio" })).toBeVisible()
  await context.close()

  // Para el dueño ya es miembro y la invitación dejó de estar pendiente.
  await owner.reload()
  await expect(owner.getByRole("button", { name: `Acciones para ${name}` })).toBeVisible()
  await expect(owner.getByLabel(`Cancelar invitación a ${email}`)).toHaveCount(0)
})

test("el dueño le cambia el rol", async () => {
  await owner.getByRole("button", { name: `Acciones para ${name}` }).click()
  await owner.getByRole("menuitemradio", { name: "Nutricionista" }).click()
  await expect(owner.getByText("Rol cambiado")).toBeVisible()
  await owner.reload()
  await expect(owner.getByTestId("team-member").filter({ hasText: name })).toContainText("Nutricionista")
})

test("el dueño lo quita del equipo", async () => {
  await owner.getByRole("button", { name: `Acciones para ${name}` }).click()
  await owner.getByRole("menuitem", { name: "Quitar del equipo" }).click()
  const confirm = owner.getByRole("alertdialog")
  await expect(confirm).toContainText(`¿Quitar a ${name} del equipo?`)
  await confirm.getByRole("button", { name: "Quitar" }).click()
  await expect(owner.getByText("Quitado del equipo")).toBeVisible()
  await expect(owner.getByRole("button", { name: `Acciones para ${name}` })).toHaveCount(0)
  await owner.reload()
  await expect(owner.getByRole("heading", { level: 1, name: "Equipo" })).toBeVisible()
  await expect(owner.getByText(name)).toHaveCount(0)
})

test("reenvía y cancela una invitación pendiente", async () => {
  const pending = uniqueEmail("pendiente")
  await owner.locator("header").getByRole("button", { name: "Invitar profesional" }).click()
  await invite(owner, pending, "Nutricionista")
  await owner.keyboard.press("Escape")
  await owner.getByRole("button", { name: `Reenviar invitación a ${pending}` }).click()
  await expect(owner.getByText("Invitación reenviada")).toBeVisible()
  await owner.getByRole("button", { name: `Cancelar invitación a ${pending}` }).click()
  await expect(owner.getByText("Invitación cancelada")).toBeVisible()
  await expect(owner.getByText(pending)).toHaveCount(0)
})

test("un cliente (invitado desde la app) acepta su invitación y se le pide bajar la app", async ({ browser }) => {
  const clientName = `Cliente E2E ${Date.now()}`
  const { invitationId } = await inviteClientFromApp(owner, uniqueEmail("cliente"))
  const { context, page } = await acceptAsNewUser(browser, `${WEB}/invitacion/${invitationId}`, {
    name: clientName,
    password,
  })
  await expect(page.getByText("Ya eres parte de Gym Titan")).toBeVisible()
  await context.close()
  // Las invitaciones de clientes no aparecen en Equipo.
  await owner.reload()
  await expect(owner.getByText(clientName)).toHaveCount(0)
})
