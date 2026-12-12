/**
 * Corridas que generan o regeneran un borrador (docs/API-IA.md §4.4, §4.6, §5.2, §5.3).
 */
import { randomUUID } from "node:crypto"
import { aiDrafts, aiMessages, aiRuns, aiThreads, aiUsage } from "@easygym/db"
import { TEMPLATE_KCAL_CHOICES, TEMPLATE_KCAL_MAX, TEMPLATE_KCAL_MIN } from "@easygym/shared/ai/clinical"
import { type DietTemplateSwap, dietFromTemplate, generateDiet } from "@easygym/shared/ai/diet"
import { generateRoutine } from "@easygym/shared/ai/routine"
import type { AiPart, DietDraft, RoutineDraft, RunStep } from "@easygym/shared/api-ia-types"
import { and, eq } from "drizzle-orm"
import type { AuthorPurpose } from "../ai/author"
import { trackDecider, type UsageMeta, type UsageRecorder } from "../ai/decider"
import type { Deps } from "../deps"
import type { OrgCtx } from "../lib/context"
import { aiContext } from "./ai-context"
import type { RunHandle } from "./ai-runs"
import { findDietTemplate, findRoutineTemplate, routineFromTemplate } from "./ai-template"
import {
  addMessage,
  addVersion,
  currentVersion,
  type DraftContent,
  diffDrafts,
  draftKindOf,
  evaluate,
  messagesOut,
  TEMPLATE_KCAL_FIELD,
  threadsOut,
  threadWorld,
  versionsOut,
} from "./ai-threads"

export const newRowId = () => `r_${randomUUID().replace(/-/g, "").slice(0, 12)}`

export function usageRecorder(deps: Deps): UsageRecorder {
  return async (r) => {
    await deps.db.insert(aiUsage).values({
      orgId: r.meta.orgId,
      userId: r.meta.userId,
      threadId: r.meta.threadId ?? null,
      purpose: r.purpose,
      provider: r.provider,
      model: r.model,
      inputTokens: r.inputTokens,
      outputTokens: r.outputTokens,
    })
  }
}

/** Redacta con Luna (o plantilla), manda los trozos por SSE y deja el uso. */
export async function authorText(
  deps: Deps,
  run: RunHandle | null,
  meta: UsageMeta,
  purpose: AuthorPurpose,
  facts: Record<string, unknown>,
  maxWords: number,
  messageId: string | null,
) {
  const pending: Promise<void>[] = []
  const out = await deps.author.write({
    purpose,
    facts,
    maxWords,
    onDelta:
      run && messageId
        ? (delta) => void pending.push(run.emit("text", { runId: run.runId, messageId, delta }))
        : undefined,
  })
  await Promise.all(pending)
  if (deps.author.provider === "luna")
    await usageRecorder(deps)({
      purpose,
      provider: "luna",
      model: null,
      inputTokens: out.usage.inputTokens,
      outputTokens: out.usage.outputTokens,
      meta,
    })
  return out
}

/** Crea la corrida (`queued`) y la pone en la cola. Devuelve su id. */
export async function startRun(
  deps: Deps,
  threadId: string,
  purpose: string,
  input: Record<string, unknown>,
  createdById: string | null,
  job: (run: RunHandle) => Promise<void>,
): Promise<string> {
  const [run] = await deps.db
    .insert(aiRuns)
    .values({ threadId, purpose, input, createdById })
    .returning({ id: aiRuns.id })
  const runId = (run as { id: string }).id
  deps.aiRuns.enqueue({
    runId,
    threadId,
    purpose,
    job,
    onEnd: async (status) => {
      if (status === "done") return
      // Lo que quedó escribiéndose se marca como fallido o cancelado.
      const rows = await deps.db
        .update(aiMessages)
        .set({ status: status === "canceled" ? "canceled" : "failed" })
        .where(and(eq(aiMessages.runId, runId), eq(aiMessages.status, "streaming")))
        .returning()
      for (const m of rows) deps.aiRuns.publish(threadId, "message", (await messagesOut(deps, "UTC", [m]))[0])
    },
  })
  return runId
}

/** Por qué un alimento de la plantilla no le sirve a este cliente. */
const DIET_SWAP_REASON: Record<DietTemplateSwap["reason"], string> = {
  alergeno: "está en sus alergias",
  dieta: "no va con su forma de comer",
  no_le_gusta: "no le gusta",
  sin_datos: "no tiene datos de seguridad",
  no_planner: "no se usa para armar dietas",
  no_esta: "ya no está en la tabla",
}

export type GenerateInput = {
  cause: "generate" | "regenerate"
  scope: "all" | { dayKey: string } | { mealRowId: string }
  request: string | null
  userId: string
}

