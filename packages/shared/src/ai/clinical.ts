/**
 * Valores clínicos de partida (D17, docs/API-IA.md §5.2, §5.3, §5.6, §6.2, §6.3 y §8.3).
 *
 * Todo número que decide una rutina, una dieta o un bloqueo vive aquí, en un solo lugar, con pruebas.
 * Están listados para revisión de un entrenador y una nutricionista en docs/IA-VALORES-CLINICOS.md;
 * los marcados «REVISAR» son los más discutibles. Cambiarlos no requiere migración.
 */
import type { Goal, Level, SafetyCode } from "../api-ia-types"

export type Sex = "f" | "m" | "x"
export type Activity = "sedentaria" | "de_pie" | "activa" | "muy_activa"
export type Actor = "profesional" | "directo"

// ─── Rutina: prescripción (§5.2) ────────────────────────────────────────────────────────────────

export type GoalGroup = "fuerza" | "musculo" | "grasa_energia"

/** Cómo se agrupa cada objetivo de la ficha para la tabla de prescripción. REVISAR: rehabilitación. */
export const GOAL_GROUP: Record<Goal, GoalGroup> = {
  rendimiento: "fuerza",
  ganar_musculo: "musculo",
  bajar_grasa: "grasa_energia",
  energia: "grasa_energia",
  mantener: "grasa_energia",
  rehabilitacion: "grasa_energia",
}

export type Prescription = { setsMin: number; setsMax: number; repsMin: number; repsMax: number; restS: number }
export type TimedPrescription = { sets: number; secondsMin: number; secondsMax: number; restS: number }

export const PRESCRIPTION: Record<GoalGroup, Record<Level, Prescription>> = {
  fuerza: {
    principiante: { setsMin: 3, setsMax: 3, repsMin: 8, repsMax: 10, restS: 90 },
    intermedio: { setsMin: 4, setsMax: 4, repsMin: 5, repsMax: 8, restS: 120 },
    avanzado: { setsMin: 4, setsMax: 5, repsMin: 3, repsMax: 6, restS: 150 },
  },
  musculo: {
    principiante: { setsMin: 3, setsMax: 3, repsMin: 10, repsMax: 12, restS: 75 },
    intermedio: { setsMin: 4, setsMax: 4, repsMin: 8, repsMax: 12, restS: 90 },
    avanzado: { setsMin: 4, setsMax: 4, repsMin: 6, repsMax: 12, restS: 90 },
  },
  grasa_energia: {
    principiante: { setsMin: 3, setsMax: 3, repsMin: 10, repsMax: 15, restS: 60 },
    intermedio: { setsMin: 3, setsMax: 4, repsMin: 10, repsMax: 12, restS: 60 },
    avanzado: { setsMin: 4, setsMax: 4, repsMin: 8, repsMax: 12, restS: 60 },
  },
}

/** Ejercicios por tiempo (plancha, isométricos). */
export const TIMED_PRESCRIPTION: Record<Level, TimedPrescription> = {
  principiante: { sets: 3, secondsMin: 20, secondsMax: 30, restS: 45 },
  intermedio: { sets: 3, secondsMin: 30, secondsMax: 45, restS: 45 },
  avanzado: { sets: 3, secondsMin: 45, secondsMax: 60, restS: 45 },
}

export function prescriptionFor(goal: Goal | null, level: Level | null): Prescription {
  return PRESCRIPTION[GOAL_GROUP[goal ?? "mantener"]][level ?? "principiante"]
}

/** Peso inicial de quien no es principiante: récord reciente × este factor. */
export const START_WEIGHT_FACTOR = 0.8
/** Segundos de trabajo estimados por repetición, para estimar la duración del día. REVISAR. */
export const SECONDS_PER_REP = 3
/** Calentamiento y transición sumados a cada día. */
export const SESSION_OVERHEAD_MIN = 5

