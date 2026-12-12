/**
 * Hilos de trabajo con la IA (docs/API-IA.md §4): crear, leer, conversar, corridas y SSE.
 * Borradores (filas, versiones, advertencias) en `ai-drafts.ts`; aprobar en `ai-approve.ts`.
 */
import {
  aiDrafts,
  aiDraftVersions,
  aiMessages,
  aiRuns,
  aiThreads,
  clients,
  memberships,
  orgs,
  startOfDayInZone,
  todayInZone,
  user,
} from "@easygym/db"
import { TEMPLATE_KCAL_MAX, TEMPLATE_KCAL_MIN } from "@easygym/shared/ai/clinical"
import type { AiPart } from "@easygym/shared/api-ia-types"
import { and, count, desc, eq, gt, inArray, lt, or } from "drizzle-orm"
import { Hono } from "hono"
import { z } from "zod"
import { trackDecider } from "../ai/decider"
import type { Deps } from "../deps"
import { visibleClientsWhere } from "../lib/access"
import { type AppEnv, isManager, type OrgCtx, requireAuth } from "../lib/context"
import { body, HttpError, invalid, query } from "../lib/http"
import { decodeCursor, encodeCursor, setNextCursor, timeCursor, zLimit } from "../lib/page"
import { limited } from "../lib/rate-limit"
import { threadSse } from "../lib/thread-sse"
import { applyProfileAnswer } from "../services/ai-answers"
import { chatJob } from "../services/ai-chat"
import { aiContext, loadSubject, stripNames } from "../services/ai-context"
import { generateJob, startRun, usageRecorder } from "../services/ai-generate"
import { requireDietTemplate, requireRoutineTemplate } from "../services/ai-template"
import {
  activeRun,
  addMessage,
  currentVersion,
  draftKindOf,
  kcalIn,
  loadThread,
  messagesOut,
  people,
  requireAiOrg,
  requireAiStaff,
  requireKindAccess,
  requireNoRun,
  requireOpen,
  TEMPLATE_KCAL_FIELD,
  threadsOut,
  versionsOut,
} from "../services/ai-threads"
import { activePlanId, planDraftOf } from "../services/plan-draft"

const KIND_TITLE = {
  routine: "Rutina",
  diet: "Dieta",
  adjust_routine: "Ajuste de rutina",
  adjust_diet: "Ajuste de dieta",
}

/** §16.2: generaciones por profesional por día. */
export async function requireGenerationQuota(deps: Deps, ctx: OrgCtx, needed = 1) {
  const limit = Number(process.env.AI_DAILY_GENERATIONS ?? 40) || 40
  const since = startOfDayInZone(todayInZone(ctx.org.timezone, deps.now()), ctx.org.timezone)
  const [row] = await deps.db
    .select({ n: count() })
    .from(aiRuns)
    .where(and(eq(aiRuns.createdById, ctx.user.id), eq(aiRuns.purpose, "generate"), gt(aiRuns.createdAt, since)))
  if ((row?.n ?? 0) + needed > limit) {
    const err = new HttpError(
      "limit_reached",
      "Llegaste al tope de generaciones de hoy. Puedes seguir editando a mano.",
    )
    ;(err as HttpError & { retryAfter?: number }).retryAfter = 3600
    throw err
  }
}

