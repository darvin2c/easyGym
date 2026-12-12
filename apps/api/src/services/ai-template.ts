/**
 * Partir de una plantilla (`fromTemplateId`, docs/API-IA.md §4.3): el borrador copia la plantilla y la seguridad
 * de ESTE cliente cambia las filas que no le sirven, cada una con su motivo. Reglas, sin IA.
 */
import { aiDraftVersions, diets, routineDays, routineExercises, routines } from "@easygym/db"
import { estimateDayMinutes, PROGRESSION_TEXT } from "@easygym/shared/ai/clinical"
import {
  type CatalogExercise,
  candidatesFor,
  excludedBecause,
  type FilterReason,
  prescribe,
  type RoutineContext,
  startWeight,
} from "@easygym/shared/ai/routine"
import { PATTERN_FALLBACK } from "@easygym/shared/ai/templates"
import type { DietDraft, MovementPattern, RoutineDraft, RoutineRow } from "@easygym/shared/api-ia-types"
import { and, asc, eq, inArray } from "drizzle-orm"
import type { Deps } from "../deps"
import { invalid, notFound } from "../lib/http"
import { dietDraftOf } from "./plan-draft"

const DAY_KEYS = "ABCDEFG"

export const FILTER_REASON_TEXT: Record<FilterReason, string> = {
  equipo: "no tiene ese equipo",
  nivel: "es de un nivel mayor al suyo",
  lesion: "carga una articulación lesionada",
  impacto: "tiene impacto y no le conviene",
  embarazo: "carga la espalda baja durante el embarazo",
  sin_datos: "no tiene datos de seguridad",
  no_le_gusta: "no le gusta",
}

export async function findRoutineTemplate(deps: Deps, orgId: string, templateId: string) {
  const [t] = await deps.db
    .select()
    .from(routines)
    .where(and(eq(routines.id, templateId), eq(routines.orgId, orgId), eq(routines.isTemplate, true)))
  return t ?? null
}

/** Comprueba que la plantilla es de este espacio (antes de crear el hilo). */
export async function requireRoutineTemplate(deps: Deps, orgId: string, templateId: string) {
  const t = await findRoutineTemplate(deps, orgId, templateId)
  if (!t) throw notFound("No encontramos esa plantilla de rutina.")
  return t
}

function rowOf(ex: CatalogExercise, rowId: string, r: Omit<RoutineRow, "rowId" | "exerciseId" | "exercise" | "pick">) {
  return {
    rowId,
    exerciseId: ex.id,
    exercise: {
      name: ex.name,
      primaryMuscle: ex.primaryMuscle,
      equipment: ex.equipment,
      level: ex.level,
      pattern: (ex.safety?.pattern ?? "movilidad") as MovementPattern,
    },
    ...r,
    pick: { by: "persona" as const, confidence: null, slot: null },
  }
}

/** La plantilla como borrador: la versión aprobada si salió de la IA; si no, desde sus filas. */
async function templateContent(
  deps: Deps,
  orgId: string,
  templateId: string,
  exercises: Map<string, CatalogExercise>,
  newRowId: () => string,
): Promise<RoutineDraft> {
  const t = await requireRoutineTemplate(deps, orgId, templateId)
  if (t.draftVersionId) {
    const [v] = await deps.db.select().from(aiDraftVersions).where(eq(aiDraftVersions.id, t.draftVersionId))
    if (v) {
      const d = structuredClone(v.content as RoutineDraft)
      return { ...d, name: t.name }
    }
  }
  const days = await deps.db
    .select()
    .from(routineDays)
    .where(eq(routineDays.routineId, t.id))
    .orderBy(asc(routineDays.order))
  const items = days.length
    ? await deps.db
        .select()
        .from(routineExercises)
        .where(
          inArray(
            routineExercises.dayId,
            days.map((d) => d.id),
          ),
        )
        .orderBy(asc(routineExercises.order))
    : []
  return {
    name: t.name,
    split: t.split ?? "plantilla",
    daysPerWeek: days.length,
    sessionMinutes: 0,
    progression: t.progression ?? PROGRESSION_TEXT.principiante,
    days: days.map((d, i) => {
      const rows: RoutineRow[] = []
      for (const it of items.filter((x) => x.dayId === d.id)) {
        const ex = exercises.get(it.exerciseId)
        if (!ex) continue
        rows.push(
          rowOf(ex, newRowId(), {
            sets: it.sets,
            repsMin: it.durationS ? null : it.repsMin,
            repsMax: it.durationS ? null : it.repsMax,
            durationS: it.durationS ?? null,
            restS: it.restSeconds,
            targetWeightKg: it.targetWeightKg ?? null,
            notes: it.notes ?? null,
          }),
        )
      }
      return {
        key: DAY_KEYS[i] ?? String(i + 1),
        name: d.name,
        focus: d.focus ?? null,
        weekday: d.weekday ?? null,
        estMinutes: 0,
        rows,
      }
    }),
  }
}

