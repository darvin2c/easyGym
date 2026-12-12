// Plantillas de dieta sin cliente (D12): se arman con una meta de kcal de referencia que se pregunta si el pedido no
// la dice, se guardan en la biblioteca y, al usarlas con un cliente, se llevan a SU meta con las mismas comidas y
// alimentos (lo que no le sirve se cambia por otro del mismo grupo).
import { aiDrafts, aiDraftVersions, diets } from "@easygym/db"
import { type CatalogFood, dietFromTemplate } from "@easygym/shared/ai/diet"
import type { DietDraft } from "@easygym/shared/api-ia-types"
import { and, eq } from "drizzle-orm"
import { beforeAll, describe, expect, it } from "vitest"
import { kcalIn } from "../src/services/ai-threads"
import { approvedPlan, type IaWorld, iaWorld, type Who } from "./setup-ia"

let w: IaWorld
let other: IaWorld
const today = () => new Date().toISOString().slice(0, 10)
const as = (who: { token: string }, world = w) => ({ token: who.token, org: world.orgId })

beforeAll(async () => {
  w = await iaWorld("pdi")
  other = await iaWorld("pdo", { env: w.env })
  // Ficha de dieta completa: sin alergias.
  await w.env.request("PATCH", `/api/clients/${w.client.id}/profile`, {
    ...as(w.owner),
    json: { allergies: [], intolerances: [] },
  })
})

async function ready(threadId: string, who: Who = w.nutri) {
  await w.env.deps.aiRuns.idle()
  return (await w.env.request("GET", `/api/ai/threads/${threadId}`, as(who))).data
}

async function contentOf(threadId: string): Promise<DietDraft> {
  const [d] = await w.env.db.select().from(aiDrafts).where(eq(aiDrafts.threadId, threadId))
  const [v] = await w.env.db
    .select()
    .from(aiDraftVersions)
    .where(and(eq(aiDraftVersions.draftId, d?.id ?? ""), eq(aiDraftVersions.number, d?.currentVersion ?? 0)))
  return v?.content as DietDraft
}

/** Una plantilla de dieta aprobada (sin cliente), con la meta que diga el pedido. */
async function savedTemplate(request: string, who: Who = w.nutri) {
  const res = await w.env.request("POST", "/api/ai/threads", {
    ...as(who),
    json: { kind: "diet", clientId: null, request },
  })
  expect(res.status).toBe(201)
  const t = await ready(res.data.id, who)
  expect(t.version).not.toBeNull()
  const ok = await w.env.request("POST", `/api/ai/threads/${t.id}/approve`, {
    ...as(who),
    json: { version: t.version.number, startDate: today(), idempotencyKey: `k-${t.id}` },
  })
  expect(ok.status).toBe(200)
  return { thread: t, planId: ok.data.plan.id as string }
}

