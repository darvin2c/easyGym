/**
 * Más operaciones de «editar conversando» (docs/API-IA.md §4.5): mover un día, cambiar los días o el tiempo
 * (regenera), rehacer un día y renombrar; en la dieta, cambiar las kcal, la hora de una comida, y agregar o quitar
 * una comida. Los números del pedido («4 días», «45 minutos», «1500 kcal», «a las 7») los lee una regla y se acotan
 * a valores permitidos; si no vienen, se pregunta. Nada de esto inventa números con un modelo.
 */
import { KCAL_FLOOR, macroTargets, referenceTargets, TEMPLATE_KCAL_MIN } from "@easygym/shared/ai/clinical"
import type { Decider } from "@easygym/shared/ai/decider"
import { type CatalogFood, foodCandidates, macrosOf, recomputeDiet, solveMeal } from "@easygym/shared/ai/diet"
import { generateRoutine } from "@easygym/shared/ai/routine"
import { MEAL_STRUCTURES } from "@easygym/shared/ai/templates"
import type { DietDraft, DietItem, RoutineDraft } from "@easygym/shared/api-ia-types"
import { newRowId } from "./ai-generate"
import type { ThreadWorld } from "./ai-threads"

type Outcome =
  | { content: RoutineDraft | DietDraft; summary: string; parts: [] }
  | { ask: string; parts: { type: "suggest"; prompt: string; chips: { label: string; request: string }[] }[] }
  | { reply: string }

export const ROUTINE_OPS_MORE: Record<string, string> = {
  move_day:
    "pasar un día de la rutina a otro día de la semana (pasa, mueve, lunes, martes, miércoles, jueves, viernes, sábado, domingo)",
  change_days: "cambiar cuántas veces por semana entrena (veces, semana, semanal, frecuencia, hazla)",
  change_session_time: "cambiar cuánto dura cada sesión (minutos, tiempo, dura, duración, corta, larga, hora)",
  regenerate_day: "volver a armar un día completo (rehace, rehaz, regenera, arma otro, nuevo)",
  rename: "cambiar el nombre de la rutina (nombre, llámala, renombra, título, ponle)",
}
export const DIET_OPS_MORE: Record<string, string> = {
  change_kcal: "cambiar las calorías del día (calorías, kcal, energía, sube, baja)",
  change_meal_time: "cambiar la hora de una comida (hora, temprano, tarde, horario, noche, mañana, pasa, mueve)",
  add_meal: "agregar una comida o un snack (agrega, añade, merienda, refrigerio, snack, entre comidas)",
  remove_meal: "quitar una comida entera (quita, elimina, comida, desayuno, almuerzo, cena, merienda, refrigerio)",
}
export const OP_LABEL_MORE: Record<string, string> = {
  move_day: "Mover un día",
  change_days: "Cambiar los días por semana",
  change_session_time: "Cambiar el tiempo por sesión",
  regenerate_day: "Rehacer un día",
  rename: "Cambiar el nombre",
  change_kcal: "Cambiar las kcal",
  change_meal_time: "Cambiar la hora de una comida",
  add_meal: "Agregar una comida",
  remove_meal: "Quitar una comida",
}

// ─── Lo que se lee del texto (reglas) ───────────────────────────────────────────────────────────

const fold = (s: string) => s.normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase()
const NUMBER_WORDS: Record<string, number> = { dos: 2, tres: 3, cuatro: 4, cinco: 5, seis: 6, siete: 7 }
const WEEKDAYS = ["lunes", "martes", "miercoles", "jueves", "viernes", "sabado", "domingo"]
const WEEKDAY_NAME = ["", "lunes", "martes", "miércoles", "jueves", "viernes", "sábado", "domingo"]

/** El número que va junto a una unidad («4 días», «cuatro veces», «45 min»). */
export function numberBefore(text: string, unit: RegExp): number | null {
  const t = fold(text)
  const re = new RegExp(`(\\d+|${Object.keys(NUMBER_WORDS).join("|")})\\s*(?:${unit.source})`)
  const m = t.match(re)
  if (!m) return null
  const raw = m[1] as string
  return NUMBER_WORDS[raw] ?? Number(raw)
}

