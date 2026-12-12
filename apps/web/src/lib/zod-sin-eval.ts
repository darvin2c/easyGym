// Zod 4 compila validadores con `Function` si puede, y para saberlo lo prueba: con la CSP del panel
// (vite.cabeceras.ts, sin eval) esa prueba es una violación. Se importa primero en main.tsx.
import { z } from "zod"

z.config({ jitless: true })