export function aiRoutes(deps: Deps) {
  const r = new Hono<AppEnv>()
  const auth = requireAuth(deps)
  const aiBurst = limited<AppEnv>(
    [deps.authLimits.aiUser, (c) => c.get("user").id],
    [deps.authLimits.aiUserHour, (c) => c.get("user").id],
  )
  const org = requireAiOrg(deps)
  const provider = () => (deps.decider.provider === "jev" ? ("ia" as const) : ("simulado" as const))

  // ─── Contexto (§3.4) ──────────────────────────────────────────────────────────────────────────
  r.get("/ai/context", auth, aiBurst, org, async (c) => {
    const ctx = c.get("ctx")
    const q = query(c, z.object({ clientId: z.string().min(1), kind: z.enum(["routine", "diet"]) }))
    await requireKindAccess(deps, ctx, q.kind, q.clientId)
    const subject = await loadSubject(deps, ctx.org, q.clientId)
    return c.json(aiContext(subject, q.kind, todayInZone(ctx.org.timezone, deps.now())))
  })

  type CreateInput = {
    kind: "routine" | "diet" | "adjust_routine" | "adjust_diet"
    clientId: string | null
    request?: string
    facts?: { field: string; value: unknown; saveToProfile: boolean }[]
    fromTemplateId?: string
    start: boolean
  }

  async function adjustBase(orgId: string, clientId: string, kind: "routine" | "diet") {
    const id = await activePlanId(deps.db, orgId, clientId, kind)
    const found = id ? await planDraftOf(deps.db, orgId, { kind, id }) : null
    if (!found)
      throw invalid(
        kind === "routine"
          ? "No tiene una rutina vigente que ajustar. Crea una nueva."
          : "No tiene una dieta por alimentos que ajustar. Crea una nueva.",
        // La app ofrece armar uno nuevo en vez de mostrar el error.
        { reason: "NO_PLAN" },
      )
    return found
  }

  async function lastMessageId(threadId: string) {
    const [m] = await deps.db
      .select({ id: aiMessages.id })
      .from(aiMessages)
      .where(eq(aiMessages.threadId, threadId))
      .orderBy(desc(aiMessages.createdAt))
      .limit(1)
    return m?.id ?? null
  }

  async function createThread(ctx: OrgCtx, input: CreateInput) {
    const kind = draftKindOf(input.kind)
    const adjusting = input.kind === "adjust_routine" || input.kind === "adjust_diet"
    if (adjusting && (!input.clientId || input.fromTemplateId))
      throw invalid("Un ajuste es sobre el plan vigente de un cliente.")
    if (input.fromTemplateId) {
      if (!input.clientId) throw invalid("Para partir de una plantilla elige un cliente.")
      if (kind === "routine") await requireRoutineTemplate(deps, ctx.org.id, input.fromTemplateId)
      else await requireDietTemplate(deps, ctx.org.id, input.fromTemplateId)
    }
    // Una dieta sin cliente es una plantilla (D12): la meta de kcal se pregunta si el pedido no la dice.
    await requireKindAccess(deps, ctx, kind, input.clientId)
    const subject = input.clientId ? await loadSubject(deps, ctx.org, input.clientId) : null
    // Ajuste en el sitio (D19): el borrador parte del plan vigente y guarda su versión como base.
    const base = adjusting && input.clientId ? await adjustBase(ctx.org.id, input.clientId, kind) : null
    for (const f of input.facts ?? [])
      if (f.saveToProfile && subject && f.field !== "context")
        await applyProfileAnswer(deps, subject.clientId, f.field, f.value, ctx.user.id)
    const title = subject
      ? `${KIND_TITLE[input.kind]} para ${subject.firstName}`
      : `Plantilla de ${KIND_TITLE[input.kind].toLowerCase()}`
    const thread = await deps.db.transaction(async (tx) => {
      const [row] = await tx
        .insert(aiThreads)
        .values({
          orgId: ctx.org.id,
          kind: input.kind,
          clientId: input.clientId,
          title,
          request: input.request || null,
          templateId: input.fromTemplateId ?? null,
          provider: provider(),
          createdBy: ctx.user.id,
          lastActivityAt: deps.now(),
        })
        .returning()
      const created = row as typeof aiThreads.$inferSelect
      const [d] = await tx
        .insert(aiDrafts)
        .values({ threadId: created.id, kind, base: base?.ref ?? null, currentVersion: base ? 1 : 0 })
        .returning()
      if (base && d)
        await tx.insert(aiDraftVersions).values({
          draftId: d.id,
          number: 1,
          content: base.draft,
          cause: "restore",
          changes: [],
          warnings: [],
          overrides: [],
          why: "El plan como está hoy.",
          createdById: ctx.user.id,
        })
      return created
    })
    if (input.request)
      await addMessage(deps, thread.id, { authorKind: "person", authorId: ctx.user.id, body: input.request })
    // Un ajuste sin pedido espera instrucciones; con pedido, lo aplica el chat sobre el plan vigente.
    const runId = adjusting
      ? input.request
        ? await startRun(
            deps,
            thread.id,
            "chat",
            { messageId: (await lastMessageId(thread.id)) ?? "" },
            ctx.user.id,
            chatJob(deps, ctx, thread.id, (await lastMessageId(thread.id)) ?? "", input.request),
          )
        : null
      : input.start
        ? await startRun(
            deps,
            thread.id,
            "generate",
            { cause: "generate" },
            ctx.user.id,
            generateJob(deps, ctx, thread.id, {
              cause: "generate",
              scope: "all",
              request: input.request ?? null,
              userId: ctx.user.id,
            }),
          )
        : null
    return { thread, runId }
  }

  // ─── Pedido libre (§4.3, dirección B) ─────────────────────────────────────────────────────────
  /**
   * «Para quién» lo resuelve el código con los nombres de los clientes visibles; los nombres NO van a Jev (se
   * quitan del texto). Qué y el contexto: `choice` de Jev. Los días: regla sobre el texto («3 días», «tres días»).
   */
  r.post("/ai/requests/parse", auth, aiBurst, org, async (c) => {
    const ctx = c.get("ctx")
    const { text } = await body(c, z.object({ text: z.string().trim().min(1).max(2000) }))
    const people = await deps.db
      .select({ id: clients.userId, name: user.name, image: user.image })
      .from(clients)
      .innerJoin(user, eq(user.id, clients.userId))
      .where(visibleClientsWhere(ctx))
    const fold = (x: string) =>
      x
        .normalize("NFD")
        .replace(/[\u0300-\u036f]/g, "")
        .toLowerCase()
    const tokens = new Set(fold(text).split(/[^a-z0-9ñ]+/))
    const matches = people
      .map((p) => {
        const parts = fold(p.name)
          .split(/\s+/)
          .filter((w) => w.length >= 3)
        const hits = parts.filter((w) => tokens.has(w)).length
        return { ...p, confidence: parts.length ? Math.round((hits / parts.length) * 100) / 100 : 0 }
      })
      .filter((p) => p.confidence > 0)
      .sort((a, b) => b.confidence - a.confidence || a.name.localeCompare(b.name))
      .slice(0, 5)
    const request = stripNames(text, [...people.map((p) => p.name), ctx.user.name])
    const decider = trackDecider(deps.decider, usageRecorder(deps), { orgId: ctx.org.id, userId: ctx.user.id })
    const out = await decider.ask({
      purpose: "request_parse",
      state: { request },
      questions: {
        kind: {
          type: "choice",
          instructions: "¿Qué pide el profesional?",
          options: {
            routine: "una rutina de entrenamiento nueva (ejercicios, gym, entrenar)",
            diet: "una dieta nueva (alimentación, comidas, nutrición, bajar de peso comiendo)",
            adjust_routine: "ajustar la rutina que ya tiene",
            adjust_diet: "ajustar la dieta que ya tiene",
          },
        },
        activity: {
          type: "choice",
          instructions: "¿Dice algo de su actividad diaria?",
          options: {
            none: "no lo dice",
            de_pie: "pasa de pie todo el día, trabaja parado",
            sedentaria: "sentado, oficina, escritorio",
            activa: "trabajo activo, camina mucho",
          },
        },
        place: {
          type: "choice",
          instructions: "¿Dónde entrena?",
          options: { none: "no lo dice", gym: "en el gym", casa: "en casa, sin gym" },
        },
        likes: {
          type: "choice",
          instructions: "¿Qué prefiere para entrenar?",
          options: { none: "no lo dice", maquinas: "máquinas", peso_libre: "pesas libres, barra, mancuernas" },
        },
        joint: {
          type: "choice",
          instructions: "¿Menciona alguna articulación que cuidar?",
          options: {
            ninguna: "no menciona ninguna",
            rodilla: "rodilla, rodillas",
            espalda_baja: "espalda baja, lumbar",
            hombro: "hombro, hombros",
            codo: "codo",
            muneca: "muñeca",
            cadera: "cadera",
            tobillo: "tobillo",
            cuello: "cuello",
          },
        },
      },
    })
    const a = out.answers
    const p = (x: { choice: string; probabilities: Record<string, number> }) => x.probabilities[x.choice] ?? 0
    const facts: { field: string; label: string; value: unknown; confidence: number; saveToProfile: boolean }[] = []
    const WORD_DAYS: Record<string, number> = { un: 1, uno: 1, dos: 2, tres: 3, cuatro: 4, cinco: 5, seis: 6, siete: 7 }
    const days = fold(text).match(/\b([1-7]|un|uno|dos|tres|cuatro|cinco|seis|siete)\s*(?:dias|veces)\b/)
    if (days) {
      const n = Number(days[1]) || (WORD_DAYS[days[1] as string] as number)
      facts.push({ field: "daysPerWeek", label: `${n} días por semana`, value: n, confidence: 1, saveToProfile: true })
    }
    const ACT = { de_pie: "De pie todo el día", sedentaria: "Sedentaria", activa: "Activa" } as Record<string, string>
    if (a.activity.choice !== "none" && p(a.activity) >= 0.5)
      facts.push({
        field: "activity",
        label: ACT[a.activity.choice] as string,
        value: a.activity.choice,
        confidence: p(a.activity),
        saveToProfile: true,
      })
    if (a.place.choice !== "none" && p(a.place) >= 0.5)
      facts.push({
        field: "equipment",
        label: a.place.choice === "gym" ? "Entrena en gym" : "Entrena en casa",
        value: { places: [a.place.choice], items: [] },
        confidence: p(a.place),
        saveToProfile: true,
      })
    if (a.likes.choice !== "none" && p(a.likes) >= 0.5)
      facts.push({
        field: "trainingLikes",
        label: a.likes.choice === "maquinas" ? "Prefiere máquinas" : "Prefiere peso libre",
        value: [a.likes.choice === "maquinas" ? "máquinas" : "peso libre"],
        confidence: p(a.likes),
        saveToProfile: true,
      })
    if (a.joint.choice !== "ninguna" && p(a.joint) >= 0.5)
      facts.push({
        field: "injuries",
        label: `Cuidar ${a.joint.choice.replace("_", " ")}`,
        value: [a.joint.choice],
        confidence: p(a.joint),
        saveToProfile: false,
      })
    const kind = a.kind.choice as "routine" | "diet" | "adjust_routine" | "adjust_diet"
    const top = matches[0]
    const willUse =
      top && (matches.length === 1 || top.confidence > (matches[1]?.confidence ?? 0))
        ? aiContext(
            await loadSubject(deps, ctx.org, top.id),
            draftKindOf(kind),
            todayInZone(ctx.org.timezone, deps.now()),
          ).uses
        : []
    return c.json({
      clients: matches.map(({ id, name, image, confidence }) => ({ id, name, image, confidence })),
      template: /\bplantilla\b/.test(fold(text)),
      kind,
      kindConfidence: p(a.kind),
      facts,
      willUse,
    })
  })

  /** «Varios clientes» (D12): un hilo por cliente; se generan en la cola. */
  r.post("/ai/threads/batch", auth, org, async (c) => {
    const ctx = c.get("ctx")
    const input = await body(
      c,
      z.object({
        kind: z.enum(["routine", "diet"]),
        clientIds: z.array(z.string().min(1)).min(1).max(20),
        request: z.string().trim().max(2000).optional(),
      }),
    )
    const ids = [...new Set(input.clientIds)]
    // Quien no atiende a alguno: 404 (para él no existe). Si es de otra persona del equipo (la dieta de quien
    // tiene nutricionista), se dice de quiénes, para armarles a los demás.
    const notYours: string[] = []
    for (const id of ids) {
      try {
        await requireKindAccess(deps, ctx, input.kind, id)
      } catch (e) {
        if (!(e instanceof HttpError) || e.code !== "forbidden") throw e
        notYours.push(id)
      }
    }
    if (notYours.length) {
      const names = await people(deps, notYours)
      throw new HttpError(
        "forbidden",
        input.kind === "diet"
          ? "Las dietas son del equipo de nutrición."
          : "Las rutinas son del equipo de entrenamiento.",
        {
          reason: "NOT_YOURS",
          clients: notYours.map((id) => ({ id, name: names.get(id)?.name ?? "Cuenta eliminada" })),
        },
      )
    }
    await requireGenerationQuota(deps, ctx, ids.length)
    const created: (typeof aiThreads.$inferSelect)[] = []
    for (const clientId of ids)
      created.push(
        (await createThread(ctx, { kind: input.kind, clientId, request: input.request, start: true })).thread,
      )
    return c.json(await threadsOut(deps, ctx.org.timezone, created), 201)
  })

  // ─── Crear y leer ─────────────────────────────────────────────────────────────────────────────
  r.post("/ai/threads", auth, org, async (c) => {
    const ctx = c.get("ctx")
    const input = await body(
      c,
      z.object({
        kind: z.enum(["routine", "diet", "adjust_routine", "adjust_diet"]),
        clientId: z.string().min(1).nullable(),
        request: z.string().trim().max(2000).optional(),
        facts: z
          .array(
            z.object({
              field: z.string(),
              label: z.string(),
              value: z.unknown(),
              confidence: z.number(),
              saveToProfile: z.boolean(),
            }),
          )
          .max(20)
          .optional(),
        fromTemplateId: z.string().optional(),
        start: z.boolean().default(true),
      }),
    )
    if (input.start) await requireGenerationQuota(deps, ctx)
    const { thread, runId } = await createThread(ctx, input)
    if (runId) c.header("X-Run-Id", runId)
    const [out] = await threadsOut(deps, ctx.org.timezone, [thread])
    return c.json(out, 201)
  })

  r.get("/ai/threads", auth, org, async (c) => {
    const ctx = c.get("ctx")
    requireAiStaff(ctx)
    const q = query(
      c,
      z.object({
        status: z.enum(["open", "waiting_client", "approved", "discarded"]).optional(),
        clientId: z.string().optional(),
        kind: z.enum(["routine", "diet", "adjust_routine", "adjust_diet", "coach"]).optional(),
        limit: zLimit(20, 50),
        cursor: z.string().optional(),
      }),
    )
    const cursor = decodeCursor(q.cursor, timeCursor)
    const conds = [eq(aiThreads.orgId, ctx.org.id)]
    if (q.status) conds.push(eq(aiThreads.status, q.status))
    else conds.push(inArray(aiThreads.status, ["open", "waiting_client", "approved"]))
    if (q.clientId) conds.push(eq(aiThreads.clientId, q.clientId))
    if (q.kind) conds.push(eq(aiThreads.kind, q.kind))
    if (cursor) {
      const t = new Date(cursor.t)
      conds.push(
        or(lt(aiThreads.lastActivityAt, t), and(eq(aiThreads.lastActivityAt, t), lt(aiThreads.id, cursor.id))) as never,
      )
    }
    // Sin `staffSeesAllClients`, cada profesional ve los hilos que creó o los de sus clientes asignados.
    const rows = await deps.db
      .select()
      .from(aiThreads)
      .where(and(...conds))
      .orderBy(desc(aiThreads.lastActivityAt), desc(aiThreads.id))
      .limit(200)
    const visible: typeof rows = []
    for (const t of rows) {
      if (visible.length > q.limit) break
      const ok =
        ctx.clientScope === "all" ||
        t.createdBy === ctx.user.id ||
        (t.clientId &&
          (await loadThread(deps, ctx, t.id, "read").then(
            () => true,
            () => false,
          )))
      if (ok) visible.push(t)
    }
    const page = visible.slice(0, q.limit)
    const last = page.at(-1)
    setNextCursor(
      c,
      visible.length > q.limit && last ? encodeCursor({ t: last.lastActivityAt.toISOString(), id: last.id }) : null,
    )
    return c.json(await threadsOut(deps, ctx.org.timezone, page))
  })

  r.get("/ai/threads/:id", auth, org, async (c) => {
    const ctx = c.get("ctx")
    const { thread, draft } = await loadThread(deps, ctx, c.req.param("id"), "read")
    const [out] = await threadsOut(deps, ctx.org.timezone, [thread])
    const msgs = await deps.db
      .select()
      .from(aiMessages)
      .where(eq(aiMessages.threadId, thread.id))
      .orderBy(desc(aiMessages.createdAt), desc(aiMessages.id))
      .limit(50)
    const v = draft ? await currentVersion(deps, draft) : null
    return c.json({
      ...out,
      messages: await messagesOut(deps, ctx.org.timezone, msgs.reverse()),
      version: v ? (await versionsOut(deps, ctx.org.timezone, draftKindOf(thread.kind), [v]))[0] : null,
    })
  })

  r.get("/ai/threads/:id/messages", auth, org, async (c) => {
    const ctx = c.get("ctx")
    const { thread } = await loadThread(deps, ctx, c.req.param("id"), "read")
    const q = query(c, z.object({ limit: zLimit(50, 100), cursor: z.string().optional() }))
    const cursor = decodeCursor(q.cursor, timeCursor)
    const conds = [eq(aiMessages.threadId, thread.id)]
    if (cursor) {
      const t = new Date(cursor.t)
      conds.push(
        or(lt(aiMessages.createdAt, t), and(eq(aiMessages.createdAt, t), lt(aiMessages.id, cursor.id))) as never,
      )
    }
    const rows = await deps.db
      .select()
      .from(aiMessages)
      .where(and(...conds))
      .orderBy(desc(aiMessages.createdAt), desc(aiMessages.id))
      .limit(q.limit + 1)
    const page = rows.slice(0, q.limit)
    const last = page.at(-1)
    setNextCursor(
      c,
      rows.length > q.limit && last ? encodeCursor({ t: last.createdAt.toISOString(), id: last.id }) : null,
    )
    return c.json(await messagesOut(deps, ctx.org.timezone, page.reverse()))
  })

  r.delete("/ai/threads/:id", auth, org, async (c) => {
    const ctx = c.get("ctx")
    const { thread } = await loadThread(deps, ctx, c.req.param("id"))
    if (thread.status === "approved")
      throw new HttpError("conflict", "Ya se aprobó: el plan es del cliente.", { reason: "APPROVED" })
    const run = await activeRun(deps, thread.id)
    if (run) await deps.aiRuns.cancel(run.id)
    await deps.db
      .update(aiThreads)
      .set({ status: "discarded", discardedAt: deps.now() })
      .where(eq(aiThreads.id, thread.id))
    return c.body(null, 204)
  })

  // ─── Conversar ────────────────────────────────────────────────────────────────────────────────
  r.post("/ai/threads/:id/messages", auth, org, async (c) => {
    const ctx = c.get("ctx")
    const { thread, draft } = await loadThread(deps, ctx, c.req.param("id"))
    requireOpen(thread)
    const input = await body(
      c,
      z.object({
        body: z.string().trim().max(2000),
        answer: z.object({ field: z.string().min(1), value: z.unknown() }).optional(),
      }),
    )
    if (!input.body && !input.answer) throw invalid("Escribe algo.")
    await requireNoRun(deps, thread.id)
    if (input.answer) {
      if (!thread.clientId) {
        // Una plantilla de dieta solo pregunta su meta de kcal; no hay ficha que completar.
        if (input.answer.field !== TEMPLATE_KCAL_FIELD) throw invalid("Una plantilla no tiene ficha que completar.")
        const kcal = kcalIn(input.answer.value) ?? kcalIn(`${input.answer.value} kcal`)
        if (!kcal) throw invalid(`Elige una meta entre ${TEMPLATE_KCAL_MIN} y ${TEMPLATE_KCAL_MAX} kcal.`)
        await markAnswered(thread.id, input.answer.field, kcal)
      } else {
        await applyProfileAnswer(deps, thread.clientId, input.answer.field, input.answer.value, ctx.user.id)
        await markAnswered(thread.id, input.answer.field)
      }
    }
    const msg = await addMessage(deps, thread.id, { authorKind: "person", authorId: ctx.user.id, body: input.body })
    const [out] = await messagesOut(deps, ctx.org.timezone, [msg])
    deps.aiRuns.publish(thread.id, "message", out)
    const hasVersion = !!draft && draft.currentVersion > 0
    if (hasVersion && !input.answer) {
      const runId = await startRun(
        deps,
        thread.id,
        "chat",
        { messageId: msg.id },
        ctx.user.id,
        chatJob(deps, ctx, thread.id, msg.id, input.body),
      )
      return c.json({ message: out, runId }, 202)
    }
    // Sin borrador todavía (o respondió una pregunta): genera con lo que ya hay.
    await requireGenerationQuota(deps, ctx)
    const runId = await startRun(
      deps,
      thread.id,
      "generate",
      { cause: "generate" },
      ctx.user.id,
      generateJob(deps, ctx, thread.id, {
        cause: hasVersion ? "regenerate" : "generate",
        scope: "all",
        request: [thread.request, input.answer ? null : input.body].filter(Boolean).join(". ") || null,
        userId: ctx.user.id,
      }),
    )
    return c.json({ message: out, runId }, 202)
  })

  /** Marca la pregunta como respondida; con [value], lo guarda en ella (la meta de una plantilla, sin ficha). */
  async function markAnswered(threadId: string, field: string, value?: unknown) {
    const rows = await deps.db
      .select()
      .from(aiMessages)
      .where(and(eq(aiMessages.threadId, threadId), eq(aiMessages.authorKind, "ai")))
      .orderBy(desc(aiMessages.createdAt))
      .limit(5)
    for (const m of rows) {
      const parts = m.parts as AiPart[]
      if (!parts.some((p) => p.type === "question" && p.field === field && !p.answered)) continue
      const next = parts.map((p) =>
        p.type === "question" && p.field === field
          ? { ...p, answered: true, ...(value === undefined ? {} : { value }) }
          : p,
      )
      await deps.db.update(aiMessages).set({ parts: next }).where(eq(aiMessages.id, m.id))
    }
  }

  r.post("/ai/threads/:id/runs/:runId/cancel", auth, org, async (c) => {
    const ctx = c.get("ctx")
    const { thread } = await loadThread(deps, ctx, c.req.param("id"))
    const [run] = await deps.db
      .select()
      .from(aiRuns)
      .where(and(eq(aiRuns.id, c.req.param("runId")), eq(aiRuns.threadId, thread.id)))
    if (!run) throw new HttpError("not_found", "No encontramos esa corrida.")
    if (run.status === "queued" || run.status === "running") await deps.aiRuns.cancel(run.id)
    return c.json({ runId: run.id }, 202)
  })

  // ─── SSE (§4.6) ───────────────────────────────────────────────────────────────────────────────
  r.get("/ai/threads/:id/stream", auth, requireAiOrg(deps, { allowQuery: true }), async (c) => {
    const ctx = c.get("ctx")
    const { thread } = await loadThread(deps, ctx, c.req.param("id"), "read")
    const headers = c.req.raw.headers
    return threadSse(c, deps, {
      threadId: thread.id,
      // Los eventos ya se borraron (24 h): el estado actual.
      snapshot: async (send) => {
        const { thread: t, draft } = await loadThread(deps, ctx, thread.id, "read")
        await send("thread", (await threadsOut(deps, ctx.org.timezone, [t]))[0])
        const v = draft ? await currentVersion(deps, draft) : null
        if (v) await send("version", (await versionsOut(deps, ctx.org.timezone, draftKindOf(t.kind), [v]))[0])
        const [m] = await deps.db
          .select()
          .from(aiMessages)
          .where(eq(aiMessages.threadId, t.id))
          .orderBy(desc(aiMessages.createdAt))
          .limit(1)
        if (m) await send("message", (await messagesOut(deps, ctx.org.timezone, [m]))[0])
      },
      allowed: () => stillAllowed(headers, ctx, thread.id),
    })
  })

  const stillAllowed = async (headers: Headers, ctx: OrgCtx, threadId: string) => {
    const session = await deps.auth.api.getSession({ headers }).catch(() => null)
    if (!session || session.user.id !== ctx.user.id) return false
    const [m] = await deps.db
      .select({ role: memberships.role, org: orgs })
      .from(memberships)
      .innerJoin(orgs, eq(orgs.id, memberships.orgId))
      .where(and(eq(memberships.orgId, ctx.org.id), eq(memberships.userId, ctx.user.id)))
    if (!m) return false
    const fresh: OrgCtx = {
      user: ctx.user,
      org: m.org,
      role: m.role,
      clientScope: m.role === "client" ? "self" : isManager(m.role) || m.org.staffSeesAllClients ? "all" : "assigned",
    }
    return loadThread(deps, fresh, threadId, "read").then(
      () => true,
      () => false,
    )
  }

  return r
}
