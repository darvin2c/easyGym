import { useForm } from "@tanstack/react-form"
import { useMutation, useQueryClient } from "@tanstack/react-query"
import { createFileRoute, Link, redirect, useNavigate } from "@tanstack/react-router"
import {
  ArrowLeftIcon,
  ArrowRightIcon,
  CheckIcon,
  ChevronRightIcon,
  DumbbellIcon,
  MailIcon,
  SaladIcon,
  SmartphoneIcon,
  UserPlusIcon,
  UserRoundIcon,
} from "lucide-react"
import { type ReactNode, useEffect, useId, useState } from "react"
import { toast } from "sonner"
import { z } from "zod"
import { AppThemeField, ColorField, LogoField } from "@/components/brand/brand-fields"
import { PhonePreview } from "@/components/brand/phone-preview"
import { FieldShell, FormError, fieldError, TextField } from "@/components/form"
import { DistrictField, recognizedDistrict } from "@/components/onboarding/district-input"
import { ALTA_AVISO, pendingProfessionals, TeamInvites } from "@/components/onboarding/team-invites"
import { PlatformCard, WizardLayout } from "@/components/onboarding/wizard-layout"
import { Button, buttonVariants } from "@/components/ui/button"
import { api, errorMessage, fileUrl, setActiveOrgId } from "@/lib/api"
import type { Discipline, Me, Membership, Org } from "@/lib/api-types"
import { authClient } from "@/lib/auth-client"
import { useInvitations, useTeam, useUpdateOrg } from "@/lib/queries"
import { meQueryOptions, OrgProvider, refreshMe, staffMemberships, storeOrg, useMe, useOrg } from "@/lib/session"
import { cn } from "@/lib/utils"
import { DeleteAccountDialog } from "./_app/cuenta"

type Path = "gym" | "profesional"

export const gymSchema = z.object({
  name: z.string().trim().min(2, "Escribe el nombre de tu gym.").max(120, "Usa menos de 120 letras."),
  district: z.string().trim().min(2, "Escribe el distrito.").max(80, "Usa menos de 80 letras."),
})

export const professionalSchema = z.object({
  spaceName: z.string().trim().min(2, "Escribe el nombre de tu espacio.").max(120, "Usa menos de 120 letras."),
  disciplines: z.array(z.enum(["training", "nutrition"])).min(1, "Elige al menos una."),
})

/** Al corregir el espacio ya creado solo se cambia el nombre. */
const professionalEditSchema = professionalSchema.extend({ disciplines: z.array(z.enum(["training", "nutrition"])) })

const searchSchema = z.object({
  paso: z.coerce.number().int().min(1).max(3).optional().catch(undefined),
  tipo: z.enum(["gym", "profesional"]).optional().catch(undefined),
  /** La organización ya creada en el paso 1: los pasos siguientes trabajan sobre ella. */
  org: z.string().optional().catch(undefined),
})
type Search = z.infer<typeof searchSchema>

export const Route = createFileRoute("/crear-organizacion")({
  validateSearch: searchSchema,
  beforeLoad: async ({ context, location }) => {
    const me = await context.queryClient.ensureQueryData(meQueryOptions)
    if (!me) throw redirect({ to: "/entrar", search: { redirect: location.href } })
  },
  component: CreateOrgPage,
})

export const STEPS: Record<Path | "nuevo", string[]> = {
  nuevo: ["Tu cuenta", "Tu marca", "Tu equipo"],
  gym: ["Tu gym", "Tu marca", "Tu equipo"],
  profesional: ["Tu espacio", "Tu marca"],
}

/** La organización creada en este alta: solo si la persona es su dueña. */
export function createdMembership(me: Me | null | undefined, orgId: string | undefined): Membership | null {
  if (!orgId) return null
  return staffMemberships(me).find((m) => m.org.id === orgId && m.role === "owner") ?? null
}

