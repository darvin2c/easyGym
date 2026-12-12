/**
 * Hilos de IA (docs/API-IA.md §4): acceso, salida, versiones del borrador, diferencias por fila y seguridad.
 */
import { aiDrafts, aiDraftVersions, aiMessages, aiRuns, aiThreads, clients, isoInZone, user } from "@easygym/db"
import { type Actor, TEMPLATE_KCAL_MAX, TEMPLATE_KCAL_MIN } from "@easygym/shared/ai/clinical"
import type { CatalogFood, DietContext } from "@easygym/shared/ai/diet"
import type { CatalogExercise, RoutineContext } from "@easygym/shared/ai/routine"
import { evaluateDiet, evaluateRoutine, onlyNewWarnings } from "@easygym/shared/ai/safety"
import type {
  AiMessage,
  AiPart,
  AiThread,
  DietDraft,
  DietItem,
  DraftVersion,
  PlanRef,
  RoutineDraft,
  RoutineRow,
  RowChange,
  SafetyWarning,
} from "@easygym/shared/api-ia-types"
import { and, desc, eq, inArray } from "drizzle-orm"
import type { MiddlewareHandler } from "hono"
import type { Deps } from "../deps"
import { getAccessibleClient } from "../lib/access"
import { type AppEnv, type OrgCtx, requireOrg } from "../lib/context"
import { conflict, forbidden, HttpError, notFound } from "../lib/http"
import {
  type AiKind,
  dietContextOf,
  loadExerciseCatalog,
  loadFoodCatalog,
  loadSubject,
  routineContextOf,
  type Subject,
  stripNames,
} from "./ai-context"

export type ThreadRow = typeof aiThreads.$inferSelect
export type DraftRow = typeof aiDrafts.$inferSelect
export type VersionRow = typeof aiDraftVersions.$inferSelect
export type MessageRow = typeof aiMessages.$inferSelect
export type DraftContent = RoutineDraft | DietDraft

export const draftKindOf = (k: ThreadRow["kind"]): AiKind => (k === "diet" || k === "adjust_diet" ? "diet" : "routine")

// ─── Acceso (§15) ───────────────────────────────────────────────────────────────────────────────

/** `requireOrg` + equipo: el 403 del cliente llega antes de validar el cuerpo. */
export function requireAiOrg(deps: Deps, options: { allowQuery?: boolean } = {}): MiddlewareHandler<AppEnv> {
  const org = requireOrg(deps, options)
  return (c, next) =>
    org(c, async () => {
      requireAiStaff(c.get("ctx"))
      await next()
    })
}

/** `/api/ai/*` es del equipo de un gym o de un profesional. El cliente y el usuario directo: 403. */
export function requireAiStaff(ctx: OrgCtx) {
  if (ctx.role === "client") throw forbidden("Esto es del equipo.")
  if (ctx.org.kind === "personal") throw forbidden("Tu entrenador IA está en Mi plan.")
}

/**
 * Puede trabajar este tipo de hilo con este cliente. Rutina: owner, admin, entrenador. Dieta: owner, admin,
 * nutricionista; el entrenador también si el cliente no tiene nutricionista asignado (regla de hoy).
 */
export async function requireKindAccess(deps: Deps, ctx: OrgCtx, kind: AiKind, clientId: string | null) {
  requireAiStaff(ctx)
  const client = clientId ? await getAccessibleClient(deps, ctx, clientId) : null
  const r = ctx.role
  if (r === "owner" || r === "admin") return client
  if (kind === "routine" && r === "trainer") return client
  if (kind === "diet" && r === "nutritionist") return client
  if (kind === "diet" && r === "trainer" && (!client || !client.nutritionistId)) return client
  throw forbidden(
    kind === "diet" ? "Las dietas son del equipo de nutrición." : "Las rutinas son del equipo de entrenamiento.",
  )
}

export async function loadThread(deps: Deps, ctx: OrgCtx, id: string, mode: "read" | "write" = "write") {
  requireAiStaff(ctx)
  const [thread] = await deps.db
    .select()
    .from(aiThreads)
    .where(and(eq(aiThreads.id, id), eq(aiThreads.orgId, ctx.org.id)))
  if (!thread) throw notFound("No encontramos ese hilo.")
  if (thread.clientId) await getAccessibleClient(deps, ctx, thread.clientId)
  if (mode === "write") await requireKindAccess(deps, ctx, draftKindOf(thread.kind), thread.clientId)
  const [draft] = await deps.db.select().from(aiDrafts).where(eq(aiDrafts.threadId, thread.id))
  return { thread, draft: draft ?? null }
}

