/**
 * Contrato de la API con IA (v2). Fuente: docs/API-IA.md. Cambiar uno exige cambiar el otro en el mismo commit.
 * Los tipos de la v1 (Org, Person, Routine, Diet, Macros…) siguen en `./api-types`.
 */
import type {
  ClientDetail,
  Discipline,
  Equipment,
  Macros,
  Org,
  OrgKind,
  PersonFace,
  PersonRef,
  Role,
} from "./api-types"

// ── Cuentas y espacios (§2) ─────────────────────────────────────────────────

export type OnboardingProfessionalInput = { spaceName: string; disciplines: Discipline[]; brandColor?: string }
export type OnboardingGymInput = { name: string; district: string; brandColor?: string }
export type InjuryInput = { joint: Joint | "otra"; side?: Injury["side"]; description: string; since?: string | null }
export type OnboardingDirectInput = { profile: ProfilePatch & { injuries?: InjuryInput[] }; parq: ParqAnswers }
export type OnboardingResult = { org: Org }
export type OnboardingDirectResult = { org: Org; profile: ClientProfile; clearance: Clearance }

export type LinkInvitationCreate = {
  channel: "link"
  role: Exclude<Role, "owner" | "admin">
  name: string
  phone?: string
}
export type LinkInvitationCreated = {
  invitation: { id: string; code: string; role: Role; name: string; expiresAt: string }
  link: string
  whatsappText: string
}

export type ParqAnswers = {
  heart: boolean
  chestPain: boolean
  dizziness: boolean
  bloodPressure: boolean
  joints: boolean
  pregnancy: boolean
}
export type ParqFlag = keyof ParqAnswers
export type Clearance = {
  status: "clear" | "needs_clearance" | "self_attested"
  flags: ParqFlag[]
  attestedAt: string | null
}

// ── Ficha (§3) ─────────────────────────────────────────────────────────────

export type Joint = "rodilla" | "espalda_baja" | "hombro" | "codo" | "muneca" | "cadera" | "tobillo" | "cuello"
export type Allergen = "lactosa" | "gluten" | "mariscos" | "pescado" | "mani" | "frutos_secos" | "huevo" | "soya"
export type Goal = "bajar_grasa" | "ganar_musculo" | "energia" | "rendimiento" | "rehabilitacion" | "mantener"
export type Level = "principiante" | "intermedio" | "avanzado"

export type Injury = {
  id: string
  joint: Joint | "otra"
  side: "izquierda" | "derecha" | "ambas" | null
  description: string
  since: string | null
  status: "activa" | "resuelta"
  source: "cliente" | "profesional" | "ia_detectada"
  confirmedBy: PersonRef | null
  createdAt: string
}

export type RiskSignal = {
  id: string
  kind: "dolor" | "condicion_medica" | "embarazo" | "perdida_rapida" | "parq"
  joint: Joint | null
  detail: string
  source: { type: "message" | "checkin" | "coach" | "parq" | "watcher"; refId: string | null; quote: string | null }
  openedAt: string
  closedAt: string | null
  closedBy: PersonRef | null
}

export type ClientProfile = {
  userId: string
  goal: Goal | null
  goalDetail: string | null
  targetWeightKg: number | null
  targetDate: string | null
  level: Level | null
  experience: string | null
  injuries: Injury[]
  /** «Ninguna» respondido o ya hay lesiones anotadas: la IA no vuelve a preguntar. */
  injuriesAnswered: boolean
  equipment: { places: ("gym" | "casa" | "aire_libre")[]; items: Equipment[]; notes: string | null }
  daysPerWeek: number | null
  preferredWeekdays: number[]
  sessionMinutes: 20 | 30 | 40 | 45 | 60 | 75 | 90 | null
  timeOfDay: "temprano" | "mediodia" | "tarde" | "noche" | null
  activity: "sedentaria" | "de_pie" | "activa" | "muy_activa" | null
  trainingLikes: string[]
  trainingDislikes: string[]
  foodStyle: ("casa" | "taper" | "poco_tiempo" | "vegetariana" | "vegana")[]
  allergies: Allergen[]
  intolerances: Allergen[]
  foodDislikes: string[]
  heightCm: number | null
  weightKg: number | null
  birthDate: string | null
  sex: "f" | "m" | "x" | null
  measurements: { date: string; weightKg: number | null; waistCm: number | null } | null
  parq: Clearance | null
  riskSignals: RiskSignal[]
  completeness: number
  updatedAt: string
}
/** `PATCH /api/me/profile` y `/api/clients/:id/profile`. Las lesiones van por sus propias rutas. */
export type ProfilePatch = Partial<
  Omit<ClientProfile, "userId" | "injuries" | "riskSignals" | "completeness" | "updatedAt" | "parq" | "measurements">