/** En qué pantalla está: la elección del camino, los datos, la marca o el equipo. */
export function wizardScreen(search: Search, created: Membership | null): "camino" | "datos" | "marca" | "equipo" {
  const path = created ? pathOf(created.org) : search.tipo
  const step = search.paso ?? 1
  if (!created) return path ? "datos" : "camino"
  if (step === 3 && path === "gym") return "equipo"
  if (step >= 2) return "marca"
  return "datos"
}

const pathOf = (org: Org): Path => (org.kind === "trainer" ? "profesional" : "gym")

function CreateOrgPage() {
  const me = useMe()
  const navigate = useNavigate({ from: "/crear-organizacion" })
  const search = Route.useSearch()
  const created = createdMembership(me.data, search.org)
  const screen = wizardScreen(search, created)

  // Un `org` que ya no es suyo (se eliminó, o el enlace es de otra persona): se empieza de cero.
  useEffect(() => {
    if (search.org && me.data && !created) navigate({ search: {}, replace: true })
  }, [search.org, me.data, created, navigate])

  if (!me.data) return null
  if (screen === "camino") return <ChoosePath me={me.data} />
  if (screen === "datos")
    return (
      <Details
        me={me.data}
        path={created ? pathOf(created.org) : (search.tipo as Path)}
        created={created}
        search={search}
      />
    )
  return (
    <OrgScope me={me.data} orgId={(created as Membership).org.id}>
      {screen === "marca" ? <BrandStep search={search} /> : <TeamStep search={search} />}
    </OrgScope>
  )
}

/** Los pasos 2 y 3 trabajan sobre la organización nueva: es la activa (cabecera `X-Org-Id` y `useOrg`). */
function OrgScope({ me, orgId, children }: { me: Me; orgId: string; children: ReactNode }) {
  useState(() => {
    storeOrg(orgId)
    setActiveOrgId(orgId)
  })
  return (
    <OrgProvider key={orgId} me={me}>
      {children}
    </OrgProvider>
  )
}

// ── Pie: la cuenta ──────────────────────────────────────────────────────────

/** Quien no tiene organización puede salir o eliminar su cuenta; quien ya tiene una, volver al panel. */
function AccountFooter({ me }: { me: Me }) {
  const navigate = useNavigate()
  const queryClient = useQueryClient()
  const [deleting, setDeleting] = useState(false)
  if (staffMemberships(me).length > 0) return null
  async function signOut() {
    await authClient.signOut().catch(() => undefined)
    queryClient.clear()
    navigate({ to: "/entrar" })
  }
  return (
    <span className="flex flex-wrap items-center gap-x-4 gap-y-1">
      <span>
        Entraste como <span className="font-semibold text-foreground [overflow-wrap:anywhere]">{me.user.email}</span>
      </span>
      <button type="button" className="font-semibold text-primary" onClick={signOut}>
        Cerrar sesión
      </button>
      <button type="button" className="font-semibold text-danger" onClick={() => setDeleting(true)}>
        Eliminar mi cuenta
      </button>
      <DeleteAccountDialog open={deleting} onOpenChange={setDeleting} />
    </span>
  )
}

function BackToPanel({ me }: { me: Me }) {
  if (staffMemberships(me).length === 0) return null
  return (
    <Link to="/" className="font-semibold text-primary">
      Volver al panel
    </Link>
  )
}

// ── Paso 1: el camino ───────────────────────────────────────────────────────

const PATHS: { path: Path; title: string; text: string; icon: typeof DumbbellIcon }[] = [
  {
    path: "gym",
    title: "Tengo un gym",
    text: "Con entrenadores y nutricionistas. Aquí ves los reportes de todo tu gym.",
    icon: DumbbellIcon,
  },
  {
    path: "profesional",
    title: "Trabajo por mi cuenta",
    text: "Entrenador o nutricionista independiente, con tus propios clientes.",
    icon: UserRoundIcon,
  },
]

