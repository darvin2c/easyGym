import { CheckIcon, CopyIcon, MailIcon, PlusIcon, SendIcon, XIcon } from "lucide-react"
import { useId, useState } from "react"
import { toast } from "sonner"
import { z } from "zod"
import { copyText } from "@/components/invite-dialog"
import { LoadingRows, Pill } from "@/components/page"
import { PersonAvatar } from "@/components/person-avatar"
import { Button } from "@/components/ui/button"
import { Input } from "@/components/ui/input"
import { errorMessage } from "@/lib/api"
import type { Invitation, Role, TeamMember } from "@/lib/api-types"
import { ROLE_LABEL } from "@/lib/format"
import { useInvitations, useInvite, useTeam } from "@/lib/queries"
import { longDay, todayIn } from "@/lib/report-format"
import { useOrg } from "@/lib/session"
import { cn } from "@/lib/utils"

/** Los profesionales que se invitan en el alta; los administradores, después en Equipo. */
const ROLES: { role: Extract<Role, "trainer" | "nutritionist">; label: string }[] = [
  { role: "trainer", label: "Entrenador" },
  { role: "nutritionist", label: "Nutricionista" },
]

type Row = { key: number; email: string; role: "trainer" | "nutritionist"; error: string | null }

let nextKey = 1
const newRow = (role: Row["role"] = "trainer"): Row => ({ key: nextKey++, email: "", role, error: null })

const emailSchema = z.email()

/** Invitaciones de profesionales que siguen esperando respuesta. */
export const pendingProfessionals = (list: Invitation[]) =>
  list.filter((i) => (i.role === "trainer" || i.role === "nutritionist") && (i.status === "pending" || !i.status))

/**
 * Qué falla en cada fila antes de enviar: el correo, uno repetido en la lista o alguien ya invitado. Las filas vacías
 * no cuentan (salvo que todas lo estén).
 */
export function rowProblems(rows: { email: string }[], alreadyInvited: string[]): (string | null)[] {
  const seen = new Set<string>()
  const invited = new Set(alreadyInvited.map((e) => e.toLowerCase()))
  const filled = rows.filter((r) => r.email.trim()).length
  return rows.map((r) => {
    const email = r.email.trim().toLowerCase()
    if (!email) return filled === 0 ? "Escribe al menos un correo." : null
    if (!emailSchema.safeParse(email).success) return "Escribe un correo válido."
    if (seen.has(email)) return "Este correo ya está en la lista."
    seen.add(email)
    if (invited.has(email)) return "Ya le enviaste una invitación."
    return null
  })
}

/** Filas iniciales según el tamaño del equipo que contó en el paso 1. */

/**
 * Id de los avisos del alta: cada aviso nuevo («Marca guardada», «Logo guardado», «Invitación enviada»)
 * reemplaza al anterior en vez de apilarse en la esquina.
 */
export const ALTA_AVISO = "alta-organizacion"

