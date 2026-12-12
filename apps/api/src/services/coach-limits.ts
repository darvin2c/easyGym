/**
 * Límites prudentes del usuario directo (docs/API-IA.md §8.3): lo que el entrenador IA puede aplicar solo.
 * Función pura: recibe el antes y el después y dice si pasa; los bloqueos de seguridad (§5.6, columna del directo)
 * se revisan aparte con `evaluate`.
 */
import type { CatalogExercise } from "@easygym/shared/ai/routine"
import type { DietDraft, RoutineDraft, RoutineRow } from "@easygym/shared/api-ia-types"

export const COACH_MAX_KG_STEP = 2.5
export const COACH_MAX_SETS_STEP = 1
export const COACH_MAX_KCAL_STEP = 150
export const COACH_KCAL_EVERY_DAYS = 14
export const COACH_MAX_DEFICIT_PCT = 20
/** Ajustes automáticos permanentes por semana, por plan (rutina y dieta por separado). */
export const COACH_MAX_PER_WEEK = 1

const LEVEL_RANK = { principiante: 0, intermedio: 1, avanzado: 2 } as const

export type LimitInput =
  | {
      kind: "routine"
      /** Regla del vigilante que propone (`easy_completion`, `load_stall`…). */
      rule: string
      before: RoutineDraft
      after: RoutineDraft
      exercises: Map<string, CatalogExercise>
      /** Ajustes automáticos permanentes de la rutina en esta semana (lunes a domingo). */
      autoThisWeek: number
    }
  | {
      kind: "diet"
      rule: string
      before: DietDraft
      after: DietDraft
      autoThisWeek: number
      /** Fecha (YYYY-MM-DD) del último cambio automático de kcal; null si nunca. */
      lastKcalChange: string | null
      today: string
      /** Piso absoluto de kcal para su sexo (`KCAL_FLOOR`). */
      kcalFloor: number
    }

export type LimitResult = { ok: true } | { ok: false; reason: string }

const no = (reason: string): LimitResult => ({ ok: false, reason })

function rowsById(d: RoutineDraft) {
  const out = new Map<string, RoutineRow>()
  for (const day of d.days) for (const r of day.rows) out.set(r.rowId, r)
  return out
}

const daysBetween = (a: string, b: string) =>
  Math.round((Date.parse(`${b}T00:00:00Z`) - Date.parse(`${a}T00:00:00Z`)) / 86_400_000)

export function withinDirectLimits(i: LimitInput): LimitResult {
  if (i.autoThisWeek >= COACH_MAX_PER_WEEK)
    return no(i.kind === "routine" ? "Ya ajusté tu rutina esta semana." : "Ya ajusté tu dieta esta semana.")
  if (i.kind === "routine") {
    const before = rowsById(i.before)
    const maxLevel = Math.max(
      0,
      ...[...before.values()].map((r) => LEVEL_RANK[i.exercises.get(r.exerciseId)?.level ?? "principiante"]),
    )
    for (const row of rowsById(i.after).values()) {
      const prev = before.get(row.rowId)
      const ex = i.exercises.get(row.exerciseId)
      // Sin ejercicios de nivel mayor: ni al cambiar uno, ni al agregar.
      if (!prev || prev.exerciseId !== row.exerciseId) {
        const from = prev ? LEVEL_RANK[i.exercises.get(prev.exerciseId)?.level ?? "principiante"] : maxLevel
        if (ex && LEVEL_RANK[ex.level] > from) return no(`${ex.name} es de un nivel mayor.`)
        continue
      }
      const kgUp = (row.targetWeightKg ?? 0) - (prev.targetWeightKg ?? 0)
      const setsUp = row.sets - prev.sets
      const repsUp = (row.repsMax ?? 0) - (prev.repsMax ?? 0)
      if (kgUp > COACH_MAX_KG_STEP + 1e-9) return no(`Más de ${COACH_MAX_KG_STEP} kg de una vez.`)
      if (setsUp > COACH_MAX_SETS_STEP) return no("Más de una serie de una vez.")
      if (kgUp > 0 && setsUp > 0) return no("Peso y series a la vez.")
      // Subir solo con «lo hizo fácil» en 2 sesiones (la regla `easy_completion` ya lo mide).
      if ((kgUp > 0 || setsUp > 0 || repsUp > 0) && i.rule !== "easy_completion")
        return no("Solo subo la carga cuando lo completas fácil en 2 sesiones.")
    }
    return { ok: true }
  }
  const from = i.before.targets.kcal
  const to = i.after.targets.kcal
  const delta = to - from
  if (delta === 0) return { ok: true }
  if (Math.abs(delta) > COACH_MAX_KCAL_STEP) return no(`Más de ${COACH_MAX_KCAL_STEP} kcal de una vez.`)
  if (i.lastKcalChange && daysBetween(i.lastKcalChange, i.today) < COACH_KCAL_EVERY_DAYS)
    return no("Las kcal se mueven como mucho cada 2 semanas.")
  if (to < i.kcalFloor) return no("Debajo del piso de kcal.")
  const tdee = i.after.energy.tdee
  if (tdee && tdee > 0 && ((tdee - to) / tdee) * 100 > COACH_MAX_DEFICIT_PCT + 1e-9)
    return no(`Un déficit de más del ${COACH_MAX_DEFICIT_PCT} %.`)
  return { ok: true }
}