>
export type InjuryPatch = { status?: "activa" | "resuelta"; description?: string; confirm?: boolean }
export type ProfileChange = { field: string; before: unknown; after: unknown; by: PersonRef | null; at: string }

export type ProfileStep = {
  key: string
  index: number
  total: number
  title: string
  hint: string | null
  fields: {
    key: string
    kind: "single" | "multi" | "chips_text" | "number" | "text"
    label: string
    options?: { value: string; label: string; hint?: string }[]
    optional: boolean
    placeholder?: string
  }[]
}
export type ProfileAnswersInput = { stepKey: string; answers: Record<string, unknown> }
export type ProfileAnswersResult = { profile: ClientProfile; next: string | null }

export type ContextFact = { key: string; label: string; source: "ficha" | "historial" | "registro" | "pedido" }
export type MissingField = {
  field: string
  label: string
  impact: string
  required: boolean
  chips: { label: string; value: unknown }[]
  canAskClient: boolean
}
export type AiContext = { uses: ContextFact[]; missing: MissingField[] }

// ── Catálogo con datos de seguridad (§5.1) ─────────────────────────────────

export type MovementPattern =
  | "sentadilla"
  | "bisagra"
  | "zancada"
  | "empuje_h"
  | "empuje_v"
  | "jalon_h"
  | "jalon_v"
  | "core_estabilidad"
  | "core_rotacion"
  | "gemelo"
  | "aislamiento_brazo"
  | "aislamiento_pierna"
  | "cardio"
  | "movilidad"
export type JointLoad = Record<Joint, 0 | 1 | 2 | 3>
export type ExerciseSafety = {
  pattern: MovementPattern
  jointLoad: JointLoad
  impact: boolean
  timed: boolean
  stance: "de_pie" | "sentado" | "apoyado" | "suelo"
  freeWeight: boolean
}
export type MealType = "desayuno" | "media_manana" | "almuerzo" | "media_tarde" | "cena"
export type FoodSafety = {
  allergens: Allergen[]
  planner: boolean
  diet: ("vegetariana" | "vegana")[]
  mealTypes: MealType[]
  defaultPortion: string | null
}

// ── Hilos de trabajo con la IA (§4) ────────────────────────────────────────

export type AiThreadKind = "routine" | "diet" | "adjust_routine" | "adjust_diet" | "coach"
export type PlanRef = { kind: "routine" | "diet"; id: string; version: number; name: string }
export type AiProvider = "ia" | "simulado"

export type AiThread = {
  id: string
  kind: AiThreadKind
  client: PersonFace | null
  title: string
  status: "open" | "waiting_client" | "approved" | "discarded"
  request: string | null
  draft: {
    id: string
    kind: "routine" | "diet"
    currentVersion: number
    approvedVersion: number | null
    base: PlanRef | null
  } | null
  proposalId: string | null
  createdBy: PersonRef
  createdAt: string
  lastActivityAt: string
  provider: AiProvider
  /** La IA lo está armando o lo tiene en cola (una corrida `queued` o `running`). */
  working: boolean
}

export type RunStepKey =
  | "context"
  | "filter"
  | "split"
  | "choose"
  | "prescribe"
  | "energy"
  | "meals"
  | "solve"
  | "sum"
  | "validate"
  | "why"
  | "interpret"
  | "apply"
export type RunStep = { key: RunStepKey; label: string; detail: string | null; status: "running" | "done" | "skipped" }

