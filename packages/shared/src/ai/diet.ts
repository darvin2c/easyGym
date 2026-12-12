/**
 * Generación de dietas (docs/API-IA.md §5.3 y §5.4): el código calcula la energía, filtra los alimentos y
 * resuelve las porciones; Jev elige la estructura de comidas y un alimento por hueco. Los totales salen de la
 * tabla INS/CENAN: `macros = gramos / 100 × fila`.
 */
import type { Allergen, DietDraft, DietItem, FoodSafety, Goal, MealType, RunStep } from "../api-ia-types"
import type { Macros } from "../api-types"
import {
  type Activity,
  type Actor,
  type Body,
  DAY_KCAL_TOLERANCE,
  DAY_PROTEIN_MIN_RATIO,
  type EnergyPlan,
  energyPlan,
  referenceTargets,
} from "./clinical"
import { byShortKey, type ChoiceAnswer, type Decider, MAX_CHOICE_OPTIONS, ranked, shortOptions } from "./decider"
import { MEAL_STRUCTURES, type MealSlot, type MealTemplate, stapleRank } from "./templates"

export type CatalogFood = {
  id: string
  name: string
  group: string
  per100: Macros
  portions: { label: string; grams: number }[]
  /** null: alimento propio sin datos de seguridad (`UNTAGGED`): la IA nunca lo elige. */
  safety: FoodSafety | null
}

export type DietContext = {
  actor: Actor
  /** null: una plantilla sin cliente (D12); la meta sale de [referenceKcal]. */
  body: Body | null
  /** La meta de kcal de una plantilla («¿para unas cuántas kcal?»). Solo sin [body]. */
  referenceKcal: number | null
  goal: Goal | null
  activity: Activity | null
  trainingDays: number
  /** Alergias e intolerancias de la ficha: bloqueo absoluto. */
  avoidAllergens: Allergen[]
  diet: "vegetariana" | "vegana" | null
  dislikes: string[]
  request: string | null
}

export type DietHooks = {
  onStep?: (step: RunStep) => void
  onRow?: (mealRowId: string, item: DietItem) => void
}

function norm(s: string) {
  return s.normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase()
}

export type FoodExclusion = "sin_datos" | "no_planner" | "alergeno" | "dieta" | "no_le_gusta"
export function foodExcludedBecause(f: CatalogFood, ctx: DietContext, forPlanner = true): FoodExclusion | null {
  const s = f.safety
  if (!s) return "sin_datos"
  if (forPlanner && !s.planner) return "no_planner"
  if (s.allergens.some((a) => ctx.avoidAllergens.includes(a))) return "alergeno"
  if (ctx.diet && !s.diet.includes(ctx.diet)) return "dieta"
  const name = norm(f.name)
  if (ctx.dislikes.some((d) => norm(d).trim() && name.includes(norm(d).trim()))) return "no_le_gusta"
  return null
}

export function foodCandidates(
  slot: MealSlot,
  mealType: MealType,
  foods: CatalogFood[],
  ctx: DietContext,
): CatalogFood[] {
  return foods
    .filter(
      (f) =>
        slot.groups.includes(f.group) &&
        f.safety?.mealTypes.includes(mealType) &&
        f.portions.length > 0 &&
        f.per100.kcal > 0 &&
        foodExcludedBecause(f, ctx) === null &&
        // En la merienda, de «grasas» solo frutos secos y palta (no aceites).
        !(slot.key === "proteina" && f.group === "grasas" && /aceite|manteca|margarina/i.test(f.name)) &&
        !(
          slot.key === "grasa" &&
          !/aceite de oliva|aceite vegetal de oliva|palta|aceituna|mani|almendra|nuez|pecana|chia|linaza/i.test(
            norm(f.name),
          )
        ),
    )
    .map((f, i) => ({ f, i, rank: stapleRank(f.name, slot.prefer) }))
    .sort((a, b) => a.rank - b.rank || a.i - b.i)
    .map((x) => x.f)
    .slice(0, MAX_CHOICE_OPTIONS)
}

