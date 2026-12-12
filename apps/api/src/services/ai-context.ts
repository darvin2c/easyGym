/**
 * La ficha como contexto de la IA (docs/API-IA.md §3.4): lo que usará, lo que falta, y los contextos de
 * generación del motor (`RoutineContext`, `DietContext`). A Jev no va ningún nombre ni id (§17.2).
 */
import {
  addDays,
  checkins,
  clientProfiles,
  dietMeals,
  diets,
  diffDays,
  exercises,
  foodLogs,
  foods,
  todayInZone,
  user,
  workoutSets,
  workouts,
} from "@easygym/db"
import type { Actor } from "@easygym/shared/ai/clinical"
import { bmi } from "@easygym/shared/ai/clinical"
import type { CatalogFood, DietContext } from "@easygym/shared/ai/diet"
import type { CatalogExercise, RoutineContext } from "@easygym/shared/ai/routine"
import type {
  Allergen,
  ClientProfile,
  ContextFact,
  ExerciseSafety,
  FoodSafety,
  Goal,
  Joint,
  Level,
  MissingField,
} from "@easygym/shared/api-ia-types"
import { and, asc, countDistinct, desc, eq, gte, isNotNull, isNull, max, or, sql } from "drizzle-orm"
import type { Deps } from "../deps"
import type { OrgRow } from "../lib/context"
import { getProfile } from "./profile"
import { localClock } from "./reminders"

export type AiKind = "routine" | "diet"

export type Subject = {
  clientId: string
  fullName: string
  firstName: string
  profile: ClientProfile
  /** `allergies` null en la base: nunca se preguntó (distinto de «ninguna»). */
  allergiesAnswered: boolean
  /**
   * Lo que registró hace poco (regla 2 de PRODUCTO.md): su último check-in de los últimos 30 días y cuántos de los
   * últimos 7 días registró comidas (null si no tiene dieta en este espacio).
   */
  recent: {
    checkin: { date: string; weightKg: number | null; waistCm: number | null; note: string | null } | null
    foodLogDays: number | null
    /** Peso de los check-ins de las últimas 8 semanas: del primero al último (≥ 14 días entre ellos). */
    weightTrend: WeightTrend | null
    /** Patrones de las comidas de los últimos 14 días, por reglas («Suele saltarse Media tarde»). */
    mealPatterns: string[]
  }
}

export type WeightTrend = { fromKg: number; toKg: number; deltaKg: number; weeks: number }

/** Tendencia del peso: hace falta al menos dos check-ins con peso separados por 14 días o más. */
export function weightTrendOf(points: { date: string; weightKg: number }[]): WeightTrend | null {
  const sorted = [...points].sort((a, b) => a.date.localeCompare(b.date))
  const first = sorted[0]
  const last = sorted.at(-1)
  if (!first || !last || first === last) return null
  const days = diffDays(first.date, last.date)
  if (days < 14) return null
  return {
    fromKg: first.weightKg,
    toKg: last.weightKg,
    deltaKg: Math.round((last.weightKg - first.weightKg) * 10) / 10,
    weeks: Math.round(days / 7),
  }
}

const kg = (n: number) => `${String(Math.abs(n)).replace(".", ",")} kg`
export function weightTrendLabel(t: WeightTrend) {
  const span = `${t.weeks} ${t.weeks === 1 ? "semana" : "semanas"}`
  if (Math.abs(t.deltaKg) < 0.5) return `Peso estable en ${span} (${kg(t.toKg)})`
  return `${t.deltaKg < 0 ? "Bajó" : "Subió"} ${kg(t.deltaKg)} en ${span} (de ${kg(t.fromKg)} a ${kg(t.toKg)})`
}

const MEAL_MIN_DAYS = 4
const LATE_MIN = 90
const toMinutes = (hhmm: string) => {
  const [h, m] = hhmm.split(":").map(Number)
  return (h ?? 0) * 60 + (m ?? 0)
}
const hhmm = (min: number) => `${String(Math.floor(min / 60)).padStart(2, "0")}:${String(min % 60).padStart(2, "0")}`
const foldMeal = (s: string) =>
  s
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .toLowerCase()
    .trim()