export type AiPart =
  | { type: "facts"; items: ContextFact[] }
  | {
      type: "question"
      field: string
      prompt: string
      chips: { label: string; value: unknown }[]
      canAskClient: boolean
      answered: boolean
    }
  | { type: "steps"; steps: RunStep[] }
  | { type: "change"; versionId: string; changes: RowChange[]; undoable: boolean }
  | { type: "suggest"; prompt: string; chips: { label: string; request: string }[] }
  | { type: "warnings"; items: SafetyWarning[] }
  | { type: "assigned"; plan: PlanRef; startDate: string; at: string }
  | {
      type: "handoff"
      to: { id: string; name: string; discipline: Discipline }
      kind: "diet" | "routine"
      status: "offered" | "sent" | "dismissed"
    }
  // ── Entrenador IA del usuario directo (§8) ──
  /** «Te lo dejé listo en Hoy»: el cambio de solo ese día que dejó el entrenador IA. */
  | {
      type: "today_override"
      date: string
      label: string
      minutes: number | null
      rows: RoutineRow[]
      /** En circuito: vueltas y descanso entre vueltas. */
      rounds?: number
      restBetweenRoundsS?: number
    }
  /** «Esto no lo ajusto sola»: señal de riesgo. Solo pausa lo que carga esa zona (`jointLoad ≥ 2`). */
  | {
      type: "risk"
      title: string
      body: string
      paused: { exerciseName: string; rowId: string }[]
      /** «Si el dolor es fuerte, se hincha o no puedes apoyar, ve a un médico.»; null si no es alarma. */
      alarm: string | null
      joint: Joint | null
    }
  /**
   * Lo que se puede hacer después. `send` manda `request` como mensaje; `open_catalog` abre el catálogo con
   * `query`; `retry_plan` vuelve a pedir el plan (`POST /api/me/coach/plan`), que arma solo lo que faltó.
   */
  | {
      type: "actions"
      items: {
        label: string
        action: "open_today" | "open_catalog" | "keep_going" | "send" | "retry_plan"
        request?: string
        query?: { joint?: Joint; goal?: string }
      }[]
    }

export type AiMessage = {
  id: string
  threadId: string
  author: { kind: "person"; id: string; name: string } | { kind: "ai" } | { kind: "system" }
  body: string
  writtenBy: "luna" | "plantilla" | null
  parts: AiPart[]
  runId: string | null
  status: "streaming" | "done" | "failed" | "canceled"
  createdAt: string
}

export type Pick_ = { by: "jev" | "simulado" | "persona" | "regla"; confidence: number | null; slot: string | null }

export type RoutineRow = {
  rowId: string
  exerciseId: string
  exercise: { name: string; primaryMuscle: string; equipment: string; level: string; pattern: MovementPattern }
  sets: number
  repsMin: number | null
  repsMax: number | null
  durationS: number | null
  restS: number
  targetWeightKg: number | null
  notes: string | null
  pick: Pick_
}
export type RoutineDraft = {
  name: string
  split: string
  daysPerWeek: number
  sessionMinutes: number
  progression: string
  /** `name`: «Día A»; `focus`: «Cuerpo completo A» (por separado, la app decide cómo juntarlos). */
  days: {
    key: string
    name: string
    focus: string | null
    weekday: number | null
    estMinutes: number
    rows: RoutineRow[]
  }[]
}
export type DietItem = {
  rowId: string
  foodId: string
  food: { name: string; group: string }
  portion: { label: string; grams: number; count: number }
  macros: Macros
  pick: Pick_
}
export type DietDraft = {
  name: string
  /**
   * Cómo salió la meta. `referencia`: una plantilla sin cliente (D12), con una meta de kcal elegida y macros de
   * referencia; no hay gasto que calcular (`bmr` y `tdee` null). Al usarla con un cliente se reescala a la suya.
   */
  energy: {
    method: "mifflin_st_jeor" | "referencia"
    bmr: number | null
    tdee: number | null
    adjustmentPct: number
    label: "Déficit" | "Mantenimiento" | "Superávit" | "Referencia"
  }
  targets: Macros
  totals: Macros
  meals: { rowId: string; name: string; time: string; totals: Macros; items: DietItem[] }[]
  tips: string[]
}

export type RowChange = {
  rowId: string
  op: "replace" | "update" | "add" | "remove"
  where: string
  before: RoutineRow | DietItem | null
  after: RoutineRow | DietItem | null
  fields: string[]
}