export const macrosOf = (f: Pick<CatalogFood, "per100">, grams: number): Macros => ({
  kcal: (f.per100.kcal * grams) / 100,
  proteinG: (f.per100.proteinG * grams) / 100,
  carbsG: (f.per100.carbsG * grams) / 100,
  fatG: (f.per100.fatG * grams) / 100,
})
export const addMacros = (a: Macros, b: Macros): Macros => ({
  kcal: a.kcal + b.kcal,
  proteinG: a.proteinG + b.proteinG,
  carbsG: a.carbsG + b.carbsG,
  fatG: a.fatG + b.fatG,
})
export const ZERO: Macros = { kcal: 0, proteinG: 0, carbsG: 0, fatG: 0 }

// ─── Resolver porciones (§5.4) ──────────────────────────────────────────────────────────────────

export const PORTION_MULTIPLIERS = [0.5, 1, 1.5, 2] as const
export type PortionOption = { label: string; grams: number; count: number }

/** Hasta 8 opciones por alimento: la porción inicial y otra casera, × 0.5, 1, 1.5 y 2. */
export function portionOptions(f: CatalogFood): PortionOption[] {
  // La porción casera más chica primero (así 2 × «1 unidad» y no 2 × «2 unidades»), luego la inicial.
  const first = f.safety?.defaultPortion ?? null
  const homemade = f.portions.filter((p) => p.label !== "100 g").sort((a, b) => a.grams - b.grams)
  const base = [
    ...homemade.slice(0, 1),
    ...homemade.filter((p, i) => i > 0 && p.label === first),
    ...homemade.slice(1).filter((p) => p.label !== first),
    ...f.portions.filter((p) => p.label === "100 g"),
  ].slice(0, 2)
  return base.flatMap((p) => PORTION_MULTIPLIERS.map((count) => ({ label: p.label, grams: p.grams * count, count })))
}

/** Costo de una combinación (§5.4): error de kcal + falta (y exceso) de proteína + porciones fraccionarias. */
export function portionCost(total: Macros, target: { kcal: number; proteinG: number }, fractional: number) {
  const kcal = Math.abs(total.kcal - target.kcal) / Math.max(1, target.kcal)
  const protein = target.proteinG > 0 ? (0.5 * Math.max(0, target.proteinG - total.proteinG)) / target.proteinG : 0
  // Agregado a la fórmula del §5.4: sin esto el solver llena las kcal con carne y pasa los 2.5 g/kg.
  const excess = target.proteinG > 0 ? (0.5 * Math.max(0, total.proteinG - 1.3 * target.proteinG)) / target.proteinG : 0
  return kcal + protein + excess + 0.1 * fractional
}

/** Búsqueda exhaustiva (como mucho 8^5 ≈ 33 mil combinaciones). */
export function solveMeal(items: CatalogFood[], target: { kcal: number; proteinG: number }): PortionOption[] {
  const options = items.map(portionOptions)
  let best: { cost: number; pick: PortionOption[] } = { cost: Number.POSITIVE_INFINITY, pick: [] }
  const pick: PortionOption[] = []
  const walk = (i: number, total: Macros, fractional: number) => {
    if (i === items.length) {
      const cost = portionCost(total, target, fractional)
      if (cost < best.cost) best = { cost, pick: [...pick] }
      return
    }
    for (const o of options[i] as PortionOption[]) {
      pick.push(o)
      walk(
        i + 1,
        addMacros(total, macrosOf(items[i] as CatalogFood, o.grams)),
        fractional + (Number.isInteger(o.count) ? 0 : 1),
      )
      pick.pop()
    }
  }
  walk(0, ZERO, 0)
  return best.pick
}

// ─── Generar ────────────────────────────────────────────────────────────────────────────────────

/**
 * Opciones por hueco al pedirle a Jev que elija los alimentos. Todos los huecos van en un solo pedido
 * (comparten el `state`): con el catálogo completo eran ~1600 opciones y ~100 000 caracteres, y Jev
 * respondía `max_tokens_exceeded`. Las candidatas ya vienen con los básicos primero (`stapleRank`),
 * así que el recorte deja las más probables. Las claves van cortas (`shortOptions`).
 */
export const DIET_CHOICE_OPTIONS = 24