function ChoosePath({ me }: { me: Me }) {
  const hasStaff = staffMemberships(me).length > 0
  const onlyClient = !hasStaff && me.memberships.length > 0
  return (
    <WizardLayout
      steps={STEPS.nuevo}
      current={1}
      title={hasStaff ? "Crea otra organización" : "¿Cómo trabajas?"}
      subtitle={
        onlyClient
          ? "Tu cuenta es de cliente: tu rutina y tu dieta están en la app. Si además tienes un gym o entrenas a otros, créalo aquí."
          : "Armamos tu espacio en Rutina Club en un par de minutos. Elige el camino que te queda."
      }
      topRight={<BackToPanel me={me} />}
      footer={<AccountFooter me={me} />}
      aside={
        <PlatformCard
          title="Cada rutina, cumplida."
          text="Tu equipo arma los planes en la app. Tus clientes los cumplen y tú lo ves aquí."
        />
      }
    >
      <nav aria-label="Elige tu camino">
        <ul className="flex flex-col gap-3">
          {PATHS.map(({ path, title, text, icon: Icon }) => (
            <li key={path}>
              <Link
                to="/crear-organizacion"
                search={{ paso: 1, tipo: path }}
                className="group flex items-center gap-4 rounded-2xl border bg-card p-5 outline-none transition-[border-color,box-shadow] hover:border-primary hover:shadow-sm focus-visible:ring-3 focus-visible:ring-ring/50 sm:p-6"
              >
                <span className="flex size-12 shrink-0 items-center justify-center rounded-xl bg-primary-soft text-primary-soft-foreground">
                  <Icon className="size-6" aria-hidden />
                </span>
                <span className="flex min-w-0 flex-1 flex-col gap-1">
                  <span className="font-bold font-marca text-lg tracking-tight">{title}</span>
                  <span className="text-muted-foreground text-sm leading-relaxed">{text}</span>
                </span>
                <ChevronRightIcon
                  className="size-5 shrink-0 text-muted-foreground transition-transform group-hover:translate-x-0.5 group-hover:text-primary"
                  aria-hidden
                />
              </Link>
            </li>
          ))}
        </ul>
      </nav>
    </WizardLayout>
  )
}

// ── Paso 1: los datos ───────────────────────────────────────────────────────

/** Vista previa del teléfono, un poco más chica para que entre en la pantalla. */
function PreviewAside({
  caption,
  color,
  theme,
  name,
  logoUrl,
}: {
  caption: string
  color: string
  theme: "light" | "dark"
  name: string
  logoUrl: string | null
}) {
  return (
    <div className="sticky top-10 flex flex-col items-center gap-4">
      <div className="[zoom:0.82]">
        <PhonePreview color={color} theme={theme} orgName={name} logoUrl={logoUrl} />
      </div>
      <p className="flex items-center gap-1.5 text-muted-foreground text-sm">
        <SmartphoneIcon className="size-4" aria-hidden />
        {caption}
      </p>
    </div>
  )
}

function Details({ me, path, created, search }: { me: Me; path: Path; created: Membership | null; search: Search }) {
  return path === "gym" ? (
    <GymDetails me={me} created={created} search={search} />
  ) : (
    <ProfessionalDetails me={me} created={created} />
  )
}

/** Tras crear (o corregir) la organización: es la activa, se vuelve a pedir `/api/me` y se pasa a la marca. */
function useAfterCreate() {
  const queryClient = useQueryClient()
  const navigate = useNavigate({ from: "/crear-organizacion" })
  return async (org: Org, extra: Partial<Search> = {}) => {
    storeOrg(org.id)
    setActiveOrgId(org.id)
    // Lo que haya en caché es de otra organización (las claves no la llevan).
    queryClient.removeQueries({ predicate: (q) => q.queryKey[0] !== "me" })
    await refreshMe(queryClient).catch(() => null)
    navigate({ search: { paso: 2, tipo: pathOf(org), org: org.id, ...extra } })
  }
}