export type SafetyCode =
  | "ALLERGEN"
  | "INJURY_LOAD"
  | "KCAL_FLOOR"
  | "BELOW_BMR"
  | "DEFICIT_MAX"
  | "PREGNANCY"
  | "LEVEL"
  | "IMPACT"
  | "PARQ_INTENSITY"
  | "PROGRESSION"
  | "TIME_OVER"
  | "VOLUME"
  | "PROTEIN_HIGH"
  | "RISK_OPEN"
  | "NOT_IN_CATALOG"
  | "UNTAGGED"
  /** Reemplazo por dolor que todavía usa algo esa articulación: el profesional lo revisa (nunca se aprueba solo). */
  | "PAIN_REVIEW"
export type SafetyWarning = {
  code: SafetyCode
  severity: "block" | "warn"
  overridable: boolean
  message: string
  rowId: string | null
  facts: Record<string, unknown>
}

export type DraftVersion = {
  id: string
  draftId: string
  number: number
  kind: "routine" | "diet"
  content: RoutineDraft | DietDraft
  why: string | null
  cause: "generate" | "regenerate" | "chat" | "row" | "undo" | "restore" | "proposal" | "template"
  changes: RowChange[]
  warnings: SafetyWarning[]
  overrides: { code: string; reason: string; by: PersonRef }[]
  createdBy: { kind: "ai" } | { kind: "person"; id: string; name: string }
  messageId: string | null
  createdAt: string
}

export type ParsedRequest = {
  clients: { id: string; name: string; image: string | null; confidence: number }[]
  template: boolean
  kind: AiThreadKind | null
  kindConfidence: number
  facts: {
    field: keyof ClientProfile | "context"
    label: string
    value: unknown
    confidence: number
    saveToProfile: boolean
  }[]
  willUse: ContextFact[]
}

export type AiThreadCreate = {
  kind: Exclude<AiThreadKind, "coach">
  clientId: string | null
  request?: string
  facts?: ParsedRequest["facts"]
  fromTemplateId?: string
  start?: boolean
}
export type AiThreadBatchCreate = { kind: "routine" | "diet"; clientIds: string[]; request?: string }
export type AiThreadDetail = AiThread & { messages: AiMessage[]; version: DraftVersion | null }
export type AiMessageInput = { body: string; answer?: { field: string; value: unknown } }
export type AiMessageAccepted = { message: AiMessage; runId: string }

export type RoutineRowPatch = Partial<
  Pick<RoutineRow, "sets" | "repsMin" | "repsMax" | "durationS" | "restS" | "targetWeightKg" | "notes" | "exerciseId">
>
export type DietItemPatch = { foodId?: string; portion?: { label: string; count: number } }
export type DraftRowAdd =
  | ({ where: { dayKey: string }; exerciseId: string } & RoutineRowPatch)
  | { where: { mealRowId: string }; foodId: string; portion?: { label: string; count: number } }
export type Alternative = {
  exerciseId?: string
  foodId?: string
  name: string
  detail: string
  macros?: Macros
  warnings: SafetyWarning[]
}
export type DraftRegenerate = { scope: "all" | { dayKey: string } | { mealRowId: string }; request?: string }
export type DraftOverride = { code: SafetyCode; rowId?: string; reason: string }

export type ApproveInput = {
  version: number
  startDate: string
  clientNote: string
  notifyClient?: boolean
  idempotencyKey: string
}
export type HandoffInput = { toUserId: string; kind: "diet" | "routine" }

/** Eventos SSE de `GET /api/ai/threads/:id/stream` y `GET /api/me/coach/stream`. */
export type AiStreamEvent =
  | { event: "ready"; data: { threadId: string; activeRunId: string | null } }
  | { event: "run"; data: { runId: string; status: "running" | "done" | "failed" | "canceled"; purpose: string } }
  | { event: "step"; data: { runId: string } & RunStep }
  | {
      event: "row"
      data: { runId: string; where: { dayKey: string } | { mealRowId: string }; row: RoutineRow | DietItem }
    }
  | { event: "text"; data: { runId: string; messageId: string; delta: string } }
  | { event: "version"; data: DraftVersion }
  | { event: "message"; data: AiMessage }
  | { event: "thread"; data: AiThread }
  | { event: "closed"; data: { message: string } }

// ── Propuestas y bandeja (§6) ──────────────────────────────────────────────

export type ChangeRequestKind = "equipment" | "pain" | "time" | "other"