export type DietResult = {
  draft: DietDraft
  energy: DietTarget
  choices: {
    structure: { key: string; confidence: number | null }
    items: { slot: string; foodId: string; confidence: number | null }[]
  }
  facts: {
    kcal: number
    tdee: number | null
    bmr: number | null
    adjustmentPct: number
    /** Una plantilla sin cliente: meta de referencia, sin gasto calculado. */
    reference: boolean
    label: DietTarget["label"]
    proteinG: number
    meals: number
    avoided: Allergen[]
    diet: DietContext["diet"]
    totalKcal: number
    totalProteinG: number
    withinTarget: boolean
  }
  inputTokens: number
}

const round = (m: Macros): Macros => ({
  kcal: Math.round(m.kcal),
  proteinG: Math.round(m.proteinG * 10) / 10,
  carbsG: Math.round(m.carbsG * 10) / 10,
  fatG: Math.round(m.fatG * 10) / 10,
})

// ─── La meta del día ────────────────────────────────────────────────────────────────────────────

/** La meta de kcal y macros de una dieta, y cómo se guarda en el borrador (`DietDraft.energy`). */
export type DietTarget = {
  kcal: number
  proteinG: number
  fatG: number
  carbsG: number
  label: DietDraft["energy"]["label"]
  draft: DietDraft["energy"]
}

/** Con cliente, la de su ficha (Mifflin-St Jeor); sin cliente, la de referencia de la plantilla. */
export function dietTarget(ctx: DietContext): DietTarget {
  if (!ctx.body) {
    const kcal = ctx.referenceKcal
    if (!kcal) throw new Error("Una plantilla de dieta necesita su meta de kcal")
    return {
      kcal,
      ...referenceTargets(kcal, ctx.goal),
      label: "Referencia",
      draft: { method: "referencia", bmr: null, tdee: null, adjustmentPct: 0, label: "Referencia" },
    }
  }
  return fromEnergyPlan(energyPlan(ctx.body, ctx.goal, ctx.activity, ctx.trainingDays, ctx.actor))
}

function fromEnergyPlan(e: EnergyPlan): DietTarget {
  return {
    kcal: e.kcal,
    proteinG: e.proteinG,
    fatG: e.fatG,
    carbsG: e.carbsG,
    label: e.label,
    draft: { method: "mifflin_st_jeor", bmr: e.bmr, tdee: e.tdee, adjustmentPct: e.adjustmentPct, label: e.label },
  }
}

function dietName(t: Pick<DietTarget, "label" | "kcal">) {
  const lead =
    t.label === "Referencia"
      ? "Plantilla"
      : t.label === "Déficit"
        ? "Plan para bajar"
        : t.label === "Superávit"
          ? "Plan para subir"
          : "Plan de mantenimiento"
  return `${lead} · ${t.kcal} kcal`
}

function isWithinTarget(totals: Macros, t: Pick<DietTarget, "kcal" | "proteinG">) {
  return (
    Math.abs(totals.kcal - t.kcal) / t.kcal <= DAY_KCAL_TOLERANCE &&
    totals.proteinG >= t.proteinG * DAY_PROTEIN_MIN_RATIO
  )
}

/**
 * Las porciones del día: cada comida con su parte ([shares]) de las kcal y de la proteína, y luego hasta tres
 * pasadas que mueven la comida más grande para acercar el total.
 */
export function solveDay(
  mealFoods: CatalogFood[][],
  shares: number[],
  target: Pick<DietTarget, "kcal" | "proteinG">,
): PortionOption[][] {
  const mealTargets = shares.map((s) => ({ kcal: target.kcal * s, proteinG: target.proteinG * s }))
  const solved = mealFoods.map((items, i) => solveMeal(items, mealTargets[i] as { kcal: number; proteinG: number }))
  const mealTotal = (i: number) =>
    (mealFoods[i] ?? []).reduce(
      (acc, f, j) => addMacros(acc, macrosOf(f, (solved[i]?.[j] as PortionOption).grams)),
      ZERO,
    )
  const biggest = shares.reduce((best, s, k) => (s > (shares[best] ?? 0) ? k : best), 0)
  for (let pass = 0; pass < 3; pass++) {
    const day = mealFoods.reduce((acc, _, i) => addMacros(acc, mealTotal(i)), ZERO)
    const error = target.kcal - day.kcal
    if (Math.abs(error) / target.kcal <= DAY_KCAL_TOLERANCE / 2) break
    // Se mueve la comida con más margen (la más grande).
    const t = mealTargets[biggest] as { kcal: number; proteinG: number }
    solved[biggest] = solveMeal(mealFoods[biggest] ?? [], {
      kcal: mealTotal(biggest).kcal + error,
      proteinG: t.proteinG,
    })
  }
  return solved
}

