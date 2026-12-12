// Tipos del contrato de la API (docs/API.md). Solo tipos: si cambia el contrato, cambia aquí en el mismo commit.

// ── Comunes ─────────────────────────────────────────────────────────────────

export type Role = "owner" | "admin" | "trainer" | "nutritionist" | "client"
/** `personal`: espacio propio del usuario directo (docs/API-IA.md §2). */
export type OrgKind = "gym" | "trainer" | "personal"
export type Discipline = "training" | "nutrition"
export type BrandTokensOut = {
  primary: string
  fill: string
  fillForeground: string
  fillHover: string
  soft: string
  softForeground: string
}
export type Brand = {
  /** Hex elegido; por defecto el naranja de Rutina Club, `DEFAULT_BRAND_COLOR` ("#ff5a1f"). */
  color: string
  appTheme: "light" | "dark"
  logoUrl: string | null
  /** Modo claro. */
  palette: BrandTokensOut
  paletteDark: BrandTokensOut
}
export type Org = {
  id: string
  name: string
  kind: OrgKind
  timezone: string
  staffSeesAllClients: boolean
  dailyPhotoLimit: number
  brand: Brand
  district: string | null
  /** Acepta clientes del catálogo de profesionales. */
  catalogEnabled: boolean
  /** Reemplazos simples de equipo aprobados solos (D6). */
  autoApproveEquipmentSwaps: boolean
}
export type Person = { id: string; name: string; email: string; phone: string | null; image: string | null }
export type ClientStatus = "active" | "inactive"
/** `reason`: código original de Better Auth en los errores de `/api/auth/*` (p. ej. `INVALID_EMAIL_OR_PASSWORD`). */
export type ApiError = { error: { code: ErrorCode; message: string; details?: unknown; reason?: string } }
export type ErrorCode =
  | "invalid"
  | "unauthenticated"
  | "forbidden"
  | "not_found"
  | "conflict"
  | "payload_too_large"
  | "mail_failed"
  | "limit_reached"
export type PersonRef = { id: string; name: string }
/**
 * Quién armó el plan. `ai`: lo armó el entrenador IA para la persona que entrena por su cuenta (el
 * directo: `createdBy` es ella misma); `person`: un profesional (con o sin la IA, lo aprobó él).
 */
export type PlanAuthor = PersonRef & { kind: "person" | "ai" }
/** Persona con su foto de perfil (`/api/avatars/…`), para mostrar su avatar. */
export type PersonFace = PersonRef & { image: string | null }

// ── Públicos ────────────────────────────────────────────────────────────────

export type PublicInvitation = {
  id: string
  /** null en las invitaciones por enlace. */
  email: string | null
  /** Nombre que puso quien invita (invitaciones por enlace). */
  name: string | null
  role: Role
  status: "pending" | "accepted" | "expired" | "canceled"
  expiresAt: string
  org: { name: string; kind: OrgKind; brand: Brand }
  /** Quién invita: solo mientras la invitación está pendiente. `image` es una URL pública de corta vida. */
  invitedBy?: { name: string; image: string | null }
}

// ── Yo y organizaciones ─────────────────────────────────────────────────────

export type Membership = { org: Org; role: Role; clientStatus: ClientStatus | null; disciplines: Discipline[] }
export type Me = Person & { emailVerified: boolean }
export type MeResponse = {
  user: Me
  memberships: Membership[]
  /** 0..100: avance de la ficha (docs/API-IA.md §3). */
  profileComplete: number
  /** Solo si tiene espacio `personal`. */
  clearance: import("./api-ia-types").Clearance | null
  pendingProfileQuestions: boolean
}
export type DeleteAccountInput = { password: string }
export type MePatch = { name?: string; phone?: string | null }
export type OrgCreate = { name: string; kind: Exclude<OrgKind, "personal"> }
export type OrgPatch = {
  name?: string
  timezone?: string
  staffSeesAllClients?: boolean
  dailyPhotoLimit?: number
  brandColor?: string
  appTheme?: "light" | "dark"
  district?: string | null
  catalogEnabled?: boolean
  autoApproveEquipmentSwaps?: boolean
}