function weekdayIn(text: string): number | null {
  const words = fold(text).split(/[^a-z]+/)
  const i = WEEKDAYS.findIndex((d) => words.includes(d))
  return i < 0 ? null : i + 1
}

/** «a las 7», «7:30», «19:00», «8 de la noche», «7 pm» → HH:MM. */
export function timeIn(text: string): string | null {
  const t = fold(text)
  const m = t.match(/(?:a las\s+)?\b(\d{1,2})(?::(\d{2}))?\s*(am|pm|de la manana|de la tarde|de la noche|h\b|hrs?\b)?/)
  if (!m || (!m[2] && !m[3] && !/a las\s+\d/.test(t))) return null
  let h = Number(m[1])
  const min = m[2] ? Number(m[2]) : 0
  const suffix = m[3] ?? ""
  if ((suffix === "pm" || suffix.includes("tarde") || suffix.includes("noche")) && h < 12) h += 12
  if (h > 23 || min > 59) return null
  return `${String(h).padStart(2, "0")}:${String(min).padStart(2, "0")}`
}

/** El nombre nuevo: entre comillas, o lo que sigue a «llámala», «ponle», «nombre». */
export function nameIn(text: string): string | null {
  const quoted = text.match(/[«"“']([^»"”']{2,60})[»"”']/)
  if (quoted) return (quoted[1] as string).trim()
  const after = text.match(/(?:ll[aá]mala|ponle(?: de nombre)?|n[oó]mbrala|nombre:?|t[ií]tulo:?)\s+(.{2,60})$/i)
  return after ? (after[1] as string).trim().replace(/[.!]+$/, "") : null
}

const DAYS_ALLOWED = [2, 3, 4, 5, 6]
const MINUTES_ALLOWED = [20, 30, 40, 45, 50, 60, 75, 90]
const closest = (list: number[], n: number) => list.reduce((a, b) => (Math.abs(b - n) < Math.abs(a - n) ? b : a))

// ─── Rutina ─────────────────────────────────────────────────────────────────────────────────────

export async function routineMore(
  op: string,
  request: string,
  d: RoutineDraft,
  w: ThreadWorld,
  decider: Decider,
  dayKey: string | null,
): Promise<Outcome | null> {
  const day = d.days.find((x) => x.key === dayKey) ?? null
  if (op === "rename") {
    const name = nameIn(request)
    if (!name) return { reply: "¿Qué nombre le pongo? Escríbelo entre comillas, por ejemplo «Fuerza 3 días»." }
    d.name = name
    return { content: d, summary: `Le puse de nombre «${name}»`, parts: [] }
  }
  if (op === "move_day") {
    const weekday = weekdayIn(request)
    if (!day || !weekday) return { reply: "Dime qué día y a cuál de la semana, por ejemplo «pasa el Día B al jueves»." }
    const taken = d.days.find((x) => x.weekday === weekday && x.key !== day.key)
    if (taken) taken.weekday = day.weekday
    day.weekday = weekday
    d.days.sort((a, b) => (a.weekday ?? 8) - (b.weekday ?? 8))
    return {
      content: d,
      summary: `Pasé el ${day.name} al ${WEEKDAY_NAME[weekday]}${taken ? ` y el ${taken.name} a su lugar` : ""}`,
      parts: [],
    }
  }
  if (op === "change_days" || op === "change_session_time" || op === "regenerate_day") {
    const ctx = { ...w.routineCtx, request }
    if (op === "change_days") {
      const n = numberBefore(request, /dias?|veces|sesiones/)
      if (n === null) return { reply: "¿Cuántos días por semana? Puede ser de 2 a 6." }
      ctx.daysPerWeek = closest(DAYS_ALLOWED, n)
      ctx.weekdays = []
    } else if (op === "change_session_time") {
      const n = numberBefore(request, /min|minutos|hora|horas/)
      if (n === null) return { reply: "¿Cuántos minutos por sesión? Por ejemplo «45 minutos»." }
      const minutes = /hora/.test(fold(request)) && n <= 2 ? n * 60 : n
      ctx.sessionMinutes = closest(MINUTES_ALLOWED, minutes)
    } else if (!day) return { reply: "¿Qué día rehago? Por ejemplo «rehaz el Día A»." }
    if (op !== "change_days") {
      ctx.daysPerWeek = d.days.length
      ctx.weekdays = d.days.map((x) => x.weekday).filter((x): x is number => !!x)
    }
    const fresh = (await generateRoutine(w.exerciseList, ctx, decider, newRowId)).draft
    if (op === "regenerate_day" && day) {
      const next = fresh.days.find((x) => x.key === day.key)
      if (!next?.rows.length) return { reply: `No pude rehacer el ${day.name} con lo que le sirve.` }
      day.rows = next.rows
      day.estMinutes = next.estMinutes
      return { content: d, summary: `Rehice el ${day.name}`, parts: [] }
    }
    const summary =
      op === "change_days"
        ? `Rehice la rutina para ${fresh.days.length} días por semana`
        : `Rehice la rutina para sesiones de unos ${ctx.sessionMinutes} minutos`
    return { content: { ...fresh, name: d.name }, summary, parts: [] }
  }
  return null
}