function GymDetails({ me, created, search }: { me: Me; created: Membership | null; search: Search }) {
  const uid = useId()
  const after = useAfterCreate()
  const save = useMutation({
    mutationFn: async (v: z.infer<typeof gymSchema>) => {
      const district = recognizedDistrict(v.district) ?? v.district.trim()
      if (created) {
        setActiveOrgId(created.org.id)
        return api<Org>("/api/orgs/current", { method: "PATCH", body: { name: v.name.trim(), district } })
      }
      const res = await api<{ org: Org }>("/api/onboarding/gym", {
        method: "POST",
        body: { name: v.name.trim(), district },
        org: false,
      })
      return res.org
    },
  })
  const form = useForm({
    defaultValues: {
      name: created?.org.name ?? "",
      district: created?.org.district ?? "",
    },
    validators: { onSubmit: gymSchema },
    onSubmit: async ({ value }) => {
      const org = await save.mutateAsync(value).catch(() => null)
      if (org) await after(org)
    },
  })

  return (
    <form.Subscribe selector={(s) => s.values.name}>
      {(name) => (
        <WizardLayout
          steps={STEPS.gym}
          current={1}
          title={created ? "Los datos de tu gym" : "Cuéntanos de tu gym"}
          subtitle={
            created
              ? `Ya creamos ${created.org.name}. Si algo quedó mal, corrígelo aquí.`
              : "Con esto lo creamos. Tus clientes lo verán así en la app."
          }
          topRight={<BackToPanel me={me} />}
          footer={created ? null : <AccountFooter me={me} />}
          aside={
            <PreviewAside
              caption="Así te verán tus clientes"
              color={created?.org.brand.color ?? "#ff5a1f"}
              theme={created?.org.brand.appTheme ?? "light"}
              name={name.trim() || "Tu gym"}
              logoUrl={fileUrl(created?.org.brand.logoUrl)}
            />
          }
          actions={
            <>
              {created ? null : (
                <Link
                  to="/crear-organizacion"
                  search={{}}
                  className={cn(buttonVariants({ variant: "ghost", size: "lg" }), "sm:-ml-3")}
                >
                  <ArrowLeftIcon />
                  Atrás
                </Link>
              )}
              <form.Subscribe selector={(s) => s.isSubmitting}>
                {(submitting) => (
                  <Button
                    type="submit"
                    form={`${uid}-form`}
                    size="lg"
                    className="sm:ml-auto sm:min-w-44"
                    disabled={submitting}
                  >
                    {submitting
                      ? created
                        ? "Guardando…"
                        : "Creando tu gym…"
                      : created
                        ? "Guardar y seguir"
                        : "Crear mi gym"}
                    {submitting ? null : <ArrowRightIcon data-icon="inline-end" />}
                  </Button>
                )}
              </form.Subscribe>
            </>
          }
        >
          <form
            id={`${uid}-form`}
            noValidate
            className="flex flex-col gap-5"
            onSubmit={(e) => {
              e.preventDefault()
              form.handleSubmit()
            }}
          >
            <form.Field name="name">
              {(field) => (
                <TextField
                  field={field}
                  label="Nombre del gym"
                  placeholder="Ej. Gym Titan"
                  autoComplete="organization"
                  hint="Como lo conocen tus clientes."
                  className="[&_input]:h-11"
                />
              )}
            </form.Field>
            <form.Field name="district">{(field) => <DistrictField field={field} />}</form.Field>
            <FormError message={save.isError ? errorMessage(save.error) : null} />
          </form>
        </WizardLayout>
      )}
    </form.Subscribe>
  )
}

const DISCIPLINES: { value: Discipline; title: string; text: string; icon: typeof DumbbellIcon }[] = [
  { value: "training", title: "Entrenamiento", text: "Armas rutinas", icon: DumbbellIcon },
  { value: "nutrition", title: "Nutrición", text: "Armas dietas", icon: SaladIcon },
]

