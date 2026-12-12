import type { AiPurpose } from "@easygym/shared/ai/decider"
import OpenAI from "openai"

/**
 * Quien redacta (docs/API-IA.md §1.4): Luna con los hechos ya calculados, o la plantilla del `purpose`.
 * La salida de Luna se valida (números, largo, términos prohibidos); si algo falla se usa la plantilla.
 */
export type AuthorRequest = {
  purpose: AuthorPurpose
  facts: Record<string, unknown>
  maxWords: number
  onDelta?: (text: string) => void
}
export type AuthorResult = {
  text: string
  writtenBy: "luna" | "plantilla"
  usage: { inputTokens: number; outputTokens: number }
}
export interface Author {
  readonly provider: "luna" | "simulado"
  write(req: AuthorRequest): Promise<AuthorResult>
}
export type AuthorPurpose = Extract<
  AiPurpose,
  | "routine_generate"
  | "diet_generate"
  | "chat_edit"
  | "client_note"
  | "proposal_reason"
  | "proposal_note"
  | "reply_suggest"
  | "progress_summary"
  | "checkin_summary"
  | "day_summary"
  | "hire_summary"
  | "coach_chat"
  | "report_summary"
>

// ─── Plantillas ─────────────────────────────────────────────────────────────────────────────────

const list = (xs: string[]) => (xs.length <= 1 ? (xs[0] ?? "") : `${xs.slice(0, -1).join(", ")} y ${xs.at(-1)}`)
const str = (v: unknown) => (typeof v === "string" ? v : "")
const num = (v: unknown) => (typeof v === "number" ? v : 0)
const strs = (v: unknown) => (Array.isArray(v) ? v.filter((x): x is string => typeof x === "string") : [])

const JOINT_NAMES: Record<string, string> = {
  rodilla: "la rodilla",
  espalda_baja: "la espalda baja",
  hombro: "el hombro",
  codo: "el codo",
  muneca: "la muñeca",
  cadera: "la cadera",
  tobillo: "el tobillo",
  cuello: "el cuello",
}
const ALLERGEN_NAMES: Record<string, string> = {
  lactosa: "lácteos con lactosa",
  gluten: "gluten",
  mariscos: "mariscos",
  pescado: "pescado",
  mani: "maní",
  frutos_secos: "frutos secos",
  huevo: "huevo",
  soya: "soya",
}