/** Arranca con una fila; «Agregar otra persona» suma más. */
export function TeamInvites() {
  const uid = useId()
  const invite = useInvite()
  const invitations = useInvitations()
  const team = useTeam()
  const [rows, setRows] = useState<Row[]>(() => [newRow("trainer")])
  const [links, setLinks] = useState<Record<string, string>>({})
  const [sending, setSending] = useState(false)

  const sent = pendingProfessionals(invitations.data ?? [])
  const joined = (team.data ?? []).filter((m) => m.role === "trainer" || m.role === "nutritionist")

  function update(key: number, patch: Partial<Row>) {
    setRows((list) => list.map((r) => (r.key === key ? { ...r, ...patch, error: null } : r)))
  }

  async function send() {
    const invited = [...sent.map((i) => i.email ?? ""), ...joined.map((m) => m.person.email)]
    const problems = rowProblems(rows, invited)
    if (problems.some(Boolean)) {
      setRows((list) => list.map((r, i) => ({ ...r, error: problems[i] ?? null })))
      return
    }
    setSending(true)
    let ok = 0
    const left: Row[] = []
    for (const r of rows) {
      if (!r.email.trim()) continue
      try {
        const res = await invite.mutateAsync({ email: r.email.trim().toLowerCase(), role: r.role })
        ok++
        const link = res.link
        if (link) setLinks((m) => ({ ...m, [res.invitation.id]: link }))
      } catch (e) {
        left.push({ ...r, error: errorMessage(e) })
      }
    }
    setSending(false)
    setRows(left.length > 0 ? left : [newRow()])
    if (ok > 0) toast.success(ok === 1 ? "Invitación enviada" : `${ok} invitaciones enviadas`, { id: ALTA_AVISO })
  }

  return (
    <div className="flex flex-col gap-8">
      <form
        noValidate
        aria-label="Invitar profesionales"
        className="flex flex-col gap-3"
        onSubmit={(e) => {
          e.preventDefault()
          send()
        }}
      >
        <ul className="flex flex-col gap-3">
          {rows.map((r, i) => (
            <li key={r.key} className="flex flex-col gap-1.5">
              <div className="flex flex-wrap items-start gap-2 sm:flex-nowrap">
                <div className="relative min-w-0 flex-[1_1_100%] sm:flex-1">
                  <MailIcon
                    aria-hidden
                    className="pointer-events-none absolute top-1/2 left-3 size-4 -translate-y-1/2 text-muted-foreground"
                  />
                  <Input
                    type="email"
                    autoComplete="off"
                    inputMode="email"
                    placeholder="nombre@correo.com"
                    aria-label={`Correo de la persona ${i + 1}`}
                    aria-invalid={r.error ? true : undefined}
                    aria-describedby={r.error ? `${uid}-${r.key}-error` : undefined}
                    value={r.email}
                    onChange={(e) => update(r.key, { email: e.target.value })}
                    className="h-11 pl-9"
                  />
                </div>
                <fieldset className="flex h-11 flex-1 rounded-lg bg-secondary p-1 sm:flex-none">
                  <legend className="sr-only">Rol de la persona {i + 1}</legend>
                  {ROLES.map(({ role, label }) => (
                    <label
                      key={role}
                      className={cn(
                        "flex flex-1 cursor-pointer items-center justify-center rounded-md px-3 font-semibold text-sm transition-colors has-focus-visible:ring-3 has-focus-visible:ring-ring/50",
                        r.role === role
                          ? "bg-card text-foreground shadow-xs"
                          : "text-muted-foreground hover:text-foreground",
                      )}
                    >
                      <input
                        type="radio"
                        className="sr-only"
                        name={`${uid}-${r.key}-role`}
                        value={role}
                        checked={r.role === role}
                        onChange={() => update(r.key, { role })}
                      />
                      {label}
                    </label>
                  ))}
                </fieldset>
                {rows.length > 1 ? (
                  <Button
                    type="button"
                    variant="ghost"
                    size="icon"
                    className="size-11 text-muted-foreground"
                    aria-label={`Quitar a la persona ${i + 1}`}
                    onClick={() => setRows((list) => list.filter((x) => x.key !== r.key))}
                  >
                    <XIcon />
                  </Button>
                ) : null}
              </div>
              {r.error ? (
                <p id={`${uid}-${r.key}-error`} role="alert" className="text-danger text-xs">
                  {r.error}
                </p>
              ) : null}
            </li>
          ))}
        </ul>
        <div className="flex flex-wrap items-center justify-between gap-2">
          <Button
            type="button"
            variant="ghost"
            className="-ml-2.5 font-semibold text-primary hover:text-primary"
            disabled={rows.length >= 10}
            onClick={() => setRows((list) => [...list, newRow()])}
          >
            <PlusIcon />
            Agregar otra persona
          </Button>
          <Button type="submit" variant="outline" size="lg" disabled={sending}>
            <SendIcon />
            {sending ? "Enviando…" : rows.length > 1 ? "Enviar invitaciones" : "Enviar invitación"}
          </Button>
        </div>
      </form>

      <section aria-labelledby={`${uid}-sent`} className="flex flex-col gap-3">
        <h2 id={`${uid}-sent`} className="flex items-center gap-2 font-bold text-[15px]">
          Tu equipo hasta ahora
          {sent.length + joined.length > 0 ? (
            <span className="rounded-full bg-secondary px-2 py-0.5 font-bold text-muted-foreground text-xs tabular-nums">
              {sent.length + joined.length}
            </span>
          ) : null}
        </h2>
        {invitations.isPending || team.isPending ? (
          <LoadingRows rows={2} />
        ) : sent.length + joined.length === 0 ? (
          <p className="rounded-xl border border-dashed px-4 py-5 text-center text-muted-foreground text-sm">
            Aquí verás a quienes invites y cuándo se unan.
          </p>
        ) : (
          <ul aria-label="Invitaciones enviadas" className="flex flex-col divide-y rounded-xl border bg-card">
            {joined.map((m) => (
              <JoinedRow key={m.person.id} member={m} />
            ))}
            {sent.map((inv) => (
              <SentRow key={inv.id} invitation={inv} link={links[inv.id] ?? null} />
            ))}
          </ul>
        )}
      </section>
    </div>
  )
}

function JoinedRow({ member }: { member: TeamMember }) {
  return (
    <li className="flex items-center gap-3 px-4 py-3">
      <PersonAvatar name={member.person.name} image={member.person.image} className="size-9" />
      <span className="flex min-w-0 flex-1 flex-col">
        <span className="truncate font-semibold text-sm">{member.person.name}</span>
        <span className="text-muted-foreground text-xs">{member.title ?? ROLE_LABEL[member.role]}</span>
      </span>
      <Pill tone="success" className="gap-1">
        <CheckIcon className="size-3" strokeWidth={3} aria-hidden />
        Se unió
      </Pill>
    </li>
  )
}

function SentRow({ invitation, link }: { invitation: Invitation; link: string | null }) {
  const { org } = useOrg()
  const [copied, setCopied] = useState(false)
  return (
    <li className="flex flex-wrap items-center gap-x-3 gap-y-2 px-4 py-3">
      <span
        aria-hidden
        className="flex size-9 shrink-0 items-center justify-center rounded-full bg-primary-soft text-primary-soft-foreground"
      >
        <MailIcon className="size-4" />
      </span>
      <span className="flex min-w-0 flex-1 flex-col">
        <span className="truncate font-semibold text-sm">{invitation.email}</span>
        <span className="text-muted-foreground text-xs">
          {ROLE_LABEL[invitation.role]} · vence el {longDay(invitation.expiresAt, todayIn(org.timezone))}
        </span>
      </span>
      <span className="flex items-center gap-2 max-sm:w-full max-sm:pl-12">
        <Pill tone="neutral">Invitación enviada</Pill>
        {link ? (
          <Button
            type="button"
            variant="outline"
            size="sm"
            aria-label={`Copiar el enlace de ${invitation.email}`}
            onClick={async () => {
              await copyText(link)
              setCopied(true)
            }}
          >
            {copied ? <CheckIcon /> : <CopyIcon />}
            {copied ? "Copiado" : "Copiar enlace"}
          </Button>
        ) : null}
      </span>
    </li>
  )
}