// ── Invitaciones y equipo ───────────────────────────────────────────────────

export type Invitation = {
  id: string
  /** null en las invitaciones por enlace. */
  email: string | null
  channel: "email" | "link"
  name: string | null
  phone: string | null
  role: Role
  status: string
  expiresAt: string
  invitedBy: PersonRef
}
export type InvitationCreate = { email: string; role: Role }
export type InvitationCreated = { invitation: Invitation; link: string | null }
export type InvitationAccepted = { org: Org; role: Role }
export type TeamMember = {
  person: Person
  role: Role
  clientsCount: number
  disciplines: Discipline[]
  /** Su perfil del catálogo (§9): null si no tiene. */
  /** Su oficio del perfil público («Entrenadora»); null: mostrar el rol. */
  title: string | null
  catalog: { visible: boolean; rating: number | null } | null
  /** Última vez que usó una sesión (app o panel). */
  lastActiveAt: string | null
}
export type TeamPatch = { role?: Role; disciplines?: Discipline[] }

// ── Clientes ────────────────────────────────────────────────────────────────

export type StaffRef = { id: string; name: string; phone: string | null }
export type ClientRow = {
  person: Person
  status: ClientStatus
  endsAt: string | null
  membershipEndsAt: string | null
  trainer: StaffRef | null
  nutritionist: StaffRef | null
  routine: PersonRef | null
  diet: PersonRef | null
  /** 0..100, últimos 7 días. */
  compliance: { workout: number | null; diet: number | null }
  lastWorkoutAt: string | null
  lastFoodLogAt: string | null
  /**
   * En `GET /api/clients` y `GET /api/clients/:id`, según quién mira: propuesta por aprobar, atención, sin plan o al día; null si el
   * cliente no está activo. `stateDetail`: el porqué («No entrena hace 7 días o más»).
   */
  state?: "al_dia" | "atencion" | "sin_plan" | "propuesta" | null
  stateDetail?: string | null
}
export type ClientDetail = ClientRow & {
  goal: string | null
  heightCm: number | null
  birthDate: string | null
  sex: "f" | "m" | "x" | null
  notes: string | null
  latestCheckin: Checkin | null
}
export type ClientsQuery = {
  status?: "active" | "inactive" | "expiring" | "all"
  q?: string
  staffId?: string
  /** Sin entrenador o sin nutricionista (para asignar en el panel). */
  missing?: "trainer" | "nutritionist"
  state?: "al_dia" | "atencion" | "sin_plan" | "propuesta"
}
export type ClientPatch = {
  status?: ClientStatus
  endsAt?: string | null
  membershipEndsAt?: string | null
  trainerId?: string | null
  nutritionistId?: string | null
  goal?: string | null
  heightCm?: number | null
  birthDate?: string | null
  sex?: "f" | "m" | "x" | null
  notes?: string | null
}

// ── Panel ───────────────────────────────────────────────────────────────────

export type AttentionKind = "no_workout" | "no_food_log" | "membership_expiring" | "checkin_pending"
export type Dashboard = {
  activeClientsThisMonth: number
  activeClientsPrevMonth: number
  pendingCheckins: number
  checkinsToday: number
  workoutCompliance: number | null
  dietCompliance: number | null
  attention: { client: PersonFace; kind: AttentionKind; detail: string; staffName: string | null }[]
  team: { trainers: number; nutritionists: number; pendingInvitations: number }
}
export type BillingUsage = { month: string; activeClients: number }[]

// ── Ejercicios ──────────────────────────────────────────────────────────────

export type Muscle =
  | "pecho"
  | "espalda"
  | "hombros"
  | "biceps"
  | "triceps"
  | "antebrazos"
  | "abdomen"
  | "gluteos"
  | "cuadriceps"
  | "isquiotibiales"
  | "pantorrillas"
  | "aductores"
  | "cuerpo_completo"
  | "cardio"