/** Minutos estimados de un día: series × (trabajo + descanso) + 5 min. */
export function estimateDayMinutes(
  rows: { sets: number; repsMax?: number | null; durationS?: number | null; restS: number }[],
): number {
  const seconds = rows.reduce((acc, r) => {
    const work = r.durationS ?? (r.repsMax ?? 10) * SECONDS_PER_REP
    return acc + r.sets * (work + r.restS)
  }, 0)
  return Math.round(seconds / 60 + SESSION_OVERHEAD_MIN)
}

export const PROGRESSION_TEXT: Record<Level, string> = {
  principiante:
    "Semanas 1 y 2, técnica con 3 repeticiones en reserva. Desde la 3, +2,5 kg cuando completes todas las series.",
  intermedio: "Doble progresión: primero sube repeticiones hasta el tope del rango, luego el peso.",
  avanzado: "Doble progresión: primero sube repeticiones hasta el tope del rango, luego el peso.",
}

// ─── Dieta: energía y metas (§5.3) ──────────────────────────────────────────────────────────────

/** Piso absoluto de kcal por sexo (KCAL_FLOOR). Con `x`, el punto medio. */
export const KCAL_FLOOR: Record<Sex, number> = { f: 1200, m: 1500, x: 1350 }

/** Factor de actividad por ocupación, antes de sumar los días de entrenamiento. REVISAR. */
export const ACTIVITY_BASE: Record<Activity, number> = { sedentaria: 1.2, de_pie: 1.3, activa: 1.4, muy_activa: 1.5 }
/** Lo que suma cada día de entrenamiento por semana. REVISAR. */
export const ACTIVITY_PER_TRAINING_DAY = 0.05
export const ACTIVITY_MIN = 1.2
export const ACTIVITY_MAX = 1.725

/** Ajuste por objetivo, como fracción del gasto. REVISAR: cuándo −15 % y cuándo −20 %. */
export const DEFICIT_PCT_DEFAULT = 0.15
export const DEFICIT_PCT_BMI_25 = 0.2
export const DEFICIT_MAX_KCAL = 500
/** Margen bajo `DEFICIT_MAX_PCT` al fijar la meta (directo con IMC ≥ 25: 17 %, no 20 %). */
export const DEFICIT_MARGIN_PCT = 0.03
export const SURPLUS_PCT = 0.1

/** g de proteína por kg. Con IMC ≥ 30 se calcula sobre el peso a IMC 25. */
export const PROTEIN_G_PER_KG_HIGH = 1.8
export const PROTEIN_G_PER_KG_BASE = 1.4
export const PROTEIN_REFERENCE_BMI = 25
export const PROTEIN_BMI_THRESHOLD = 30
/** Grasa: 25 % de las kcal y al menos 0.6 g/kg. */
export const FAT_PCT = 0.25
export const FAT_MIN_G_PER_KG = 0.6

export type Body = { weightKg: number; heightCm: number; age: number; sex: Sex }

export function bmi(weightKg: number, heightCm: number): number {
  const m = heightCm / 100
  return weightKg / (m * m)
}

/** Mifflin-St Jeor. Con `x`, el promedio de las dos fórmulas. */
export function bmrMifflin({ weightKg, heightCm, age, sex }: Body): number {
  const base = 10 * weightKg + 6.25 * heightCm - 5 * age
  if (sex === "m") return base + 5
  if (sex === "f") return base - 161
  return base - 78
}

export function activityFactor(activity: Activity | null, trainingDays: number): number {
  const f = ACTIVITY_BASE[activity ?? "sedentaria"] + ACTIVITY_PER_TRAINING_DAY * Math.max(0, trainingDays)
  return Math.min(ACTIVITY_MAX, Math.max(ACTIVITY_MIN, f))
}

