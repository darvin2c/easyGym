import { sql } from "drizzle-orm"
import {
  boolean,
  date,
  doublePrecision,
  index,
  integer,
  jsonb,
  pgTable,
  primaryKey,
  text,
  timestamp,
  uniqueIndex,
} from "drizzle-orm/pg-core"
import { uuidv7 } from "uuidv7"

const id = () =>
  text("id")
    .primaryKey()
    .$defaultFn(() => uuidv7())
const createdAt = () => timestamp("created_at", { withTimezone: true }).notNull().defaultNow()
const updatedAt = () =>
  timestamp("updated_at", { withTimezone: true })
    .notNull()
    .defaultNow()
    .$onUpdate(() => new Date())

// ── Better Auth ────────────────────────────────────────────────────────────

export const user = pgTable("user", {
  id: text("id").primaryKey(),
  name: text("name").notNull(),
  email: text("email").notNull().unique(),
  emailVerified: boolean("email_verified").notNull().default(false),
  image: text("image"),
  phone: text("phone"),
  /** Rol de la plataforma (no de un espacio): `staff` modera reseñas del catálogo. */
  platformRole: text("platform_role", { enum: ["staff"] }),
  /** Cuenta eliminada: los datos personales se borran y el historial queda anónimo. */
  deletedAt: timestamp("deleted_at", { withTimezone: true }),
  createdAt: createdAt(),
  updatedAt: updatedAt(),
})

