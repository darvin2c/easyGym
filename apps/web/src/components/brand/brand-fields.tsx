import { normalizeBrandColor } from "@easygym/shared"
import { ImageUpIcon, Trash2Icon } from "lucide-react"
import { type DragEvent, useEffect, useRef, useState } from "react"
import { toast } from "sonner"
import { FormError } from "@/components/form"
import { Button } from "@/components/ui/button"
import { Input } from "@/components/ui/input"
import { errorMessage, fileUrl } from "@/lib/api"
import { brandWarning, SUGGESTED_COLORS } from "@/lib/brand"
import { useDeleteLogo, useUploadLogo } from "@/lib/queries"
import { useOrg } from "@/lib/session"
import { cn } from "@/lib/utils"

/*
 * Los campos de la marca (Marca y el alta de la organización): logo, color y fondo de la app de los clientes.
 * Trabajan sobre la organización activa (`useOrg`).
 */

const LOGO_TYPES = ["image/png", "image/jpeg", "image/webp", "image/svg+xml", "image/heic"]
const MAX_LOGO = 10 * 1024 * 1024

export function logoProblem(file: File): string | null {
  if (!LOGO_TYPES.includes(file.type)) return "Usa una imagen PNG, JPG, WebP o SVG."
  if (file.size > MAX_LOGO) return "La imagen pesa más de 10 MB."
  return null
}

/**
 * El logo se guarda al elegirlo (o al soltarlo); se quita con el tacho. `toastId`: los avisos reemplazan al
 * aviso con ese id (en el alta, para que no se apilen).
 */
export function LogoField({ hint, toastId }: { hint?: string; toastId?: string }) {
  const { org } = useOrg()
  const upload = useUploadLogo()
  const remove = useDeleteLogo()
  const input = useRef<HTMLInputElement>(null)
  const [problem, setProblem] = useState<string | null>(null)
  const [over, setOver] = useState(false)
  const logo = fileUrl(org.brand.logoUrl)

  function send(file: File | undefined) {
    if (!file) return
    const p = logoProblem(file)
    setProblem(p)
    if (p) return
    upload.mutate(file, { onSuccess: () => toast.success("Logo guardado", { id: toastId }) })
  }

  function onDrop(e: DragEvent) {
    e.preventDefault()
    setOver(false)
    send(e.dataTransfer.files[0])
  }

  return (
    <div className="flex flex-col gap-1.5">
      <span className="font-bold text-sm">Logo</span>
      <div className="flex items-center gap-3">
        <button
          type="button"
          onClick={() => input.current?.click()}
          onDragOver={(e) => {
            e.preventDefault()
            setOver(true)
          }}
          onDragLeave={() => setOver(false)}
          onDrop={onDrop}
          disabled={upload.isPending}
          className={cn(
            "flex h-[88px] flex-1 items-center justify-center gap-2 rounded-xl border border-input-border border-dashed bg-muted px-3 text-muted-foreground text-sm outline-none focus-visible:ring-3 focus-visible:ring-ring/50",
            over && "border-primary bg-primary-soft",
          )}
        >
          {logo ? (
            <img src={logo} alt={`Logo de ${org.name}`} className="max-h-16 max-w-full object-contain" />
          ) : (
            <>
              <ImageUpIcon className="size-4 shrink-0" aria-hidden />
              {upload.isPending ? "Subiendo…" : "Suelta aquí el logo o toca para elegirlo"}
            </>
          )}
        </button>
        {logo ? (
          <Button
            type="button"
            variant="outline"
            size="icon"
            aria-label="Quitar logo"
            disabled={remove.isPending}
            onClick={() =>
              remove.mutate(undefined, { onSuccess: () => toast.success("Logo quitado", { id: toastId }) })
            }
          >
            <Trash2Icon />
          </Button>
        ) : null}
      </div>
      <input
        ref={input}
        type="file"
        accept={LOGO_TYPES.join(",")}
        className="sr-only"
        aria-label="Elegir logo"
        onChange={(e) => {
          send(e.target.files?.[0])
          e.target.value = ""
        }}
      />
      {hint && !problem && !upload.isError && !remove.isError ? (
        <p className="text-muted-foreground text-xs">{hint}</p>
      ) : null}
      <FormError
        message={
          problem ?? (upload.isError ? errorMessage(upload.error) : remove.isError ? errorMessage(remove.error) : null)
        }
      />
    </div>
  )
}