export type Evidence =
  | {
      type: "sets_incomplete"
      exercise: PersonRef
      dayName: string
      sessions: { date: string; done: number; planned: number }[]
    }
  | { type: "quote"; source: "checkin" | "message" | "request"; refId: string; date: string; text: string }
  | { type: "profile"; field: string; text: string; since: string | null }
  | { type: "load_stall"; exercise: PersonRef; weeks: number; topSet: { weightKg: number; reps: number } }
  | { type: "easy_completion"; exercise: PersonRef; sessions: number }
  | { type: "adherence"; weeks: number; planned: number; done: number }
  | { type: "weight_trend"; points: { date: string; kg: number }[]; weeklyPct: number }
  | { type: "food_logs"; days: number; loggedDays: number; avgKcal: number; targetKcal: number }

export type Proposal = {
  id: string
  client: PersonFace
  kind: "routine_adjust" | "diet_adjust" | "progression" | "change_request" | "review_inherited_plan"
  source: "watcher" | "client" | "coach" | "catalog"
  status:
    | "pending"
    | "approved"
    | "edited_approved"
    | "discarded"
    | "superseded"
    | "expired"
    | "auto_applied"
    | "blocked_risk"
  priority: "risk" | "client_waiting" | "normal"
  title: string
  reason: string
  why: string
  evidence: Evidence[]
  plan: PlanRef & { scope: { dayId?: string; dayName?: string; mealId?: string } }
  changes: RowChange[]
  appliesTo: { kind: "permanent" } | { kind: "date"; date: string }
  warnings: SafetyWarning[]
  clientNote: string | null
  request: { kind: ChangeRequestKind; text: string; createdAt: string } | null
  threadId: string | null
  followUpAt: string | null
  createdAt: string
  expiresAt: string
  decidedBy: PersonRef | null
  decidedAt: string | null
}
export type ProposalApprove = { clientNote?: string; idempotencyKey: string }
export type ProposalDiscard = { reason: "no_aplica" | "ya_lo_hice" | "otro"; note?: string }

export type HireRequest = {
  id: string
  from: { id: string; name: string; initials: string; district: string | null }
  to: { userId: string; name: string }
  status: "pending" | "accepted" | "rejected" | "canceled" | "expired"
  message: string
  shareHistory: boolean
  snapshot: {
    profile: ClientProfile
    riskSignals: RiskSignal[]
    sessions: number
    compliancePct: number | null
    plan: PlanRef[]
  }
  searchedFor: { goal?: string; joint?: string; district?: string } | null
  aiRecommended: boolean
  createdAt: string
  expiresAt: string
  decidedAt: string | null
  rejectReason: string | null
  /** Resumen de Luna para el profesional («Quiere bajar grasa; rodilla operada…»). */
  aiSummary: string | null
}
/** Hilo corto de una solicitud pendiente (§9.3). */
export type HireMessage = {
  id: string
  author: { id: string; name: string }
  mine: boolean
  body: string
  createdAt: string
}

export type AttentionKindV2 =
  | "no_workout"
  | "no_food_log"
  | "checkin_pending"
  | "membership_expiring"
  | "no_plan"
  | "profile_incomplete"
  | "pain_mentioned"
export type DayItem = {
  time: string
  client: PersonRef | null
  kind: "workout_planned" | "workout_live" | "workout_done" | "workout_missed" | "checkin_review" | "inactive_nudge"
  title: string
  detail: string
  workoutId?: string
  checkinId?: string
}
export type Inbox = {
  greeting: { name: string; date: string }
  summary: { text: string; writtenBy: "luna" | "plantilla"; facts: Record<string, number> } | null
  proposals: { total: number; items: Proposal[] }
  /** Rutinas y dietas nuevas con un borrador listo, sin aprobar ni descartar (las 20 más recientes). */
  drafts: { total: number; items: AiThread[] }
  hireRequests: HireRequest[]
  attention: {
    client: PersonFace
    kind: AttentionKindV2
    detail: string
    action: { kind: "create_routine" | "create_diet" | "review_checkin" | "open_chat" | "open_profile"; id?: string }
  }[]
  day: DayItem[]
}

// ── Pedido de cambio del cliente (§7) ──────────────────────────────────────