/** La corrida de generar o regenerar. `ctx` es el de quien la pidió. */
export function generateJob(deps: Deps, ctx: OrgCtx, threadId: string, input: GenerateInput) {
  return async (run: RunHandle) => {
    const tz = ctx.org.timezone
    const [thread] = await deps.db.select().from(aiThreads).where(eq(aiThreads.id, threadId))
    const [draft] = await deps.db.select().from(aiDrafts).where(eq(aiDrafts.threadId, threadId))
    if (!thread || !draft) throw new Error("Hilo sin borrador")
    const kind = draftKindOf(thread.kind)
    const meta: UsageMeta = { orgId: ctx.org.id, userId: input.userId, threadId }
    const steps: RunStep[] = []
    const step = async (s: RunStep) => {
      steps.push(s)
      await run.emit("step", { runId: run.runId, ...s })
    }

    const world = await threadWorld(deps, ctx, thread, input.request ?? thread.request)
    const today = deps.now().toISOString().slice(0, 10)
    const context = world.subject ? aiContext(world.subject, kind, today) : { uses: [], missing: [] }
    const required = context.missing.filter((m) => m.required)
    if (kind === "diet" && !thread.clientId && !world.dietCtx) {
      // Una plantilla de dieta (D12) sin meta todavía: se pregunta para unas cuántas kcal la arma.
      const msg = await addMessage(deps, threadId, {
        authorKind: "ai",
        body: "¿Para unas cuántas kcal armo la plantilla? Con eso resuelvo las porciones; al usarla con alguien, la llevo a su meta.",
        writtenBy: "plantilla",
        parts: [
          {
            type: "question",
            field: TEMPLATE_KCAL_FIELD,
            prompt: `Una meta de referencia, entre ${TEMPLATE_KCAL_MIN} y ${TEMPLATE_KCAL_MAX} kcal.`,
            chips: TEMPLATE_KCAL_CHOICES.map((k) => ({ label: `${k} kcal`, value: k })),
            canAskClient: false,
            answered: false,
          },
        ],
        runId: run.runId,
      })
      await run.emit("message", (await messagesOut(deps, tz, [msg]))[0])
      return
    }
    if (required.length || (kind === "diet" && !world.dietCtx)) {
      // §4.4: no genera; pregunta lo que falta con opciones rápidas.
      const first = required[0]
      const parts: AiPart[] = [{ type: "facts", items: context.uses }]
      for (const m of required)
        parts.push({
          type: "question",
          field: m.field,
          prompt: `${m.label}: ${m.impact}`,
          chips: m.chips,
          canAskClient: m.canAskClient,
          answered: false,
        })
      const body = first
        ? missingQuestion(
            required.map((m) => m.field),
            kind,
          )
        : "Antes de armar la dieta necesito su peso y su talla."
      const msg = await addMessage(deps, threadId, {
        authorKind: "ai",
        body,
        writtenBy: "plantilla",
        parts,
        runId: run.runId,
      })
      await run.emit("message", (await messagesOut(deps, tz, [msg]))[0])
      return
    }
    await step({
      key: "context",
      label: world.subject ? "Leí su ficha" : "Sin cliente: es una plantilla",
      detail: world.subject
        ? `${context.uses.length} datos de su ficha`
        : kind === "diet"
          ? `Meta de referencia: ${world.dietCtx?.referenceKcal} kcal`
          : "Plantilla: sin datos de un cliente",
      status: "done",
    })
    run.check()

    const before = await currentVersion(deps, draft)
    // `fromTemplateId` (§4.3): el primer borrador copia la plantilla y la adapta a su ficha, sin IA. Va en el
    // hilo, así que vale aunque la primera corrida solo haya preguntado lo que faltaba.
    // Si alguien borró la plantilla mientras tanto, se genera como siempre.
    const templateId =
      kind === "routine" &&
      !before &&
      input.scope === "all" &&
      thread.templateId &&
      (await findRoutineTemplate(deps, ctx.org.id, thread.templateId))
        ? thread.templateId
        : null
    // Lo mismo con una plantilla de dieta: sus comidas y alimentos, con las porciones llevadas a SU meta.
    const dietTemplate =
      kind === "diet" && !before && input.scope === "all" && thread.templateId && world.dietCtx?.body
        ? await findDietTemplate(deps, ctx.org.id, thread.templateId)
        : null
    const decider = trackDecider(deps.decider, usageRecorder(deps), meta)
    const pendingEmits: Promise<void>[] = []
    let content: DraftContent
    let facts: Record<string, unknown>
    let choices: unknown
    let templateBase: DraftContent | null = null
    let swapCount = 0
    if (templateId) {
      const r = await routineFromTemplate(deps, ctx.org.id, templateId, world.exerciseList, world.routineCtx, newRowId)
      for (const day of r.content.days)
        for (const row of day.rows) await run.emit("row", { runId: run.runId, where: { dayKey: day.key }, row })
      await step({
        key: "filter",
        label: "Adapté la plantilla a su ficha",
        detail: r.swaps.length
          ? `${r.swaps.length} ${r.swaps.length === 1 ? "ejercicio cambiado" : "ejercicios cambiados"}`
          : "Todo le sirve",
        status: "done",
      })
      content = r.content
      templateBase = r.base
      swapCount = r.swaps.length
      choices = null
      facts = {
        template: r.base.name,
        daysPerWeek: r.content.days.length,
        injuredJoints: world.routineCtx.injuredJoints,
        swaps: r.swaps.map((x) =>
          x.after ? `${x.before} por ${x.after} (${x.reason})` : `quité ${x.before} (${x.reason}, sin otro parecido)`,
        ),
      }
    } else if (dietTemplate) {
      const dietCtx = world.dietCtx as NonNullable<typeof world.dietCtx>
      const r = dietFromTemplate(dietTemplate, world.foods, dietCtx, newRowId)
      for (const meal of r.draft.meals)
        for (const row of meal.items) await run.emit("row", { runId: run.runId, where: { mealRowId: meal.rowId }, row })
      await step({
        key: "energy",
        label: "Calculé su meta",
        detail: `Gasto estimado ${r.target.draft.tdee} kcal · unas ${r.target.kcal} kcal`,
        status: "done",
      })
      await step({
        key: "solve",
        label: "Llevé la plantilla a su meta",
        detail: r.swaps.length
          ? `${r.swaps.length} ${r.swaps.length === 1 ? "alimento cambiado" : "alimentos cambiados"}`
          : "Mismos alimentos, otras porciones",
        status: "done",
      })
      content = r.draft
      templateBase = dietTemplate
      swapCount = r.swaps.length
      choices = null
      facts = {
        template: dietTemplate.name,
        templateKcal: dietTemplate.targets.kcal,
        kcal: r.target.kcal,
        tdee: r.target.draft.tdee,
        proteinG: r.target.proteinG,
        meals: r.draft.meals.length,
        totalKcal: r.draft.totals.kcal,
        withinTarget: r.withinTarget,
        swaps: r.swaps.map((x) =>
          x.after
            ? `${x.before} por ${x.after} (${DIET_SWAP_REASON[x.reason]})`
            : `quité ${x.before} (${DIET_SWAP_REASON[x.reason]}, sin otro parecido)`,
        ),
      }
    } else if (kind === "routine") {
      const r = await generateRoutine(world.exerciseList, world.routineCtx, decider, newRowId, {
        onStep: (s) => void pendingEmits.push(step(s)),
        onRow: (dayKey, row) => void pendingEmits.push(run.emit("row", { runId: run.runId, where: { dayKey }, row })),
      })
      content = r.draft
      facts = r.facts
      choices = r.choices
    } else {
      const r = await generateDiet(
        world.foodList,
        world.dietCtx as NonNullable<typeof world.dietCtx>,
        decider,
        newRowId,
        {
          onStep: (s) => void pendingEmits.push(step(s)),
          onRow: (mealRowId, row) =>
            void pendingEmits.push(run.emit("row", { runId: run.runId, where: { mealRowId }, row })),
        },
      )
      content = r.draft
      facts = r.facts
      choices = r.choices
    }
    await Promise.all(pendingEmits)
    run.check()

    const prev = templateBase ?? (before?.content as DraftContent | undefined) ?? null
    if (input.scope !== "all" && prev) content = mergeScope(kind, prev, content, input.scope)
    const warnings = evaluate(kind, content, world)

    const msg = await addMessage(deps, threadId, { authorKind: "ai", body: "", status: "streaming", runId: run.runId })
    await step({ key: "why", label: "Escribí por qué así", detail: null, status: "running" })
    const firstName = world.subject?.firstName ?? null
    const why = await authorText(
      deps,
      run,
      meta,
      kind === "routine" ? "routine_generate" : "diet_generate",
      { ...facts, firstName },
      80,
      msg.id,
    )
    steps[steps.length - 1] = { ...(steps.at(-1) as RunStep), status: "done" }
    run.check()

    const changes = diffDrafts(kind, prev, content)
    const version = await addVersion(deps, draft.id, draft.currentVersion, {
      content,
      cause: templateId || dietTemplate ? "template" : input.cause,
      changes,
      warnings,
      overrides: before?.overrides.filter((o) => warnings.some((w) => w.code === o.code && w.rowId === o.rowId)) ?? [],
      choices,
      facts,
      why: why.text,
      createdById: null,
      messageId: msg.id,
    })
    await run.emit("version", (await versionsOut(deps, tz, kind, [version]))[0])
    const parts: AiPart[] = [{ type: "steps", steps }]
    if (world.subject && input.cause === "generate") parts.unshift({ type: "facts", items: context.uses })
    if (changes.length && (input.cause === "regenerate" || swapCount > 0))
      parts.push({ type: "change", versionId: version.id, changes, undoable: !!before })
    if (warnings.length) parts.push({ type: "warnings", items: warnings })
    const [done] = await deps.db
      .update(aiMessages)
      .set({ body: why.text, writtenBy: why.writtenBy, parts, status: "done" })
      .where(eq(aiMessages.id, msg.id))
      .returning()
    await run.emit("message", (await messagesOut(deps, tz, [done as typeof msg]))[0])
    const [t] = await deps.db.select().from(aiThreads).where(eq(aiThreads.id, threadId))
    if (t) deps.aiRuns.publish(threadId, "thread", (await threadsOut(deps, tz, [t]))[0])
  }
}

