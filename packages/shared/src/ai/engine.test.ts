import { readFileSync } from "node:fs"
import { describe, expect, it } from "vitest"
import type { ExerciseSafety, FoodSafety } from "../api-ia-types"
import { KCAL_FLOOR } from "./clinical"
import { type Decider, SimulatedDecider } from "./decider"
import { type CatalogFood, DIET_CHOICE_OPTIONS, type DietContext, generateDiet, recomputeDiet, solveMeal } from "./diet"
import { type CatalogExercise, EXTRA_EQUIPMENT, excludedBecause, generateRoutine, type RoutineContext } from "./routine"
import { evaluateDiet, evaluateRoutine, pendingWarnings } from "./safety"

const data = (f: string) => JSON.parse(readFileSync(new URL(`../../../db/seed/data/${f}`, import.meta.url), "utf8"))
const exSafety = data("exercise-safety.json") as Record<string, ExerciseSafety>
const foodSafety = data("food-safety.json") as Record<string, FoodSafety>
const catalog: CatalogExercise[] = (data("exercises.json") as CatalogExercise[] & { key: string }[]).map((e) => ({
  id: (e as unknown as { key: string }).key,
  key: (e as unknown as { key: string }).key,
  name: e.name,
  primaryMuscle: e.primaryMuscle,
  equipment: e.equipment,
  level: e.level,
  safety: exSafety[(e as unknown as { key: string }).key] ?? null,
}))
type FoodSeed = {
  key: string
  name: string
  group: string
  per100g: CatalogFood["per100"]
  portions: CatalogFood["portions"]
}
const foods: CatalogFood[] = (data("foods.json") as FoodSeed[]).map((f) => ({
  id: f.key,
  name: f.name,
  group: f.group,
  per100: f.per100g,
  portions: f.portions,
  safety: foodSafety[f.key] ?? null,
}))
const exById = new Map(catalog.map((e) => [e.id, e]))
const foodById = new Map(foods.map((f) => [f.id, f]))

let n = 0
const makeId = () => `r${++n}`

const sofia: RoutineContext = {
  actor: "profesional",
  goal: "bajar_grasa",
  level: "principiante",
  daysPerWeek: 3,
  sessionMinutes: 45,
  equipment: { places: ["gym"], items: [] },
  injuredJoints: ["rodilla"],
  parq: null,
  pregnant: false,
  bmi: 27,
  newToTraining: true,
  likes: ["máquinas"],
  dislikes: [],
  weekdays: [],
  request: "Rutina para bajar grasa, 3 días, prefiere máquinas",
  recentBestKg: {},
}