function ProfessionalDetails({ me, created }: { me: Me; created: Membership | null }) {
  const uid = useId()
  const after = useAfterCreate()
  const firstName = me.user.name.trim().split(/\s+/)[0] ?? ""
  const save = useMutation({
    mutationFn: async (v: z.infer<typeof professionalSchema>) => {
      if (created) {
        setActiveOrgId(created.org.id)
        return api<Org>("/api/orgs/current", { method: "PATCH", body: { name: v.spaceName.trim() } })
      }
      const res = await api<{ org: Org }>("/api/onboarding/professional", {
        method: "POST",
        body: { spaceName: v.spaceName.trim(), disciplines: v.disciplines },
        org: false,
      })
      return res.org
    },
  })
  const form = useForm({
    defaultValues: {
      spaceName: created?.org.name ?? "",
      disciplines: (created?.disciplines ?? []) as Discipline[],
    },
    validators: { onSubmit: created ? professionalEditSchema : professionalSchema },
    onSubmit: async ({ value }) => {
      const org = await save.mutateAsync(value).catch(() => null)
      if (org) await after(org)
    },
  })

  return (
    <form.Subscribe selector={(s) => s.values.spaceName}>
      {(name) => (
        <WizardLayout
          steps={STEPS.profesional}
          current={1}
          title={created ? "Tu espacio" : "Tu espacio de trabajo"}
          subtitle={
            created
              ? `Ya creamos ${created.org.name}. Si el nombre quedó mal, corrígelo aquí.`
              : "Es el nombre que ven tus clientes en la app. Puede ser el tuyo o el de tu marca."
          }
          topRight={<BackToPanel me={me} />}
          footer={created ? null : <AccountFooter me={me} />}
          aside={
            <PreviewAside
              caption="Así te verán tus clientes"
              color={created?.org.brand.color ?? "#ff5a1f"}
              theme={created?.org.brand.appTheme ?? "light"}
              name={name.trim() || `Coach ${firstName}`}
              logoUrl={fileUrl(created?.org.brand.logoUrl)}
            />
          }
          actions={
            <>
              {created ? null : (
                <Link
                  to="/crear-organizacion"
                  search={{}}
                  className={cn(buttonVariants({ variant: "ghost", size: "lg" }), "sm:-ml-3")}
                >
                  <ArrowLeftIcon />
                  Atrás
                </Link>
              )}
              <form.Subscribe selector={(s) => s.isSubmitting}>
                {(submitting) => (
                  <Button
                    type="submit"
                    form={`${uid}-form`}
                    size="lg"
                    className="sm:ml-auto sm:min-w-44"
                    disabled={submitting}
                  >
                    {submitting
                      ? created
                        ? "Guardando…"
                        : "Creando tu espacio…"
                      : created
                        ? "Guardar y seguir"
                        : "Crear mi espacio"}
                    {submitting ? null : <ArrowRightIcon data-icon="inline-end" />}
                  </Button>
                )}
              </form.Subscribe>
            </>
          }
        >
          <form
            id={`${uid}-form`}
            noValidate
            className="flex flex-col gap-5"
            onSubmit={(e) => {
              e.preventDefault()
              form.handleSubmit()
            }}
          >
            <form.Field name="spaceName">
              {(field) => (
                <TextField
                  field={field}
                  label="Nombre de tu espacio"
                  placeholder={`Ej. Coach ${firstName}`}
                  autoComplete="organization"
                  className="[&_input]:h-11"
                />
              )}
            </form.Field>
            {created ? null : (
              <form.Field name="disciplines">
                {(field) => {
                  const error = fieldError(field)
                  const value = field.state.value as Discipline[]
                  return (
                    <fieldset
                      className="flex flex-col gap-2"
                      aria-describedby={error ? `${uid}-disciplines-error` : undefined}
                    >
                      <legend className="mb-1.5 font-semibold text-sm">¿Qué haces con tus clientes?</legend>
                      <div className="grid grid-cols-2 gap-2">
                        {DISCIPLINES.map(({ value: d, title, text, icon: Icon }) => {
                          const on = value.includes(d)
                          return (
                            <label
                              key={d}
                              className={cn(
                                "relative flex cursor-pointer flex-col gap-2 rounded-xl border bg-card p-4 transition-colors has-focus-visible:ring-3 has-focus-visible:ring-ring/50",
                                on ? "border-primary bg-primary-soft" : "border-input hover:border-input-border",
                              )}
                            >
                              <input
                                type="checkbox"
                                className="sr-only"
                                checked={on}
                                onChange={() => field.handleChange(on ? value.filter((x) => x !== d) : [...value, d])}
                              />
                              <span
                                aria-hidden
                                className={cn(
                                  "absolute top-3 right-3 flex size-5 items-center justify-center rounded-md border",
                                  on
                                    ? "border-primary bg-primary-fill text-primary-fill-foreground"
                                    : "border-input bg-background",
                                )}
                              >
                                {on ? <CheckIcon className="size-3.5" strokeWidth={3} /> : null}
                              </span>
                              <Icon
                                className={cn("size-5", on ? "text-primary-soft-foreground" : "text-muted-foreground")}
                                aria-hidden
                              />
                              <span className="flex flex-col">
                                <span className={cn("font-bold text-sm", on && "text-primary-soft-foreground")}>
                                  {title}
                                </span>
                                <span className="text-muted-foreground text-xs">{text}</span>
                              </span>
                            </label>
                          )
                        })}
                      </div>
                      {error ? (
                        <p id={`${uid}-disciplines-error`} role="alert" className="text-danger text-xs">
                          {error}
                        </p>
                      ) : (
                        <p className="text-muted-foreground text-xs">Si haces las dos, marca las dos.</p>
                      )}
                    </fieldset>
                  )
                }}
              </form.Field>
            )}
            <FormError message={save.isError ? errorMessage(save.error) : null} />
          </form>
        </WizardLayout>
      )}
    </form.Subscribe>
  )
}