export async function loadDraft(deps: Deps, ctx: OrgCtx, draftId: string) {
  requireAiStaff(ctx)
  const [draft] = await deps.db.select().from(aiDrafts).where(eq(aiDrafts.id, draftId))
  if (!draft) throw notFound("No encontramos ese borrador.")
  const { thread } = await loadThread(deps, ctx, draft.threadId)
  return { thread, draft }
}

export function requireOpen(thread: ThreadRow) {
  if (thread.status === "approved") throw new HttpError("conflict", "Este hilo ya se aprobó.", { reason: "APPROVED" })
  if (thread.status === "discarded") throw new HttpError("conflict", "Este hilo se descartó.", { reason: "DISCARDED" })
}

export async function activeRun(deps: Deps, threadId: string) {
  const [row] = await deps.db
    .select()
    .from(aiRuns)
    .where(and(eq(aiRuns.threadId, threadId), inArray(aiRuns.status, ["queued", "running"])))
    .orderBy(desc(aiRuns.createdAt))
    .limit(1)
  return row ?? null
}

export async function requireNoRun(deps: Deps, threadId: string) {
  const run = await activeRun(deps, threadId)
  if (run)
    throw new HttpError("conflict", "La IA está trabajando en este hilo. Espera o cancela.", {
      reason: "RUN_IN_PROGRESS",
      runId: run.id,
    })
}

// ─── Salida ─────────────────────────────────────────────────────────────────────────────────────

export async function people(deps: Deps, ids: (string | null | undefined)[]) {
  const list = [...new Set(ids.filter((x): x is string => !!x))]
  if (!list.length) return new Map<string, { name: string; image: string | null }>()
  const rows = await deps.db
    .select({ id: user.id, name: user.name, image: user.image })
    .from(user)
    .where(inArray(user.id, list))
  return new Map(rows.map((r) => [r.id, { name: r.name, image: r.image }]))
}

export async function threadsOut(deps: Deps, tz: string, rows: ThreadRow[]): Promise<AiThread[]> {
  if (!rows.length) return []
  const drafts = await deps.db
    .select()
    .from(aiDrafts)
    .where(
      inArray(
        aiDrafts.threadId,
        rows.map((r) => r.id),
      ),
    )
  const names = await people(
    deps,
    rows.flatMap((r) => [r.clientId, r.createdBy]),
  )
  const busy = new Set(
    (
      await deps.db
        .select({ threadId: aiRuns.threadId })
        .from(aiRuns)
        .where(
          and(
            inArray(
              aiRuns.threadId,
              rows.map((r) => r.id),
            ),
            inArray(aiRuns.status, ["queued", "running"]),
          ),
        )
    ).map((r) => r.threadId),
  )
  return rows.map((t) => {
    const d = drafts.find((x) => x.threadId === t.id)
    const client = t.clientId ? names.get(t.clientId) : null
    return {
      id: t.id,
      kind: t.kind,
      client: t.clientId
        ? { id: t.clientId, name: client?.name ?? "Cuenta eliminada", image: client?.image ?? null }
        : null,
      title: t.title,
      status: t.status,
      request: t.request,
      draft: d
        ? {
            id: d.id,
            kind: d.kind,
            currentVersion: d.currentVersion,
            approvedVersion: d.approvedVersion,
            base: (d.base as PlanRef | null) ?? null,
          }
        : null,
      proposalId: t.proposalId,
      createdBy: { id: t.createdBy, name: names.get(t.createdBy)?.name ?? "Cuenta eliminada" },
      createdAt: isoInZone(t.createdAt, tz),
      lastActivityAt: isoInZone(t.lastActivityAt, tz),
      provider: t.provider,
      working: busy.has(t.id),
    }
  })
}