export type Equipment =
  | "barra"
  | "mancuernas"
  | "maquina"
  | "polea"
  | "peso_corporal"
  | "kettlebell"
  | "banda"
  | "banco"
  | "otro"
export type ExerciseLevel = "principiante" | "intermedio" | "avanzado"
export type Exercise = {
  id: string
  orgId: string | null
  name: string
  primaryMuscle: string
  secondaryMuscles: string[]
  equipment: string
  level: ExerciseLevel
  instructions: string[]
  tips: string[]
  mediaUrl: string | null
  /** Demostración 3D (GLB en bucle; músculos a resaltar, el principal primero). Solo la biblioteca global. */
  demo3d: Demo3d | null
  source: string
  license: string
  /** Datos de seguridad (docs/API-IA.md §5.1). null en los propios creados sin ellos (`UNTAGGED`: la IA no los elige). */
  safety?: import("./api-ia-types").ExerciseSafety | null
}
/**
 * Demostración en video prerrenderizado del avatar 3D, en bucle. Un video por ángulo de cámara;
 * `verticalVideoUrl` (9:16) y `maskUrl` (máscara del cuerpo, para resaltar `muscles`) pueden faltar.
 */
export type Demo3d = { durationS: number; muscles: string[]; angles: Demo3dAngleOut[] }
export type Demo3dAngleOut = {
  name: "front" | "side"
  videoUrl: string
  verticalVideoUrl: string | null
  maskUrl: string | null
  posterUrl: string
}
export type ExerciseInput = Omit<Exercise, "id" | "orgId" | "source" | "license" | "demo3d"> & {
  source?: string
  license?: string
}
export type ExerciseHistory = {
  record: { weightKg: number; reps: number; date: string } | null
  sessions: { date: string; sets: { weightKg: number | null; reps: number | null }[] }[]
}

// ── Rutinas ─────────────────────────────────────────────────────────────────

export type RoutineInput = {
  name: string
  description?: string
  isTemplate: boolean
  days: {
    name: string
    exercises: {
      exerciseId: string
      sets: number
      repsMin: number
      repsMax: number
      restSeconds: number
      targetWeightKg?: number | null
      notes?: string | null
      /** Por tiempo: segundos por serie, con `repsMin` y `repsMax` en 0. */
      durationS?: number | null
    }[]
  }[]
}
export type RoutineExercise = {
  id: string
  order: number
  exercise: Exercise
  sets: number
  repsMin: number
  repsMax: number
  restSeconds: number
  targetWeightKg: number | null
  notes: string | null
  /** Por tiempo (plancha «3 × 30 s»): segundos por serie; entonces `repsMin` y `repsMax` vienen en 0. */
  durationS?: number | null
  /** En pausa por una señal de riesgo (§8.4): no entra al entrenamiento hasta cerrar la señal. */
  pausedAt?: string | null
  pausedReason?: string | null
  /** Volvió de una pausa hace menos de 7 días: `sets` ya viene con una serie menos. */
  resumedAt?: string | null
}
export type RoutineDay = {
  id: string
  name: string
  order: number
  exercises: RoutineExercise[]
  /** 1 = lunes … 7 = domingo (rutinas hechas con IA). */
  weekday?: number | null
  estMinutes?: number | null
  /** Enfoque del día («Cuerpo completo A»), aparte de `name` («Día A»). Solo rutinas hechas con IA. */
  focus?: string | null
}
/** De dónde salió el plan: con IA (aprobado), a mano, o de antes de la IA (`legado`: intercambios y menú de ejemplo). */
export type PlanSource = "ia" | "manual" | "legado"
export type Routine = {
  id: string
  name: string
  description: string | null
  isTemplate: boolean
  clientId: string | null
  startDate: string | null
  createdBy: PlanAuthor
  days: RoutineDay[]
  source?: PlanSource
  version?: number
  approvedAt?: string | null
}
export type AssignInput = { clientId: string; startDate: string }

// ── Plan del cliente y entrenamientos ───────────────────────────────────────