describe("rutina", () => {
  it("3 días con lesión de rodilla: nada que cargue la rodilla, solo nivel principiante, sin impacto, entra en el tiempo", async () => {
    const decider = new SimulatedDecider()
    const steps: string[] = []
    const rows: string[] = []
    const r = await generateRoutine(catalog, sofia, decider, makeId, {
      onStep: (s) => steps.push(s.key),
      onRow: (d) => rows.push(d),
    })
    expect(steps).toEqual(["filter", "split", "choose", "prescribe", "validate"])
    expect(r.draft.days).toHaveLength(3)
    expect(r.draft.days.map((d) => d.weekday)).toEqual([1, 3, 5])
    for (const d of r.draft.days) {
      expect(d.rows.length).toBeGreaterThanOrEqual(4)
      expect(d.estMinutes).toBeLessThanOrEqual(45 * 1.1)
      expect(new Set(d.rows.map((x) => x.exerciseId)).size).toBe(d.rows.length)
      for (const row of d.rows) {
        const ex = exById.get(row.exerciseId) as CatalogExercise
        expect(ex.safety?.jointLoad.rodilla).toBeLessThan(2)
        expect(ex.level).toBe("principiante")
        expect(ex.safety?.impact).toBe(false)
        expect(row.targetWeightKg).toBeNull()
      }
    }
    expect(rows.length).toBe(r.draft.days.reduce((a, d) => a + d.rows.length, 0) + r.facts.removedForTime)
    expect(evaluateRoutine(r.draft, sofia, exById)).toEqual([])
    // Dos pedidos a Jev: la división y todos los huecos juntos.
    expect(decider.calls).toHaveLength(2)
  })

  it("es reproducible con el simulado", async () => {
    const a = await generateRoutine(catalog, sofia, new SimulatedDecider(), () => "x")
    const b = await generateRoutine(catalog, sofia, new SimulatedDecider(), () => "x")
    expect(a.draft).toEqual(b.draft)
  })

  it("en casa con mancuernas: solo peso corporal y mancuernas", async () => {
    const ctx: RoutineContext = {
      ...sofia,
      injuredJoints: [],
      equipment: { places: ["casa"], items: ["mancuernas"] },
      likes: [],
    }
    const r = await generateRoutine(catalog, ctx, new SimulatedDecider(), makeId)
    const equipment = new Set(r.draft.days.flatMap((d) => d.rows.map((x) => x.exercise.equipment)))
    for (const e of equipment) expect(["peso_corporal", "mancuernas"]).toContain(e)
  })

  it("intermedio con récord: peso inicial al 80 % redondeado a medio kilo", async () => {
    const ctx: RoutineContext = {
      ...sofia,
      level: "intermedio",
      goal: "ganar_musculo",
      injuredJoints: [],
      newToTraining: false,
      daysPerWeek: 4,
      sessionMinutes: 75,
    }
    const first = await generateRoutine(catalog, ctx, new SimulatedDecider(), makeId)
    const someId = first.draft.days[0]?.rows[0]?.exerciseId as string
    const r = await generateRoutine(catalog, { ...ctx, recentBestKg: { [someId]: 51 } }, new SimulatedDecider(), makeId)
    const row = r.draft.days[0]?.rows.find((x) => x.exerciseId === someId)
    expect(row?.targetWeightKg).toBe(41)
    expect(r.draft.days).toHaveLength(4)
  })

  it("editar a mano una fila que carga la lesión: advertencia que el profesional puede pasar; el directo no", () => {
    const squat = exById.get("sentadilla-con-barra") as CatalogExercise
    expect(excludedBecause(squat, sofia)).toBe("nivel")
    const draft = {
      name: "x",
      split: "full_body_1",
      daysPerWeek: 1,
      sessionMinutes: 45,
      progression: "",
      days: [
        {
          key: "A",
          name: "Día A",
          focus: null,
          weekday: 1,
          estMinutes: 20,
          rows: [
            {
              rowId: "r1",
              exerciseId: squat.id,
              exercise: {
                name: squat.name,
                primaryMuscle: "cuadriceps",
                equipment: "barra",
                level: "intermedio",
                pattern: "sentadilla" as const,
              },
              sets: 3,
              repsMin: 10,
              repsMax: 12,
              durationS: null,
              restS: 60,
              targetWeightKg: null,
              notes: null,
              pick: { by: "persona" as const, confidence: null, slot: null },
            },
          ],
        },
      ],
    }
    const pro = evaluateRoutine(draft, sofia, exById)
    expect(pro.map((w) => w.code).sort()).toEqual(["INJURY_LOAD", "LEVEL"])
    expect(pro.every((w) => w.severity === "warn" && w.overridable)).toBe(true)
    expect(pendingWarnings(pro, [{ code: "INJURY_LOAD", rowId: "r1" }]).needsOverride.map((w) => w.code)).toEqual([
      "LEVEL",
    ])
    const direct = evaluateRoutine(draft, { ...sofia, actor: "directo" }, exById)
    expect(pendingWarnings(direct, []).blocks).toHaveLength(2)
  })

  it("en casa no elige lo que pide banco o barra fija, aunque el equipo principal sea mancuernas o banda", async () => {
    for (const key of Object.keys(EXTRA_EQUIPMENT)) expect(exById.has(key), key).toBe(true)
    for (const items of [["mancuernas", "banda"], [], ["mancuernas", "barra"]]) {
      const ctx: RoutineContext = {
        ...sofia,
        level: "intermedio",
        injuredJoints: [],
        newToTraining: false,
        likes: [],
        equipment: { places: ["casa"], items },
      }
      const r = await generateRoutine(catalog, ctx, new SimulatedDecider(), makeId)
      const used = r.draft.days.flatMap((d) => d.rows.map((x) => x.exerciseId))
      // La «barra» que se marca es la olímpica: dominadas y remo invertido piden barra fija.
      expect(used, items.join("+")).not.toContain("remo-invertido")
      expect(used).not.toContain("dominadas-asistidas-con-banda")
      expect(used).not.toContain("press-de-banca-plano-con-mancuernas")
      for (const d of r.draft.days) expect(d.rows.length, `${items.join("+")} ${d.name}`).toBeGreaterThanOrEqual(4)
    }
    const bench = exById.get("press-de-banca-plano-con-mancuernas") as CatalogExercise
    const home = { ...sofia, injuredJoints: [], level: "intermedio" as const }
    expect(excludedBecause(bench, { ...home, equipment: { places: ["casa"], items: ["mancuernas"] } })).toBe("equipo")
    expect(excludedBecause(bench, { ...home, equipment: { places: ["casa"], items: ["mancuernas", "banco"] } })).toBe(
      null,
    )
    expect(excludedBecause(bench, { ...home, equipment: { places: ["gym"], items: [] } })).toBe(null)
  })
})