describe("plantilla de dieta sin cliente", () => {
  it("sin meta en el pedido, pregunta para unas cuántas kcal; con la respuesta la arma de referencia", async () => {
    const res = await w.env.request("POST", "/api/ai/threads", {
      ...as(w.nutri),
      json: { kind: "diet", clientId: null, request: "Plantilla de dieta para empezar" },
    })
    expect(res.status).toBe(201)
    expect(res.data).toMatchObject({ client: null, title: "Plantilla de dieta" })
    let t = await ready(res.data.id)
    expect(t.version).toBeNull()
    const ask = t.messages.find((m: { parts: { type: string }[] }) => m.parts.some((p) => p.type === "question"))
    const q = ask.parts.find((p: { type: string }) => p.type === "question")
    expect(ask.body).toMatch(/kcal/)
    // Sin «Le pregunto a…»: no hay a quién.
    expect(q).toMatchObject({ field: "templateKcal", canAskClient: false, answered: false })
    expect(q.chips.map((c: { value: number }) => c.value)).toEqual([1500, 1800, 2000, 2200, 2500])
    expect(q.chips[1].label).toBe("1800 kcal")

    // Fuera de rango no vale.
    const low = await w.env.request("POST", `/api/ai/threads/${t.id}/messages`, {
      ...as(w.nutri),
      json: { body: "900", answer: { field: "templateKcal", value: 900 } },
    })
    expect(low.status).toBe(400)
    expect(low.data.error.message).toMatch(/1200 y 4000/)
    // Otra respuesta de ficha tampoco: no hay ficha.
    const injuries = await w.env.request("POST", `/api/ai/threads/${t.id}/messages`, {
      ...as(w.nutri),
      json: { body: "Ninguna", answer: { field: "injuries", value: [] } },
    })
    expect(injuries.status).toBe(400)

    const ok = await w.env.request("POST", `/api/ai/threads/${t.id}/messages`, {
      ...as(w.nutri),
      json: { body: "1800 kcal", answer: { field: "templateKcal", value: 1800 } },
    })
    expect(ok.status).toBe(202)
    t = await ready(t.id)
    expect(t.version).not.toBeNull()
    const d = await contentOf(t.id)
    expect(d.energy).toMatchObject({ method: "referencia", bmr: null, tdee: null, label: "Referencia" })
    expect(d.targets.kcal).toBe(1800)
    // Macros de referencia: 25 % de proteína y 30 % de grasa.
    expect(d.targets).toMatchObject({ proteinG: 113, fatG: 60 })
    expect(Math.abs(d.totals.kcal - 1800) / 1800).toBeLessThanOrEqual(0.05)
    expect(d.name).toBe("Plantilla · 1800 kcal")
    expect(d.meals.length).toBeGreaterThanOrEqual(3)
    const why = t.messages.at(-1).body as string
    expect(why).toMatch(/Plantilla de referencia: 1800 kcal/)
    expect(why).not.toMatch(/gasto/i)
    // La pregunta quedó respondida, con su valor.
    const answered = (await ready(t.id)).messages
      .flatMap((m: { parts: { type: string; field?: string }[] }) => m.parts)
      .find((p: { type: string; field?: string }) => p.field === "templateKcal")
    expect(answered).toMatchObject({ answered: true })
  })

  it("con la meta en el pedido la arma sin preguntar, con lo que pida (bajar, vegetariana); al aprobar queda en la biblioteca", async () => {
    const { thread, planId } = await savedTemplate("Plantilla de dieta de 2 000 kcal para bajar de peso, vegetariana")
    const d = await contentOf(thread.id)
    expect(d.targets.kcal).toBe(2000)
    // Para bajar: 30 % de proteína.
    expect(d.targets.proteinG).toBe(150)
    expect(thread.messages.some((m: { parts: { type: string }[] }) => m.parts.some((p) => p.type === "question"))).toBe(
      false,
    )
    const [plan] = await w.env.db.select().from(diets).where(eq(diets.id, planId))
    expect(plan).toMatchObject({ isTemplate: true, clientId: null, active: false, kcalTarget: 2000 })
    expect(plan?.energy).toMatchObject({ method: "referencia", bmr: null, tdee: null })
    // Se lee como cualquier dieta del espacio.
    const read = await w.env.request("GET", `/api/diets/${planId}`, as(w.nutri))
    expect(read.status).toBe(200)
    expect(read.data).toMatchObject({ isTemplate: true, energy: { method: "referencia", tdee: null } })
  })

  it("el entrenador también puede (sin cliente no hay nutricionista a cargo)", async () => {
    const res = await w.env.request("POST", "/api/ai/threads", {
      ...as(w.trainer),
      json: { kind: "diet", clientId: null, request: "Plantilla de 2200 kcal" },
    })
    expect(res.status).toBe(201)
    const t = await ready(res.data.id, w.trainer)
    expect(t.version).not.toBeNull()
  })

  it("el chat puede mover la meta de la plantilla, con los macros de referencia y sin bajar del piso", async () => {
    const res = await w.env.request("POST", "/api/ai/threads", {
      ...as(w.nutri),
      json: { kind: "diet", clientId: null, request: "Plantilla de 1500 kcal" },
    })
    const t = await ready(res.data.id)
    const msg = await w.env.request("POST", `/api/ai/threads/${t.id}/messages`, {
      ...as(w.nutri),
      json: { body: "Súbela a 1700 kcal" },
    })
    expect(msg.status).toBe(202)
    await ready(t.id)
    const d = await contentOf(t.id)
    expect(d.targets.kcal).toBe(1700)
    expect(d.energy.method).toBe("referencia")
    expect(d.targets.proteinG).toBe(Math.round((1700 * 0.25) / 4))
  })
})