export async function messagesOut(deps: Deps, tz: string, rows: MessageRow[]): Promise<AiMessage[]> {
  const names = await people(
    deps,
    rows.map((m) => m.authorId),
  )
  return rows.map((m) => ({
    id: m.id,
    threadId: m.threadId,
    author:
      m.authorKind === "person"
        ? {
            kind: "person" as const,
            id: m.authorId ?? "",
            name: (m.authorId && names.get(m.authorId)?.name) || "Cuenta eliminada",
          }
        : { kind: m.authorKind },
    body: m.body,
    writtenBy: m.writtenBy,
    parts: m.parts as AiPart[],
    runId: m.runId,
    status: m.status,
    createdAt: isoInZone(m.createdAt, tz),
  }))
}

export async function versionsOut(deps: Deps, tz: string, kind: AiKind, rows: VersionRow[]): Promise<DraftVersion[]> {
  const names = await people(deps, [
    ...rows.map((v) => v.createdById),
    ...rows.flatMap((v) => v.overrides.map((o) => o.byId)),
  ])
  return rows.map((v) => ({
    id: v.id,
    draftId: v.draftId,
    number: v.number,
    kind,
    content: v.content as DraftContent,
    why: v.why,
    cause: v.cause,
    changes: v.changes as RowChange[],
    warnings: v.warnings as SafetyWarning[],
    overrides: v.overrides.map((o) => ({
      code: o.code,
      rowId: o.rowId,
      reason: o.reason,
      by: { id: o.byId, name: names.get(o.byId)?.name ?? "Cuenta eliminada" },
    })),
    createdBy: v.createdById
      ? { kind: "person" as const, id: v.createdById, name: names.get(v.createdById)?.name ?? "Cuenta eliminada" }
      : { kind: "ai" as const },
    messageId: v.messageId,
    createdAt: isoInZone(v.createdAt, tz),
  }))
}

export async function currentVersion(deps: Deps, draft: DraftRow): Promise<VersionRow | null> {
  if (!draft.currentVersion) return null
  const [row] = await deps.db
    .select()
    .from(aiDraftVersions)
    .where(and(eq(aiDraftVersions.draftId, draft.id), eq(aiDraftVersions.number, draft.currentVersion)))
  return row ?? null
}

// ─── Versiones ──────────────────────────────────────────────────────────────────────────────────

export type NewVersion = {
  content: DraftContent
  cause: VersionRow["cause"]
  changes: RowChange[]
  warnings: SafetyWarning[]
  overrides?: VersionRow["overrides"]
  choices?: unknown
  facts?: Record<string, unknown> | null
  why?: string | null
  createdById: string | null
  messageId?: string | null
}

/**
 * Agrega la versión `expected + 1`. El número se toma con un UPDATE condicional: si otra edición llegó antes,
 * 409 `VERSION_CHANGED` con la versión actual. Sin huecos.
 */
export async function addVersion(deps: Deps, draftId: string, expected: number, v: NewVersion): Promise<VersionRow> {
  return deps.db.transaction(async (tx) => {
    const [bumped] = await tx
      .update(aiDrafts)
      .set({ currentVersion: expected + 1 })
      .where(and(eq(aiDrafts.id, draftId), eq(aiDrafts.currentVersion, expected)))
      .returning({ n: aiDrafts.currentVersion })
    if (!bumped) {
      const [d] = await tx.select({ n: aiDrafts.currentVersion }).from(aiDrafts).where(eq(aiDrafts.id, draftId))
      throw versionChanged(d?.n ?? 0)
    }
    const [row] = await tx
      .insert(aiDraftVersions)
      .values({
        draftId,
        number: expected + 1,
        content: v.content,
        cause: v.cause,
        changes: v.changes,
        warnings: v.warnings,
        overrides: v.overrides ?? [],
        choices: v.choices ?? null,
        facts: v.facts ?? null,
        why: v.why ?? null,
        createdById: v.createdById,
        messageId: v.messageId ?? null,
      })
      .returning()
    return row as VersionRow
  })
}

export const versionChanged = (current: number) =>
  new HttpError("conflict", "El borrador cambió: mira la versión nueva.", { reason: "VERSION_CHANGED", current })