const andrea: DietContext = {
  actor: "profesional",
  body: { weightKg: 70, heightCm: 160, age: 31, sex: "f" },
  referenceKcal: null,
  goal: "bajar_grasa",
  activity: "de_pie",
  trainingDays: 3,
  avoidAllergens: ["lactosa"],
  diet: null,
  dislikes: ["hígado", "olluco"],
  request: "dieta sin lácteos, almuerza de táper",
}

describe("dieta", () => {
  it("sin lactosa: ningún alimento con lactosa, totales = suma de la tabla y dentro de la meta", async () => {
    const steps: string[] = []
    const r = await generateDiet(foods, andrea, new SimulatedDecider(), makeId, { onStep: (s) => steps.push(s.key) })
    expect(steps).toEqual(["energy", "meals", "choose", "solve", "sum", "validate"])
    expect(r.draft.targets.kcal).toBe(1605)
    const items = r.draft.meals.flatMap((m) => m.items)
    expect(items.length).toBeGreaterThanOrEqual(10)
    for (const it of items) {
      const f = foodById.get(it.foodId) as CatalogFood
      expect(f.safety?.allergens).not.toContain("lactosa")
      expect(f.safety?.planner).toBe(true)
      expect(f.name.toLowerCase()).not.toMatch(/hígado|olluco/)
    }
    const sum = items.reduce((a, it) => a + it.macros.kcal, 0)
    expect(Math.abs(sum - r.draft.totals.kcal)).toBeLessThanOrEqual(items.length)
    expect(Math.abs(r.draft.totals.kcal - 1605) / 1605).toBeLessThanOrEqual(0.05)
    if (!r.facts.withinTarget || process.env.DEBUG_DIET)
      console.log(
        JSON.stringify(
          {
            t: r.draft.targets,
            tot: r.draft.totals,
            meals: r.draft.meals.map((m) => [
              m.name,
              m.totals.kcal,
              Math.round(m.totals.proteinG),
              m.items.map(
                (i) => `${i.food.name} ${i.portion.count}×${i.portion.label} ${i.macros.kcal}/${i.macros.proteinG}`,
              ),
            ]),
          },
          null,
          1,
        ),
      )
    expect(r.facts.withinTarget).toBe(true)
    expect(evaluateDiet(r.draft, andrea, foodById)).toEqual([])
  })

  it("vegana: sin carnes, pescados, huevos ni lácteos", async () => {
    const r = await generateDiet(
      foods,
      { ...andrea, diet: "vegana", avoidAllergens: [] },
      new SimulatedDecider(),
      makeId,
    )
    const groups = new Set(r.draft.meals.flatMap((m) => m.items.map((i) => i.food.group)))
    for (const g of ["carnes", "pescados", "huevos", "lacteos"]) expect(groups.has(g)).toBe(false)
  })

  it("el pedido elige la estructura: «tres comidas»", async () => {
    const r = await generateDiet(
      foods,
      { ...andrea, request: "solo tres comidas, sin entre comidas" },
      new SimulatedDecider(),
      makeId,
    )
    expect(r.draft.meals.map((m) => m.name)).toEqual(["Desayuno", "Almuerzo", "Cena"])
  })

  it("si el profesional baja las kcal bajo el piso: advertencia; al directo, bloqueo", async () => {
    const r = await generateDiet(foods, andrea, new SimulatedDecider(), makeId)
    const tiny = {
      ...r.draft,
      meals: r.draft.meals.map((m) => ({
        ...m,
        items: m.items.map((i) => ({ ...i, portion: { ...i.portion, grams: i.portion.grams / 2 } })),
      })),
    }
    const edited = recomputeDiet(tiny, foodById)
    expect(edited.totals.kcal).toBeLessThan(KCAL_FLOOR.f)
    const codes = evaluateDiet(edited, andrea, foodById)
    expect(codes.map((w) => w.code)).toContain("KCAL_FLOOR")
    expect(codes.find((w) => w.code === "KCAL_FLOOR")?.overridable).toBe(true)
    expect(
      evaluateDiet(edited, { ...andrea, actor: "directo" }, foodById).find((w) => w.code === "KCAL_FLOOR")?.severity,
    ).toBe("block")
  })

  it("solver: la combinación de porciones se acerca a la meta de la comida", () => {
    const rice = foodById.get("arroz-pilado-o-pulido-cocido") as CatalogFood
    const chicken = foods.find((f) => f.id.startsWith("pollo-pechuga") && f.safety?.planner) as CatalogFood
    const pick = solveMeal([rice, chicken], { kcal: 500, proteinG: 35 })
    const kcal = pick.reduce((a, p, i) => a + ([rice, chicken][i] as CatalogFood).per100.kcal * (p.grams / 100), 0)
    expect(Math.abs(kcal - 500) / 500).toBeLessThan(0.2)
  })

  it("el pedido a Jev entra en el límite: pocas opciones por hueco, claves cortas, y vuelve a los ids", async () => {
    const asks: { chars: number; options: number[]; keys: string[] }[] = []
    const sim = new SimulatedDecider()
    const spy: Decider = {
      provider: "simulado",
      ask(req) {
        const opts = Object.values(req.questions).map((q) => (q.type === "choice" ? Object.keys(q.options) : []))
        asks.push({ chars: JSON.stringify(req).length, options: opts.map((o) => o.length), keys: opts.flat() })
        return sim.ask(req)
      },
    }
    const r = await generateDiet(foods, { ...andrea, avoidAllergens: [], dislikes: [] }, spy, makeId)
    const choose = asks[1] as (typeof asks)[number]
    expect(Math.max(...choose.options)).toBeLessThanOrEqual(DIET_CHOICE_OPTIONS)
    // Con el catálogo completo eran ~1600 opciones y ~100 000 caracteres (Jev: max_tokens_exceeded).
    expect(choose.chars).toBeLessThan(20_000)
    expect(choose.keys.every((k) => /^a\d+$/.test(k))).toBe(true)
    for (const it of r.draft.meals.flatMap((m) => m.items)) expect(foodById.has(it.foodId), it.foodId).toBe(true)
    expect(r.facts.withinTarget).toBe(true)
  })
})