export const TEMPLATES: Record<AuthorPurpose, (f: Record<string, unknown>) => string> = {
  routine_generate: (f) => {
    const joints = strs(f.injuredJoints).map((j) => JOINT_NAMES[j] ?? j)
    if (str(f.template)) {
      const swaps = strs(f.swaps)
      const out = [`Partí de la plantilla «${str(f.template)}»: ${num(f.daysPerWeek)} días.`]
      out.push(
        swaps.length
          ? `Por su ficha cambié: ${swaps.join("; ")}.`
          : "Todo lo de la plantilla le sirve; no cambié ningún ejercicio.",
      )
      return out.join(" ")
    }
    const parts = [
      `${str(f.split)}: ${num(f.daysPerWeek)} días de unos ${num(f.sessionMinutes)} min, nivel ${str(f.level)}.`,
      `Usé ${num(f.usable)} de los ${num(f.total)} ejercicios del catálogo que le sirven.`,
    ]
    if (joints.length) parts.push(`Dejé fuera lo que carga ${list(joints)}.`)
    if (num(f.removedForTime) > 0) parts.push(`Quité ${num(f.removedForTime)} accesorios para que entre en el tiempo.`)
    parts.push("Las series, repeticiones y descansos salen de la tabla para su objetivo y nivel.")
    return parts.join(" ")
  },
  diet_generate: (f) => {
    const avoided = strs(f.avoided).map((a) => ALLERGEN_NAMES[a] ?? a)
    if (str(f.template)) {
      // Una plantilla llevada a la meta de un cliente.
      const swaps = strs(f.swaps)
      const out = [
        `Partí de la plantilla «${str(f.template)}» (${num(f.templateKcal)} kcal) y la llevé a su meta: ${num(f.kcal)} kcal con ${num(f.proteinG)} g de proteína, sobre un gasto estimado de ${num(f.tdee)} kcal.`,
        `Mismas ${num(f.meals)} comidas y alimentos, con otras porciones.`,
      ]
      if (swaps.length) out.push(`Por su ficha cambié: ${swaps.join("; ")}.`)
      if (f.withinTarget === false)
        out.push(`Con porciones caseras el día suma ${num(f.totalKcal)} kcal: revisa las porciones antes de asignarla.`)
      return out.join(" ")
    }
    if (f.reference === true) {
      // Una plantilla sin cliente (D12).
      const out = [
        `Plantilla de referencia: ${num(f.kcal)} kcal con ${num(f.proteinG)} g de proteína, en ${num(f.meals)} comidas con alimentos de la tabla peruana; el día suma ${num(f.totalKcal)} kcal.`,
      ]
      if (avoided.length) out.push(`Sin ${list(avoided)}.`)
      if (str(f.diet)) out.push(`Todo apto para dieta ${str(f.diet)}.`)
      out.push("Al usarla con alguien, la llevo a su meta con sus datos y cambio lo que no le sirva.")
      return out.join(" ")
    }
    const parts = [
      `Su gasto estimado es de ${num(f.tdee)} kcal; la meta queda en ${num(f.kcal)} kcal (${str(f.label).toLowerCase()}) con ${num(f.proteinG)} g de proteína.`,
      `Son ${num(f.meals)} comidas con alimentos de la tabla peruana; el día suma ${num(f.totalKcal)} kcal.`,
    ]
    if (avoided.length) parts.push(`Sin ${list(avoided)}.`)
    if (str(f.diet)) parts.push(`Todo apto para dieta ${str(f.diet)}.`)
    return parts.join(" ")
  },
  chat_edit: (f) => {
    const done = str(f.summary)
    if (!done) return "No cambié nada."
    const extra: string[] = []
    if (typeof f.kcalAfter === "number") extra.push(`queda en ${num(f.kcalAfter)} kcal`)
    if (typeof f.proteinAfter === "number") extra.push(`${num(f.proteinAfter)} g de proteína`)
    return extra.length ? `${done}; ${extra.join(" y ")}.` : `${done}.`
  },
  // Los textos de fase 3 los arma el código con los datos (la plantilla ES el texto base); Luna solo lo reescribe.
  proposal_reason: (f) => str(f.text),
  proposal_note: (f) => str(f.text),
  reply_suggest: (f) => str(f.text),
  progress_summary: (f) => str(f.text),
  checkin_summary: (f) => str(f.text),
  day_summary: (f) => str(f.text),
  hire_summary: (f) => str(f.text),
  coach_chat: (f) => str(f.text),
  report_summary: (f) => str(f.text),
  client_note: (f) => {
    if (str(f.text)) return str(f.text)
    const first = str(f.firstName)
    const plan = str(f.planName)
    if (f.kind === "diet")
      return `Hola ${first}, te dejo tu plan de alimentación: ${plan}. Son unas ${num(f.kcal)} kcal al día repartidas en ${num(f.meals)} comidas. Cualquier duda me escribes.`
    return `Hola ${first}, te dejo tu rutina: ${plan}, ${num(f.daysPerWeek)} días por semana. Empieza con calma y anota tus pesos. Cualquier molestia me avisas.`
  },
}

export function templateText(purpose: AuthorPurpose, facts: Record<string, unknown>): string {
  return TEMPLATES[purpose](facts)
}

/** Manda el texto en trozos de 3 palabras (así llega igual por SSE con Luna, con plantilla y en simulado). */
export function emitInChunks(text: string, onDelta?: (t: string) => void) {
  if (!onDelta) return
  const words = text.split(/(\s+)/)
  for (let i = 0; i < words.length; i += 6) onDelta(words.slice(i, i + 6).join(""))
}

// ─── Validación de Luna ─────────────────────────────────────────────────────────────────────────

const BANNED = [
  /diagn[oó]stic/i,
  /medicament/i,
  /pastilla/i,
  /f[aá]rmaco/i,
  /te curar[aá]/i,
  /\bcura\b/i,
  /receta m[eé]dica/i,
  /ibuprofeno|paracetamol|naproxeno|diclofenaco/i,
]