/** Regenerar un día o una comida: del borrador nuevo solo se toma esa parte; lo demás queda igual. */
function mergeScope(
  kind: "routine" | "diet",
  prev: DraftContent,
  next: DraftContent,
  scope: { dayKey: string } | { mealRowId: string },
): DraftContent {
  if (kind === "routine" && "dayKey" in scope) {
    const p = prev as RoutineDraft
    const n = next as RoutineDraft
    const fresh = n.days.find((d) => d.key === scope.dayKey)
    return {
      ...p,
      days: p.days.map((d) =>
        d.key === scope.dayKey && fresh ? { ...d, rows: fresh.rows, estMinutes: fresh.estMinutes } : d,
      ),
    }
  }
  if (kind === "diet" && "mealRowId" in scope) {
    const p = prev as DietDraft
    const n = next as DietDraft
    const index = p.meals.findIndex((m) => m.rowId === scope.mealRowId)
    const fresh = n.meals.find((m) => m.name === p.meals[index]?.name) ?? n.meals[index]
    if (index < 0 || !fresh) return p
    const meals = p.meals.map((m, i) => (i === index ? { ...m, items: fresh.items, totals: fresh.totals } : m))
    const totals = meals.reduce(
      (a, m) => ({
        kcal: a.kcal + m.totals.kcal,
        proteinG: a.proteinG + m.totals.proteinG,
        carbsG: a.carbsG + m.totals.carbsG,
        fatG: a.fatG + m.totals.fatG,
      }),
      { kcal: 0, proteinG: 0, carbsG: 0, fatG: 0 },
    )
    return { ...p, meals, totals: { ...totals, kcal: Math.round(totals.kcal) } }
  }
  return next
}