// ─── Dieta ──────────────────────────────────────────────────────────────────────────────────────

/** Reparte `kcal` entre las comidas (en la proporción que ya tienen) y vuelve a resolver las porciones (§5.4). */
function rescale(d: DietDraft, kcal: number, w: ThreadWorld, weights?: number[]): DietDraft {
  const ctx = w.dietCtx
  // Una plantilla (sin cuerpo): los macros de referencia de la nueva meta.
  const targets = ctx?.body
    ? macroTargets(kcal, ctx.body, ctx.goal)
    : ctx
      ? referenceTargets(kcal, ctx.goal)
      : { proteinG: d.targets.proteinG, fatG: d.targets.fatG, carbsG: d.targets.carbsG }
  const share = weights ?? d.meals.map((m) => m.totals.kcal || 1)
  const total = share.reduce((a, b) => a + b, 0) || 1
  d.meals.forEach((meal, i) => {
    const part = (share[i] as number) / total
    const foods = meal.items.map((it) => w.foods.get(it.foodId))
    if (foods.some((f) => !f)) return
    const pick = solveMeal(foods as CatalogFood[], { kcal: kcal * part, proteinG: targets.proteinG * part })
    meal.items = meal.items.map((it, j) => {
      const p = pick[j]
      return p ? { ...it, portion: { label: p.label, grams: p.grams, count: p.count } } : it
    })
  })
  d.targets = { kcal, proteinG: targets.proteinG, fatG: targets.fatG, carbsG: targets.carbsG }
  return recomputeDiet(d, w.foods)
}

/**
 * Lleva la dieta a otra meta: pasos de 50, nunca bajo el piso absoluto (bajo el BMR queda como advertencia del §5.6),
 * mismas comidas y alimentos con las porciones resueltas otra vez (§5.4). Lo usan el chat y el vigilante.
 */
export function retargetKcal(d: DietDraft, n: number, w: ThreadWorld): { draft: DietDraft; kcal: number } {
  const body = w.dietCtx?.body
  // Una plantilla no tiene sexo: el piso más bajo, como al pedirla.
  const floor = w.dietCtx && !body ? TEMPLATE_KCAL_MIN : KCAL_FLOOR[body?.sex ?? "x"]
  const kcal = Math.max(floor, Math.round(n / 50) * 50)
  const out = rescale(structuredClone(d), kcal, w)
  if (d.energy.tdee) {
    const pct = Math.round(((kcal - d.energy.tdee) / d.energy.tdee) * 1000) / 10
    out.energy = {
      ...d.energy,
      adjustmentPct: pct,
      label: pct < -1 ? "Déficit" : pct > 1 ? "Superávit" : "Mantenimiento",
    }
  }
  return { draft: out, kcal }
}