export type MyPlan = {
  routine: Routine | null
  diet: Diet | null
  nextDayId: string | null
  /** Hoy: el día que toca y, si el profesional aprobó un cambio «solo por hoy», sus filas (§7.3). */
  today?: {
    date: string
    routineDayId: string | null
    override: {
      label: string
      rows: unknown[]
      minutes?: number | null
      rounds?: number | null
      restBetweenRoundsS?: number | null
    } | null
  }
  streakDays: number
  week: { date: string; workedOut: boolean }[]
}
export type WorkoutSet = {
  id: string
  routineExerciseId: string
  exerciseId: string
  setNumber: number
  weightKg: number | null
  reps: number | null
  done: boolean
  previous: { weightKg: number | null; reps: number | null } | null
}
export type Workout = {
  id: string
  clientId: string
  routineDayId: string
  dayName: string
  startedAt: string
  finishedAt: string | null
  sets: WorkoutSet[]
}
export type WorkoutSetsInput = {
  sets: { routineExerciseId: string; setNumber: number; weightKg: number | null; reps: number | null; done: boolean }[]
}

// ── Alimentos y dietas ──────────────────────────────────────────────────────

export type ExchangeGroup = { key: string; name: string }
export type Food = {
  id: string
  orgId: string | null
  name: string
  group: string
  isDish: boolean
  per100g: { kcal: number; proteinG: number; carbsG: number; fatG: number; fiberG: number | null }
  portions: { label: string; grams: number }[]
  source: string
  /** Alérgenos y aptitud para planes (§5.1). null en los propios creados sin ellos (`UNTAGGED`). */
  safety?: import("./api-ia-types").FoodSafety | null
}
export type FoodInput = Omit<Food, "id" | "orgId" | "source"> & { source?: string }
export type DietMealInput = { name: string; time: string; exchanges: Record<string, number>; exampleMenu?: string }
export type DietInput = {
  name: string
  isTemplate: boolean
  kcalTarget: number
  proteinG: number
  carbsG: number
  fatG: number
  notes?: string
  meals: DietMealInput[]
}
/** Alimento de una comida (dietas con IA): macros guardados al aprobar (`gramos / 100 × tabla`). */
export type DietMealItem = {
  id: string
  foodId: string
  food: { name: string; group: string }
  portion: { label: string; grams: number; count: number }
  macros: Macros
}
export type Diet = Omit<DietInput, "meals"> & {
  id: string
  clientId: string | null
  startDate: string | null
  createdBy: PlanAuthor
  /** Dietas con IA: `items` por comida y `totals` (suma de los alimentos). Las `legado` traen intercambios. */
  meals: (DietMealInput & { id: string; order: number; items?: DietMealItem[]; totals?: Macros | null })[]
  source?: PlanSource
  version?: number
  approvedAt?: string | null
  /** `bmr` y `tdee` null en una plantilla sin cliente (`method: "referencia"`). */
  energy?: { method: string; bmr: number | null; tdee: number | null; adjustmentPct: number; label: string } | null
  totals?: Macros | null
}

// ── Registro de comidas y foto del plato ───────────────────────────────────

export type Macros = { kcal: number; proteinG: number; carbsG: number; fatG: number }
export type FoodLog = {
  id: string
  date: string
  mealName: string
  food: PersonRef
  grams: number
  macros: Macros
  source: "manual" | "photo"
  photoUrl: string | null
  createdAt: string
}
export type FoodLogDay = { date: string; entries: FoodLog[]; totals: Macros; targets: Macros | null }
export type FoodLogInput = { date: string; mealName: string; foodId: string; grams: number }
export type Box = { top: number; left: number; bottom: number; right: number }
export type PhotoAnalysis = {
  id: string
  provider: "jev" | "simulado"
  imageUrl: string
  hasFood: boolean
  /** Ordenados, el primero es el sugerido. */
  candidates: { foodId: string; name: string; confidence: number }[]
  /** Caja 0..1 relativa a la imagen. */
  components: { name: string; confidence: number; box: Box | null }[]
  portion: { options: { label: string; factor: number; grams: number }[]; suggestedFactor: number; confidence: number }
  remainingToday: number
}
export type PhotoConfirmInput = { foodId: string; portionFactor: number; mealName: string }
export type PhotoConfirmed = { foodLog: FoodLog; totals: Macros; targets: Macros | null; message: string }