function factNumbers(facts: unknown, out = new Set<number>()): Set<number> {
  if (typeof facts === "number") {
    out.add(Math.round(facts * 10) / 10)
    out.add(Math.round(facts))
  } else if (typeof facts === "string") {
    for (const m of facts.matchAll(/\d+(?:[.,]\d+)?/g)) out.add(Number(m[0].replace(",", ".")))
  } else if (Array.isArray(facts)) for (const x of facts) factNumbers(x, out)
  else if (facts && typeof facts === "object") for (const v of Object.values(facts)) factNumbers(v, out)
  return out
}

/** null si el texto sirve; si no, el motivo. */
const foldText = (s: string) =>
  s
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .toLowerCase()

/** Si el texto se refiere al pedido: «pidió…» o una palabra con contenido del pedido (5 letras o más). */
function namesRequest(text: string, request: string): boolean {
  const t = foldText(text)
  if (/\b(pidi[oó]|pide|pedido|solicit)/.test(t)) return true
  const words = new Set(
    foldText(request)
      .split(/[^a-z]+/)
      .filter((w) => w.length >= 5),
  )
  return t.split(/[^a-z]+/).some((w) => words.has(w))
}

export function validateAuthored(text: string, facts: Record<string, unknown>, maxWords: number): string | null {
  if (!text.trim()) return "vacío"
  if (text.split(/\s+/).filter(Boolean).length > maxWords) return "largo"
  const banned = BANNED.find((re) => re.test(text))
  if (banned) return "término prohibido"
  // El «por qué» nunca se excusa por datos («No hay datos numéricos…»): parte de lo que se sabe.
  if (
    /\b(no hay|sin|faltan?|no (se )?(dispone|cuenta|tiene)n? (de )?)\s*(datos|informaci[oó]n)\b|datos num[eé]ricos/i.test(
      text,
    )
  )
    return "habla de datos que faltan"
  // En un pedido del cliente, el porqué nombra el pedido.
  if (typeof facts.request === "string" && !namesRequest(text, facts.request)) return "no nombra el pedido"
  // Un cambio de rutina no habla de comida («No se indican cambios en kcal…» confunde).
  if (facts.plan === "rutina" && /\b(kcal|calor[ií]as?|prote[ií]nas?|macros?)\b/i.test(text)) return "fuera de tema"
  const allowed = factNumbers(facts)
  // Números del texto: «1 605» y «1605» valen igual; «1/2» se acepta si sus partes están.
  for (const m of text.replace(/(\d)[\s.](\d{3})\b/g, "$1$2").matchAll(/\d+(?:,\d+)?/g)) {
    const n = Number(m[0].replace(",", "."))
    if (!allowed.has(n) && !allowed.has(Math.round(n))) return `número inventado: ${m[0]}`
  }
  return null
}

// ─── Implementaciones ───────────────────────────────────────────────────────────────────────────