// ── Paso 2: la marca ────────────────────────────────────────────────────────

function BrandStep({ search }: { search: Search }) {
  const { org } = useOrg()
  const navigate = useNavigate({ from: "/crear-organizacion" })
  const update = useUpdateOrg()
  const path = pathOf(org)
  const [color, setColor] = useState(org.brand.color)
  const [theme, setTheme] = useState<"light" | "dark">(org.brand.appTheme)
  const dirty = color !== org.brand.color || theme !== org.brand.appTheme
  const last = path === "profesional"
  const logo = fileUrl(org.brand.logoUrl)

  function next() {
    if (last) navigate({ to: "/" })
    else navigate({ search: { paso: 3, tipo: path, org: org.id } })
  }

  function saveAndNext() {
    if (!dirty) return next()
    update.mutate(
      { brandColor: color, appTheme: theme },
      {
        onSuccess: () => {
          toast.success("Marca guardada", { id: ALTA_AVISO })
          next()
        },
      },
    )
  }

  const preview = <PhonePreview color={color} theme={theme} orgName={org.name} logoUrl={logo} />

  return (
    <WizardLayout
      steps={STEPS[path]}
      current={2}
      title="Ponle tu marca"
      subtitle="Tus clientes verán la app con tu logo y tu color. Puedes cambiarlo cuando quieras desde Marca."
      aside={
        <div className="sticky top-10 flex flex-col items-center gap-4">
          <div className="[zoom:0.82]">{preview}</div>
          <p className="flex items-center gap-1.5 text-muted-foreground text-sm">
            <SmartphoneIcon className="size-4" aria-hidden />
            Así se ve la app de tus clientes
          </p>
        </div>
      }
      actions={
        <>
          <Link
            to="/crear-organizacion"
            search={{ paso: 1, tipo: path, org: org.id }}
            className={cn(buttonVariants({ variant: "ghost", size: "lg" }), "sm:-ml-3")}
          >
            <ArrowLeftIcon />
            Atrás
          </Link>
          <Button variant="ghost" size="lg" className="text-muted-foreground sm:ml-auto" onClick={next}>
            Omitir por ahora
          </Button>
          <Button size="lg" className="sm:min-w-44" onClick={saveAndNext} disabled={update.isPending}>
            {update.isPending ? "Guardando…" : last ? "Guardar y terminar" : "Guardar y seguir"}
            {update.isPending ? null : <ArrowRightIcon data-icon="inline-end" />}
          </Button>
        </>
      }
    >
      <div className="flex flex-col gap-6">
        <LogoField hint="PNG, JPG, WebP o SVG, hasta 10 MB. Se ve mejor si es cuadrado." toastId={ALTA_AVISO} />
        <ColorField value={color} onChange={setColor} />
        <AppThemeField value={theme} onChange={setTheme} />
        <section aria-label="Vista previa" className="flex flex-col items-center gap-3 lg:hidden">
          <div className="[zoom:0.64]">{preview}</div>
          <p className="text-muted-foreground text-sm">Así se ve la app de tus clientes</p>
        </section>
        <FormError message={update.isError ? errorMessage(update.error) : null} />
      </div>
    </WizardLayout>
  )
}