export type EnergyPlan = {
  bmr: number
  tdee: number
  /** Ajuste aplicado de verdad, tras acotar (negativo = déficit). */
  adjustmentPct: number
  kcal: number
  label: "Déficit" | "Mantenimiento" | "Superávit"
  /** Por qué no se aplicó el ajuste completo. */
  clampedBy: "KCAL_FLOOR" | "BMR" | null
  proteinG: number
  fatG: number
  carbsG: number
}

/**
 * La meta de kcal y macros. Se acota al rango permitido: nunca bajo el piso y, para el usuario directo,
 * nunca bajo el BMR (se achica el déficit). Así una generación nunca produce un bloqueo.
 */
export function energyPlan(
  body: Body,
  goal: Goal | null,
  activity: Activity | null,
  trainingDays: number,
  actor: Actor,
): EnergyPlan {
  const bmr = bmrMifflin(body)
  const tdee = bmr * activityFactor(activity, trainingDays)
  const bodyBmi = bmi(body.weightKg, body.heightCm)
  let delta = 0
  if (goal === "bajar_grasa") {
    // Con margen bajo el tope del actor: las porciones suman un poco distinto de la meta y no deben pasarlo.
    const pct = Math.min(
      bodyBmi >= 25 ? DEFICIT_PCT_BMI_25 : DEFICIT_PCT_DEFAULT,
      DEFICIT_MAX_PCT[actor] - DEFICIT_MARGIN_PCT,
    )
    delta = -Math.min(tdee * pct, DEFICIT_MAX_KCAL)
  } else if (goal === "ganar_musculo") delta = tdee * SURPLUS_PCT
  let kcal = tdee + delta
  let clampedBy: EnergyPlan["clampedBy"] = null
  if (actor === "directo" && kcal < bmr) {
    kcal = bmr
    clampedBy = "BMR"
  }
  if (kcal < KCAL_FLOOR[body.sex]) {
    kcal = KCAL_FLOOR[body.sex]
    clampedBy = "KCAL_FLOOR"
  }
  kcal = Math.round(kcal)
  const { proteinG, fatG, carbsG } = macroTargets(kcal, body, goal)
  const adjustmentPct = Math.round(((kcal - tdee) / tdee) * 1000) / 10
  return {
    bmr: Math.round(bmr),
    tdee: Math.round(tdee),
    adjustmentPct,
    kcal,
    label: adjustmentPct < -1 ? "Déficit" : adjustmentPct > 1 ? "Superávit" : "Mantenimiento",
    clampedBy,
    proteinG,
    fatG,
    carbsG,
  }
}

export function proteinReferenceKg(weightKg: number, heightCm: number): number {
  if (bmi(weightKg, heightCm) < PROTEIN_BMI_THRESHOLD) return weightKg
  const m = heightCm / 100
  return PROTEIN_REFERENCE_BMI * m * m
}

export function macroTargets(kcal: number, body: Pick<Body, "weightKg" | "heightCm">, goal: Goal | null) {
  const perKg = goal === "bajar_grasa" || goal === "ganar_musculo" ? PROTEIN_G_PER_KG_HIGH : PROTEIN_G_PER_KG_BASE
  const proteinG = Math.round(perKg * proteinReferenceKg(body.weightKg, body.heightCm))
  const fatG = Math.round(Math.max((kcal * FAT_PCT) / 9, FAT_MIN_G_PER_KG * body.weightKg))
  const carbsG = Math.max(0, Math.round((kcal - proteinG * 4 - fatG * 9) / 4))
  return { proteinG, fatG, carbsG }
}

// ─── Plantillas de dieta sin cliente (D12) ────────────────────────────────────────────────────────

/** Meta de kcal que se acepta para una plantilla: del piso más bajo a un techo razonable. REVISAR. */
export const TEMPLATE_KCAL_MIN = 1200
export const TEMPLATE_KCAL_MAX = 4000
/** Lo que se ofrece al preguntar «¿para unas cuántas kcal?». */
export const TEMPLATE_KCAL_CHOICES = [1500, 1800, 2000, 2200, 2500] as const
/** Reparto de referencia sin peso: proteína (más alta si la meta es bajar grasa o ganar músculo) y grasa. REVISAR. */
export const TEMPLATE_PROTEIN_PCT = 0.25
export const TEMPLATE_PROTEIN_PCT_HIGH = 0.3
export const TEMPLATE_FAT_PCT = 0.3