// ─── Usar una plantilla con un cliente ──────────────────────────────────────────────────────────

export type DietTemplateSwap = { before: string; after: string | null; reason: FoodExclusion | "no_esta" }

/**
 * Una plantilla de dieta para un cliente (§4.3): las mismas comidas y los mismos alimentos, con las porciones
 * reescaladas a SU meta (cada comida conserva su parte de las kcal de la plantilla). Lo que no le sirve (alergia,
 * su forma de comer, lo que no le gusta) se cambia por otro del mismo grupo, o se quita si no hay; sin IA.
 * Las porciones van de ½ a 2 veces la casera: si su meta queda muy lejos de la de la plantilla, el total no
 * llega y `withinTarget` lo dice.
 */
export function dietFromTemplate(
  template: DietDraft,
  foods: Map<string, CatalogFood>,
  ctx: DietContext,
  makeId: () => string,
): { draft: DietDraft; target: DietTarget; swaps: DietTemplateSwap[]; withinTarget: boolean } {
  const target = dietTarget(ctx)
  const swaps: DietTemplateSwap[] = []
  const used = new Set<string>()
  const all = [...foods.values()]
  type Kept = { food: CatalogFood; keep: DietItem | null }
  const mealFoods: Kept[][] = template.meals.map((meal) =>
    meal.items.flatMap((it): Kept[] => {
      const f = foods.get(it.foodId)
      const why: DietTemplateSwap["reason"] | null = !f ? "no_esta" : foodExcludedBecause(f, ctx, false)
      if (f && !why) {
        used.add(f.id)
        return [{ food: f, keep: it }]
      }
      // Otro del mismo grupo que sí le sirva, con calorías parecidas por 100 g.
      const kcal = f?.per100.kcal ?? 0
      const other = all
        .filter(
          (c) =>
            c.group === it.food.group &&
            !used.has(c.id) &&
            c.portions.length > 0 &&
            c.per100.kcal > 0 &&
            foodExcludedBecause(c, ctx) === null,
        )
        .sort((a, b) => Math.abs(a.per100.kcal - kcal) - Math.abs(b.per100.kcal - kcal))[0]
      swaps.push({ before: it.food.name, after: other?.name ?? null, reason: why ?? "no_esta" })
      if (!other) return []
      used.add(other.id)
      return [{ food: other, keep: null }]
    }),
  )
  const totalKcal = template.meals.reduce((s, m) => s + m.totals.kcal, 0)
  const shares = template.meals.map((m) =>
    totalKcal > 0 ? m.totals.kcal / totalKcal : 1 / Math.max(1, template.meals.length),
  )
  const solved = solveDay(
    mealFoods.map((m) => m.map((x) => x.food)),
    shares,
    target,
  )
  const meals: DietDraft["meals"] = template.meals.map((meal, i) => {
    const items: DietItem[] = (mealFoods[i] ?? []).map(({ food, keep }, j) => {
      const o = solved[i]?.[j] as PortionOption
      return {
        rowId: keep?.rowId ?? makeId(),
        foodId: food.id,
        food: { name: food.name, group: food.group },
        portion: { label: o.label, grams: Math.round(o.grams * 10) / 10, count: o.count },
        macros: round(macrosOf(food, o.grams)),
        pick: { by: "persona", confidence: null, slot: keep?.pick.slot ?? null },
      }
    })
    return {
      rowId: meal.rowId,
      name: meal.name,
      time: meal.time,
      totals: round(items.reduce((acc, it) => addMacros(acc, it.macros), ZERO)),
      items,
    }
  })
  const totals = round(meals.reduce((acc, m) => addMacros(acc, m.totals), ZERO))
  return {
    draft: {
      name: dietName(target),
      energy: target.draft,
      targets: { kcal: target.kcal, proteinG: target.proteinG, carbsG: target.carbsG, fatG: target.fatG },
      totals,
      meals,
      tips: template.tips,
    },
    target,
    swaps,
    withinTarget: isWithinTarget(totals, target),
  }
}

