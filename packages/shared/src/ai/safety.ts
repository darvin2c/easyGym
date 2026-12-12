/**
 * Reglas de seguridad sobre un borrador (docs/API-IA.md §5.6). Se evalúan en cada versión, al editar una fila a
 * mano y otra vez al aprobar con la ficha de ese momento. La generación ya filtra: la IA nunca propone un bloqueo.
 */
import type { DietDraft, Joint, RoutineDraft, SafetyCode, SafetyWarning } from "../api-ia-types"
import {
  type Actor,
  BELOW_BMR_FACTOR,
  DEFICIT_MAX_PCT,
  IMPACT_BMI,
  INJURY_LOAD_MIN,
  KCAL_FLOOR,
  PROTEIN_HIGH_G_PER_KG,
  SAFETY_SEVERITY,
  type Sex,
  TIME_OVER_PCT,
  VOLUME_MAX_WEEKLY_SETS,
} from "./clinical"
import type { CatalogFood, DietContext } from "./diet"
import { type CatalogExercise, type RoutineContext, weeklySetsByMuscle } from "./routine"

const JOINT_NAMES: Record<Joint, string> = {
  rodilla: "la rodilla",
  espalda_baja: "la espalda baja",
  hombro: "el hombro",
  codo: "el codo",
  muneca: "la muñeca",
  cadera: "la cadera",
  tobillo: "el tobillo",
  cuello: "el cuello",
}

function warning(
  code: SafetyCode,
  actor: Actor,
  message: string,
  rowId: string | null,
  facts: Record<string, unknown> = {},
): SafetyWarning {
  return { code, ...SAFETY_SEVERITY[code][actor], message, rowId, facts }
}

const LEVEL_RANK = { principiante: 0, intermedio: 1, avanzado: 2 } as const

export function evaluateRoutine(
  draft: RoutineDraft,
  ctx: RoutineContext,
  catalog: Map<string, CatalogExercise>,
): SafetyWarning[] {
  const out: SafetyWarning[] = []
  const a = ctx.actor
  for (const day of draft.days) {
    for (const row of day.rows) {
      const ex = catalog.get(row.exerciseId)
      if (!ex) {
        out.push(
          warning("NOT_IN_CATALOG", a, `${row.exercise.name} no está en el catálogo de este espacio.`, row.rowId),
        )
        continue
      }
      const s = ex.safety
      if (!s) {
        out.push(
          warning(
            "UNTAGGED",
            a,
            `${ex.name} no tiene datos de seguridad: complétalos para que la IA lo pueda revisar.`,
            row.rowId,
          ),
        )
        continue
      }
      for (const j of ctx.injuredJoints) {
        if (s.jointLoad[j] >= INJURY_LOAD_MIN)
          out.push(
            warning(
              "INJURY_LOAD",
              a,
              `${ex.name} carga ${JOINT_NAMES[j]}, que tiene una lesión o dolor anotado.`,
              row.rowId,
              {
                joint: j,
                load: s.jointLoad[j],
              },
            ),
          )
      }
      if (LEVEL_RANK[ex.level] > LEVEL_RANK[ctx.level ?? "principiante"])
        out.push(warning("LEVEL", a, `${ex.name} es de nivel ${ex.level}, más que el del cliente.`, row.rowId))
      const impactReason = ctx.parq?.joints
        ? "el PAR-Q marcó molestias en articulaciones"
        : (ctx.bmi ?? 0) >= IMPACT_BMI
          ? "con su peso actual conviene evitar saltos"
          : ctx.newToTraining
            ? "está en sus 2 primeras semanas"
            : null
      if (s.impact && impactReason)
        out.push(warning("IMPACT", a, `${ex.name} tiene impacto y ${impactReason}.`, row.rowId))
      if (s.impact && (ctx.parq?.heart || ctx.parq?.chestPain || ctx.parq?.dizziness))
        out.push(
          warning(
            "PARQ_INTENSITY",
            a,
            `${ex.name} es de alta intensidad y el PAR-Q marcó corazón, pecho o mareo.`,
            row.rowId,
          ),
        )
      if (ctx.pregnant && (s.impact || s.jointLoad.espalda_baja >= INJURY_LOAD_MIN))
        out.push(warning("PREGNANCY", a, `${ex.name} no conviene durante el embarazo o el posparto.`, row.rowId))
    }
    if (day.estMinutes > ctx.sessionMinutes * (1 + TIME_OVER_PCT))
      out.push(
        warning("TIME_OVER", a, `El ${day.name} dura unos ${day.estMinutes} min y tiene ${ctx.sessionMinutes}.`, null, {
          dayKey: day.key,
          estMinutes: day.estMinutes,
        }),
      )
  }
  for (const [muscle, sets] of weeklySetsByMuscle(draft.days)) {
    if (sets > VOLUME_MAX_WEEKLY_SETS)
      out.push(
        warning("VOLUME", a, `${sets} series semanales de ${muscle}: el tope es ${VOLUME_MAX_WEEKLY_SETS}.`, null, {
          muscle,
          sets,
        }),
      )
  }
  return out
}