const INSTRUCTIONS: Record<AuthorPurpose, string> = {
  routine_generate:
    "Explica al profesional, en 2 o 3 oraciones, por qué la rutina quedó así: división, días, tiempo, lo que se evitó por lesiones y lo que se quitó por tiempo.",
  diet_generate:
    "Explica al profesional, en 2 o 3 oraciones, cómo se armó la dieta: gasto, meta de kcal y proteína, comidas, lo que se evitó. Si es una plantilla de referencia (sin cliente), no hables de gasto ni de una persona. Si partió de una plantilla, di a qué meta se llevó y qué alimentos se cambiaron.",
  chat_edit:
    "Cuenta al profesional, en 1 o 2 oraciones, qué se cambió en el borrador. Si `plan` es «dieta», di cómo quedan las kcal y la proteína. Si es «rutina», habla solo de ejercicios, series, días o tiempo: nunca de kcal, calorías ni proteína.",
  proposal_reason:
    "Explica al profesional, en 1 o 2 oraciones, por qué se propone este cambio. Parte del texto base y conserva sus ejercicios. Si hay `request`, empieza por lo que pidió el cliente y di cómo lo resuelve el cambio. Nunca digas que faltan datos ni hables de datos numéricos.",
  proposal_note:
    "Escribe la nota breve que leerá el cliente cuando su profesional apruebe este cambio: cálida, tuteando, en palabras simples, con su nombre de pila. Parte del texto base y conserva los ejercicios que nombra.",
  reply_suggest:
    "Redacta la respuesta que el profesional podría mandar a su cliente: breve, cálida, tuteando, sin diagnósticos. Parte del texto base.",
  progress_summary:
    "Resume para el profesional, en 2 o 3 oraciones, cómo va el cliente en estas semanas. Parte del texto base.",
  checkin_summary:
    "Resume para el profesional, en 1 o 2 oraciones, lo importante de este check-in. Parte del texto base.",
  day_summary: "Resume para el profesional, en 1 oración, cómo viene su día. Parte del texto base.",
  coach_chat:
    "Eres el entrenador IA de la persona: respóndele tuteando, cálido y breve (2 o 3 oraciones), con los hechos de su plan del texto base. No inventes ejercicios, números ni diagnósticos. Si el texto base dice lo que dejaste hecho, dilo.",
  hire_summary:
    "Resume para el profesional, en 1 o 2 oraciones, quién le pide entrenar: objetivo, lesiones o señales a cuidar y cómo viene entrenando. Sin nombres ni diagnósticos. Parte del texto base.",
  report_summary:
    "Resume para el dueño del gimnasio, en 2 o 3 oraciones, cómo fue el período: uso, cumplimiento y cómo responde el equipo a las propuestas. Solo con los hechos y números del texto base; sin montos ni consejos inventados.",
  client_note:
    "Escribe la nota breve que leerá el cliente al recibir su plan: cálida, tuteando, sin tecnicismos, con su nombre de pila.",
}

export class TemplateAuthor implements Author {
  readonly provider = "simulado" as const
  constructor(private readonly delayMs = 0) {}
  async write(req: AuthorRequest): Promise<AuthorResult> {
    const text = templateText(req.purpose, req.facts)
    if (this.delayMs > 0) await new Promise((r) => setTimeout(r, this.delayMs))
    emitInChunks(text, req.onDelta)
    return { text, writtenBy: "plantilla", usage: { inputTokens: 0, outputTokens: 0 } }
  }
}

export class LunaAuthor implements Author {
  readonly provider = "luna" as const
  private readonly client: OpenAI
  constructor(
    apiKey: string,
    private readonly model: string,
    private readonly log: (message: string) => void = console.error,
  ) {
    this.client = new OpenAI({ apiKey, timeout: 15000, maxRetries: 1 })
  }

  async write(req: AuthorRequest): Promise<AuthorResult> {
    const fallback = () => {
      const text = templateText(req.purpose, req.facts)
      emitInChunks(text, req.onDelta)
      return { text, writtenBy: "plantilla" as const }
    }
    try {
      const response = await this.client.responses.create({
        model: this.model,
        store: false,
        reasoning: { effort: "none" },
        instructions:
          `Eres el asistente de un equipo de entrenamiento y nutrición en Perú. ${INSTRUCTIONS[req.purpose]} ` +
          `Máximo ${req.maxWords} palabras, español de Perú, llano. Usa SOLO los números del JSON, tal cual; no calcules otros. ` +
          "No des diagnósticos ni hables de medicamentos. Sin emojis ni listas.",
        input: JSON.stringify(req.facts),
      })
      const text = response.output_text?.trim() ?? ""
      const usage = { inputTokens: response.usage?.input_tokens ?? 0, outputTokens: response.usage?.output_tokens ?? 0 }
      const problem = validateAuthored(text, req.facts, req.maxWords)
      if (problem) {
        this.log(`Texto de Luna descartado (${req.purpose}: ${problem}); uso la plantilla.`)
        return { ...fallback(), usage }
      }
      // Se valida antes de mostrar: por eso los trozos salen después, no mientras Luna escribe.
      emitInChunks(text, req.onDelta)
      return { text, writtenBy: "luna", usage }
    } catch (err) {
      this.log(`Luna no respondió (${req.purpose}), uso la plantilla: ${(err as Error).message}`)
      return { ...fallback(), usage: { inputTokens: 0, outputTokens: 0 } }
    }
  }
}