/**
 * Patrones de las comidas, por reglas sobre los registros (sin IA): con al menos 4 días con algún registro,
 * - «Suele saltarse X»: una comida del plan sin registro en 70 % o más de esos días;
 * - «X tarde»: una comida registrada 3 días o más, con la hora mediana 90 min o más después de la del plan.
 * `minutes`: minuto del día (hora local) en que se registró.
 */
export function mealPatternsOf(
  meals: { name: string; time: string }[],
  logs: { date: string; mealName: string; minutes: number }[],
): string[] {
  const days = new Set(logs.map((l) => l.date))
  if (days.size < MEAL_MIN_DAYS) return []
  const out: string[] = []
  for (const m of meals) {
    const mine = logs.filter((l) => foldMeal(l.mealName) === foldMeal(m.name))
    const logged = new Set(mine.map((l) => l.date))
    if ((days.size - logged.size) / days.size >= 0.7) {
      out.push(`Suele saltarse ${m.name.toLowerCase()}`)
      continue
    }
    if (logged.size < 3) continue
    // Por día, el primer registro de esa comida.
    const firstByDay = [...logged].map((d) => Math.min(...mine.filter((l) => l.date === d).map((l) => l.minutes)))
    const sorted = firstByDay.sort((a, b) => a - b)
    const median = sorted[Math.floor(sorted.length / 2)] as number
    if (median - toMinutes(m.time) >= LATE_MIN)
      out.push(`${m.name} tarde: suele registrarla a las ${hhmm(median)} (plan: ${m.time})`)
  }
  return out
}

/** El peso con el que se calcula: el del último check-in reciente si lo hay; si no, el de la ficha. */
export const currentWeight = (s: Subject) => s.recent.checkin?.weightKg ?? s.profile.weightKg

const MONTHS = ["ene", "feb", "mar", "abr", "may", "jun", "jul", "ago", "sep", "oct", "nov", "dic"]
export const shortDay = (d: string) => `${Number(d.slice(8, 10))} ${MONTHS[Number(d.slice(5, 7)) - 1]}`

export async function loadSubject(deps: Deps, org: OrgRow, clientId: string): Promise<Subject> {
  const profile = await getProfile(deps.db, clientId, org.timezone)
  const [row] = await deps.db.select({ name: user.name }).from(user).where(eq(user.id, clientId))
  const [raw] = await deps.db
    .select({ allergies: clientProfiles.allergies })
    .from(clientProfiles)
    .where(eq(clientProfiles.userId, clientId))
  const fullName = row?.name ?? ""
  return {
    clientId,
    fullName,
    firstName: fullName.split(" ")[0] || fullName,
    profile,
    allergiesAnswered: raw?.allergies != null,
    recent: await recentOf(deps, org, clientId),
  }
}