export async function dietMore(
  op: string,
  request: string,
  d: DietDraft,
  w: ThreadWorld,
  mealRowId: string | null,
): Promise<Outcome | null> {
  const meal = d.meals.find((m) => m.rowId === mealRowId) ?? null
  if (op === "change_kcal") {
    const n = numberBefore(request, /kcal|calorias|cal\b/)
    const day = d.targets.kcal
    if (n === null)
      return {
        ask: "¿A cuántas kcal la dejo?",
        parts: [
          {
            type: "suggest",
            prompt: "Elige una o escribe la cifra",
            chips: [-200, -100, 100, 200].map((x) => ({
              label: `${day + x} kcal`,
              request: `Déjala en ${day + x} kcal`,
            })),
          },
        ],
      }
    const before = d.totals.kcal
    const { draft: out, kcal } = retargetKcal(d, n, w)
    return {
      content: out,
      summary: `Llevé la meta a ${kcal} kcal${kcal !== n ? ` (${n} quedaba fuera de lo permitido)` : ""}; antes sumaba ${before}`,
      parts: [],
    }
  }
  if (op === "change_meal_time") {
    const time = timeIn(request)
    if (!meal || !time) return { reply: "Dime qué comida y a qué hora, por ejemplo «la cena a las 8 de la noche»." }
    meal.time = time
    d.meals.sort((a, b) => a.time.localeCompare(b.time))
    return { content: d, summary: `Pasé ${meal.name.toLowerCase()} a las ${time}`, parts: [] }
  }
  if (op === "remove_meal") {
    if (!meal) return { reply: "¿Qué comida quito?" }
    if (d.meals.length <= 2) return { reply: "Con menos de 2 comidas no queda un plan prudente; no la quité." }
    d.meals = d.meals.filter((m) => m.rowId !== meal.rowId)
    return {
      content: rescale(d, d.targets.kcal, w),
      summary: `Quité ${meal.name.toLowerCase()} y repartí sus kcal en las demás comidas`,
      parts: [],
    }
  }
  if (op === "add_meal") {
    const ctx = w.dietCtx
    if (!ctx) return { reply: "Faltan datos de su ficha para recalcular la dieta." }
    const has = new Set(d.meals.map((m) => fold(m.name)))
    const snack = MEAL_STRUCTURES.flatMap((s) => s.meals).find(
      (m) => (m.type === "media_manana" || m.type === "media_tarde") && !has.has(fold(m.name)),
    )
    if (!snack) return { reply: "Ya tiene media mañana y media tarde; no agregué otra comida." }
    const used = new Set(d.meals.flatMap((m) => m.items.map((i) => i.foodId)))
    const items: DietItem[] = []
    for (const slot of snack.slots) {
      const food = foodCandidates(slot, snack.type, w.foodList, ctx).find((f) => !used.has(f.id))
      if (!food) continue
      used.add(food.id)
      const p = food.portions[0] as { label: string; grams: number }
      const m = macrosOf(food, p.grams)
      items.push({
        rowId: newRowId(),
        foodId: food.id,
        food: { name: food.name, group: food.group },
        portion: { label: p.label, grams: p.grams, count: 1 },
        macros: { kcal: Math.round(m.kcal), proteinG: m.proteinG, carbsG: m.carbsG, fatG: m.fatG },
        pick: { by: "regla", confidence: null, slot: slot.key },
      })
    }
    if (!items.length) return { reply: "No encontré alimentos que le sirvan para otra comida." }
    const time = timeIn(request) ?? snack.time
    d.meals.push({
      rowId: newRowId(),
      name: snack.name,
      time,
      totals: { kcal: 0, proteinG: 0, carbsG: 0, fatG: 0 },
      items,
    })
    d.meals.sort((a, b) => a.time.localeCompare(b.time))
    const weights = d.meals.map((m) => (m.items === items ? snack.share : m.totals.kcal / (d.totals.kcal || 1)))
    return {
      content: rescale(d, d.targets.kcal, w, weights),
      summary: `Agregué ${snack.name.toLowerCase()} a las ${time} y ajusté las porciones del día`,
      parts: [],
    }
  }
  return null
}