/** `If-Match: <número>` obligatorio en las ediciones de fila. */
export function ifMatch(header: string | undefined, current: number): number {
  const n = Number((header ?? "").replace(/"/g, "").trim())
  if (!header || !Number.isInteger(n)) throw new HttpError("invalid", "Falta la cabecera If-Match con la versión.")
  if (n !== current) throw versionChanged(current)
  return n
}

// ─── Diferencias por fila ───────────────────────────────────────────────────────────────────────

const WEEKDAY = ["", "lunes", "martes", "miércoles", "jueves", "viernes", "sábado", "domingo"]
const ROW_FIELDS = ["sets", "repsMin", "repsMax", "durationS", "restS", "targetWeightKg", "notes"] as const

type Located<T> = { row: T; where: string }

function routineRows(d: RoutineDraft) {
  const out = new Map<string, Located<RoutineRow>>()
  for (const day of d.days)
    for (const row of day.rows)
      out.set(row.rowId, { row, where: `${day.name}${day.weekday ? ` · ${WEEKDAY[day.weekday]}` : ""}` })
  return out
}
function dietRows(d: DietDraft) {
  const out = new Map<string, Located<DietItem>>()
  for (const meal of d.meals) for (const row of meal.items) out.set(row.rowId, { row, where: meal.name })
  return out
}

export function diffDrafts(kind: AiKind, before: DraftContent | null, after: DraftContent): RowChange[] {
  if (!before) return []
  const a = kind === "routine" ? routineRows(before as RoutineDraft) : dietRows(before as DietDraft)
  const b = kind === "routine" ? routineRows(after as RoutineDraft) : dietRows(after as DietDraft)
  const out: RowChange[] = []
  for (const [rowId, now] of b as Map<string, Located<RoutineRow | DietItem>>) {
    const old = (a as Map<string, Located<RoutineRow | DietItem>>).get(rowId)
    if (!old) {
      out.push({ rowId, op: "add", where: now.where, before: null, after: now.row, fields: [] })
      continue
    }
    if (kind === "routine") {
      const o = old.row as RoutineRow
      const n = now.row as RoutineRow
      if (o.exerciseId !== n.exerciseId)
        out.push({ rowId, op: "replace", where: now.where, before: o, after: n, fields: [] })
      else {
        const fields = ROW_FIELDS.filter((f) => o[f] !== n[f])
        if (fields.length) out.push({ rowId, op: "update", where: now.where, before: o, after: n, fields: [...fields] })
      }
    } else {
      const o = old.row as DietItem
      const n = now.row as DietItem
      if (o.foodId !== n.foodId) out.push({ rowId, op: "replace", where: now.where, before: o, after: n, fields: [] })
      else if (o.portion.label !== n.portion.label || o.portion.count !== n.portion.count)
        out.push({ rowId, op: "update", where: now.where, before: o, after: n, fields: ["portion"] })
    }
  }
  for (const [rowId, old] of a as Map<string, Located<RoutineRow | DietItem>>)
    if (!(b as Map<string, unknown>).has(rowId))
      out.push({ rowId, op: "remove", where: old.where, before: old.row, after: null, fields: [] })
  return out
}

// ─── Contexto de un hilo y seguridad ────────────────────────────────────────────────────────────

export type ThreadWorld = {
  subject: Subject | null
  routineCtx: RoutineContext
  dietCtx: DietContext | null
  exercises: Map<string, CatalogExercise>
  foods: Map<string, CatalogFood>
  exerciseList: CatalogExercise[]
  foodList: CatalogFood[]
}

/**
 * Una plantilla de dieta (sin cliente): la meta de kcal elegida y lo que diga el pedido (bajar o subir, vegetariana,
 * sin lactosa…). Sin cuerpo: los macros son de referencia y lo personal se aplica al usarla con alguien.
 */
function templateDietCtx(request: string | null, kcal: number): DietContext {
  const t = (request ?? "")
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .toLowerCase()
  const goal = /bajar|perder|definir|deficit|adelgaz/.test(t)
    ? "bajar_grasa"
    : /ganar|subir de peso|masa muscular|volumen|hipertrofia/.test(t)
      ? "ganar_musculo"
      : null
  const avoid = (
    [
      ["lactosa", /sin lactosa|sin lacteos|sin leche/],
      ["gluten", /sin gluten|celiac/],
      ["mani", /sin mani/],
      ["frutos_secos", /sin frutos secos/],
      ["mariscos", /sin mariscos/],
      ["pescado", /sin pescado/],
      ["huevo", /sin huevo/],
      ["soya", /sin soya/],
    ] as const
  )
    .filter(([, re]) => re.test(t))
    .map(([a]) => a)
  return {
    actor: "profesional",
    body: null,
    referenceKcal: kcal,
    goal,
    activity: null,
    trainingDays: 3,
    avoidAllergens: [...avoid],
    diet: /vegan/.test(t) ? "vegana" : /vegetarian/.test(t) ? "vegetariana" : null,
    dislikes: [],
    request,
  }
}

/** Contexto prudente para una plantilla (sin cliente): sin lesiones, gym, 3 días de 45 min. */
function templateRoutineCtx(request: string | null): RoutineContext {
  return {
    actor: "profesional",
    goal: null,
    level: "principiante",
    daysPerWeek: 3,
    sessionMinutes: 45,
    equipment: { places: ["gym"], items: [] },
    injuredJoints: [],
    parq: null,
    pregnant: false,
    bmi: null,
    newToTraining: false,
    likes: [],
    dislikes: [],
    weekdays: [],
    request,
    recentBestKg: {},
  }
}

export async function threadWorld(
  deps: Deps,
  ctx: OrgCtx,
  thread: ThreadRow,
  request: string | null,
): Promise<ThreadWorld> {
  const kind = draftKindOf(thread.kind)
  const kcal = !thread.clientId && kind === "diet" ? await templateKcal(deps, thread.id, request) : null
  return planWorld(deps, ctx.org, kind, thread.clientId, request, "profesional", kcal)
}

/**
 * La meta de una plantilla de dieta (D12): la del borrador si ya hay uno (el chat puede moverla), si no la que se
 * eligió al preguntar, si no un número escrito («plantilla de 1800 kcal»). Fuera de rango no vale: se pregunta.
 */
export async function templateKcal(deps: Deps, threadId: string, request: string | null): Promise<number | null> {
  const [draft] = await deps.db.select().from(aiDrafts).where(eq(aiDrafts.threadId, threadId))
  if (draft && draft.currentVersion > 0) {
    const [v] = await deps.db
      .select({ content: aiDraftVersions.content })
      .from(aiDraftVersions)
      .where(and(eq(aiDraftVersions.draftId, draft.id), eq(aiDraftVersions.number, draft.currentVersion)))
    const kcal = (v?.content as { targets?: { kcal?: number } } | undefined)?.targets?.kcal
    if (kcal) return kcal
  }
  const msgs = await deps.db
    .select({ authorKind: aiMessages.authorKind, body: aiMessages.body, parts: aiMessages.parts })
    .from(aiMessages)
    .where(eq(aiMessages.threadId, threadId))
    .orderBy(desc(aiMessages.createdAt))
  for (const m of msgs)
    for (const p of (m.parts ?? []) as AiPart[])
      if (p.type === "question" && p.field === TEMPLATE_KCAL_FIELD && p.answered) {
        const n = kcalIn((p as { value?: unknown }).value)
        if (n) return n
      }
  for (const text of [...msgs.filter((m) => m.authorKind === "person").map((m) => m.body), request]) {
    const n = kcalIn(text)
    if (n) return n
  }
  return null
}

/** El campo de la pregunta «¿para unas cuántas kcal?» de una plantilla de dieta. */
export const TEMPLATE_KCAL_FIELD = "templateKcal"

/** Un número de kcal dentro del rango de las plantillas: 1800, "1800", "1 800 kcal", "unas 2.000 calorías". */
export function kcalIn(v: unknown): number | null {
  const ok = (n: number) => (n >= TEMPLATE_KCAL_MIN && n <= TEMPLATE_KCAL_MAX ? Math.round(n) : null)
  if (typeof v === "number") return Number.isFinite(v) ? ok(v) : null
  if (typeof v !== "string") return null
  const text = v.replace(/(\d)[\s.](\d{3})\b/g, "$1$2")
  // Con unidad primero («1800 kcal»); un número suelto solo si es lo único («1800»).
  const unit = text.match(/(\d{3,4})\s*(?:k?cal|calor)/i)
  if (unit) return ok(Number(unit[1]))
  const bare = text.trim().match(/^(\d{3,4})$/)
  return bare ? ok(Number(bare[1])) : null
}

/** Lo que el motor necesita para editar y validar un plan de este cliente (también fuera de un hilo). */
export async function planWorld(
  deps: Deps,
  org: OrgCtx["org"],
  kind: AiKind,
  clientId: string | null,
  request: string | null,
  actor: Actor = "profesional",
  /** Una plantilla de dieta (sin cliente): su meta de kcal; sin ella, no hay contexto de dieta y se pregunta. */
  referenceKcal: number | null = null,
): Promise<ThreadWorld> {
  const ctx = { org }
  // Ningún nombre de cliente del espacio llega al modelo (el pedido puede nombrar a otros: «para Sofía y
  // Diego», «como la de Rosa»). Los ajenos, solo escritos como nombre (con mayúscula), para no borrar
  // «dolores de espalda» si hay una Dolores. El del propio cliente ya lo quita su contexto, como siempre.
  if (request) {
    const people = await deps.db
      .select({ name: user.name })
      .from(clients)
      .innerJoin(user, eq(user.id, clients.userId))
      .where(eq(clients.orgId, org.id))
    request =
      stripNames(
        request,
        people.map((p) => p.name),
        { asNames: true },
      ) || null
  }
  const subject = clientId ? await loadSubject(deps, org, clientId) : null
  const now = deps.now()
  const today = now.toISOString().slice(0, 10)
  const routineCtx = subject
    ? await routineContextOf(deps, ctx.org.id, subject, actor, request, now)
    : templateRoutineCtx(request)
  const dietCtx = subject
    ? dietContextOf(subject, actor, request, today)
    : kind === "diet" && referenceKcal
      ? templateDietCtx(request, referenceKcal)
      : null
  const exerciseList = kind === "routine" ? await loadExerciseCatalog(deps, ctx.org.id) : []
  const foodList = kind === "diet" ? await loadFoodCatalog(deps, ctx.org.id) : []
  return {
    subject,
    routineCtx,
    dietCtx,
    exercises: new Map(exerciseList.map((e) => [e.id, e])),
    foods: new Map(foodList.map((f) => [f.id, f])),
    exerciseList,
    foodList,
  }
}

/** El plan base de un ajuste (D19): la versión 1 del borrador. Null si el hilo no es un ajuste. */
export async function adjustBase(deps: Deps, thread: Pick<ThreadRow, "kind">, draftId: string) {
  if (thread.kind !== "adjust_routine" && thread.kind !== "adjust_diet") return null
  const [v1] = await deps.db
    .select({ content: aiDraftVersions.content })
    .from(aiDraftVersions)
    .where(and(eq(aiDraftVersions.draftId, draftId), eq(aiDraftVersions.number, 1)))
  return (v1?.content as DraftContent | undefined) ?? null
}

/** Avisos del borrador; en un ajuste, solo los que trae el cambio (ver `onlyNewWarnings`). */
export function evaluateChange(
  kind: AiKind,
  content: DraftContent,
  w: ThreadWorld,
  base: DraftContent | null,
): SafetyWarning[] {
  const all = evaluate(kind, content, w)
  return base ? onlyNewWarnings(all, evaluate(kind, base, w)) : all
}

export function evaluate(kind: AiKind, content: DraftContent, w: ThreadWorld): SafetyWarning[] {
  if (kind === "routine") return evaluateRoutine(content as RoutineDraft, w.routineCtx, w.exercises)
  if (!w.dietCtx) return []
  return evaluateDiet(content as DietDraft, w.dietCtx, w.foods)
}

// ─── Mensajes ───────────────────────────────────────────────────────────────────────────────────

export async function addMessage(
  deps: Deps,
  threadId: string,
  m: Pick<MessageRow, "authorKind" | "body"> &
    Partial<Pick<MessageRow, "authorId" | "writtenBy" | "parts" | "runId" | "status">>,
): Promise<MessageRow> {
  const [row] = await deps.db
    .insert(aiMessages)
    .values({
      threadId,
      authorKind: m.authorKind,
      authorId: m.authorId ?? null,
      body: m.body,
      writtenBy: m.writtenBy ?? null,
      parts: m.parts ?? [],
      runId: m.runId ?? null,
      status: m.status ?? "done",
    })
    .returning()
  await deps.db.update(aiThreads).set({ lastActivityAt: deps.now() }).where(eq(aiThreads.id, threadId))
  return row as MessageRow
}

/** El cliente aún está en el espacio (para asignar). */
export async function clientInOrg(deps: Deps, orgId: string, clientId: string) {
  const [row] = await deps.db
    .select({ userId: clients.userId })
    .from(clients)
    .where(and(eq(clients.orgId, orgId), eq(clients.userId, clientId)))
  if (!row) throw conflict("Esa persona ya no es cliente de este espacio.")
}