/** D1: el cliente nunca recibe la alternativa de la IA, solo el estado de su pedido. */
export type ChangeRequest = {
  id: string
  kind: ChangeRequestKind
  text: string
  date: string
  status: "preparing" | "waiting" | "approved" | "rejected" | "canceled" | "expired"
  professional: { id: string; name: string; typicalResponseMinutes: number | null }
  decision: { by: PersonRef; note: string | null; at: string } | null
  createdAt: string
}
export type ChangeRequestCreate = { kind: ChangeRequestKind; text: string; date?: string }

export type PlanOverride = {
  label: string
  rows: RoutineRow[]
  /** Circuito del entrenador IA (§8.2); null en un cambio normal. */
  minutes?: number | null
  rounds?: number | null
  restBetweenRoundsS?: number | null
}
export type MyPlanToday = { date: string; routineDayId: string | null; override: PlanOverride | null }

// ── Usuario directo (§8) ───────────────────────────────────────────────────

/** `GET /api/me/coach`. `adjustments`: lo que aplicó solo (`auto_applied`) en las últimas 4 semanas, lo nuevo primero. */
export type CoachState = { threadId: string; adjustments: Proposal[]; riskBlocked: Proposal[] }
export type CoachIntent =
  | "question_general"
  | "shorten_today"
  | "swap_equipment"
  | "move_session"
  | "pain_report"
  | "diet_question"
  | "plan_change"
  | "other"
export type Subscription = { status: "none" | "trial" | "active" | "lapsed"; trialEndsAt: string | null }

// ── Catálogo de profesionales (§9) ─────────────────────────────────────────

export type ProStats = {
  rating: number | null
  reviewsCount: number
  activeClients: number
  responseMedianMinutes: number | null
  compliancePct: number | null
  computedAt: string
}
export type ProProfile = {
  userId: string
  visible: boolean
  displayName: string
  initials: string
  color: string
  /** Foto del perfil público (la de su cuenta); null: se muestran las iniciales sobre `color`. */
  image: string | null
  disciplines: Discipline[]
  /** Su oficio tal como quiere verse (máx. 40). null: la app muestra «Entrenamiento personal» o «Nutrición». */
  title: string | null
  headline: string
  bio: string
  specialties: string[]
  goals: ("bajar_grasa" | "ganar_musculo" | "rehabilitacion" | "rendimiento")[]
  modality: ("presencial" | "online")[]
  districts: string[]
  languages: string[]
  acceptsClients: boolean
  hireOrgId: string
  orgs: { id: string; name: string; kind: OrgKind }[]
  stats: ProStats
}
export type ProProfileInput = Omit<ProProfile, "userId" | "initials" | "image" | "orgs" | "stats" | "title"> & {
  /** Opcional: si no viene, se conserva el que tenía. `null` o vacío lo borra. */
  title?: string | null
}
export type ProCard = Pick<
  ProProfile,
  | "userId"
  | "displayName"
  | "initials"
  | "color"
  | "image"
  | "disciplines"
  | "title"
  | "headline"
  | "specialties"
  | "modality"
  | "districts"
> & {
  stats: ProStats
  distanceKm: number | null
}
export type ReviewTag = "responde_rapido" | "explica_bien" | "planes_a_medida" | "me_motiva"
export type Review = {
  id: string
  author: { displayName: string }
  stars: 1 | 2 | 3 | 4 | 5
  tags: ReviewTag[]
  comment: string | null
  reply: { text: string; at: string } | null
  status: "published" | "held" | "removed"
  createdAt: string
  editedAt: string | null
}
export type ReviewInput = { stars: Review["stars"]; tags: ReviewTag[]; comment?: string }
export type Reviewable = {
  professional: { userId: string; name: string }
  weeksTogether: number
  existing: Review | null
  canWriteAt: string | null
  /** Mostrar la tarjeta «¿Cómo te va con Karla?»: desde los 14 días, con la relación vigente y sin reseña. */
  prompt: boolean
}
export type HireRequestCreate = { message: string; shareHistory?: boolean }
export type HireAccepted = { client: ClientDetail }

// ── Cobro (§10) ────────────────────────────────────────────────────────────

export type BillingSummary = {
  month: string
  closesOn: string
  activeToday: number
  joinedThisMonth: number
  fromCatalogThisMonth: number
  billable: number
  breakdown: { activeAndUsed: number; pausedAfterUse: number; catalog: number }
  pendingInvitations: number
  history: { month: string; billable: number; definition: "estado" | "uso" }[]
}
export type BillingUser = {
  client: PersonFace
  firstUseAt: string
  origin: "invited" | "catalog"
  status: "active" | "inactive"
  pausedAt: string | null
}