/** Macros de referencia para una meta de kcal sin cliente: por porcentaje de la energía, no por kilo. */
export function referenceTargets(kcal: number, goal: Goal | null) {
  const pct = goal === "bajar_grasa" || goal === "ganar_musculo" ? TEMPLATE_PROTEIN_PCT_HIGH : TEMPLATE_PROTEIN_PCT
  const proteinG = Math.round((kcal * pct) / 4)
  const fatG = Math.round((kcal * TEMPLATE_FAT_PCT) / 9)
  const carbsG = Math.max(0, Math.round((kcal - proteinG * 4 - fatG * 9) / 4))
  return { proteinG, fatG, carbsG }
}

/** Validación del día generado (§5.3 `validate`). */
export const DAY_KCAL_TOLERANCE = 0.05
export const DAY_PROTEIN_MIN_RATIO = 0.9

// ─── Reglas de seguridad (§5.6) ─────────────────────────────────────────────────────────────────

/** Carga articular (0–3) desde la que un ejercicio «carga» una articulación lesionada. */
export const INJURY_LOAD_MIN = 2
/** Advertencia si las kcal quedan bajo BMR × este factor. */
export const BELOW_BMR_FACTOR = 0.9
/** Déficit máximo sobre el gasto. */
export const DEFICIT_MAX_PCT: Record<Actor, number> = { profesional: 0.25, directo: 0.2 }
export const PROTEIN_HIGH_G_PER_KG = 2.5
/** Sin impacto con IMC ≥ 30 o en las 2 primeras semanas de un principiante. */
export const IMPACT_BMI = 30
export const BEGINNER_NO_IMPACT_WEEKS = 2
/** Posparto: meses tras el parto en que siguen las reglas de embarazo. */
export const POSTPARTUM_MONTHS = 6
/** Progresión por semana (profesional): carga y volumen. */
export const PROGRESSION_MAX_LOAD_PCT = 0.1
export const PROGRESSION_MAX_VOLUME_PCT = 0.2
/** Progresión por semana (usuario directo): +2,5 kg o +1 serie. */
export const DIRECT_MAX_LOAD_STEP_KG = 2.5
export const DIRECT_MAX_SET_STEP = 1
/** Día estimado sobre el tiempo disponible + 15 %. */
export const TIME_OVER_PCT = 0.15
/** Generación: se quitan accesorios si el día pasa el tiempo disponible × 1.1. */
export const GENERATE_TIME_MAX_FACTOR = 1.1
/** Series semanales por músculo. */
export const VOLUME_MAX_WEEKLY_SETS = 20

type Severity = { severity: "block" | "warn"; overridable: boolean }
const warn: Severity = { severity: "warn", overridable: true }
const block: Severity = { severity: "block", overridable: false }

/**
 * Qué hace cada regla según quién decide. En el usuario directo, `TIME_OVER` y `VOLUME` se recortan solos
 * y `BELOW_BMR` y `RISK_OPEN` no llegan a ocurrir (el paso `energy` acota; con riesgo no se ajusta solo):
 * por eso quedan como bloqueo si alguna vez aparecen.
 */