describe("usar una plantilla de dieta con un cliente", () => {
  it("la lleva a su meta: mismas comidas y alimentos, otras porciones, y lo cuenta", async () => {
    const { thread: tpl, planId } = await savedTemplate("Plantilla de dieta de 1500 kcal")
    const template = await contentOf(tpl.id)
    const res = await w.env.request("POST", "/api/ai/threads", {
      ...as(w.nutri),
      json: { kind: "diet", clientId: w.client.id, fromTemplateId: planId },
    })
    expect(res.status).toBe(201)
    const t = await ready(res.data.id)
    expect(t.version).not.toBeNull()
    const d = await contentOf(t.id)
    // Su meta, de su ficha (68 kg, 1,70 m, activa, ganar músculo), no la de la plantilla.
    expect(d.energy.method).toBe("mifflin_st_jeor")
    expect(d.energy.tdee).toBeGreaterThan(0)
    expect(d.targets.kcal).not.toBe(1500)
    expect(d.targets.kcal).toBeGreaterThan(2000)
    expect(d.meals.map((m) => m.name)).toEqual(template.meals.map((m) => m.name))
    expect(d.meals.map((m) => m.items.map((i) => i.foodId))).toEqual(
      template.meals.map((m) => m.items.map((i) => i.foodId)),
    )
    expect(d.totals.kcal).toBeGreaterThan(template.totals.kcal)
    expect(d.name).toBe(`Plan para subir · ${d.targets.kcal} kcal`)
    const why = t.messages.at(-1).body as string
    expect(why).toMatch(/Partí de la plantilla «Plantilla · 1500 kcal» \(1500 kcal\) y la llevé a su meta/)
    expect(why).toMatch(/Mismas \d+ comidas y alimentos/)
    // Se aprueba como cualquier dieta: queda suya y activa.
    const ok = await w.env.request("POST", `/api/ai/threads/${t.id}/approve`, {
      ...as(w.nutri),
      json: { version: t.version.number, startDate: today(), clientNote: "", idempotencyKey: `k-${t.id}` },
    })
    expect(ok.status).toBe(200)
    const [plan] = await w.env.db.select().from(diets).where(eq(diets.id, ok.data.plan.id))
    expect(plan).toMatchObject({ isTemplate: false, clientId: w.client.id, active: true })
  })

  it("lo que no le sirve (no le gusta) se cambia por otro del mismo grupo y lo dice", async () => {
    const { thread: tpl, planId } = await savedTemplate("Plantilla de dieta de 1800 kcal")
    const template = await contentOf(tpl.id)
    const first = template.meals[0]?.items[0]
    expect(first).toBeDefined()
    const word = (first?.food.name ?? "").split(/[ ,]/)[0] as string
    await w.env.request("PATCH", `/api/clients/${w.client.id}/profile`, {
      ...as(w.owner),
      json: { foodDislikes: [word] },
    })
    try {
      const res = await w.env.request("POST", "/api/ai/threads", {
        ...as(w.nutri),
        json: { kind: "diet", clientId: w.client.id, fromTemplateId: planId },
      })
      const t = await ready(res.data.id)
      const d = await contentOf(t.id)
      const names = d.meals.flatMap((m) => m.items.map((i) => i.food.name.toLowerCase()))
      expect(names.some((n) => n.startsWith(word.toLowerCase()))).toBe(false)
      expect(t.messages.at(-1).body).toMatch(/Por su ficha cambié: .*\(no le gusta/)
      // Las mismas comidas.
      expect(d.meals.map((m) => m.name)).toEqual(template.meals.map((m) => m.name))
    } finally {
      await w.env.request("PATCH", `/api/clients/${w.client.id}/profile`, {
        ...as(w.owner),
        json: { foodDislikes: [] },
      })
    }
  })

  it("sin su peso y talla, primero pregunta lo que falta (como siempre)", async () => {
    const { planId } = await savedTemplate("Plantilla de dieta de 1800 kcal")
    const rosa = await w.env.join(w.owner.token, w.orgId, "pdi-rosa@test.pe", "client")
    await w.env.request("PATCH", `/api/clients/${rosa.id}`, { ...as(w.owner), json: { nutritionistId: w.nutri.id } })
    const res = await w.env.request("POST", "/api/ai/threads", {
      ...as(w.nutri),
      json: { kind: "diet", clientId: rosa.id, fromTemplateId: planId },
    })
    expect(res.status).toBe(201)
    const t = await ready(res.data.id)
    expect(t.version).toBeNull()
    expect(t.messages.at(-1).body).toMatch(/Antes de armar la dieta/)
  })

  it("una plantilla de otro espacio, una de rutina o una sin alimentos no sirven", async () => {
    const { planId: foreign } = await (async () => {
      const res = await w.env.request("POST", "/api/ai/threads", {
        ...as(other.nutri, other),
        json: { kind: "diet", clientId: null, request: "Plantilla de 1800 kcal" },
      })
      await w.env.deps.aiRuns.idle()
      const t = (await w.env.request("GET", `/api/ai/threads/${res.data.id}`, as(other.nutri, other))).data
      const ok = await w.env.request("POST", `/api/ai/threads/${t.id}/approve`, {
        ...as(other.nutri, other),
        json: { version: t.version.number, startDate: today(), idempotencyKey: `k-${t.id}` },
      })
      return { planId: ok.data.plan.id as string }
    })()
    const create = (fromTemplateId: string, kind = "diet") =>
      w.env.request("POST", "/api/ai/threads", {
        ...as(w.nutri),
        json: { kind, clientId: w.client.id, fromTemplateId },
      })
    expect((await create(foreign)).status).toBe(404)
    // Una rutina (de la clienta, ni siquiera plantilla) con kind dieta.
    const routine = await approvedPlan(w, "routine")
    expect((await create(routine.id)).status).toBe(404)
    // Una dieta de la clienta (no plantilla).
    const diet = await approvedPlan(w, "diet")
    expect((await create(diet.id)).status).toBe(404)
    // Sin alimentos (solo menú de ejemplo).
    const [empty] = await w.env.db
      .insert(diets)
      .values({
        orgId: w.orgId,
        name: "Menú",
        isTemplate: true,
        kcalTarget: 1800,
        proteinG: 90,
        carbsG: 200,
        fatG: 60,
        createdBy: w.nutri.id,
      })
      .returning({ id: diets.id })
    const res = await create(empty?.id ?? "")
    expect(res.status).toBe(400)
    expect(res.data.error.details).toMatchObject({ reason: "TEMPLATE_WITHOUT_FOODS" })
    // Partir de una plantilla siempre es para alguien.
    const none = await w.env.request("POST", "/api/ai/threads", {
      ...as(w.nutri),
      json: { kind: "diet", clientId: null, fromTemplateId: foreign },
    })
    expect(none.status).toBe(400)
  })
})

describe("kcalIn", () => {
  it("lee la meta escrita o elegida, solo dentro del rango de las plantillas", () => {
    expect(kcalIn(1800)).toBe(1800)
    expect(kcalIn("1800")).toBe(1800)
    expect(kcalIn("1 800 kcal")).toBe(1800)
    expect(kcalIn("unas 2.000 calorías")).toBe(2000)
    expect(kcalIn("Plantilla de 2200 kcal para bajar")).toBe(2200)
    expect(kcalIn("Plantilla de 3 comidas")).toBeNull()
    expect(kcalIn(900)).toBeNull()
    expect(kcalIn("6000 kcal")).toBeNull()
    expect(kcalIn(Number.NaN)).toBeNull()
    expect(kcalIn(null)).toBeNull()
  })
})

describe("dietFromTemplate", () => {
  const food = (id: string, kcal: number, proteinG: number): CatalogFood => ({
    id,
    name: id,
    group: "cereales",
    per100: { kcal, proteinG, carbsG: 20, fatG: 2 },
    portions: [{ label: "1 taza", grams: 100 }],
    safety: {
      allergens: [],
      diet: ["vegana", "vegetariana"],
      mealTypes: ["desayuno", "almuerzo", "cena"],
      planner: true,
      defaultPortion: "1 taza",
    },
  })
  const foods = new Map([food("avena", 380, 13), food("arroz", 130, 3)].map((f) => [f.id, f]))
  const item = (f: CatalogFood, grams: number) => ({
    rowId: `r-${f.id}`,
    foodId: f.id,
    food: { name: f.name, group: f.group },
    portion: { label: "1 taza", grams, count: grams / 100 },
    macros: { kcal: (f.per100.kcal * grams) / 100, proteinG: 0, carbsG: 0, fatG: 0 },
    pick: { by: "persona" as const, confidence: null, slot: null },
  })
  const template: DietDraft = {
    name: "Plantilla · 1000 kcal",
    energy: { method: "referencia", bmr: null, tdee: null, adjustmentPct: 0, label: "Referencia" },
    targets: { kcal: 1000, proteinG: 60, carbsG: 120, fatG: 30 },
    totals: { kcal: 890, proteinG: 0, carbsG: 0, fatG: 0 },
    meals: [
      {
        rowId: "m1",
        name: "Desayuno",
        time: "07:00",
        totals: { kcal: 380, proteinG: 0, carbsG: 0, fatG: 0 },
        items: [item(foods.get("avena") as CatalogFood, 100)],
      },
      {
        rowId: "m2",
        name: "Almuerzo",
        time: "13:00",
        totals: { kcal: 510, proteinG: 0, carbsG: 0, fatG: 0 },
        items: [item(foods.get("arroz") as CatalogFood, 100), item(foods.get("avena") as CatalogFood, 100)],
      },
    ],
    tips: [],
  }
  const ctx = (weightKg: number) => ({
    actor: "profesional" as const,
    body: { weightKg, heightCm: 180, age: 30, sex: "m" as const },
    referenceKcal: null,
    goal: "ganar_musculo" as const,
    activity: "muy_activa" as const,
    trainingDays: 6,
    avoidAllergens: [],
    diet: null,
    dislikes: [],
    request: null,
  })
  let n = 0
  const id = () => `n${++n}`

  it("conserva comidas, alimentos e ids de fila; con una meta lejos de la plantilla lo dice (withinTarget)", () => {
    const r = dietFromTemplate(template, foods, ctx(95), id)
    expect(r.target.kcal).toBeGreaterThan(3000)
    expect(r.draft.meals.map((m) => [m.rowId, m.name, m.items.map((i) => [i.rowId, i.foodId])])).toEqual([
      ["m1", "Desayuno", [["r-avena", "avena"]]],
      [
        "m2",
        "Almuerzo",
        [
          ["r-arroz", "arroz"],
          ["r-avena", "avena"],
        ],
      ],
    ])
    // Las porciones llegan a 2 veces la casera: no alcanzan más de 3000 kcal con tres alimentos.
    expect(r.draft.totals.kcal).toBeLessThan(r.target.kcal * 0.95)
    expect(r.withinTarget).toBe(false)
    expect(r.swaps).toEqual([])
  })

  it("un alimento que ya no está en la tabla se cambia por otro del mismo grupo, sin repetir", () => {
    const shelf = new Map([...foods, ["quinua", { ...food("quinua", 120, 4) }]])
    shelf.delete("arroz")
    const r = dietFromTemplate(template, shelf, ctx(60), id)
    expect(r.swaps).toEqual([{ before: "arroz", after: "quinua", reason: "no_esta" }])
    expect(r.draft.meals[1]?.items.map((i) => i.foodId)).toEqual(["quinua", "avena"])
  })
})