export type TemplateSwap = { rowId: string; before: string; after: string | null; reason: string; where: string }

/**
 * Copia la plantilla y adapta a este cliente: cada fila que su seguridad excluye se cambia por el mejor del mismo
 * patrón (o de uno parecido, como al generar); si no hay ninguno, se quita. Devuelve también la plantilla
 * tal cual, para que el diff (`RowChange`) muestre cada cambio.
 */
export async function routineFromTemplate(
  deps: Deps,
  orgId: string,
  templateId: string,
  catalog: CatalogExercise[],
  ctx: RoutineContext,
  newRowId: () => string,
): Promise<{ base: RoutineDraft; content: RoutineDraft; swaps: TemplateSwap[] }> {
  const exercises = new Map(catalog.map((e) => [e.id, e]))
  const base = await templateContent(deps, orgId, templateId, exercises, newRowId)
  const content = structuredClone(base)
  const swaps: TemplateSwap[] = []
  for (const day of content.days) {
    const next: RoutineRow[] = []
    for (const row of day.rows) {
      const ex = exercises.get(row.exerciseId)
      const why = ex ? excludedBecause(ex, ctx) : "sin_datos"
      if (!why) {
        next.push(row)
        continue
      }
      const inDay = new Set([...day.rows, ...next].map((r) => r.exerciseId))
      const sameEquipment = (c: CatalogExercise) => (c.equipment === row.exercise.equipment ? 0 : 1)
      // Mismo patrón; si ninguno le sirve, los parecidos que usa la generación (sentadilla → zancada → aislamiento).
      let best: CatalogExercise | undefined
      for (const pattern of [row.exercise.pattern, ...(PATTERN_FALLBACK[row.exercise.pattern] ?? [])]) {
        best = candidatesFor(pattern, catalog, ctx)
          .filter((c) => !inDay.has(c.id))
          .map((c, i) => ({ c, i }))
          .sort((a, b) => sameEquipment(a.c) - sameEquipment(b.c) || a.i - b.i)[0]?.c
        if (best) break
      }
      const reason = FILTER_REASON_TEXT[why]
      if (!best) {
        swaps.push({ rowId: row.rowId, before: row.exercise.name, after: null, reason, where: day.name })
        continue
      }
      // Lo que eligió quien hizo la plantilla se respeta; si cambia entre reps y tiempo, manda la tabla.
      const p = prescribe(best, { accessory: false }, ctx)
      const timedChanged = (p.durationS !== null) !== (row.durationS !== null)
      next.push(
        rowOf(best, row.rowId, {
          sets: timedChanged ? p.sets : row.sets,
          repsMin: timedChanged ? p.repsMin : row.repsMin,
          repsMax: timedChanged ? p.repsMax : row.repsMax,
          durationS: timedChanged ? p.durationS : row.durationS,
          restS: timedChanged ? p.restS : row.restS,
          targetWeightKg: startWeight(best, ctx),
          notes: row.notes,
        }),
      )
      swaps.push({ rowId: row.rowId, before: row.exercise.name, after: best.name, reason, where: day.name })
    }
    day.rows = next
  }
  for (const d of [base, content]) {
    for (const day of d.days) day.estMinutes = estimateDayMinutes(day.rows)
    d.daysPerWeek = d.days.length
    d.sessionMinutes = d.sessionMinutes || ctx.sessionMinutes || Math.max(0, ...d.days.map((x) => x.estMinutes))
  }
  return { base, content, swaps }
}

// ─── Plantillas de dieta (D12) ──────────────────────────────────────────────────────────────────

/** Una plantilla de dieta de este espacio, por alimentos (las de solo menú de ejemplo no se reescalan). */
export async function requireDietTemplate(deps: Deps, orgId: string, templateId: string): Promise<DietDraft> {
  const [t] = await deps.db
    .select({ id: diets.id })
    .from(diets)
    .where(and(eq(diets.id, templateId), eq(diets.orgId, orgId), eq(diets.isTemplate, true)))
  if (!t) throw notFound("No encontramos esa plantilla de dieta.")
  const found = await dietDraftOf(deps.db, orgId, t.id)
  if (!found)
    throw invalid("Esa plantilla no tiene alimentos de la tabla: no se puede llevar a la meta de un cliente.", {
      reason: "TEMPLATE_WITHOUT_FOODS",
    })
  return found.draft as DietDraft
}

/** La plantilla de dieta si sigue ahí (alguien pudo borrarla después de crear el hilo). */
export async function findDietTemplate(deps: Deps, orgId: string, templateId: string): Promise<DietDraft | null> {
  try {
    return await requireDietTemplate(deps, orgId, templateId)
  } catch {
    return null
  }
}