async function recentOf(deps: Deps, org: OrgRow, clientId: string): Promise<Subject["recent"]> {
  const today = todayInZone(org.timezone, deps.now())
  const [ci] = await deps.db
    .select({
      date: checkins.date,
      weightKg: checkins.weightKg,
      measurements: checkins.measurements,
      note: checkins.note,
    })
    .from(checkins)
    .where(and(eq(checkins.clientId, clientId), gte(checkins.date, addDays(today, -30))))
    .orderBy(desc(checkins.date), desc(checkins.createdAt))
    .limit(1)
  const weights = await deps.db
    .select({ date: checkins.date, weightKg: checkins.weightKg })
    .from(checkins)
    .where(and(eq(checkins.clientId, clientId), gte(checkins.date, addDays(today, -56)), isNotNull(checkins.weightKg)))
  const [diet] = await deps.db
    .select({ id: diets.id })
    .from(diets)
    .where(
      and(eq(diets.orgId, org.id), eq(diets.clientId, clientId), eq(diets.active, true), eq(diets.isTemplate, false)),
    )
    .limit(1)
  const [logs] = diet
    ? await deps.db
        .select({ days: countDistinct(foodLogs.date) })
        .from(foodLogs)
        .where(and(eq(foodLogs.orgId, org.id), eq(foodLogs.clientId, clientId), gte(foodLogs.date, addDays(today, -6))))
    : []
  let mealPatterns: string[] = []
  if (diet) {
    const meals = await deps.db
      .select({ name: dietMeals.name, time: dietMeals.time })
      .from(dietMeals)
      .where(eq(dietMeals.dietId, diet.id))
      .orderBy(asc(dietMeals.order))
    const recentLogs = await deps.db
      .select({ date: foodLogs.date, mealName: foodLogs.mealName, at: foodLogs.createdAt })
      .from(foodLogs)
      .where(and(eq(foodLogs.orgId, org.id), eq(foodLogs.clientId, clientId), gte(foodLogs.date, addDays(today, -13))))
    mealPatterns = mealPatternsOf(
      meals,
      recentLogs.map((l) => ({ date: l.date, mealName: l.mealName, minutes: localClock(l.at, org.timezone).minutes })),
    )
  }
  return {
    weightTrend: weightTrendOf(weights.map((w) => ({ date: w.date, weightKg: w.weightKg as number }))),
    mealPatterns,
    checkin: ci
      ? {
          date: ci.date,
          weightKg: ci.weightKg,
          waistCm: (ci.measurements as Record<string, number>).waistCm ?? null,
          note: ci.note,
        }
      : null,
    foodLogDays: diet ? Number(logs?.days ?? 0) : null,
  }
}

// ─── Nombres fuera del texto que va a Jev ───────────────────────────────────────────────────────

const fold = (s: string) => s.normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase()

/**
 * Quita del texto libre cada palabra de los nombres conocidos (de ≥ 3 letras), sin importar tildes ni mayúsculas.
 * Con `asNames`, solo donde va con mayúscula (escrita como nombre): «Dolores» sí, «dolores de espalda» no.
 */