export const SAFETY_SEVERITY: Record<SafetyCode, Record<Actor, Severity>> = {
  ALLERGEN: { profesional: block, directo: block },
  INJURY_LOAD: { profesional: warn, directo: block },
  KCAL_FLOOR: { profesional: warn, directo: block },
  BELOW_BMR: { profesional: warn, directo: block },
  DEFICIT_MAX: { profesional: warn, directo: block },
  PREGNANCY: { profesional: warn, directo: block },
  LEVEL: { profesional: warn, directo: block },
  IMPACT: { profesional: warn, directo: block },
  PARQ_INTENSITY: { profesional: warn, directo: block },
  PROGRESSION: { profesional: warn, directo: block },
  TIME_OVER: { profesional: warn, directo: block },
  VOLUME: { profesional: warn, directo: block },
  PROTEIN_HIGH: { profesional: warn, directo: block },
  RISK_OPEN: { profesional: warn, directo: block },
  NOT_IN_CATALOG: { profesional: block, directo: block },
  UNTAGGED: { profesional: warn, directo: block },
  PAIN_REVIEW: { profesional: warn, directo: block },
}

// ─── El vigilante (§6.2) ────────────────────────────────────────────────────────────────────────

export const WATCHER = {
  /** `sets_incomplete`: menos de esta fracción de series hechas en las últimas N sesiones de ese día. */
  setsIncompleteRatio: 0.75,
  setsIncompleteSessions: 2,
  /** `easy_completion`: todo al tope en N sesiones seguidas → +2,5 kg (o +1 rep). */
  easyCompletionSessions: 2,
  easyCompletionLoadStepKg: 2.5,
  /** `load_stall`: mismo peso y reps durante N semanas con todas las series hechas. */
  loadStallWeeks: 3,
  /** `adherence_low`: menos de esta fracción de sesiones planeadas en N semanas. */
  adherenceLowRatio: 0.5,
  adherenceWeeks: 2,
  /** `weight_flat`: variación semanal ≤ esta fracción durante N semanas, con cumplimiento ≥ el mínimo. */
  weightFlatWeeklyPct: 0.002,
  weightFlatWeeks: 3,
  weightFlatMinAdherence: 0.7,
  weightFlatKcalStepDown: [100, 150] as const,
  weightFlatKcalStepUp: 150,
  /** `weight_fast`: pérdida semanal > esta fracción durante N semanas. */
  weightFastWeeklyPct: 0.01,
  weightFastWeeks: 2,
  /** `food_off_plan`: registra ≥ N de 7 días y la media se desvía > esta fracción. */
  foodOffPlanMinDays: 5,
  foodOffPlanDeviation: 0.15,
  /** Como máximo N propuestas pendientes por cliente. */
  maxPendingPerClient: 3,
  /** Tras «Descartar», la misma regla y objetivo no vuelve en N días. */
  dismissCooldownDays: 14,
  /** Una propuesta pendiente vence a los N días. */
  proposalTtlDays: 7,
  /** Espera para juntar eventos antes de evaluar. */
  eventDebounceMin: 10,
} as const

// ─── Dolor y riesgo en el texto (§6.3) ──────────────────────────────────────────────────────────

export const PAIN = {
  /** Abre señal de riesgo, lesión «por confirmar» y corre `pain_reported`. */
  open: 0.7,
  /** Solo se marca en la bandeja. */
  mention: 0.4,
  /** Señal de alarma: aviso con prioridad; al directo, la plantilla de atención médica. */
  alarm: 0.6,
} as const

export type PainOutcome = "open" | "mention" | "none"
export function painOutcome(score: number): PainOutcome {
  if (score >= PAIN.open) return "open"
  if (score >= PAIN.mention) return "mention"
  return "none"
}

// ─── Usuario directo: límites prudentes (§8.3) ──────────────────────────────────────────────────

export const DIRECT_LIMITS = {
  /** Cambio máximo de kcal por ajuste, y cada cuántos días. */
  kcalStepMax: 150,
  kcalStepEveryDays: 14,
  /** Ajustes automáticos por semana: uno en la rutina y otro en la dieta. */
  autoAdjustPerWeek: { routine: 1, diet: 1 },
  /** Ejercicios pausados que vuelven tras cerrar una señal: con una serie menos la primera semana. */
  resumeSetsDelta: -1,
} as const