// ── Seguimiento ─────────────────────────────────────────────────────────────

export type Measurements = { waistCm?: number; hipCm?: number; chestCm?: number; armCm?: number; thighCm?: number }
export type CheckinInput = {
  date: string
  weightKg?: number
  bodyFatPct?: number
  measurements?: Measurements
  note?: string
}
export type Checkin = {
  id: string
  clientId: string
  date: string
  weightKg: number | null
  bodyFatPct: number | null
  measurements: Record<string, number>
  photoUrls: string[]
  note: string | null
  review: { comment: string; by: PersonRef; at: string } | null
  /** Resumen IA del check-in (docs/API-IA.md §11.3). Solo para el equipo; al cliente no le llega. */
  aiSummary?: { text: string; writtenBy: "luna" | "plantilla"; flags: ("pain" | "weight_fast" | "photos")[] } | null
}
export type Progress = {
  weight: { date: string; kg: number }[]
  measurements: ({ date: string } & Record<string, number | string>)[]
  records: { exercise: PersonRef; weightKg: number; reps: number; date: string }[]
  photos: { date: string; url: string; checkinId: string }[]
}

// ── Mensajes ────────────────────────────────────────────────────────────────

export type Message = {
  id: string
  author: { id: string; name: string; role: Role; image: string | null }
  /** Puede venir vacío si el mensaje solo trae fotos. */
  body: string
  photoUrls: string[]
  /** Quienes (aparte del autor) ya lo leyeron. */
  readBy: PersonFace[]
  createdAt: string
}
export type Thread = { client: PersonFace; lastMessage: Message | null; unread: number }
/** Evento `read` del stream: `person` leyó el hilo hasta `lastReadAt`. */
export type ThreadRead = { person: PersonFace; lastReadAt: string }

// ── Notificaciones ──────────────────────────────────────────────────────────

export type NotificationKind =
  | "message"
  | "checkin_reviewed"
  | "checkin_submitted"
  | "routine_assigned"
  | "routine_changed"
  | "diet_assigned"
  | "diet_changed"
  | "workout_reminder"
  | "meal_reminder"
  | "checkin_reminder"
  | "membership_expiring"
  | "profile_requested"
  | "ai_handoff"
  | "proposal_created"
  | "change_request_submitted"
  | "change_request_decided"
  | "plan_auto_adjusted"
  | "risk_flag"
  | "hire_request"
  | "hire_decided"
  | "review_received"
export type AppNotification = {
  id: string
  kind: NotificationKind
  title: string
  body: string
  /** Para abrir la pantalla: `clientId`, `checkinId`, `routineId`, `dietId`… (todo texto). */
  data: Record<string, string>
  org: { id: string; name: string } | null
  /** De quién trata el aviso (quien escribió, el cliente del check-in…), si no es la misma persona. */
  person: PersonFace | null
  createdAt: string
  readAt: string | null
}
export type NotificationPage = { items: AppNotification[]; unreadCount: number; nextCursor: string | null }
export type ReminderTime = string // "HH:MM" en la zona de la organización
export type NotificationPrefs = {
  push: boolean
  messages: boolean
  checkins: boolean
  plan: boolean
  membership: boolean
  workoutReminder: { enabled: boolean; time: ReminderTime }
  mealReminder: { enabled: boolean; time: ReminderTime }
  /** weekday: 1 = lunes … 7 = domingo. */
  weeklyCheckin: { enabled: boolean; weekday: number; time: ReminderTime }
}
export type DevicePlatform = "android" | "ios" | "web"
export type DeviceInput = { token: string; platform: DevicePlatform }
export type Device = { id: string; platform: DevicePlatform; createdAt: string }