export function stripNames(text: string, names: string[], opts: { asNames?: boolean } = {}): string {
  const parts = new Set(names.flatMap((n) => fold(n).split(/\s+/)).filter((w) => w.length >= 3))
  const named = (w: string) => !opts.asNames || /^\p{Lu}/u.test(w)
  return text
    .split(/(\s+|[.,;:!?¿¡()"«»])/)
    .map((w) => (parts.has(fold(w)) && named(w) ? "" : w))
    .join("")
    .replace(/\s{2,}/g, " ")
    .replace(/\s+([.,;:!?])/g, "$1")
    .trim()
}

// ─── Catálogo ───────────────────────────────────────────────────────────────────────────────────

/** Ejercicios del catálogo global y del espacio, con sus datos de seguridad (null si faltan). */
export async function loadExerciseCatalog(deps: Deps, orgId: string): Promise<CatalogExercise[]> {
  const rows = await deps.db
    .select()
    .from(exercises)
    .where(or(isNull(exercises.orgId), eq(exercises.orgId, orgId)))
    .orderBy(asc(exercises.name))
  return rows.map((e) => ({
    id: e.id,
    key: e.key,
    name: e.name,
    primaryMuscle: e.primaryMuscle,
    equipment: e.equipment,
    level: e.level as Level,
    safety:
      // Un ejercicio archivado sigue en el mapa (los borradores que lo tienen no se rompen), pero la IA no lo elige.
      !e.archivedAt && e.pattern && e.jointLoad && e.impact != null && e.timed != null && e.stance
        ? ({
            pattern: e.pattern,
            jointLoad: e.jointLoad,
            impact: e.impact,
            timed: e.timed,
            stance: e.stance,
            freeWeight: e.freeWeight ?? false,
          } as ExerciseSafety)
        : null,
  }))
}

export async function loadFoodCatalog(deps: Deps, orgId: string): Promise<CatalogFood[]> {
  const rows = await deps.db
    .select()
    .from(foods)
    .where(or(isNull(foods.orgId), eq(foods.orgId, orgId)))
    .orderBy(asc(foods.name))
  return rows.map((f) => ({
    id: f.id,
    name: f.name,
    group: f.group,
    per100: { kcal: f.kcal, proteinG: f.proteinG, carbsG: f.carbsG, fatG: f.fatG },
    portions: f.portions,
    safety:
      f.allergens != null
        ? ({
            allergens: f.allergens,
            planner: f.planner ?? false,
            diet: f.diet ?? [],
            mealTypes: f.mealTypes ?? [],
            defaultPortion: f.defaultPortion,
          } as FoodSafety)
        : null,
  }))
}

// ─── Contextos del motor ────────────────────────────────────────────────────────────────────────

export function ageOf(birthDate: string | null, today: string): number | null {
  if (!birthDate) return null
  const [y, m, d] = birthDate.split("-").map(Number) as [number, number, number]
  const [ty, tm, td] = today.split("-").map(Number) as [number, number, number]
  return ty - y - (tm < m || (tm === m && td < d) ? 1 : 0)
}

/** Articulaciones con lesión activa o con una señal de dolor abierta. */
export function injuredJoints(p: ClientProfile): Joint[] {
  const out = new Set<Joint>()
  for (const i of p.injuries) if (i.status === "activa" && i.joint !== "otra") out.add(i.joint)
  for (const r of p.riskSignals) if (r.kind === "dolor" && r.joint) out.add(r.joint)
  return [...out]
}

async function trainingHistory(deps: Deps, orgId: string, clientId: string, now: Date) {
  const [first] = await deps.db
    .select({ at: sql<Date | null>`min(${workouts.startedAt})` })
    .from(workouts)
    .where(and(eq(workouts.orgId, orgId), eq(workouts.clientId, clientId)))
  const since = new Date(now.getTime() - 56 * 86400000)
  const best = await deps.db
    .select({ exerciseId: workoutSets.exerciseId, kg: max(workoutSets.weightKg) })
    .from(workoutSets)
    .innerJoin(workouts, eq(workouts.id, workoutSets.workoutId))
    .where(and(eq(workouts.orgId, orgId), eq(workouts.clientId, clientId), gte(workouts.startedAt, since)))
    .groupBy(workoutSets.exerciseId)
  const firstAt = first?.at ? new Date(first.at) : null
  return {
    newToTraining: !firstAt || now.getTime() - firstAt.getTime() < 14 * 86400000,
    recentBestKg: Object.fromEntries(best.filter((b) => b.kg != null).map((b) => [b.exerciseId, b.kg as number])),
  }
}

export async function routineContextOf(
  deps: Deps,
  orgId: string,
  s: Subject,
  actor: Actor,
  request: string | null,
  now: Date,
): Promise<RoutineContext> {
  const p = s.profile
  const flags = new Set(p.parq?.flags ?? [])
  const history = await trainingHistory(deps, orgId, s.clientId, now)
  return {
    actor,
    goal: p.goal,
    level: p.level,
    daysPerWeek: p.daysPerWeek ?? 3,
    sessionMinutes: p.sessionMinutes ?? 45,
    equipment: { places: p.equipment.places.length ? p.equipment.places : ["gym"], items: p.equipment.items },
    injuredJoints: injuredJoints(p),
    parq: p.parq
      ? {
          heart: flags.has("heart"),
          chestPain: flags.has("chestPain"),
          dizziness: flags.has("dizziness"),
          joints: flags.has("joints"),
          bloodPressure: flags.has("bloodPressure"),
        }
      : null,
    pregnant: flags.has("pregnancy") || p.riskSignals.some((r) => r.kind === "embarazo"),
    bmi: currentWeight(s) && p.heightCm ? Math.round(bmi(currentWeight(s) as number, p.heightCm) * 10) / 10 : null,
    newToTraining: (p.level ?? "principiante") === "principiante" && history.newToTraining,
    likes: p.trainingLikes,
    dislikes: p.trainingDislikes,
    weekdays: p.preferredWeekdays,
    request: request ? stripNames(request, [s.fullName]) : null,
    recentBestKg: history.recentBestKg,
  }
}

/** null si faltan los datos del cuerpo (la IA pregunta antes de generar). */
export function dietContextOf(s: Subject, actor: Actor, request: string | null, today: string): DietContext | null {
  const p = s.profile
  const age = ageOf(p.birthDate, today)
  const weightKg = currentWeight(s)
  if (!weightKg || !p.heightCm || age == null || !p.sex) return null
  const diet = p.foodStyle.includes("vegana") ? "vegana" : p.foodStyle.includes("vegetariana") ? "vegetariana" : null
  return {
    actor,
    body: { weightKg, heightCm: p.heightCm, age, sex: p.sex },
    referenceKcal: null,
    goal: p.goal,
    activity: p.activity,
    trainingDays: p.daysPerWeek ?? 3,
    avoidAllergens: [...new Set([...p.allergies, ...p.intolerances])] as Allergen[],
    diet,
    dislikes: p.foodDislikes,
    request: request ? stripNames(request, [s.fullName]) : null,
  }
}

// ─── Usará de su ficha / Falta en la ficha ──────────────────────────────────────────────────────

const GOAL_LABEL: Record<Goal, string> = {
  bajar_grasa: "Bajar grasa",
  ganar_musculo: "Ganar músculo",
  energia: "Tener más energía",
  rendimiento: "Rendimiento",
  rehabilitacion: "Rehabilitación",
  mantener: "Mantenerse",
}
const JOINT_LABEL: Record<Joint, string> = {
  rodilla: "rodilla",
  espalda_baja: "espalda baja",
  hombro: "hombro",
  codo: "codo",
  muneca: "muñeca",
  cadera: "cadera",
  tobillo: "tobillo",
  cuello: "cuello",
}
const ALLERGEN_LABEL: Record<Allergen, string> = {
  lactosa: "lactosa",
  gluten: "gluten",
  mariscos: "mariscos",
  pescado: "pescado",
  mani: "maní",
  frutos_secos: "frutos secos",
  huevo: "huevo",
  soya: "soya",
}
const ACTIVITY_LABEL = {
  sedentaria: "Sedentaria",
  de_pie: "De pie todo el día",
  activa: "Activa",
  muy_activa: "Muy activa",
}

export function aiContext(s: Subject, kind: AiKind, today: string): { uses: ContextFact[]; missing: MissingField[] } {
  const p = s.profile
  const uses: ContextFact[] = []
  const missing: MissingField[] = []
  const age = ageOf(p.birthDate, today)
  const fact = (key: string, label: string, source: ContextFact["source"] = "ficha") =>
    uses.push({ key, label, source })
  if (age != null) fact("age", `${age} años`)
  const ci = s.recent.checkin
  if (ci?.weightKg) fact("weightKg", `${ci.weightKg} kg (check-in del ${shortDay(ci.date)})`, "registro")
  else if (p.weightKg) fact("weightKg", `${p.weightKg} kg`)
  if (ci?.waistCm) fact("waistCm", `Cintura ${ci.waistCm} cm (check-in del ${shortDay(ci.date)})`, "registro")
  if (ci?.note) fact("checkinNote", `Nota del check-in: «${ci.note.slice(0, 80)}»`, "registro")
  if (s.recent.weightTrend) fact("weightTrend", weightTrendLabel(s.recent.weightTrend), "historial")
  if (kind === "diet" && s.recent.foodLogDays != null)
    fact("foodLogDays", `Registró comidas ${s.recent.foodLogDays} de los últimos 7 días`, "registro")
  if (kind === "diet" && s.recent.mealPatterns.length)
    fact("mealPatterns", s.recent.mealPatterns.join(" · "), "registro")
  if (p.goal) fact("goal", GOAL_LABEL[p.goal])
  const joints = injuredJoints(p)
  if (kind === "routine") {
    if (p.level) fact("level", p.level[0]?.toUpperCase() + p.level.slice(1))
    if (p.daysPerWeek) fact("daysPerWeek", `${p.daysPerWeek} días por semana`)
    if (p.sessionMinutes) fact("sessionMinutes", `${p.sessionMinutes} min por sesión`)
    if (p.equipment.places.length)
      fact(
        "equipment",
        p.equipment.places.includes("gym")
          ? "Entrena en gym"
          : `En casa: ${p.equipment.items.join(", ") || "peso corporal"}`,
      )
    if (joints.length) fact("injuries", `Cuidar ${joints.map((j) => JOINT_LABEL[j]).join(", ")}`)
    else if (p.injuriesAnswered) fact("injuries", "Sin lesiones")
    if (!p.daysPerWeek)
      missing.push({
        field: "daysPerWeek",
        label: "Días por semana",
        impact: "Sin esto no sé cuántos días armar.",
        required: true,
        chips: [2, 3, 4, 5].map((n) => ({ label: `${n} días`, value: n })),
        canAskClient: true,
      })
    if (!p.injuriesAnswered)
      missing.push({
        field: "injuries",
        label: "Lesiones o dolores",
        impact: "Sin esto, la IA evita lo que cargue rodillas y espalda.",
        required: true,
        chips: [
          { label: "Ninguna", value: [] },
          { label: "Rodilla", value: ["rodilla"] },
          { label: "Espalda baja", value: ["espalda_baja"] },
          { label: "Hombro", value: ["hombro"] },
        ],
        canAskClient: true,
      })
    if (!p.equipment.places.length)
      missing.push({
        field: "equipment",
        label: "Dónde entrena",
        impact: "Sin esto no sé qué equipo tiene.",
        required: true,
        chips: [
          { label: "Gym", value: { places: ["gym"], items: [] } },
          { label: "Casa con mancuernas", value: { places: ["casa"], items: ["mancuernas"] } },
          { label: "Casa sin equipo", value: { places: ["casa"], items: [] } },
        ],
        canAskClient: true,
      })
    if (!p.sessionMinutes)
      missing.push({
        field: "sessionMinutes",
        label: "Tiempo por sesión",
        impact: "Lo dejo en 45 min.",
        required: false,
        chips: [30, 45, 60].map((n) => ({ label: `${n} min`, value: n })),
        canAskClient: true,
      })
    if (!p.level)
      missing.push({
        field: "level",
        label: "Nivel",
        impact: "Lo tomo como principiante.",
        required: false,
        chips: ["principiante", "intermedio", "avanzado"].map((v) => ({ label: v, value: v })),
        canAskClient: true,
      })
  } else {
    if (p.heightCm) fact("heightCm", `${p.heightCm} cm`)
    if (p.activity) fact("activity", ACTIVITY_LABEL[p.activity])
    const avoid = [...new Set([...p.allergies, ...p.intolerances])]
    if (avoid.length) fact("allergies", `Sin ${avoid.map((a) => ALLERGEN_LABEL[a]).join(", ")}`)
    else if (s.allergiesAnswered) fact("allergies", "Sin alergias")
    if (p.foodStyle.length) fact("foodStyle", p.foodStyle.join(", "))
    const body: [keyof ClientProfile, string, string][] = [
      ["weightKg", "Peso", "Sin el peso no puedo calcular su gasto."],
      ["heightCm", "Talla", "Sin la talla no puedo calcular su gasto."],
      ["birthDate", "Fecha de nacimiento", "Sin la edad no puedo calcular su gasto."],
      ["sex", "Sexo", "Sin esto no puedo calcular su gasto."],
    ]
    for (const [field, label, impact] of body)
      if (p[field] == null)
        missing.push({
          field,
          label,
          impact,
          required: true,
          chips:
            field === "sex"
              ? [
                  { label: "Mujer", value: "f" },
                  { label: "Hombre", value: "m" },
                ]
              : [],
          canAskClient: true,
        })
    if (!s.allergiesAnswered)
      missing.push({
        field: "allergies",
        label: "Alergias o intolerancias",
        impact: "Sin esto no puedo descartar alimentos peligrosos.",
        required: true,
        chips: [
          { label: "Ninguna", value: [] },
          { label: "Lactosa", value: ["lactosa"] },
          { label: "Gluten", value: ["gluten"] },
          { label: "Mariscos", value: ["mariscos"] },
        ],
        canAskClient: true,
      })
    if (!p.activity)
      missing.push({
        field: "activity",
        label: "Actividad diaria",
        impact: "La tomo como sedentaria.",
        required: false,
        chips: Object.entries(ACTIVITY_LABEL).map(([value, label]) => ({ label, value })),
        canAskClient: true,
      })
  }
  return { uses, missing }
}