// ── Mensajes y resúmenes (§11) ─────────────────────────────────────────────

export type ReplySuggestion = {
  id: string
  body: string
  writtenBy: "luna" | "plantilla"
  basedOn: { messageId: string; facts: string[] }
  risk: "none" | "pain" | "alarm"
}
export type ProgressSummary = {
  text: string
  writtenBy: "luna" | "plantilla"
  weeks: number
  facts: {
    compliancePct: number | null
    complianceDelta: number | null
    weightKg: number | null
    weightDeltaKg: number | null
    waistCm: number | null
    waistDeltaCm: number | null
    photos: number
    lastPhotoAt: string | null
  }
  lifts: { exercise: PersonRef; from: string; to: string; trend: "up" | "flat" | "down"; detail: string }[]
  pendingProposalId: string | null
}
export type CheckinAiSummary = {
  text: string
  writtenBy: "luna" | "plantilla"
  flags: ("pain" | "weight_fast" | "photos")[]
}
export type ClientListState = "al_dia" | "atencion" | "sin_plan" | "propuesta"

// ── Panel (§12) ────────────────────────────────────────────────────────────

/** Lo que el resumen destaca, con lo necesario para actuar (enlazar a la persona, nombrar a los clientes). */
export type ReportHighlight =
  | { kind: "slow_approval"; text: string; professional: PersonFace; medianMinutes: number }
  | {
      kind: "idle_clients"
      text: string
      clients: { client: PersonFace; professional: PersonFace | null; lastWorkoutAt: string | null }[]
    }
  | { kind: "catalog"; text: string; count: number }

export type ReportsOverview = {
  range: { from: string; to: string }
  /** Último día que cuenta: hoy si el período sigue en curso, si no `range.to`. */
  through: string
  /** El mismo tramo del período anterior (del 1 al 11 de noviembre si diciembre va por el 11): los deltas comparan esto. */
  previous: { from: string; to: string }
  activeUsers: { value: number; delta: number }
  compliance: { value: number | null; deltaPoints: number | null }
  /** Días con comidas registradas sobre los días con dieta vigente, promedio por cliente con dieta. */
  dietCompliance: { value: number | null; deltaPoints: number | null }
  /** De quienes usaron la app en todo el período anterior (`of`), cuántos la usan en este (`kept`); null sin base. */
  retention: { value: number | null; kept: number; of: number }
  proposals: { reviewed: number; approved: number; edited: number; discarded: number; autoApplied: number }
  timeToApprove: { medianMinutes: number | null; deltaMinutes: number | null }
  /** `done` sesiones terminadas sobre `planned` planeadas (con decimales: se prorratea por días). */
  weeklyCompliance: { weekStart: string; pct: number | null; done: number; planned: number }[]
  summary: {
    text: string
    writtenBy: "luna" | "plantilla"
    bullets: string[]
    highlights: ReportHighlight[]
  } | null
  catalog: { newClients: number }
}
export type ReportsProfessional = {
  person: PersonFace & { email: string }
  role: Role
  /** Su oficio del perfil público («Entrenadora»); null: mostrar el rol. */
  title: string | null
  clients: number
  /** Entrenamiento de los clientes que entrena. */
  compliance: number | null
  /** Dieta de los clientes que alimenta. */
  dietCompliance: number | null
  proposals: { approved: number; edited: number; discarded: number }
  timeToApproveMedianMinutes: number | null
  inactive7d: number
}

// ── Uso de IA (§16) y avisos (§19) ─────────────────────────────────────────

export type AiUsage = {
  byPurpose: {
    purpose: string
    calls: number
    jevInputTokens: number
    lunaInputTokens: number
    lunaOutputTokens: number
  }[]
  budget: { tokensUsed: number; tokensLimit: number }
}
export type NotificationKindV2 =
  | "proposal_created"
  | "change_request_submitted"
  | "change_request_decided"
  | "plan_auto_adjusted"
  | "risk_flag"
  | "profile_requested"
  | "ai_handoff"
  | "hire_request"
  | "hire_decided"
  | "review_received"
  | "ai_budget_warning"