// ── Paso 3: el equipo ───────────────────────────────────────────────────────

const HOW: { icon: typeof MailIcon; title: string; text: string }[] = [
  { icon: MailIcon, title: "Les llega un correo", text: "Con un enlace para unirse. Vence en 7 días." },
  { icon: UserPlusIcon, title: "Crean su cuenta", text: "Con ese mismo correo, aquí o en la app." },
  {
    icon: SmartphoneIcon,
    title: "Suman a sus clientes",
    text: "Desde la app los invitan y les arman rutinas y dietas.",
  },
]

function TeamStep({ search }: { search: Search }) {
  const { org } = useOrg()
  const navigate = useNavigate()
  return (
    <WizardLayout
      steps={STEPS.gym}
      current={3}
      title="Invita a tu equipo"
      subtitle={`Tus entrenadores y nutricionistas reciben un correo para unirse a ${org.name}.`}
      aside={
        <div className="sticky top-10 flex flex-col gap-5 rounded-2xl border bg-card p-6">
          <h2 className="font-bold font-marca text-lg tracking-tight">Así se suman</h2>
          <ol className="flex flex-col gap-5">
            {HOW.map(({ icon: Icon, title, text }, i) => (
              <li key={title} className="flex gap-3.5">
                <span className="relative flex size-9 shrink-0 items-center justify-center rounded-full bg-primary-soft text-primary-soft-foreground">
                  <Icon className="size-4" aria-hidden />
                  <span className="sr-only">{i + 1}.</span>
                </span>
                <span className="flex flex-col gap-0.5">
                  <span className="font-bold text-sm">{title}</span>
                  <span className="text-muted-foreground text-sm leading-relaxed">{text}</span>
                </span>
              </li>
            ))}
          </ol>
          <p className="border-t pt-4 text-muted-foreground text-xs leading-relaxed">
            A los administradores los invitas después, desde Equipo.
          </p>
        </div>
      }
      actions={
        <>
          <Link
            to="/crear-organizacion"
            search={{ paso: 2, tipo: "gym", org: org.id }}
            className={cn(buttonVariants({ variant: "ghost", size: "lg" }), "sm:-ml-3")}
          >
            <ArrowLeftIcon />
            Atrás
          </Link>
          <FinishButton onFinish={() => navigate({ to: "/" })} />
        </>
      }
    >
      <TeamInvites />
    </WizardLayout>
  )
}

/** «Lo hago después» mientras no invitó a nadie; luego, «Ir a mis reportes». */
function FinishButton({ onFinish }: { onFinish: () => void }) {
  const invitations = useInvitations()
  const team = useTeam()
  const any =
    pendingProfessionals(invitations.data ?? []).length > 0 ||
    (team.data ?? []).some((m) => m.role === "trainer" || m.role === "nutritionist")
  return any ? (
    <Button size="lg" className="sm:ml-auto sm:min-w-44" onClick={onFinish}>
      Ir a mis reportes
      <ArrowRightIcon data-icon="inline-end" />
    </Button>
  ) : (
    <Button variant="outline" size="lg" className="sm:ml-auto" onClick={onFinish}>
      Lo hago después
    </Button>
  )
}