/** Lo que pregunta cada dato que falta, como pregunta y en tercera persona (habla con el profesional). */
const ASK: Record<string, string> = {
  daysPerWeek: "cuántos días por semana puede entrenar",
  injuries: "si tiene alguna lesión o dolor",
  equipment: "dónde entrena y con qué equipo",
  sessionMinutes: "cuánto tiempo tiene por sesión",
  level: "qué experiencia tiene entrenando",
  allergies: "si tiene alguna alergia o intolerancia",
  activity: "qué tan activo es en su día a día",
  weightKg: "cuánto pesa",
  heightCm: "cuánto mide",
  birthDate: "su fecha de nacimiento",
  sex: "su sexo",
}
const ASK_ONE: Record<string, string> = {
  injuries: "¿tiene alguna lesión o dolor?",
  allergies: "¿tiene alguna alergia o intolerancia?",
  daysPerWeek: "¿cuántos días por semana puede entrenar?",
  sessionMinutes: "¿cuánto tiempo tiene por sesión?",
  level: "¿qué experiencia tiene entrenando?",
  equipment: "¿dónde entrena y con qué equipo?",
  activity: "¿qué tan activo es en su día a día?",
}

/** «Antes de armar la rutina, ¿tiene alguna lesión o dolor?» · «Antes de armar la dieta necesito saber cuánto pesa y cuánto mide.» */
export function missingQuestion(fields: string[], kind: "routine" | "diet"): string {
  const lead = kind === "diet" ? "Antes de armar la dieta" : "Antes de armar la rutina"
  const one = fields.length === 1 ? ASK_ONE[fields[0] as string] : undefined
  if (one) return `${lead}, ${one}`
  const parts = fields.map((f) => ASK[f] ?? f)
  const list = parts.length === 1 ? parts[0] : `${parts.slice(0, -1).join(", ")} y ${parts.at(-1)}`
  return `${lead} necesito saber ${list}.`
}