export async function generateDiet(
  foods: CatalogFood[],
  ctx: DietContext,
  decider: Decider,
  makeId: () => string,
  hooks: DietHooks = {},
): Promise<DietResult> {
  const step = (key: RunStep["key"], label: string, detail: string | null) =>
    hooks.onStep?.({ key, label, detail, status: "done" })
  const energy = dietTarget(ctx)
  step(
    "energy",
    energy.draft.method === "referencia" ? "Tomé la meta de la plantilla" : "Calculé la energía",
    energy.draft.method === "referencia"
      ? `Meta de referencia: ${energy.kcal} kcal · ${energy.proteinG} g de proteína`
      : `Gasto estimado ${energy.draft.tdee} kcal · ${energy.label === "Déficit" ? "déficit moderado" : energy.label.toLowerCase()}: unas ${energy.kcal} kcal`,
  )

  const state = { request: ctx.request ?? "", goal: ctx.goal, kcal: energy.kcal, diet: ctx.diet }
  const structureAnswer = await decider.ask({
    purpose: "diet_generate",
    state,
    questions: {
      structure: {
        type: "choice" as const,
        instructions: "¿Qué estructura de comidas conviene según el pedido, el horario y los hábitos?",
        options: Object.fromEntries(MEAL_STRUCTURES.map((s) => [s.key, s.description])),
      },
    },
  })
  const structure =
    MEAL_STRUCTURES.find((s) => s.key === structureAnswer.answers.structure.choice) ??
    (MEAL_STRUCTURES[0] as (typeof MEAL_STRUCTURES)[number])
  step(
    "meals",
    "Armé las comidas",
    `${structure.meals.length} comidas: ${structure.meals.map((m) => m.name.toLowerCase()).join(", ")}`,
  )

  type PlannedSlot = { id: string; meal: MealTemplate; mealIndex: number; slot: MealSlot; candidates: CatalogFood[] }
  const planned: PlannedSlot[] = []
  structure.meals.forEach((meal, mealIndex) => {
    for (const slot of meal.slots) {
      const candidates = foodCandidates(slot, meal.type, foods, ctx).slice(0, DIET_CHOICE_OPTIONS)
      if (candidates.length) planned.push({ id: `m${mealIndex}${slot.key}`, meal, mealIndex, slot, candidates })
    }
  })
  const chosen = planned.length
    ? await decider.ask({
        purpose: "diet_generate",
        state,
        questions: Object.fromEntries(
          planned.map((p) => [
            p.id,
            {
              type: "choice" as const,
              instructions: `Elige ${p.slot.label} para ${p.meal.name.toLowerCase()}`,
              options: shortOptions(p.candidates, (c) => c.name),
            },
          ]),
        ),
      })
    : { answers: {} as Record<string, ChoiceAnswer>, usage: { inputTokens: 0 } }

  const byId = new Map(foods.map((f) => [f.id, f]))
  const picked: { meal: number; slot: string; food: CatalogFood; confidence: number | null }[] = []
  const usedInDay = new Set<string>()
  // Variedad: la misma familia (pollo, res, huevo…) no se repite como proteína si hay otra opción.
  const family = (f: CatalogFood) => norm(f.name).split(/[ ,]/)[0] as string
  const proteinFamilies = new Set<string>()
  for (const p of planned) {
    const answer = byShortKey((chosen.answers as Record<string, ChoiceAnswer>)[p.id], p.candidates)
    const order = (answer ? ranked(answer) : p.candidates.map((c) => c.id)).filter((x) => !usedInDay.has(x))
    const isProtein = p.slot.key === "proteina"
    const id =
      (isProtein ? order.find((x) => !proteinFamilies.has(family(byId.get(x) as CatalogFood))) : undefined) ?? order[0]
    if (!id) continue
    usedInDay.add(id)
    if (isProtein) proteinFamilies.add(family(byId.get(id) as CatalogFood))
    picked.push({
      meal: p.mealIndex,
      slot: p.id,
      food: byId.get(id) as CatalogFood,
      confidence: answer?.probabilities[id] ?? null,
    })
  }
  step("choose", "Elegí los alimentos", `${picked.length} alimentos en ${structure.meals.length} comidas`)

  const itemsOf = (i: number) => picked.filter((p) => p.meal === i).map((p) => p.food)
  const solved = solveDay(
    structure.meals.map((_, i) => itemsOf(i)),
    structure.meals.map((m) => m.share),
    energy,
  )
  const mealTotal = (i: number) =>
    itemsOf(i).reduce((acc, f, j) => addMacros(acc, macrosOf(f, (solved[i]?.[j] as PortionOption).grams)), ZERO)
  step("solve", "Resolví las porciones", null)

  const meals: DietDraft["meals"] = structure.meals.map((m, i) => {
    const mealRowId = makeId()
    const items: DietItem[] = itemsOf(i).map((f, j) => {
      const o = solved[i]?.[j] as PortionOption
      const p = picked.filter((x) => x.meal === i)[j]
      const item: DietItem = {
        rowId: makeId(),
        foodId: f.id,
        food: { name: f.name, group: f.group },
        portion: { label: o.label, grams: Math.round(o.grams * 10) / 10, count: o.count },
        macros: round(macrosOf(f, o.grams)),
        pick: {
          by: decider.provider === "jev" ? "jev" : "simulado",
          confidence: p?.confidence ?? null,
          slot: p?.slot ?? null,
        },
      }
      hooks.onRow?.(mealRowId, item)
      return item
    })
    return { rowId: mealRowId, name: m.name, time: m.time, totals: round(mealTotal(i)), items }
  })
  const totals = round(structure.meals.reduce((acc, _, i) => addMacros(acc, mealTotal(i)), ZERO))
  step("sum", "Sumé desde la tabla", `${totals.kcal} kcal · ${Math.round(totals.proteinG)} g de proteína`)
  const withinTarget = isWithinTarget(totals, energy)
  step(
    "validate",
    "Revisé las metas y la seguridad",
    withinTarget ? "Dentro de la meta" : "Cerca de la meta: revisa las porciones",
  )

  const tips = ["Toma agua durante el día: unos 6 a 8 vasos."]
  const draft: DietDraft = {
    name: dietName(energy),
    energy: energy.draft,
    targets: { kcal: energy.kcal, proteinG: energy.proteinG, carbsG: energy.carbsG, fatG: energy.fatG },
    totals,
    meals,
    tips,
  }
  return {
    draft,
    energy,
    choices: {
      structure: {
        key: structure.key,
        confidence: structureAnswer.answers.structure.probabilities[structure.key] ?? null,
      },
      items: picked.map((p) => ({ slot: p.slot, foodId: p.food.id, confidence: p.confidence })),
    },
    facts: {
      kcal: energy.kcal,
      tdee: energy.draft.tdee,
      bmr: energy.draft.bmr,
      adjustmentPct: energy.draft.adjustmentPct,
      reference: energy.draft.method === "referencia",
      label: energy.label,
      proteinG: energy.proteinG,
      meals: structure.meals.length,
      avoided: ctx.avoidAllergens,
      diet: ctx.diet,
      totalKcal: totals.kcal,
      totalProteinG: Math.round(totals.proteinG),
      withinTarget,
    },
    inputTokens: structureAnswer.usage.inputTokens + chosen.usage.inputTokens,
  }
}

/** Recalcula los totales de cada comida y del día desde los ítems (tras editar una fila). */
export function recomputeDiet(draft: DietDraft, foods: Map<string, CatalogFood>): DietDraft {
  const meals = draft.meals.map((m) => {
    const items = m.items.map((it) => {
      const f = foods.get(it.foodId)
      return f ? { ...it, macros: round(macrosOf(f, it.portion.grams)) } : it
    })
    return { ...m, items, totals: round(items.reduce((acc, it) => addMacros(acc, it.macros), ZERO)) }
  })
  return { ...draft, meals, totals: round(meals.reduce((acc, m) => addMacros(acc, m.totals), ZERO)) }
}