export const session = pgTable(
  "session",
  {
    id: text("id").primaryKey(),
    expiresAt: timestamp("expires_at", { withTimezone: true }).notNull(),
    token: text("token").notNull().unique(),
    createdAt: createdAt(),
    updatedAt: updatedAt(),
    ipAddress: text("ip_address"),
    userAgent: text("user_agent"),
    userId: text("user_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
  },
  (t) => [index("session_user_idx").on(t.userId)],
)

export const account = pgTable(
  "account",
  {
    id: text("id").primaryKey(),
    accountId: text("account_id").notNull(),
    providerId: text("provider_id").notNull(),
    userId: text("user_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    accessToken: text("access_token"),
    refreshToken: text("refresh_token"),
    idToken: text("id_token"),
    accessTokenExpiresAt: timestamp("access_token_expires_at", { withTimezone: true }),
    refreshTokenExpiresAt: timestamp("refresh_token_expires_at", { withTimezone: true }),
    scope: text("scope"),
    password: text("password"),
    createdAt: createdAt(),
    updatedAt: updatedAt(),
  },
  (t) => [index("account_user_idx").on(t.userId)],
)

export const verification = pgTable("verification", {
  id: text("id").primaryKey(),
  identifier: text("identifier").notNull(),
  value: text("value").notNull(),
  expiresAt: timestamp("expires_at", { withTimezone: true }).notNull(),
  createdAt: createdAt(),
  updatedAt: updatedAt(),
})

// ── Organizaciones y personas ─────────────────────────────────────────────

export const ORG_KINDS = ["gym", "trainer", "personal"] as const
export type OrgKind = (typeof ORG_KINDS)[number]
export const DISCIPLINES = ["training", "nutrition"] as const
export type Discipline = (typeof DISCIPLINES)[number]

export const orgs = pgTable("orgs", {
  id: id(),
  name: text("name").notNull(),
  /** `personal`: espacio propio del usuario directo (sin dueño humano; la IA hace de profesional). */
  kind: text("kind", { enum: ORG_KINDS }).notNull(),
  timezone: text("timezone").notNull().default("America/Lima"),
  staffSeesAllClients: boolean("staff_sees_all_clients").notNull().default(false),
  dailyPhotoLimit: integer("daily_photo_limit").notNull().default(6),
  brandColor: text("brand_color").notNull().default("#ff5a1f"),
  appTheme: text("app_theme", { enum: ["light", "dark"] })
    .notNull()
    .default("light"),
  logoKey: text("logo_key"),
  /** Distrito (cercanía en el catálogo). */
  district: text("district"),
  /** Acepta clientes que llegan del catálogo de profesionales. */
  catalogEnabled: boolean("catalog_enabled").notNull().default(false),
  /** Reemplazos simples de equipo, solo por un día, aprobados sin el profesional (D6). */
  autoApproveEquipmentSwaps: boolean("auto_approve_equipment_swaps").notNull().default(false),
  /** Prueba gratis del cupo propio (espacio `personal`). Sin montos ni pasarela. */
  trialStartedAt: timestamp("trial_started_at", { withTimezone: true }),
  trialEndsAt: timestamp("trial_ends_at", { withTimezone: true }),
  /** Espacio `personal`: pagado hasta (lo pone la web al cobrar; la API no tiene pasarela ni montos, §8.2). */
  paidUntil: timestamp("paid_until", { withTimezone: true }),
  /** Desde cuándo se cobra por uso (§10.1). Los meses anteriores quedan con la definición por estado. */
  usageSince: timestamp("usage_since", { withTimezone: true }).notNull().defaultNow(),
  createdAt: createdAt(),
})

export const ROLES = ["owner", "admin", "trainer", "nutritionist", "client"] as const
export type Role = (typeof ROLES)[number]

export const memberships = pgTable(
  "memberships",
  {
    id: id(),
    orgId: text("org_id")
      .notNull()
      .references(() => orgs.id, { onDelete: "cascade" }),
    userId: text("user_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    role: text("role", { enum: ROLES }).notNull(),
    /** Qué arma: rutinas (`training`), dietas (`nutrition`) o las dos. Solo equipo. */
    disciplines: jsonb("disciplines").$type<Discipline[]>().notNull().default([]),
    createdAt: createdAt(),
  },
  (t) => [uniqueIndex("memberships_org_user_uq").on(t.orgId, t.userId), index("memberships_user_idx").on(t.userId)],
)

/** Datos del cliente dentro de una organización (uno por membresía `client`). */
export const clients = pgTable(
  "clients",
  {
    orgId: text("org_id")
      .notNull()
      .references(() => orgs.id, { onDelete: "cascade" }),
    userId: text("user_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    status: text("status", { enum: ["active", "inactive"] })
      .notNull()
      .default("active"),
    endsAt: date("ends_at"),
    membershipEndsAt: date("membership_ends_at"),
    trainerId: text("trainer_id").references(() => user.id, { onDelete: "set null" }),
    nutritionistId: text("nutritionist_id").references(() => user.id, { onDelete: "set null" }),
    goal: text("goal"),
    heightCm: doublePrecision("height_cm"),
    birthDate: date("birth_date"),
    sex: text("sex", { enum: ["f", "m", "x"] }),
    notes: text("notes"),
    /** Cómo llegó: invitado por el espacio, desde el catálogo, o es el dueño de su espacio `personal`. */
    origin: text("origin", { enum: ["invited", "catalog", "direct"] })
      .notNull()
      .default("invited"),
    pausedAt: timestamp("paused_at", { withTimezone: true }),
    createdAt: createdAt(),
  },
  (t) => [
    primaryKey({ columns: [t.orgId, t.userId] }),
    index("clients_trainer_idx").on(t.orgId, t.trainerId),
    index("clients_nutritionist_idx").on(t.orgId, t.nutritionistId),
    index("clients_user_idx").on(t.userId),
  ],
)

export const invitations = pgTable(
  "invitations",
  {
    id: id(),
    orgId: text("org_id")
      .notNull()
      .references(() => orgs.id, { onDelete: "cascade" }),
    /** Null en las invitaciones por enlace (WhatsApp). */
    email: text("email"),
    channel: text("channel", { enum: ["email", "link"] })
      .notNull()
      .default("email"),
    /** Código corto del enlace `/i/<code>` (solo `link`). */
    code: text("code").unique(),
    name: text("name"),
    phone: text("phone"),
    role: text("role", { enum: ROLES }).notNull(),
    status: text("status", { enum: ["pending", "accepted", "canceled"] })
      .notNull()
      .default("pending"),
    expiresAt: timestamp("expires_at", { withTimezone: true }).notNull(),
    invitedBy: text("invited_by")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    acceptedAt: timestamp("accepted_at", { withTimezone: true }),
    createdAt: createdAt(),
  },
  (t) => [index("invitations_org_idx").on(t.orgId)],
)

/** Base del cobro: un cliente estuvo activo al menos un día de ese mes (`YYYY-MM`). */
export const clientActiveMonth = pgTable(
  "client_active_month",
  {
    orgId: text("org_id")
      .notNull()
      .references(() => orgs.id, { onDelete: "cascade" }),
    clientUserId: text("client_user_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    month: text("month").notNull(),
    /** Primera señal de uso del mes (§10.1). null: fila del conteo viejo por estado (`definition: "estado"`). */
    firstUseAt: timestamp("first_use_at", { withTimezone: true }),
    /** Cómo llegó el cliente a ese espacio cuando usó la app ese mes. */
    origin: text("origin", { enum: ["invited", "catalog", "direct"] }),
    createdAt: createdAt(),
  },
  (t) => [primaryKey({ columns: [t.orgId, t.clientUserId, t.month] })],
)

/** Resumen de Luna de un período de Reportes (§12.1): se guarda para no redactarlo en cada visita. */
export const reportSummaries = pgTable(
  "report_summaries",
  {
    orgId: text("org_id")
      .notNull()
      .references(() => orgs.id, { onDelete: "cascade" }),
    period: text("period", { enum: ["week", "month", "quarter"] }).notNull(),
    from: date("from").notNull(),
    /** Huella de los hechos: si cambian, se vuelve a redactar. */
    factsKey: text("facts_key").notNull(),
    text: text("text").notNull(),
    writtenBy: text("written_by", { enum: ["luna", "plantilla"] }).notNull(),
    bullets: jsonb("bullets").$type<string[]>().notNull().default([]),
    createdAt: createdAt(),
  },
  (t) => [primaryKey({ columns: [t.orgId, t.period, t.from] })],
)

/** Días con uso de la app por cliente y espacio (§10.1): los reportes cuentan semanas y trimestres con esto. */
export const clientUseDays = pgTable(
  "client_use_days",
  {
    orgId: text("org_id")
      .notNull()
      .references(() => orgs.id, { onDelete: "cascade" }),
    clientUserId: text("client_user_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    date: date("date").notNull(),
  },
  (t) => [primaryKey({ columns: [t.orgId, t.clientUserId, t.date] })],
)

// ── Archivos ───────────────────────────────────────────────────────────────

export const files = pgTable("files", {
  key: text("key").primaryKey(),
  orgId: text("org_id")
    .notNull()
    .references(() => orgs.id, { onDelete: "cascade" }),
  /** Dueño de los datos (cliente) cuando el archivo es de un cliente; null si es de la organización. */
  clientId: text("client_id"),
  kind: text("kind", { enum: ["logo", "food_photo", "checkin_photo", "message_photo"] }).notNull(),
  contentType: text("content_type").notNull(),
  size: integer("size").notNull(),
  createdAt: createdAt(),
})

// ── Ejercicios y rutinas ──────────────────────────────────────────────────

/** Ángulos de cámara de las demostraciones 3D. */
export type Demo3dAngle = "front" | "side"
/** Lo que guarda la semilla: los videos se buscan por la clave del ejercicio y el ángulo. */
export type Demo3dSeed = { durationS: number; muscles: string[]; angles: Demo3dAngle[] }

export const exercises = pgTable(
  "exercises",
  {
    id: id(),
    orgId: text("org_id").references(() => orgs.id, { onDelete: "cascade" }),
    key: text("key"),
    name: text("name").notNull(),
    primaryMuscle: text("primary_muscle").notNull(),
    secondaryMuscles: jsonb("secondary_muscles").$type<string[]>().notNull().default([]),
    equipment: text("equipment").notNull(),
    level: text("level", { enum: ["principiante", "intermedio", "avanzado"] }).notNull(),
    instructions: jsonb("instructions").$type<string[]>().notNull().default([]),
    tips: jsonb("tips").$type<string[]>().notNull().default([]),
    mediaUrl: text("media_url"),
    /** Demostración 3D en video (archivos en `seed/data/3d/<key>/`), solo en la biblioteca global. */
    demo3d: jsonb("demo3d").$type<Demo3dSeed>(),
    // Datos de seguridad (docs/API-IA.md §5.1). null: sin datos (`UNTAGGED`), la IA nunca lo elige.
    pattern: text("pattern"),
    jointLoad: jsonb("joint_load").$type<Record<string, 0 | 1 | 2 | 3>>(),
    impact: boolean("impact"),
    timed: boolean("timed"),
    stance: text("stance", { enum: ["de_pie", "sentado", "apoyado", "suelo"] }),
    freeWeight: boolean("free_weight"),
    source: text("source").notNull().default("Rutina Club"),
    license: text("license").notNull().default("propio"),
    archivedAt: timestamp("archived_at", { withTimezone: true }),
    createdAt: createdAt(),
  },
  (t) => [
    index("exercises_org_idx").on(t.orgId),
    uniqueIndex("exercises_global_key_uq").on(t.key).where(sql`${t.orgId} is null`),
  ],
)

export const routines = pgTable(
  "routines",
  {
    id: id(),
    orgId: text("org_id")
      .notNull()
      .references(() => orgs.id, { onDelete: "cascade" }),
    name: text("name").notNull(),
    description: text("description"),
    isTemplate: boolean("is_template").notNull().default(false),
    clientId: text("client_id").references(() => user.id, { onDelete: "cascade" }),
    startDate: date("start_date"),
    /** Para copias de cliente: la vigente (una por cliente y organización). */
    active: boolean("active").notNull().default(true),
    sourceId: text("source_id"),
    // Rutinas con IA (docs/API-IA.md §5.5).
    split: text("split"),
    progression: text("progression"),
    version: integer("version").notNull().default(1),
    source: text("source", { enum: ["ia", "manual", "legado"] })
      .notNull()
      .default("manual"),
    approvedBy: text("approved_by").references(() => user.id, { onDelete: "set null" }),
    approvedAt: timestamp("approved_at", { withTimezone: true }),
    threadId: text("thread_id"),
    draftVersionId: text("draft_version_id"),
    createdBy: text("created_by")
      .notNull()
      .references(() => user.id),
    createdAt: createdAt(),
    updatedAt: updatedAt(),
  },
  (t) => [index("routines_org_idx").on(t.orgId), index("routines_client_idx").on(t.orgId, t.clientId)],
)

export const routineDays = pgTable(
  "routine_days",
  {
    id: id(),
    routineId: text("routine_id")
      .notNull()
      .references(() => routines.id, { onDelete: "cascade" }),
    name: text("name").notNull(),
    order: integer("order").notNull(),
    /** 1 = lunes … 7 = domingo. */
    weekday: integer("weekday"),
    estMinutes: integer("est_minutes"),
    /** Enfoque del día («Cuerpo completo A»), aparte del nombre («Día A»). */
    focus: text("focus"),
  },
  (t) => [index("routine_days_routine_idx").on(t.routineId)],
)

export const routineExercises = pgTable(
  "routine_exercises",
  {
    id: id(),
    dayId: text("day_id")
      .notNull()
      .references(() => routineDays.id, { onDelete: "cascade" }),
    exerciseId: text("exercise_id")
      .notNull()
      .references(() => exercises.id),
    order: integer("order").notNull(),
    sets: integer("sets").notNull(),
    repsMin: integer("reps_min").notNull(),
    repsMax: integer("reps_max").notNull(),
    restSeconds: integer("rest_seconds").notNull(),
    targetWeightKg: doublePrecision("target_weight_kg"),
    notes: text("notes"),
    /** Por tiempo (plancha): segundos por serie; `repsMin`/`repsMax` quedan en 0. */
    durationS: integer("duration_s"),
    /** Pausado por una señal de riesgo (§8.4). */
    pausedAt: timestamp("paused_at", { withTimezone: true }),
    pausedReason: text("paused_reason"),
    /** Vuelve de una pausa (§8.4): la primera semana va con una serie menos. */
    resumedAt: timestamp("resumed_at", { withTimezone: true }),
  },
  (t) => [index("routine_exercises_day_idx").on(t.dayId)],
)

/** Sesión de entrenamiento. Guarda copia del día y de los ejercicios para que el historial no dependa de la rutina. */
export const workouts = pgTable(
  "workouts",
  {
    id: id(),
    orgId: text("org_id")
      .notNull()
      .references(() => orgs.id, { onDelete: "cascade" }),
    clientId: text("client_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    routineId: text("routine_id"),
    routineDayId: text("routine_day_id").notNull(),
    dayName: text("day_name").notNull(),
    startedAt: timestamp("started_at", { withTimezone: true }).notNull().defaultNow(),
    finishedAt: timestamp("finished_at", { withTimezone: true }),
    /** Copia del historial hecha al dejar a un profesional (§9.5): el espacio de donde vino. Al volver a ese
     * espacio la copia se borra (el original sigue allá), así ir y volver no duplica nada. */
    copiedFromOrgId: text("copied_from_org_id"),
  },
  (t) => [index("workouts_client_idx").on(t.orgId, t.clientId, t.startedAt)],
)

export const workoutSets = pgTable(
  "workout_sets",
  {
    id: id(),
    workoutId: text("workout_id")
      .notNull()
      .references(() => workouts.id, { onDelete: "cascade" }),
    routineExerciseId: text("routine_exercise_id").notNull(),
    exerciseId: text("exercise_id")
      .notNull()
      .references(() => exercises.id),
    exerciseOrder: integer("exercise_order").notNull().default(0),
    setNumber: integer("set_number").notNull(),
    weightKg: doublePrecision("weight_kg"),
    reps: integer("reps"),
    done: boolean("done").notNull().default(false),
  },
  (t) => [
    uniqueIndex("workout_sets_uq").on(t.workoutId, t.routineExerciseId, t.setNumber),
    index("workout_sets_exercise_idx").on(t.exerciseId),
  ],
)

// ── Alimentos y dietas ────────────────────────────────────────────────────

export type Portion = { label: string; grams: number }

export const exchangeGroups = pgTable("exchange_groups", {
  key: text("key").primaryKey(),
  name: text("name").notNull(),
  kcal: doublePrecision("kcal"),
  proteinG: doublePrecision("protein_g"),
  carbsG: doublePrecision("carbs_g"),
  fatG: doublePrecision("fat_g"),
  order: integer("order").notNull().default(0),
})

export const foods = pgTable(
  "foods",
  {
    id: id(),
    orgId: text("org_id").references(() => orgs.id, { onDelete: "cascade" }),
    key: text("key"),
    name: text("name").notNull(),
    group: text("group").notNull(),
    isDish: boolean("is_dish").notNull().default(false),
    kcal: doublePrecision("kcal").notNull(),
    proteinG: doublePrecision("protein_g").notNull(),
    carbsG: doublePrecision("carbs_g").notNull(),
    fatG: doublePrecision("fat_g").notNull(),
    fiberG: doublePrecision("fiber_g"),
    portions: jsonb("portions").$type<Portion[]>().notNull().default([]),
    source: text("source").notNull(),
    /** Posición en el catálogo del clasificador de fotos (null: no está). */
    catalogRank: integer("catalog_rank"),
    // Datos de seguridad (docs/API-IA.md §5.1). `allergens` null: sin datos (`UNTAGGED`), la IA nunca lo elige.
    allergens: jsonb("allergens").$type<string[]>(),
    planner: boolean("planner"),
    diet: jsonb("diet").$type<string[]>(),
    mealTypes: jsonb("meal_types").$type<string[]>(),
    defaultPortion: text("default_portion"),
    createdAt: createdAt(),
  },
  (t) => [
    index("foods_org_idx").on(t.orgId),
    uniqueIndex("foods_global_key_uq").on(t.key).where(sql`${t.orgId} is null`),
  ],
)

export const diets = pgTable(
  "diets",
  {
    id: id(),
    orgId: text("org_id")
      .notNull()
      .references(() => orgs.id, { onDelete: "cascade" }),
    name: text("name").notNull(),
    isTemplate: boolean("is_template").notNull().default(false),
    clientId: text("client_id").references(() => user.id, { onDelete: "cascade" }),
    startDate: date("start_date"),
    active: boolean("active").notNull().default(true),
    sourceId: text("source_id"),
    kcalTarget: doublePrecision("kcal_target").notNull(),
    proteinG: doublePrecision("protein_g").notNull(),
    carbsG: doublePrecision("carbs_g").notNull(),
    fatG: doublePrecision("fat_g").notNull(),
    notes: text("notes"),
    // Dietas con IA (docs/API-IA.md §5.5): la meta en kcal/macros; los totales salen de `diet_meal_items`.
    energy: jsonb("energy").$type<{
      method: string
      /** null en una plantilla sin cliente (`method: "referencia"`). */
      bmr: number | null
      tdee: number | null
      adjustmentPct: number
      label: string
    }>(),
    version: integer("version").notNull().default(1),
    source: text("source", { enum: ["ia", "manual", "legado"] })
      .notNull()
      .default("manual"),
    approvedBy: text("approved_by").references(() => user.id, { onDelete: "set null" }),
    approvedAt: timestamp("approved_at", { withTimezone: true }),
    threadId: text("thread_id"),
    draftVersionId: text("draft_version_id"),
    createdBy: text("created_by")
      .notNull()
      .references(() => user.id),
    createdAt: createdAt(),
    updatedAt: updatedAt(),
  },
  (t) => [index("diets_org_idx").on(t.orgId), index("diets_client_idx").on(t.orgId, t.clientId)],
)

export const dietMeals = pgTable(
  "diet_meals",
  {
    id: id(),
    dietId: text("diet_id")
      .notNull()
      .references(() => diets.id, { onDelete: "cascade" }),
    name: text("name").notNull(),
    time: text("time").notNull(),
    exchanges: jsonb("exchanges").$type<Record<string, number>>().notNull().default({}),
    exampleMenu: text("example_menu"),
    order: integer("order").notNull(),
  },
  (t) => [index("diet_meals_diet_idx").on(t.dietId)],
)

export const foodLogs = pgTable(
  "food_logs",
  {
    id: id(),
    orgId: text("org_id")
      .notNull()
      .references(() => orgs.id, { onDelete: "cascade" }),
    clientId: text("client_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    date: date("date").notNull(),
    mealName: text("meal_name").notNull(),
    foodId: text("food_id")
      .notNull()
      .references(() => foods.id),
    foodName: text("food_name").notNull(),
    grams: doublePrecision("grams").notNull(),
    kcal: doublePrecision("kcal").notNull(),
    proteinG: doublePrecision("protein_g").notNull(),
    carbsG: doublePrecision("carbs_g").notNull(),
    fatG: doublePrecision("fat_g").notNull(),
    source: text("source", { enum: ["manual", "photo"] })
      .notNull()
      .default("manual"),
    photoKey: text("photo_key"),
    createdAt: createdAt(),
    /** Copia del historial hecha al dejar a un profesional (§9.5): el espacio de donde vino. Al volver a ese
     * espacio la copia se borra (el original sigue allá), así ir y volver no duplica nada. */
    copiedFromOrgId: text("copied_from_org_id"),
  },
  (t) => [index("food_logs_client_date_idx").on(t.orgId, t.clientId, t.date)],
)

export const foodPhotos = pgTable(
  "food_photos",
  {
    id: id(),
    orgId: text("org_id")
      .notNull()
      .references(() => orgs.id, { onDelete: "cascade" }),
    clientId: text("client_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    date: date("date").notNull(),
    imageKey: text("image_key").notNull(),
    mealName: text("meal_name"),
    provider: text("provider", { enum: ["jev", "simulado"] }).notNull(),
    result: jsonb("result").$type<Record<string, unknown>>().notNull(),
    foodLogId: text("food_log_id"),
    createdAt: createdAt(),
    /** Copia del historial hecha al dejar a un profesional (§9.5): el espacio de donde vino. Al volver a ese
     * espacio la copia se borra (el original sigue allá), así ir y volver no duplica nada. */
    copiedFromOrgId: text("copied_from_org_id"),
  },
  (t) => [index("food_photos_client_date_idx").on(t.orgId, t.clientId, t.date)],
)

// ── Seguimiento y mensajes ────────────────────────────────────────────────

export const checkins = pgTable(
  "checkins",
  {
    id: id(),
    orgId: text("org_id")
      .notNull()
      .references(() => orgs.id, { onDelete: "cascade" }),
    clientId: text("client_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    date: date("date").notNull(),
    weightKg: doublePrecision("weight_kg"),
    bodyFatPct: doublePrecision("body_fat_pct"),
    measurements: jsonb("measurements").$type<Record<string, number>>().notNull().default({}),
    photoKeys: jsonb("photo_keys").$type<string[]>().notNull().default([]),
    note: text("note"),
    reviewComment: text("review_comment"),
    reviewedBy: text("reviewed_by").references(() => user.id, { onDelete: "set null" }),
    reviewedAt: timestamp("reviewed_at", { withTimezone: true }),
    /** Resumen IA del check-in (docs/API-IA.md §11.3): `{ text, writtenBy, flags }`. */
    aiSummary: jsonb("ai_summary").$type<{
      text: string
      writtenBy: "luna" | "plantilla"
      flags: ("pain" | "weight_fast" | "photos")[]
    }>(),
    createdAt: createdAt(),
    /** Copia del historial hecha al dejar a un profesional (§9.5): el espacio de donde vino. Al volver a ese
     * espacio la copia se borra (el original sigue allá), así ir y volver no duplica nada. */
    copiedFromOrgId: text("copied_from_org_id"),
  },
  (t) => [index("checkins_client_idx").on(t.orgId, t.clientId, t.date)],
)

export const messages = pgTable(
  "messages",
  {
    id: id(),
    orgId: text("org_id")
      .notNull()
      .references(() => orgs.id, { onDelete: "cascade" }),
    clientId: text("client_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    authorId: text("author_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    body: text("body").notNull(),
    /** Fotos del mensaje (claves de `files`, tipo `message_photo`). */
    photoKeys: jsonb("photo_keys").$type<string[]>().notNull().default([]),
    /** Respuesta sugerida usada (§11.1), para medir cuántas se usan y cuántas se editan. */
    suggestionId: text("suggestion_id"),
    suggestionEdited: boolean("suggestion_edited"),
    createdAt: createdAt(),
  },
  (t) => [index("messages_thread_idx").on(t.orgId, t.clientId, t.createdAt)],
)

export const threadReads = pgTable(
  "thread_reads",
  {
    orgId: text("org_id")
      .notNull()
      .references(() => orgs.id, { onDelete: "cascade" }),
    clientId: text("client_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    userId: text("user_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    lastReadAt: timestamp("last_read_at", { withTimezone: true }).notNull(),
  },
  (t) => [primaryKey({ columns: [t.orgId, t.clientId, t.userId] })],
)

// ── Notificaciones ─────────────────────────────────────────────────────────

/** Dispositivos con token de FCM para push. Un token pertenece a una sola persona. */
export const devices = pgTable(
  "devices",
  {
    id: id(),
    userId: text("user_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    token: text("token").notNull().unique(),
    platform: text("platform", { enum: ["android", "ios", "web"] }).notNull(),
    createdAt: createdAt(),
    lastSeenAt: timestamp("last_seen_at", { withTimezone: true }).notNull().defaultNow(),
  },
  (t) => [index("devices_user_idx").on(t.userId)],
)

export type NotificationPrefsData = {
  /** Push al teléfono; apagado: solo la bandeja. */
  push: boolean
  messages: boolean
  /** Check-in revisado (cliente) o nuevo check-in (equipo). */
  checkins: boolean
  /** Rutina o dieta asignada o cambiada. */
  plan: boolean
  membership: boolean
  workoutReminder: { enabled: boolean; time: string }
  mealReminder: { enabled: boolean; time: string }
  weeklyCheckin: { enabled: boolean; weekday: number; time: string }
}

/** Preferencias de notificación por persona (sin fila: las de fábrica). */
export const notificationPrefs = pgTable("notification_prefs", {
  userId: text("user_id")
    .primaryKey()
    .references(() => user.id, { onDelete: "cascade" }),
  prefs: jsonb("prefs").$type<NotificationPrefsData>().notNull(),
  updatedAt: updatedAt(),
})

export const NOTIFICATION_KINDS = [
  "message",
  "checkin_reviewed",
  "checkin_submitted",
  "routine_assigned",
  "routine_changed",
  "diet_assigned",
  "diet_changed",
  "workout_reminder",
  "meal_reminder",
  "checkin_reminder",
  "membership_expiring",
  "profile_requested",
  "ai_handoff",
  "proposal_created",
  "change_request_submitted",
  "change_request_decided",
  "plan_auto_adjusted",
  "risk_flag",
  "hire_request",
  "hire_decided",
  "review_received",
] as const
export type NotificationKind = (typeof NOTIFICATION_KINDS)[number]

/** Bandeja de notificaciones (panel y app). Lo mismo que se manda por push. */
export const notifications = pgTable(
  "notifications",
  {
    id: id(),
    userId: text("user_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    orgId: text("org_id").references(() => orgs.id, { onDelete: "cascade" }),
    kind: text("kind", { enum: NOTIFICATION_KINDS }).notNull(),
    title: text("title").notNull(),
    body: text("body").notNull(),
    /** Para abrir la pantalla correspondiente: `{ clientId, routineId, checkinId, … }`. */
    data: jsonb("data").$type<Record<string, string>>().notNull().default({}),
    /** Evita repetir un recordatorio (p. ej. `workout:<org>:<user>:<día>`). */
    dedupeKey: text("dedupe_key").unique(),
    pushedAt: timestamp("pushed_at", { withTimezone: true }),
    readAt: timestamp("read_at", { withTimezone: true }),
    createdAt: createdAt(),
  },
  (t) => [index("notifications_user_idx").on(t.userId, t.createdAt)],
)

// ── Ficha del cliente (una por persona) ────────────────────────────────────

export const JOINTS = ["rodilla", "espalda_baja", "hombro", "codo", "muneca", "cadera", "tobillo", "cuello"] as const
export type Joint = (typeof JOINTS)[number]
export const ALLERGENS = ["lactosa", "gluten", "mariscos", "pescado", "mani", "frutos_secos", "huevo", "soya"] as const
export type Allergen = (typeof ALLERGENS)[number]

export type ProfileEquipment = { places: ("gym" | "casa" | "aire_libre")[]; items: string[]; notes: string | null }

/** La ficha: contexto de la IA. Es de la persona (la ve el equipo con acceso en cada espacio donde es cliente). */
export const clientProfiles = pgTable("client_profiles", {
  userId: text("user_id")
    .primaryKey()
    .references(() => user.id, { onDelete: "cascade" }),
  goal: text("goal", {
    enum: ["bajar_grasa", "ganar_musculo", "energia", "rendimiento", "rehabilitacion", "mantener"],
  }),
  goalDetail: text("goal_detail"),
  targetWeightKg: doublePrecision("target_weight_kg"),
  targetDate: date("target_date"),
  level: text("level", { enum: ["principiante", "intermedio", "avanzado"] }),
  experience: text("experience"),
  equipment: jsonb("equipment").$type<ProfileEquipment>(),
  daysPerWeek: integer("days_per_week"),
  preferredWeekdays: jsonb("preferred_weekdays").$type<number[]>().notNull().default([]),
  sessionMinutes: integer("session_minutes"),
  timeOfDay: text("time_of_day", { enum: ["temprano", "mediodia", "tarde", "noche"] }),
  activity: text("activity", { enum: ["sedentaria", "de_pie", "activa", "muy_activa"] }),
  trainingLikes: jsonb("training_likes").$type<string[]>().notNull().default([]),
  trainingDislikes: jsonb("training_dislikes").$type<string[]>().notNull().default([]),
  foodStyle: jsonb("food_style").$type<string[]>().notNull().default([]),
  /** null = no se preguntó; [] = «ninguna». */
  allergies: jsonb("allergies").$type<Allergen[]>(),
  intolerances: jsonb("intolerances").$type<Allergen[]>().notNull().default([]),
  foodDislikes: jsonb("food_dislikes").$type<string[]>().notNull().default([]),
  /** «Sin lesiones» respondido explícitamente (si no, la IA pregunta). */
  injuriesAnswered: boolean("injuries_answered").notNull().default(false),
  heightCm: doublePrecision("height_cm"),
  weightKg: doublePrecision("weight_kg"),
  birthDate: date("birth_date"),
  sex: text("sex", { enum: ["f", "m", "x"] }),
  createdAt: createdAt(),
  updatedAt: updatedAt(),
})

/** Historial de la ficha («anotada el 28 de noviembre»). */
export const clientProfileChanges = pgTable(
  "client_profile_changes",
  {
    id: id(),
    userId: text("user_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    field: text("field").notNull(),
    before: jsonb("before"),
    after: jsonb("after"),
    /** Null: el cliente o la IA (ver `source`). */
    byUserId: text("by_user_id").references(() => user.id, { onDelete: "set null" }),
    source: text("source", { enum: ["cliente", "profesional", "ia_detectada", "sistema"] }).notNull(),
    createdAt: createdAt(),
  },
  (t) => [index("client_profile_changes_user_idx").on(t.userId, t.createdAt)],
)

export const clientInjuries = pgTable(
  "client_injuries",
  {
    id: id(),
    userId: text("user_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    joint: text("joint", { enum: [...JOINTS, "otra"] }).notNull(),
    side: text("side", { enum: ["izquierda", "derecha", "ambas"] }),
    description: text("description").notNull(),
    since: date("since"),
    status: text("status", { enum: ["activa", "resuelta"] })
      .notNull()
      .default("activa"),
    source: text("source", { enum: ["cliente", "profesional", "ia_detectada"] }).notNull(),
    confirmedBy: text("confirmed_by").references(() => user.id, { onDelete: "set null" }),
    createdAt: createdAt(),
    updatedAt: updatedAt(),
  },
  (t) => [index("client_injuries_user_idx").on(t.userId)],
)

export const riskSignals = pgTable(
  "risk_signals",
  {
    id: id(),
    userId: text("user_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    kind: text("kind", { enum: ["dolor", "condicion_medica", "embarazo", "perdida_rapida", "parq"] }).notNull(),
    joint: text("joint", { enum: JOINTS }),
    detail: text("detail").notNull(),
    sourceType: text("source_type", { enum: ["message", "checkin", "coach", "parq", "watcher", "request"] }).notNull(),
    sourceRefId: text("source_ref_id"),
    quote: text("quote"),
    /** Espacio donde se detectó (null: de la persona, p. ej. el PAR-Q). */
    orgId: text("org_id").references(() => orgs.id, { onDelete: "set null" }),
    openedAt: timestamp("opened_at", { withTimezone: true }).notNull().defaultNow(),
    closedAt: timestamp("closed_at", { withTimezone: true }),
    closedBy: text("closed_by").references(() => user.id, { onDelete: "set null" }),
    closeNote: text("close_note"),
  },
  (t) => [index("risk_signals_user_idx").on(t.userId, t.closedAt)],
)

export type ParqAnswersData = {
  heart: boolean
  chestPain: boolean
  dizziness: boolean
  bloodPressure: boolean
  joints: boolean
  pregnancy: boolean
}

/** Filtro de salud tipo PAR-Q. La vigente es la más reciente. */
export const parqResponses = pgTable(
  "parq_responses",
  {
    id: id(),
    userId: text("user_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    answers: jsonb("answers").$type<ParqAnswersData>().notNull(),
    status: text("status", { enum: ["clear", "needs_clearance", "self_attested"] }).notNull(),
    attestedAt: timestamp("attested_at", { withTimezone: true }),
    createdAt: createdAt(),
  },
  (t) => [index("parq_responses_user_idx").on(t.userId, t.createdAt)],
)

/** Historial de asignaciones cliente ↔ profesional (para puntuar tras 2 semanas y para reportes). */
export const clientAssignments = pgTable(
  "client_assignments",
  {
    id: id(),
    orgId: text("org_id")
      .notNull()
      .references(() => orgs.id, { onDelete: "cascade" }),
    clientId: text("client_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    staffId: text("staff_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    discipline: text("discipline", { enum: DISCIPLINES }).notNull(),
    from: timestamp("from", { withTimezone: true }).notNull().defaultNow(),
    to: timestamp("to", { withTimezone: true }),
  },
  (t) => [
    index("client_assignments_client_idx").on(t.orgId, t.clientId),
    index("client_assignments_staff_idx").on(t.staffId),
  ],
)

// ─── Dieta por alimentos (docs/API-IA.md §5.5) ─────────────────────────────────────────────────

export const dietMealItems = pgTable(
  "diet_meal_items",
  {
    id: id(),
    mealId: text("meal_id")
      .notNull()
      .references(() => dietMeals.id, { onDelete: "cascade" }),
    foodId: text("food_id")
      .notNull()
      .references(() => foods.id),
    portionLabel: text("portion_label").notNull(),
    portionCount: doublePrecision("portion_count").notNull(),
    grams: doublePrecision("grams").notNull(),
    order: integer("order").notNull(),
    // Foto de los macros al aprobar: el historial no cambia si se edita un alimento propio.
    kcal: doublePrecision("kcal").notNull(),
    proteinG: doublePrecision("protein_g").notNull(),
    carbsG: doublePrecision("carbs_g").notNull(),
    fatG: doublePrecision("fat_g").notNull(),
  },
  (t) => [index("diet_meal_items_meal_idx").on(t.mealId)],
)

// ─── Hilos de trabajo con la IA (docs/API-IA.md §4) ────────────────────────────────────────────

export const AI_THREAD_KINDS = ["routine", "diet", "adjust_routine", "adjust_diet", "coach"] as const

export const aiThreads = pgTable(
  "ai_threads",
  {
    id: id(),
    orgId: text("org_id")
      .notNull()
      .references(() => orgs.id, { onDelete: "cascade" }),
    kind: text("kind", { enum: AI_THREAD_KINDS }).notNull(),
    /** null: plantilla. */
    clientId: text("client_id").references(() => user.id, { onDelete: "cascade" }),
    title: text("title").notNull(),
    status: text("status", { enum: ["open", "waiting_client", "approved", "discarded"] })
      .notNull()
      .default("open"),
    request: text("request"),
    proposalId: text("proposal_id"),
    /** `fromTemplateId` (§4.3): la plantilla de la que parte el primer borrador, aunque antes pregunte lo que falta. */
    templateId: text("template_id"),
    provider: text("provider", { enum: ["ia", "simulado"] }).notNull(),
    /** Nota al cliente redactada para «Asignar» (§4.3). */
    clientNote: jsonb("client_note").$type<{ text: string; writtenBy: "luna" | "plantilla" }>(),
    createdBy: text("created_by")
      .notNull()
      .references(() => user.id),
    createdAt: createdAt(),
    lastActivityAt: timestamp("last_activity_at", { withTimezone: true }).notNull().defaultNow(),
    discardedAt: timestamp("discarded_at", { withTimezone: true }),
  },
  (t) => [
    index("ai_threads_org_idx").on(t.orgId, t.status, t.lastActivityAt),
    index("ai_threads_client_idx").on(t.orgId, t.clientId),
    /** Un solo hilo `coach` por persona en su espacio personal (§8.2). */
    uniqueIndex("ai_threads_coach_uq")
      .on(t.orgId, t.clientId)
      .where(sql`${t.kind} = 'coach'`),
  ],
)

export const aiDrafts = pgTable("ai_drafts", {
  id: id(),
  threadId: text("thread_id")
    .notNull()
    .unique()
    .references(() => aiThreads.id, { onDelete: "cascade" }),
  kind: text("kind", { enum: ["routine", "diet"] }).notNull(),
  currentVersion: integer("current_version").notNull().default(0),
  approvedVersion: integer("approved_version"),
  /** Plan vigente que se ajusta (hilos `adjust_*`). */
  base: jsonb("base").$type<{ kind: "routine" | "diet"; id: string; version: number; name: string }>(),
})

export const aiDraftVersions = pgTable(
  "ai_draft_versions",
  {
    id: id(),
    draftId: text("draft_id")
      .notNull()
      .references(() => aiDrafts.id, { onDelete: "cascade" }),
    number: integer("number").notNull(),
    content: jsonb("content").$type<unknown>().notNull(),
    why: text("why"),
    cause: text("cause", {
      enum: ["generate", "regenerate", "chat", "row", "undo", "restore", "proposal", "template"],
    }).notNull(),
    changes: jsonb("changes").$type<unknown[]>().notNull().default([]),
    warnings: jsonb("warnings").$type<unknown[]>().notNull().default([]),
    overrides: jsonb("overrides")
      .$type<{ code: string; rowId: string | null; reason: string; byId: string }[]>()
      .notNull()
      .default([]),
    /** Elecciones del decisor (opción y probabilidad): deshacer o volver a ver nunca vuelve a preguntar (§1.3). */
    choices: jsonb("choices").$type<unknown>(),
    /** Hechos con los que se redactó el porqué (para volver a redactarlo sin recalcular). */
    facts: jsonb("facts").$type<Record<string, unknown>>(),
    createdById: text("created_by_id").references(() => user.id, { onDelete: "set null" }),
    messageId: text("message_id"),
    createdAt: createdAt(),
  },
  (t) => [uniqueIndex("ai_draft_versions_number_uq").on(t.draftId, t.number)],
)

export const aiMessages = pgTable(
  "ai_messages",
  {
    id: id(),
    threadId: text("thread_id")
      .notNull()
      .references(() => aiThreads.id, { onDelete: "cascade" }),
    authorKind: text("author_kind", { enum: ["person", "ai", "system"] }).notNull(),
    authorId: text("author_id").references(() => user.id, { onDelete: "set null" }),
    body: text("body").notNull().default(""),
    writtenBy: text("written_by", { enum: ["luna", "plantilla"] }),
    parts: jsonb("parts").$type<unknown[]>().notNull().default([]),
    runId: text("run_id"),
    status: text("status", { enum: ["streaming", "done", "failed", "canceled"] })
      .notNull()
      .default("done"),
    createdAt: createdAt(),
  },
  (t) => [index("ai_messages_thread_idx").on(t.threadId, t.createdAt)],
)

export const aiRuns = pgTable(
  "ai_runs",
  {
    id: id(),
    threadId: text("thread_id")
      .notNull()
      .references(() => aiThreads.id, { onDelete: "cascade" }),
    purpose: text("purpose").notNull(),
    status: text("status", { enum: ["queued", "running", "done", "failed", "canceled"] })
      .notNull()
      .default("queued"),
    /** Qué hacer: generar, regenerar (alcance) o interpretar un mensaje. */
    input: jsonb("input").$type<Record<string, unknown>>().notNull().default({}),
    error: text("error"),
    createdById: text("created_by_id").references(() => user.id, { onDelete: "set null" }),
    createdAt: createdAt(),
    startedAt: timestamp("started_at", { withTimezone: true }),
    finishedAt: timestamp("finished_at", { withTimezone: true }),
  },
  (t) => [index("ai_runs_thread_idx").on(t.threadId, t.createdAt)],
)

export const aiRunEvents = pgTable(
  "ai_run_events",
  {
    runId: text("run_id")
      .notNull()
      .references(() => aiRuns.id, { onDelete: "cascade" }),
    seq: integer("seq").notNull(),
    event: text("event").notNull(),
    data: jsonb("data").$type<unknown>().notNull(),
    createdAt: createdAt(),
  },
  (t) => [primaryKey({ columns: [t.runId, t.seq] })],
)

/** Aprobar es idempotente: la misma clave devuelve el mismo resultado. */
export const aiApprovals = pgTable(
  "ai_approvals",
  {
    threadId: text("thread_id")
      .notNull()
      .references(() => aiThreads.id, { onDelete: "cascade" }),
    key: text("key").notNull(),
    /** null mientras se aprueba: la fila va primero, así los reintentos concurrentes esperan y no duplican. */
    result: jsonb("result").$type<unknown>(),
    createdAt: createdAt(),
  },
  (t) => [primaryKey({ columns: [t.threadId, t.key] })],
)

/** Una fila por llamada a un modelo (docs/API-IA.md §16). Tokens, no dinero. */
export const aiUsage = pgTable(
  "ai_usage",
  {
    id: id(),
    orgId: text("org_id").references(() => orgs.id, { onDelete: "cascade" }),
    userId: text("user_id").references(() => user.id, { onDelete: "set null" }),
    purpose: text("purpose").notNull(),
    provider: text("provider").notNull(),
    model: text("model"),
    inputTokens: integer("input_tokens").notNull().default(0),
    outputTokens: integer("output_tokens").notNull().default(0),
    threadId: text("thread_id"),
    createdAt: createdAt(),
  },
  (t) => [index("ai_usage_org_idx").on(t.orgId, t.createdAt)],
)

// ─── Fase 3: propuestas, pedidos de cambio, cambios de un día y caché de textos IA ─────────────────

/** Propuestas del vigilante y de los pedidos del cliente (docs/API-IA.md §6). */
export const proposals = pgTable(
  "proposals",
  {
    id: id(),
    orgId: text("org_id")
      .notNull()
      .references(() => orgs.id, { onDelete: "cascade" }),
    clientId: text("client_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    kind: text("kind", {
      enum: ["routine_adjust", "diet_adjust", "progression", "change_request", "review_inherited_plan"],
    }).notNull(),
    source: text("source", { enum: ["watcher", "client", "coach", "catalog"] }).notNull(),
    status: text("status", {
      enum: [
        "pending",
        "approved",
        "edited_approved",
        "discarded",
        "superseded",
        "expired",
        "auto_applied",
        "blocked_risk",
      ],
    })
      .notNull()
      .default("pending"),
    priority: text("priority", { enum: ["risk", "client_waiting", "normal"] })
      .notNull()
      .default("normal"),
    /** Regla del vigilante (`sets_incomplete`, `pain_reported`…) y su objetivo: con la semana arman `dedupeKey`. */
    rule: text("rule").notNull(),
    target: text("target").notNull(),
    dedupeKey: text("dedupe_key").notNull(),
    title: text("title").notNull(),
    reason: text("reason").notNull(),
    why: text("why").notNull().default(""),
    writtenBy: text("written_by", { enum: ["luna", "plantilla"] }),
    evidence: jsonb("evidence").$type<unknown[]>().notNull().default([]),
    planKind: text("plan_kind", { enum: ["routine", "diet"] }).notNull(),
    planId: text("plan_id").notNull(),
    planVersion: integer("plan_version").notNull(),
    scope: jsonb("scope").$type<{ dayId?: string; dayName?: string; mealId?: string }>().notNull().default({}),
    /** El plan como borrador ANTES y DESPUÉS (§4.2): `changes` sale de la diferencia; aprobar aplica `after`. */
    before: jsonb("before").$type<unknown>().notNull(),
    after: jsonb("after").$type<unknown>().notNull(),
    changes: jsonb("changes").$type<unknown[]>().notNull().default([]),
    appliesTo: jsonb("applies_to")
      .$type<{ kind: "permanent" } | { kind: "date"; date: string }>()
      .notNull()
      .default({ kind: "permanent" }),
    warnings: jsonb("warnings").$type<unknown[]>().notNull().default([]),
    clientNote: text("client_note"),
    requestId: text("request_id"),
    threadId: text("thread_id"),
    followUpAt: date("follow_up_at"),
    discardReason: text("discard_reason", { enum: ["no_aplica", "ya_lo_hice", "otro"] }),
    discardNote: text("discard_note"),
    createdAt: createdAt(),
    expiresAt: timestamp("expires_at", { withTimezone: true }).notNull(),
    decidedBy: text("decided_by").references(() => user.id, { onDelete: "set null" }),
    decidedAt: timestamp("decided_at", { withTimezone: true }),
  },
  (t) => [
    index("proposals_org_idx").on(t.orgId, t.status, t.createdAt),
    index("proposals_client_idx").on(t.orgId, t.clientId, t.status),
    // Solo entre pendientes: una superada o descartada no impide recalcularla (el enfriamiento lo decide el código).
    uniqueIndex("proposals_dedupe_idx")
      .on(t.orgId, t.dedupeKey)
      .where(sql`${t.status} = 'pending'`),
  ],
)

/** Pedido de cambio del cliente (§7). Mientras espera, el cliente NO ve la alternativa (D1). */
export const changeRequests = pgTable(
  "change_requests",
  {
    id: id(),
    orgId: text("org_id")
      .notNull()
      .references(() => orgs.id, { onDelete: "cascade" }),
    clientId: text("client_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    kind: text("kind", { enum: ["equipment", "pain", "time", "other"] }).notNull(),
    text: text("text").notNull(),
    date: date("date").notNull(),
    status: text("status", { enum: ["preparing", "waiting", "approved", "rejected", "canceled", "expired"] })
      .notNull()
      .default("preparing"),
    professionalId: text("professional_id").references(() => user.id, { onDelete: "set null" }),
    proposalId: text("proposal_id"),
    decidedBy: text("decided_by").references(() => user.id, { onDelete: "set null" }),
    decisionNote: text("decision_note"),
    decidedAt: timestamp("decided_at", { withTimezone: true }),
    createdAt: createdAt(),
  },
  (t) => [index("change_requests_client_idx").on(t.orgId, t.clientId, t.status)],
)

/** Cambio «solo por hoy» (§7.3): filas de ese día con ids `ovr_<rowId>`. */
export const planOverrides = pgTable(
  "plan_overrides",
  {
    id: id(),
    orgId: text("org_id")
      .notNull()
      .references(() => orgs.id, { onDelete: "cascade" }),
    clientId: text("client_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    date: date("date").notNull(),
    routineDayId: text("routine_day_id")
      .notNull()
      .references(() => routineDays.id, { onDelete: "cascade" }),
    rows: jsonb("rows").$type<unknown[]>().notNull(),
    proposalId: text("proposal_id"),
    label: text("label").notNull(),
    /** Circuito del entrenador IA («20 minutos, 3 vueltas, 45 s entre vueltas»); null en un cambio normal. */
    minutes: integer("minutes"),
    rounds: integer("rounds"),
    restBetweenRoundsS: integer("rest_between_rounds_s"),
    createdAt: createdAt(),
  },
  (t) => [uniqueIndex("plan_overrides_client_date_idx").on(t.orgId, t.clientId, t.date)],
)

/** Textos IA guardados (respuesta sugerida, resúmenes): la clave lleva lo que los invalida. */
export const aiCache = pgTable("ai_cache", {
  key: text("key").primaryKey(),
  orgId: text("org_id").references(() => orgs.id, { onDelete: "cascade" }),
  value: jsonb("value").$type<unknown>().notNull(),
  createdAt: createdAt(),
})

// ─── Catálogo de profesionales y reseñas (docs/API-IA.md §9) ───────────────────────────────────

/** Perfil público (opt-in). Sin precio (D3). */
export const proProfiles = pgTable("pro_profiles", {
  userId: text("user_id")
    .primaryKey()
    .references(() => user.id, { onDelete: "cascade" }),
  visible: boolean("visible").notNull().default(false),
  displayName: text("display_name").notNull(),
  color: text("color").notNull(),
  disciplines: jsonb("disciplines").$type<Discipline[]>().notNull().default([]),
  /** Su oficio tal como quiere verse («Entrenadora», «Entrenadora y nutricionista»); null: la app lo deduce. */
  title: text("title"),
  headline: text("headline").notNull().default(""),
  bio: text("bio").notNull().default(""),
  specialties: jsonb("specialties").$type<string[]>().notNull().default([]),
  goals: jsonb("goals").$type<string[]>().notNull().default([]),
  modality: jsonb("modality").$type<("presencial" | "online")[]>().notNull().default([]),
  districts: jsonb("districts").$type<string[]>().notNull().default([]),
  languages: jsonb("languages").$type<string[]>().notNull().default([]),
  acceptsClients: boolean("accepts_clients").notNull().default(true),
  /** Espacio donde entra quien lo contrata (§9.4). Si ese espacio se borra, deja de aceptar clientes. */
  hireOrgId: text("hire_org_id").references(() => orgs.id, { onDelete: "set null" }),
  createdAt: createdAt(),
  updatedAt: timestamp("updated_at", { withTimezone: true }).notNull().defaultNow(),
})

/** Números del perfil (últimos 90 días), recalculados cada noche y al publicarse o quitarse una reseña. */
export const proStats = pgTable("pro_stats", {
  userId: text("user_id")
    .primaryKey()
    .references(() => user.id, { onDelete: "cascade" }),
  rating: doublePrecision("rating"),
  reviewsCount: integer("reviews_count").notNull().default(0),
  activeClients: integer("active_clients").notNull().default(0),
  responseMedianMinutes: integer("response_median_minutes"),
  compliancePct: integer("compliance_pct"),
  computedAt: timestamp("computed_at", { withTimezone: true }).notNull().defaultNow(),
})

export const HIRE_STATUSES = ["pending", "accepted", "rejected", "canceled", "expired"] as const

/** Solicitud de un usuario directo para que un profesional lo atienda (§9.3). Una pendiente por persona. */
export const hireRequests = pgTable(
  "hire_requests",
  {
    id: id(),
    fromUserId: text("from_user_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    toUserId: text("to_user_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    hireOrgId: text("hire_org_id")
      .notNull()
      .references(() => orgs.id, { onDelete: "cascade" }),
    personalOrgId: text("personal_org_id").references(() => orgs.id, { onDelete: "set null" }),
    status: text("status", { enum: HIRE_STATUSES }).notNull().default("pending"),
    message: text("message").notNull().default(""),
    shareHistory: boolean("share_history").notNull().default(true),
    /** Lo que ve el profesional al decidir (ficha, señales, sesiones…). Solo con `shareHistory` lleva la ficha. */
    snapshot: jsonb("snapshot").$type<Record<string, unknown>>().notNull(),
    searchedFor: jsonb("searched_for").$type<{ goal?: string; joint?: string; district?: string } | null>(),
    aiRecommended: boolean("ai_recommended").notNull().default(false),
    createdAt: createdAt(),
    expiresAt: timestamp("expires_at", { withTimezone: true }).notNull(),
    decidedAt: timestamp("decided_at", { withTimezone: true }),
    decidedBy: text("decided_by").references(() => user.id, { onDelete: "set null" }),
    rejectReason: text("reject_reason"),
    /** Resumen de Luna para el profesional (sin nombres); null si no se pudo escribir. */
    aiSummary: text("ai_summary"),
  },
  (t) => [
    uniqueIndex("hire_requests_one_pending_idx").on(t.fromUserId).where(sql`${t.status} = 'pending'`),
    index("hire_requests_to_idx").on(t.toUserId, t.status),
    index("hire_requests_org_idx").on(t.hireOrgId, t.status),
  ],
)

/** Hilo corto entre quien pide y el profesional mientras la solicitud está pendiente (se cierra al decidir). */
export const hireRequestMessages = pgTable(
  "hire_request_messages",
  {
    id: id(),
    requestId: text("request_id")
      .notNull()
      .references(() => hireRequests.id, { onDelete: "cascade" }),
    authorId: text("author_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    body: text("body").notNull(),
    createdAt: createdAt(),
  },
  (t) => [index("hire_request_messages_req_idx").on(t.requestId, t.createdAt)],
)

export const REVIEW_TAGS = ["responde_rapido", "explica_bien", "planes_a_medida", "me_motiva"] as const

/** Reseña de un cliente a un profesional (§9.6). Una por par; actualizarla guarda la anterior en el historial. */
export const reviews = pgTable(
  "reviews",
  {
    id: id(),
    professionalId: text("professional_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    authorId: text("author_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    stars: integer("stars").notNull(),
    tags: jsonb("tags").$type<(typeof REVIEW_TAGS)[number][]>().notNull().default([]),
    comment: text("comment"),
    replyText: text("reply_text"),
    replyAt: timestamp("reply_at", { withTimezone: true }),
    status: text("status", { enum: ["published", "held", "removed"] })
      .notNull()
      .default("published"),
    /** En la cola de revisión de la plataforma (duda de Jev o 3 reportes). */
    queued: boolean("queued").notNull().default(false),
    moderation: jsonb("moderation").$type<Record<string, unknown> | null>(),
    decisionNote: text("decision_note"),
    createdAt: createdAt(),
    editedAt: timestamp("edited_at", { withTimezone: true }),
  },
  (t) => [
    uniqueIndex("reviews_pair_uq").on(t.professionalId, t.authorId),
    index("reviews_pro_idx").on(t.professionalId, t.status, t.createdAt),
  ],
)

export const reviewHistory = pgTable(
  "review_history",
  {
    id: id(),
    reviewId: text("review_id")
      .notNull()
      .references(() => reviews.id, { onDelete: "cascade" }),
    stars: integer("stars").notNull(),
    tags: jsonb("tags").$type<string[]>().notNull().default([]),
    comment: text("comment"),
    createdAt: createdAt(),
  },
  (t) => [index("review_history_review_idx").on(t.reviewId)],
)

export const reviewReports = pgTable(
  "review_reports",
  {
    id: id(),
    reviewId: text("review_id")
      .notNull()
      .references(() => reviews.id, { onDelete: "cascade" }),
    reporterId: text("reporter_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    reason: text("reason", { enum: ["ofensiva", "falsa", "otra"] }).notNull(),
    note: text("note"),
    createdAt: createdAt(),
  },
  (t) => [uniqueIndex("review_reports_uq").on(t.reviewId, t.reporterId)],
)