/** Los 12 colores sugeridos y uno propio (selector o código). */
export function ColorField({
  value,
  onChange,
  legend = "Color de la marca",
}: {
  value: string
  onChange: (hex: string) => void
  legend?: string
}) {
  const [hexText, setHexText] = useState(value)
  // Si el color cambia desde fuera (una muestra, «de fábrica»), el código lo sigue.
  useEffect(() => {
    setHexText((t) => (normalizeBrandColor(t) === value ? t : value))
  }, [value])
  const warning = brandWarning(value)

  return (
    <fieldset className="flex flex-col gap-2.5">
      <legend className="mb-2.5 font-bold text-sm">{legend}</legend>
      <div className="flex flex-wrap items-center gap-1.5">
        {SUGGESTED_COLORS.map((s) => {
          const on = s.hex === value
          return (
            <button
              key={s.hex}
              type="button"
              aria-label={s.label}
              aria-pressed={on}
              title={s.label}
              onClick={() => onChange(s.hex)}
              className="relative flex size-9 items-center justify-center rounded-full border-2 border-card outline-none focus-visible:ring-3 focus-visible:ring-ring/50"
              style={{
                background: s.hex,
                boxShadow: on ? "0 0 0 2px var(--foreground)" : "0 0 0 1px var(--input)",
              }}
            />
          )
        })}
      </div>
      <div className="flex flex-wrap items-center gap-2.5 text-[13px] text-muted-foreground">
        <input
          type="color"
          value={value}
          aria-label="Elegir otro color"
          onChange={(e) => onChange(e.target.value.toLowerCase())}
          className="size-9 cursor-pointer rounded-lg border border-input-border bg-background p-0.5"
        />
        Otro color ·
        <Input
          aria-label="Código del color"
          value={hexText}
          onChange={(e) => {
            setHexText(e.target.value)
            const hex = normalizeBrandColor(e.target.value)
            if (hex) onChange(hex)
          }}
          className="h-8 w-28 font-bold uppercase tabular-nums"
        />
      </div>
      {warning ? (
        <p aria-live="polite" className="rounded-lg bg-warning-soft px-3 py-2.5 text-[13px] text-warning leading-snug">
          {warning}
        </p>
      ) : null}
    </fieldset>
  )
}

/** Fondo de la app de los clientes: claro u oscuro. */
export function AppThemeField({
  value,
  onChange,
  legend = "Fondo de la app de tus clientes",
}: {
  value: "light" | "dark"
  onChange: (theme: "light" | "dark") => void
  legend?: string
}) {
  return (
    <fieldset className="flex flex-col gap-2">
      <legend className="mb-2 font-bold text-sm">{legend}</legend>
      <div className="grid grid-cols-2 gap-2">
        {(
          [
            ["light", "Claro", "#f4f4f4", "#d4d4d4"],
            ["dark", "Oscuro", "#111111", "#303030"],
          ] as const
        ).map(([key, text, swatch, edge]) => (
          <button
            key={key}
            type="button"
            aria-pressed={value === key}
            onClick={() => onChange(key)}
            className={cn(
              "flex h-12 items-center justify-center gap-2 rounded-lg bg-background font-bold text-sm outline-none focus-visible:ring-3 focus-visible:ring-ring/50",
              value === key ? "border-2 border-primary" : "border border-input",
            )}
          >
            <span className="size-[18px] rounded-md" style={{ background: swatch, border: `1px solid ${edge}` }} />
            {text}
          </button>
        ))}
      </div>
    </fieldset>
  )
}