export function evaluateDiet(draft: DietDraft, ctx: DietContext, foods: Map<string, CatalogFood>): SafetyWarning[] {
  const out: SafetyWarning[] = []
  const a = ctx.actor
  for (const meal of draft.meals) {
    for (const item of meal.items) {
      const f = foods.get(item.foodId)
      if (!f) {
        out.push(warning("NOT_IN_CATALOG", a, `${item.food.name} no está en el catálogo de este espacio.`, item.rowId))
        continue
      }
      if (!f.safety) {
        out.push(
          warning(
            "UNTAGGED",
            a,
            `${f.name} no tiene alérgenos anotados: complétalos para que la IA lo pueda revisar.`,
            item.rowId,
          ),
        )
        continue
      }
      const hit = f.safety.allergens.filter((x) => ctx.avoidAllergens.includes(x))
      if (hit.length)
        out.push(
          warning("ALLERGEN", a, `${f.name} tiene ${hit.join(" y ")}, que está en sus alergias.`, item.rowId, {
            allergens: hit,
          }),
        )
    }
  }
  const kcal = draft.totals.kcal
  // Una plantilla (sin cuerpo): el piso más bajo; lo demás depende de la persona y se revisa al usarla.
  const sex: Sex = ctx.body?.sex ?? "f"
  if (kcal < KCAL_FLOOR[sex])
    out.push(
      warning("KCAL_FLOOR", a, `${Math.round(kcal)} kcal está debajo del piso de ${KCAL_FLOOR[sex]} kcal.`, null, {
        kcal,
        floor: KCAL_FLOOR[sex],
      }),
    )
  const { bmr, tdee } = draft.energy
  if (bmr && kcal < bmr * BELOW_BMR_FACTOR)
    out.push(
      warning("BELOW_BMR", a, `${Math.round(kcal)} kcal está debajo de su gasto basal (${bmr} kcal).`, null, {
        kcal,
        bmr,
      }),
    )
  const deficit = tdee ? (tdee - kcal) / tdee : 0
  if (deficit > DEFICIT_MAX_PCT[a])
    out.push(
      warning(
        "DEFICIT_MAX",
        a,
        `El déficit es del ${Math.round(deficit * 100)} %: el tope es ${Math.round(DEFICIT_MAX_PCT[a] * 100)} %.`,
        null,
        {
          deficitPct: Math.round(deficit * 100),
        },
      ),
    )
  if (ctx.body && ctx.body.weightKg > 0 && draft.totals.proteinG / ctx.body.weightKg > PROTEIN_HIGH_G_PER_KG)
    out.push(warning("PROTEIN_HIGH", a, `Más de ${PROTEIN_HIGH_G_PER_KG} g de proteína por kilo.`, null))
  return out
}

/** Lo que falta aceptar antes de aprobar: bloqueos, y advertencias sin `override`. */
export function pendingWarnings(warnings: SafetyWarning[], overrides: { code: string; rowId?: string | null }[]) {
  const accepted = (w: SafetyWarning) => overrides.some((o) => o.code === w.code && (o.rowId ?? null) === w.rowId)
  return {
    blocks: warnings.filter((w) => w.severity === "block"),
    needsOverride: warnings.filter((w) => w.severity === "warn" && w.overridable && !accepted(w)),
  }
}

/**
 * En un ajuste (D19) o una propuesta, solo cuentan los avisos que trae el cambio: los que ya tenía el plan base en la
 * misma fila y con el mismo código se quitan. Los bloqueos y `PAIN_REVIEW` (el pedido por dolor) se quedan siempre.
 */
export function onlyNewWarnings(warnings: SafetyWarning[], base: SafetyWarning[]): SafetyWarning[] {
  const had = new Set(base.map((w) => `${w.code}|${w.rowId ?? ""}`))
  return warnings.filter(
    (w) => w.severity === "block" || w.code === "PAIN_REVIEW" || !had.has(`${w.code}|${w.rowId ?? ""}`),
  )
}
