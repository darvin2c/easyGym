# Rutina Club — diseño de la API con IA (v2, propuesta)

Diseño de datos y endpoints para el producto del 10 de diciembre de 2026 (`docs/PRODUCTO.md`), con el prototipo aprobado como referencia (`apps/prototipo-ia` en la rama `prototipo-ia`, dirección B «Mesa de trabajo»). Aprobado e implementándose por fases (ver «Estado de la implementación»). Cuando esté todo, lo que aquí queda fijado pasa a `docs/API.md` y este archivo se borra.

**Estado de la implementación.** Fase 1 (§2, §3) y fase 2 (§1, §4, §5, §18): integradas. **Fase 3 (§6, §7, §11, avisos del §19): implementada**, con estas precisiones:

- **Hilos `adjust_routine` y `adjust_diet` (D19).** `POST /api/ai/threads` con un cliente que tiene plan vigente: el borrador v1 es el plan tal cual (`cause: "restore"`, `draft.base` = el plan y su versión; los `key` de los días y los `rowId` son los ids reales). Con `request`, el chat lo aplica enseguida. Sin plan vigente (o una dieta «legado», por intercambios) → 400 con `details.reason: "NO_PLAN"`. Aprobar aplica en el sitio: mismo plan, `version + 1`, las filas sin cambios conservan su id y las cambiadas entran con uno nuevo; si el plan ya no está activo o cambió de versión → 409 `SUPERSEDED`.
- **Vigilante (§6.2).** Las 8 reglas de la tabla, deterministas, sobre las sesiones de las últimas 5 semanas, los check-ins y el registro de comidas. Una fila solo se juzga si aparece en las 2 sesiones (una fila nueva no tiene historia). `food_off_plan` acerca la meta de kcal a lo que come (como mucho ±150 kcal). Los cambios de kcal usan el mismo motor que «cambiar las kcal» del chat: pasos de 50, nunca bajo el piso absoluto, porciones resueltas otra vez con la proteína de la meta. `weight_fast` además abre la señal `perdida_rapida` (la cierra el profesional, como las demás). Pasada completa a las 03:00 en la zona de cada espacio y por evento (fin de entrenamiento, check-in, mensaje del cliente) con 10 minutos de espera; con dolor claro, `pain_reported` corre en el momento. Lo de riesgo (`priority: "risk"`) entra aunque el cliente ya tenga 3 pendientes. El `dedupeKey` es único solo entre pendientes; las de un pedido usan `request:<id>`.
- **Versiones.** Toda versión nueva de un plan (aprobar una propuesta o un ajuste, o un `PUT` a mano, que ahora sube `version`) y todo plan nuevo que reemplaza al anterior dejan `superseded` las propuestas pendientes armadas sobre la versión vieja. Las del vigilante se recalculan en su próxima pasada; las de un pedido que sigue esperando se rearman enseguida sobre el plan nuevo (el pedido apunta a la tarjeta nueva).
- **Propuestas (§6.4).** `approve` es idempotente por estado: aprobar una ya aprobada devuelve lo mismo (la `idempotencyKey` se valida, 8 a 100 caracteres, pero no se guarda). Otros 409: `EXPIRED`, `SUPERSEDED`, `SAFETY_BLOCK`, `NOT_PENDING`. Los cambios «solo por hoy» crean o reemplazan el `plan_override` de esa fecha. **Editar** una propuesta «solo por hoy» abre un hilo `adjust_routine`; al aprobarlo, el cambio sigue siendo de ese día (override, el plan no cambia de versión) y el pedido queda aprobado con la nota. Si la propuesta ya no está pendiente → 409 con su `reason`.
- **Pedidos de cambio (§7).** La alternativa se arma sobre el día que toca esa fecha (el de ese día de la semana o el que sigue al último hecho), con reglas sobre el texto: equipo («no tengo barra», «solo mancuernas», «en casa con banda»), minutos («30 minutos», «media hora») y la articulación que detecta Jev. Un texto con «siempre» o «de ahora en adelante» pide un cambio permanente. Con alarma, la propuesta queda `blocked_risk`, sin alternativa: aparece en el mazo con `priority: "risk"`, no se aprueba (409) y el profesional la cierra con `discard` y una nota («Te escribo por el chat.» si no escribe nada); al vencer, el cliente no recibe «Hoy sigue tu plan normal». D6 se aplica solo si **todas** las filas cambiadas son reemplazos (si alguna se quita, decide el profesional); el profesional recibe `plan_auto_adjusted`. `typicalResponseMinutes` es la mediana de sus últimas 20 decisiones (null sin historia; lo aplicado solo no cuenta). Al llegar al tope de 3 abiertos → 429. Sin rutina activa → 400 («Escríbele a tu profesional por el chat»), pero el texto se revisa antes: una alarma avisa igual al equipo.
- **Mi plan.** `GET /api/me/plan` suma `today: { date, routineDayId, override: { label, rows } | null }`. `POST /api/workouts` con el día del override usa sus filas (ids `ovr_…`).
- **Textos IA (§11).** La respuesta sugerida usa el tema que elige Jev (entrenamiento, dieta, horario, ánimo u otro) y una plantilla que Luna reescribe; con dolor pide prudencia y con alarma va la plantilla médica fija. `Checkin.aiSummary` solo llega al equipo. `risk_flag` sale por push aunque la persona haya apagado el push. El resultado de la detección de dolor queda guardado por texto (`ai_cache`) y lo usan la sugerencia y el resumen.
- **Inicio (§6.4).** «Tu día» usa la hora del recordatorio de entrenamiento o, si no, `timeOfDay` de la ficha (temprano 07:00, mediodía 12:30, tarde 17:00, noche 20:00); una sesión planeada sin empezar 3 horas después de su hora es `workout_missed`. El resumen del día se rehace si sus números cambian o pasó 1 hora. Su `facts.attention` cuenta personas, no cosas («3 clientes necesitan tu atención»), como Inicio agrupa la atención por cliente.
- **Reemplazos (regla dura).** Todo reemplazo de un ejercicio (chat, pedidos, vigilante, `GET …/alternatives`) trabaja el **mismo músculo principal** y le sirve al cliente. Primero, el mismo patrón; si no hay, un patrón compatible del mismo músculo (p. ej. extensión de cuádriceps → sentadilla goblet), que el porqué marca «(parecido, no igual)»; el vigilante, al cambiar por estancamiento, solo usa el mismo patrón. Quitar es el último recurso: en un pedido la fila se quita (y el porqué lo dice), en el chat Luna pregunta «¿Lo quito?» con un chip. Las dominadas y los ejercicios colgados son equipo «otro» (barra fija). En un pedido por dolor, lo que todavía usa esa articulación (carga 1) queda con un aviso `PAIN_REVIEW` (`severity: "warn"`, «Revisa: dolor de hombro…») y nunca se aprueba solo. Orden: el equipo que el cliente dijo tener («solo mancuernas»), luego sin equipo, luego la misma familia y el nivel más parecido; en los pedidos, Jev elige entre los 5 primeros con el texto del pedido. Regla en `packages/shared/src/ai/swap.ts`; tabla de revisión en `docs/REEMPLAZOS.md`.
- **Ajustes, lo que vio la app.**
  - Un pedido que no nombra la fila («déjalo igual pero con 4 series») va a la única que cambió respecto del plan base (versión 1), o a la única del día pedido. Solo pregunta «¿Sobre qué ejercicio…?» si hay más de una posible.
  - Los números de series, repeticiones y descanso los lee una regla («4 series», «10 a 12 repeticiones», «90 segundos de descanso»).
  - `POST /api/ai/threads/:id/client-note` en un `adjust_*` cuenta el cambio: «Hola Sofía, ajusté tu rutina: dejé el press de banca en 4 series (Día A)…»; sin cambios dice «la dejamos como está».
  - En ajustes y propuestas, `warnings` trae solo lo que trae el cambio: un aviso que el plan base ya tenía en la misma fila y con el mismo código no aparece ni hay que aceptarlo. Los bloqueos y `PAIN_REVIEW` se quedan siempre.
- **`GET /api/exercises/:id`** (nuevo, 🏢, cualquier rol, clientes incluidos) → `Exercise` con técnica y músculos. Sirve un ejercicio del catálogo o del espacio, también uno archivado, porque un plan o un día cambiado pueden seguir usándolo. Uno de otro espacio → 404.
- **Porqué y nota de las propuestas.** En un pedido, `why` empieza por lo que pidió el cliente («Pidió entrenar con mancuernas el Día A: …»); Luna no puede excusarse por datos que faltan. Toda propuesta (pedido o ajuste del vigilante) trae en `clientNote` el **borrador** de la nota al cliente («Hola Sofía, ajusté tu Día A…»), escrito por Luna: la app lo muestra editable; `approve` con `clientNote` lo reemplaza y sin `clientNote` envía el borrador.
- **Redacción.** Los días de las rutinas con IA traen `name` («Día A») y `focus` («Cuerpo completo A») por separado (`routine_days.focus`). `alternatives[].detail` es la etiqueta del equipo en español. La pregunta por lo que falta es una pregunta («Antes de armar la rutina, ¿tiene alguna lesión o dolor?»).
- `fromTemplateId` vale con cliente. En una rutina, el borrador sale de la versión aprobada de la plantilla (o de sus filas, si se hizo a mano), y cada fila que la seguridad del cliente excluye se cambia por la mejor del mismo patrón (o de uno parecido, como al generar), conservando series, repeticiones y descanso. Si no hay ninguna, la fila se quita. La versión 1 queda con `cause: "template"` y los `RowChange` contra la plantilla.
- `fromTemplateId` queda guardado en el hilo (`ai_threads.template_id`): si la primera corrida solo pregunta lo que falta, la que genera después igual parte de la plantilla.
- **Plantillas de dieta sin cliente (D12).** `POST /api/ai/threads { kind: "diet", clientId: null }` arma la dieta con una meta de kcal de referencia, sin cuerpo:
  - La meta se toma del borrador si ya hay uno, de la respuesta a la pregunta o de un número del pedido («plantilla de 1 800 kcal»). Solo vale entre `TEMPLATE_KCAL_MIN` (1200) y `TEMPLATE_KCAL_MAX` (4000).
  - Sin meta, la corrida no genera y pregunta «¿Para unas cuántas kcal armo la plantilla?»: `question` con `field: "templateKcal"`, chips 1500, 1800, 2000, 2200 y 2500 kcal (`value` numérico) y `canAskClient: false`. Se responde con `POST …/messages { body, answer: { field: "templateKcal", value } }` (número o texto con el número); fuera de rango → 400. La respuesta queda en la pregunta (`answered: true`, `value`). Otro `answer.field` en un hilo sin cliente → 400.
  - Los macros son de referencia (`referenceTargets`): 25 % de la energía en proteína (30 % si el pedido dice bajar o ganar), 30 % en grasa y el resto en carbohidratos. El pedido también puede decir vegetariana o vegana y «sin lactosa», «sin gluten» u otro alérgeno.
  - `DietDraft.energy` queda `{ method: "referencia", bmr: null, tdee: null, adjustmentPct: 0, label: "Referencia" }` y el nombre es «Plantilla · 1800 kcal». De la seguridad solo aplica el piso más bajo (1200) y las alergias pedidas; lo personal se revisa al usarla.
  - El chat puede mover la meta («súbela a 1700 kcal»): los macros vuelven a ser de referencia.
  - Al aprobar se guarda en `diets` con `isTemplate: true`, sin cliente y sin activar.
- `fromTemplateId` con una dieta: debe ser una plantilla de dieta del espacio (otra cosa → 404) y tener alimentos de la tabla (solo menú de ejemplo → 400 con `reason: "TEMPLATE_WITHOUT_FOODS"`).
  - Si a la ficha le falta lo necesario, primero se pregunta, como siempre.
  - Luego el borrador conserva las comidas (con su nombre, hora y `rowId`) y los alimentos de la plantilla, con las porciones resueltas otra vez (§5.4) para la meta de **este** cliente, calculada con su ficha. Cada comida conserva su parte de las kcal de la plantilla.
  - Un alimento que no le sirve (alergia, su forma de comer, no le gusta, o que ya no está en la tabla) se cambia por el del mismo grupo con kcal por 100 g más parecidas; si no hay, se quita. El `why` lo cuenta.
  - Las porciones van de ½ a 2 veces la casera: si su meta está muy lejos de la de la plantilla, el total no llega y el `why` pide revisar las porciones.
  - La versión 1 queda con `cause: "template"`.
- **Ejercicios y alimentos propios (§5.6):** `POST` y `PATCH /api/exercises` aceptan `safety: { pattern, jointLoad, impact, timed, stance, freeWeight? }` (en `jointLoad` las articulaciones que faltan valen 0). `POST /api/foods` y el nuevo `PATCH /api/foods/:id` (solo los del espacio) aceptan `safety: { allergens, planner, diet?, mealTypes?, defaultPortion? }`. `Exercise` y `Food` traen `safety` (`null` = `UNTAGGED`: la IA nunca lo elige). **Por ahora es opcional, no obligatorio**: se vuelve obligatorio cuando el panel y la app los manden, para no romper los formularios de hoy. Un ejercicio archivado queda sin datos para la IA.
- Editar conversando (§4.5) tiene todas las operaciones de la tabla. Los números del pedido («4 días», «30 minutos», «1450 kcal», «a las 8 de la noche») y la letra del día («Día B») los lee una regla y se acotan: días de 2 a 6; minutos 20, 30, 40, 45, 50, 60, 75 o 90; kcal en pasos de 50 y nunca bajo `KCAL_FLOOR`. Si el número no viene, la IA pregunta y no cambia nada. `change_days` y `change_session_time` regeneran la rutina; `change_kcal`, `add_meal` y `remove_meal` vuelven a resolver las porciones con los mismos alimentos (§5.4).
- Tope diario de generaciones por persona: `AI_DAILY_GENERATIONS` (por defecto 40). Al pasarse, 429 con `Retry-After`.
- Variables: `AI_MODE=simulado`, `AI_SIM_DELAY_MS`, `AI_RUN_CONCURRENCY` (por defecto 2), `OPENAI_TEXT_MODEL`.

**Fase 4 (§9, avisos `hire_request`, `hire_decided` y `review_received` del §19): implementada**, con estas precisiones:

- **Perfil (§9.1).** `PUT /api/me/pro-profile` crea o reemplaza el perfil entero. Las disciplinas tienen que ser las suyas en algún espacio. `hireOrgId` vale si es un espacio `trainer` del que es owner, o un `gym` con `catalogEnabled` donde trabaja; si no → 400. `districts` acepta los 50 distritos de Lima y Callao por nombre («Surco», «Jesús María») y se guardan como clave (`santiago_de_surco`). Distrito desconocido → 400. Un perfil oculto solo lo ve su dueño.
- **Búsqueda (§9.2).** Aparece quien es `visible`, acepta clientes y cuyo `hireOrgId` todavía puede recibir clientes: si el gym apaga el catálogo, o el profesional sale de él, deja de aparecer sin tocar su perfil. Si se borra el espacio, `acceptsClients` pasa a `false`. Paginación con `X-Next-Cursor`. Las fórmulas viven en `packages/shared/src/catalog-score.ts`, con pruebas sobre números exactos. Los centroides están en `packages/shared/src/districts.ts`: los polígonos del IGN, con la fuente en el archivo. `distanceKm` es la distancia al distrito más cercano donde atiende en persona.
- **Solicitudes (§9.3).** Solo puede pedir quien tiene espacio `personal`, y no a sí mismo ni a un espacio donde ya está activo. Hay una pendiente por persona (índice único parcial): la segunda → 409 `PENDING_EXISTS`. La solicitud la ve y la decide la persona a quien va; el owner y el admin de ese espacio la ven, pero no la deciden. Aceptar reclama la solicitud con `UPDATE … WHERE status = 'pending'`: dos aceptaciones a la vez no traspasan dos veces (la segunda → 409 `NOT_PENDING`). Una vencida → 409 `EXPIRED`. El vencimiento a los 7 días corre en el job de cada 10 minutos. Extra: `GET /api/hire-requests/:id`. `Inbox.hireRequests` trae las pendientes.
- **Hilo corto de la solicitud.** Mientras está `pending`: el profesional en `GET|POST /api/hire-requests/:id/messages` (🏢; escribe solo la persona a quien va; owner y admin leen) y quien pidió en `GET|POST /api/me/hire-requests/:id/messages`. `{ body (1–1000) }` → 201 `HireMessage { id, author: { id, name }, mine, body, createdAt }`; la lista va en orden de llegada. Decidida → 409 `CLOSED` (con `status`); tope de 40 mensajes → 409 `THREAD_FULL`. Cada mensaje avisa al otro (`message`, `data.hireRequestId`) y al profesional le refresca `Inbox.hireRequests`.
- **`HireRequest.aiSummary`.** Resumen de Luna para el profesional, sin nombres ni diagnósticos (`purpose: "hire_summary"`): objetivo, articulaciones activas a cuidar, señales de riesgo abiertas y, si compartió el historial, cuántas veces entrenó y su cumplimiento. Se escribe al crear la solicitud; si la IA falla, queda la plantilla; si todo falla, `null`.
- **Snapshot.** `profile` y `riskSignals` van siempre, porque son de la persona (†). `sessions`, `compliancePct` y `plan` solo van con `shareHistory`; sin él valen 0, `null` y `[]`.
- **Traspaso (§9.5).** Se hace en una transacción con la aceptación (`services/hire.ts`, `handover`). Un cliente que vuelve reusa su fila (`active`, `origin: "catalog"`), y su plan anterior en el destino deja de estar vigente. El vigente que trae llega con la propuesta `review_inherited_plan` (`source: "catalog"`, vence a los 30 días, fuera del tope de 3). Aprobarla solo marca el plan como revisado (`approvedBy`): no sube la versión, no avisa al cliente y no lleva nota. En el espacio personal, las propuestas pendientes quedan `superseded` y los pedidos abiertos, `canceled`. Las asignaciones pasan por `client_assignments`.
- **Vuelta al espacio personal (§9.5)** por cualquier camino: el cliente se va (`POST /api/me/leave`), el profesional lo pasa a `inactive` (`PATCH /api/clients/:id`) o se borra el espacio del profesional. Solo si el personal estaba en pausa por la última contratación aceptada y solo desde el espacio de esa contratación: alguien que además es cliente de un gym no vuelve al personal cuando el gym lo da de baja. Si el profesional ya lo había pasado a inactivo, `leave` solo hace la vuelta.
- **Dejar (`POST /api/me/leave`)** → `{ personalOrgId, plans: [{ kind, cutRows }] }`:
  - En el espacio del profesional, el cliente queda inactivo con todo su historial, y sus asignaciones, propuestas y pedidos se cierran.
  - Si tiene espacio personal, se reactiva y recibe una **copia** del historial: entrenamientos con sus series, check-ins, comidas y fotos, con los archivos duplicados. Los archivos se copian primero; si la transacción falla, se borran las copias.
  - Las copias llevan `copied_from_org_id`. Al volver a ese mismo espacio, la copia se borra, porque el original sigue allá. Así, ir y volver no duplica nada.
  - El plan vigente se copia revalidado como directo. Se quitan las filas que el directo no puede tener, como un ejercicio propio del espacio del profesional (`NOT_IN_CATALOG`) o una carga articular que bloquea, y `cutRows` dice cuántas fueron. Si lo que bloquea es el plan entero, no se copia.
- **Reseñas (§9.6):**
  - Los 14 días se cuentan con `client_assignments`, en cualquier espacio y con el tramo más largo por persona. Antes de eso `canWriteAt` dice desde cuándo se puede puntuar, y puntuar → 403 `TOO_SOON`. Una vez al mes; antes → 409 `COOLDOWN` con `canWriteAt`.
  - Lo público nunca lleva el id del autor, solo «Lucía F.», y solo muestra reseñas publicadas.
  - La moderación quita los nombres del autor y del profesional antes de ir a Jev (`purpose: "review_moderate"`). Un teléfono o un correo se retiene y va a la cola sin preguntar. Si Jev falla, la reseña queda retenida y en la cola (falla cerrado).
  - `Reviewable.prompt`: mostrar la tarjeta «¿Cómo te va con Karla?» desde los 14 días como cliente, con la relación vigente y sin reseña.
  - Editar una reseña o decidirla en la cola borra sus reportes.
  - El `rating` es el promedio simple de las publicadas (una por persona) y se recalcula al publicar, retener, quitar o borrar una cuenta.
  - Los demás números son de los últimos 90 días y se calculan una vez al día, en el job del cobro. `responseMedianMinutes` es la mediana entre el primer mensaje del cliente sin respuesta y la respuesta del profesional.
  - `GET /api/admin/reviews` agrega a cada `Review` `professional`, `queued`, `reports` y `moderation` (puntajes de Jev). Nadie decide sobre una reseña suya, ni como autor ni como profesional.
- **Borrado (§17.3).** `delete-user` borra las solicitudes (enviadas o recibidas), las reseñas escritas y recibidas, los reportes y el perfil con sus números, y recalcula el rating de a quien puntuó.

**Entrenador IA del usuario directo (§8): implementado**, con estas precisiones:

- **Acceso.** Todas las rutas son 🏢 con el espacio `personal` y rol `client`; otro espacio → 403. Si su personal está en pausa porque entrena con un profesional del catálogo → 409 `PAUSED`. `/api/ai/*` le sigue respondiendo 403. Un solo hilo `coach` por persona (índice único parcial): `GET /api/me/coach` lo crea la primera vez.
- **`GET /api/me/coach`** → `CoachState`: `adjustments` son las `auto_applied` de las últimas 4 semanas (lo nuevo primero, hasta 20), también los cambios de un día; `riskBlocked`, las `blocked_risk` abiertas.
- **`POST /api/me/coach/plan`** → 202 `{ threadId, runId }`. Genera solo lo que falta (rutina, dieta o ambas) como directo y las deja vigentes, aprobadas por la misma persona. La rutina empieza un nivel más abajo del declarado («Algo» → ejercicios de principiante; avanzado → intermedio). En `Routine` y `Diet`, `createdBy.kind` es `"ai"` (el directo, armado por el entrenador IA) o `"person"` (un profesional). Con las dos vigentes → 409 `PLAN_EXISTS` (los cambios van por el chat). Con una corrida en curso → 409 `RUN_ACTIVE`. Cuenta para el tope de generaciones. Si falta un dato obligatorio de la ficha, responde con `question` (`canAskClient: false`) y no genera: se completa en la ficha y se vuelve a pedir. Las filas que bloquean como directo se quitan; si bloquea el plan entero, el paso queda `skipped` («Necesita un profesional») y llega `actions` con `open_catalog`. Pasos: `split` («Rutina de 3 días en casa»), `validate` («Sin saltos ni impacto los primeros días»), `energy` («Dieta sin lactosa de unas 1600 kcal»), `apply` («Cuándo revisar tu avance», detalle «El lunes 21 miro cómo entrenaste…»). **Si una parte falla** (el modelo no responde o rechaza el pedido), lo que sí salió queda guardado y la corrida termina `done`: su paso queda `skipped` con «No se pudo armar ahora», el mensaje (fijo, sin Luna) dice «No pude armar tu dieta ahora; reinténtalo en un momento.» y llega `actions` con `retry_plan` («Reintentar la dieta»; con las dos, «Reintentar lo que falta»). `retry_plan` vuelve a llamar a este mismo endpoint, que arma solo lo que falta. Si no salió nada, no llega el paso `apply`. Al elegir los ejercicios y los alimentos, cada hueco lleva hasta 24 alimentos (los básicos primero) y las opciones van con claves cortas: el pedido a Jev de la dieta pasa de ~1600 opciones a ~330 (unos 7 k tokens).
- **`POST /api/me/coach/messages`** `{ body (1–2000) }` → 202 `{ message, runId }`. Tope diario `AI_DAILY_COACH_MESSAGES` (60): 429 con `Retry-After`. Primero corre la detección de dolor (como un mensaje); luego Jev elige la intención (`purpose: "coach_chat"`) y Luna redacta desde un texto base con los hechos del plan (`coach_chat`, plantilla de respaldo):
  - `shorten_today` → `today_override` con circuito: lo principal del día en el orden del plan, que entre en los minutos pedidos (20 si no dice; entre 10 y 45), 3 vueltas (2 con menos de 15 min), 45 s entre vueltas (60 con 30 min o más), cada fila con `sets` = vueltas y `restS: 0`. `minutes` (en la parte y en `today.override`) es lo que dura el circuito calculado (3 s por repetición, 15 s de cambio, el descanso entre vueltas), no lo pedido, y el mensaje lo dice: «Son unos 17 minutos.» (si ni dos ejercicios entran, «…, lo mínimo para que valga la pena»). Si el día ya entra en ese tiempo, no cambia nada. `actions`: `open_today` y `send` «Mejor hago el plan completo hoy».
  - «plan completo», «como estaba» (regla, antes de Jev) → quita el cambio de hoy.
  - `swap_equipment` → `today_override` con el mismo motor que los pedidos (§7), revalidado como directo.
  - `move_session` → lee «del lunes al domingo», «para el sábado», «mañana» («al domingo» manda sobre un «el sábado» suelto); deja el día en la fecha nueva y un día vacío (`rows: []`, «Descanso · …») en la de origen. Si el día de destino ya tiene sesión, no mueve y lo dice.
  - `question_general`, `diet_question` y `other` → solo texto con los hechos del plan; `plan_change` → corre el vigilante con los límites y dice qué aplicó (o que ya ajustó esta semana).
  - Cada cambio de un día queda como `Proposal` `auto_applied` (`kind: "change_request"`, `source: "coach"`, `appliesTo: { kind: "date" }`) y en `plan_overrides`, que ahora guarda `minutes`, `rounds` y `restBetweenRoundsS`. `GET /api/me/plan` los devuelve en `today.override`.
- **Ajustes solos (§8.1, §8.3).** En un espacio `personal` el vigilante no deja pendientes: lo que pasa los límites y la seguridad del directo se aplica en el sitio (`auto_applied`, `source: "coach"`, nota «Ajusté tu rutina: …»); lo demás se descarta sin propuesta. Límites en `apps/api/src/services/coach-limits.ts` (función pura, con pruebas): +2,5 kg **o** +1 serie (nunca las dos), subir carga solo con `easy_completion`, sin ejercicio de nivel mayor, kcal ±150 como mucho cada 14 días, nunca bajo el piso ni con déficit > 20 %, y un ajuste permanente por semana en la rutina y otro en la dieta. Los cambios de un día no cuentan para ese tope.
- **Riesgo (§8.4).** Dolor (detectado o la intención `pain_report`), alarma o embarazo: nada se ajusta. Con una articulación, se pausan las filas con `jointLoad ≥ 2` (`routine_exercises.pausedAt`, `pausedReason: "dolor:<joint>"`); no entran al entrenamiento y `Routine` las trae con `pausedAt`. Queda una `blocked_risk` por motivo (no vence) y la respuesta es una plantilla fija con `risk` y `actions` (`open_catalog` con `{ joint }` y `keep_going`; con alarma, solo `open_catalog` y «ve a un médico»). Lo mismo cuando el vigilante ve dolor o pérdida rápida. Al pausar, también se quitan esas filas de los cambios de un día ya guardados de hoy en adelante (si no queda ninguna, el cambio se borra y el día vuelve a su plan). Mientras haya una `blocked_risk` vigente, el entrenador no aplica ningún otro ajuste solo y `plan_change` lo dice. La articulación solo cuenta si el texto habla de dolor (una alarma sin dolor no pausa nada); con articulación se anota la lesión aunque sea alarma, para que se pueda resolver. Con articulación la `blocked_risk` no vence; sin ella vence sola (alarma y dolor sin zona 7 días, pérdida rápida 14, embarazo 270) y `expireDue` la pasa a `expired`. Al marcar resuelta la molestia (`PATCH /api/me/injuries/:id`), si no queda otra activa en esa articulación, se cierran sus señales de dolor **del espacio personal** (las de un espacio con profesional las cierra él), la `blocked_risk` queda `superseded` y lo pausado vuelve con una serie menos 7 días (`RoutineExercise.resumedAt`).
- **Suscripción.** Usa `orgs.trialStartedAt`/`trialEndsAt` del espacio personal y la columna nueva `orgs.paidUntil` (la pone la web al cobrar). `POST …/trial` da 14 días una sola vez; pedirla otra vez devuelve la misma. No bloquea nada en la API. Sin montos.
- **Motor.** La meta de kcal queda 3 puntos debajo del déficit máximo del actor (`DEFICIT_MARGIN_PCT`): con IMC ≥ 25 el directo pedía justo el 20 % y la suma de porciones lo pasaba, así que su propia dieta salía bloqueada.
- Migración `0008_entrenador_ia`.

**Fase 5 (§10, §12, retiro del §13 en el panel): implementada**, con estas precisiones:

- **Señal de uso.** Al resolver `X-Org-Id` con rol `client`, o en cualquier pedido autenticado de quien tiene espacio `personal`, se marca el día (`client_use_days`) y el mes (`client_active_month`, con `first_use_at` y `origin`). Solo si el cliente está `active` en ese espacio. Se escribe una vez por día por persona y espacio (caché en memoria que se olvida al reactivar, contratar, volver al personal o crear el espacio personal). Un fallo al marcar no corta el pedido.
- **Qué no cuenta:** aceptar la invitación (cuenta desde su primer pedido en el espacio), el equipo y el uso en pausa. Crear el espacio personal (`/onboarding/direct`) sí cuenta. Al contratar por el catálogo **o al aceptar como cliente la invitación de un profesional**, el personal se pausa y pierde su mes en curso **y** sus días de uso de ese mes (D4): ese mes lo paga solo quien lo atiende.
- **Corte:** `orgs.usage_since` (la fecha de la migración en los espacios que ya existían; la de creación en los nuevos). `history[].definition` es `estado` para los meses anteriores al de `usage_since` y `uso` desde ese mes. Una fila vieja sin `first_use_at` toma el primer uso real si la persona usa la app ese mes.
- **Se retira el job por estado** (`job:active-clients`, `runActiveClientsJob`). La pasada diaria queda solo para los números del catálogo.
- `GET /api/billing/summary?month=` (mes futuro → 400) y `GET /api/billing/users?month=&limit=&cursor=` (`X-Next-Cursor`, por orden de primer uso). Owner o admin de un `gym` o `trainer`; un espacio `personal` → 403 (usa `/api/me/subscription`). `breakdown` reparte `billable` sin repetir: `catalog` (llegó del catálogo), `pausedAfterUse` (hoy no está activo) y `activeAndUsed` (el resto). `joinedThisMonth` cuenta filas de `clients` creadas ese mes; `pendingInvitations`, invitaciones de cliente pendientes y vigentes. Sin montos.
- `GET /api/reports/overview?period=week|month|quarter&from=` y `GET /api/reports/professionals?period=&from=`: solo `gym`, owner o admin (otro → 403). `from` es cualquier día del período (por defecto hoy); `range` es el período entero (semana lunes–domingo, mes o trimestre calendario) y `previous` el anterior.
  - **Comparación justa:** mientras el período sigue en curso, todo se mide del inicio a hoy (`through`) y se compara con el **mismo tramo** del anterior (`previous`: diciembre al 11 contra el 1–11 de noviembre). Un período ya cerrado se compara con el anterior entero.
  - `activeUsers`: personas distintas con un día de uso en el tramo; `delta` contra `previous`.
  - `compliance`: por cliente activo con rutina vigente, entrenamientos terminados sobre los planeados (días de su rutina por semana, prorrateados a los días transcurridos del rango), tope 100; promedio redondeado. `weeklyCompliance`: las 8 semanas que terminan en la del fin del rango (o la actual).
  - `proposals`: decididas en el rango por `decidedAt`; `reviewed` no cuenta las `auto_applied`. `timeToApprove`: mediana de minutos de creación a decisión de las aprobadas (con o sin cambios).
  - `weeklyCompliance[]` suma `done` (sesiones terminadas) y `planned` (planeadas, con decimales por el prorrateo).
  - `GET /api/reports/professionals[].title` y `GET /api/team[].title`: el oficio del perfil público («Entrenadora»); null: el panel muestra el rol. `inactive7d` es siempre el estado de hoy (en un período pasado el panel lo rotula «(hoy)»).
  - `summary.highlights`: lo accionable del resumen, `slow_approval` (el profesional, para enlazarlo), `idle_clients` (cada cliente sin entrenar en 7 días con su entrenador o, si no, su nutricionista y su último entrenamiento; cuenta personas, no asignaciones) y `catalog`.
  - `summary`: frases que arma el código (`bullets`, siempre iguales para los mismos números) y un texto que Luna redacta con ellas (propósito `report_summary`, plantilla de respaldo). Se guarda por período (`report_summaries`) y se vuelve a redactar solo si cambian las frases. `null` si el período no tiene uso, propuestas ni cumplimiento.
  - `professionals`: cada persona del equipo con sus clientes activos asignados (`trainerId` o `nutritionistId`), su cumplimiento promedio, sus decisiones (`decidedBy`), su mediana y `inactive7d` (sus clientes sin entrenar en los últimos 7 días).
- `GET /api/team` suma `catalog: { visible, rating } | null` y `lastActiveAt` (la sesión usada más reciente).
- `GET /api/dashboard` y `GET /api/billing/usage` siguen respondiendo, con `Deprecation: true`.
- Migración `0009_cobro_por_uso` (en el plan del §14 figuraba como 0010).

Todo lo de `docs/API.md` sigue valiendo (convenciones, errores, paginación, `X-Org-Id` 🏢, SSE, avisos) salvo lo que este documento cambia o retira en el §13.

## Índice

0. Decisiones y pendientes (para vetar)
1. Cómo trabaja la IA aquí (Jev, Luna, lo determinista)
2. Cuentas, espacios y registro (f)
3. Ficha del cliente (e)
4. Hilos de trabajo con la IA (a)
5. Generación con el catálogo real y reglas de seguridad (b)
6. Propuestas automáticas y bandeja «Por aprobar» (c)
7. Pedido de cambio del cliente (d)
8. Usuario directo: entrenador IA y límites
9. Catálogo de profesionales (g)
10. Cobro por usuario (h)
11. Mensajes con respuesta sugerida y resúmenes IA (i)
12. Panel de organización: reportes y equipo (j)
13. Endpoints que se retiran
14. Migraciones y trabajo de semilla
15. Permisos por rol
16. Costos de IA por llamada y límites de uso
17. Datos de salud y privacidad
18. Modo simulado y pruebas sin claves
19. Avisos nuevos
20. Otros puntos del prototipo
21. Lista de comprobación (a–j)

---

## 0. Decisiones y pendientes (para vetar)

Decidí cada punto para no frenar el diseño. Cualquiera se puede vetar; cambiar uno no rompe el resto.

| # | Tema | Conflicto | Decisión |
|---|---|---|---|
| **D1** | **El cliente ve la alternativa de la IA mientras espera** (`cliente.html`, «Lo que te propone la IA») | La regla de oro dice que nada de la IA le llega al cliente sin aprobación | **Decidido por el dueño: no la ve.** Mientras espera, el cliente solo ve «Karla lo revisa», su pedido y la hora. La alternativa de la IA solo la ve el profesional. No hay interruptor por organización. |
| D2 | Costos de IA «por llamada» frente a «nada de montos» | Pedir costos invita a poner dinero | **Solo tokens por llamada y una fórmula con tarifas en variables de entorno** (§16). Ningún monto en el documento, en la API ni en la app, tampoco el costo por foto medido antes. |
| D3 | «Precio desde» y el filtro por precio (`PRODUCTO.md`) | El prototipo los quitó («la tarifa la acuerdan entre ustedes») | **Fuera.** El perfil público no tiene precio y la búsqueda no filtra por precio. `PRODUCTO.md` ya está corregido. |
| D4 | Qué es un usuario cobrable | Hoy: cliente con `status = active` en el mes (job diario). Prototipo: «todo usuario que usó la app en el mes» | **Cobrable = cliente que usó la app en ese espacio al menos una vez en el mes** (cualquier pedido autenticado como `client`). El equipo (owner, admin, entrenadores, nutricionistas) no cuenta. Las invitaciones sin aceptar no cuentan. Quien usó la app y luego fue pausado cuenta ese mes. **En el mes en que alguien llega del catálogo, cuenta solo en la cuenta del profesional**; su espacio propio cierra ese mes sin cobro. |
| D5 | Invitación por WhatsApp sin correo | Hoy aceptar exige que el correo de la cuenta coincida | **Nueva invitación por enlace** (`channel: "link"`) con código corto, sin correo: la acepta la primera cuenta que entra con el enlace, una sola vez, y vence a los 7 días. Las invitaciones por correo siguen igual. |
| D6 | Reemplazos simples de equipo aprobados solos (pendiente en `PRODUCTO.md`) | — | **Interruptor por organización `autoApproveEquipmentSwaps`, apagado por defecto.** Si se prende, solo vale para un pedido `kind: "equipment"`, solo por ese día, sin señal de riesgo y con cada ejercicio nuevo del mismo patrón de movimiento y que no carga una articulación lesionada. |
| D7 | «Entrar con Google» (`entrada.html`) | No está en a–j y necesita credenciales OAuth del dueño | **Fuera de este documento.** Se agrega después como proveedor social de Better Auth, sin cambiar nada de aquí. |
| D8 | Dictado por voz | — | **Dentro, pero en el teléfono**: la app transcribe con el reconocimiento de voz de Android y manda texto. La API no recibe audio. |
| D9 | ¿La ficha es por organización o por persona? | Una persona puede ser cliente de un gym y de una nutricionista independiente | **Una ficha por persona** (`client_profiles`, por `userId`). La ve el equipo con acceso al cliente en cada espacio donde es cliente activo. Las notas del profesional siguen siendo por espacio (`clients.notes`). |
| D10 | Historial al contratar desde el catálogo | «Su historial va con él» | **Se mueve** al espacio del profesional si el usuario lo autoriza al pedir (`shareHistory`, que está marcado por defecto). Al dejar al profesional **se copia** de vuelta a su espacio propio. Detalle en §9.5. |
| D11 | Bloqueo o advertencia | La misma regla de seguridad para un profesional y para la IA sola | **El profesional puede pasar por encima de una advertencia y queda registrado con su motivo. El usuario directo no puede.** Algunas reglas bloquean siempre, como un alérgeno (§5.6). |
| D12 | Varios clientes y plantillas | — | **Un hilo por cliente**: «Varios clientes» crea N hilos con el mismo pedido y cada uno se aprueba aparte, porque la seguridad depende de cada ficha. Una plantilla es un hilo sin cliente que, al aprobarse, se guarda como plantilla. |
| D13 | Pausar un cliente | Hoy hay `active` e `inactive` | **«Pausado» es `inactive`**, sin estado nuevo. Se agrega `pausedAt` para el conteo. |
| D14 | Una sola réplica de la API | `Realtime` funciona dentro del proceso | Se mantiene. Los hilos y las propuestas guardan su estado en la base y el SSE solo lo transmite. Con varias réplicas haría falta LISTEN/NOTIFY (§4.6). |
| **D15** | **Cómo se modela el usuario directo** | Es la decisión de estructura más grande | **Es un espacio propio `kind: "personal"`, sin dueño humano**, donde él es `client` y la IA hace de profesional (§2.1). Así se reutiliza todo lo que hoy está dentro de un espacio (planes, entrenamientos, comidas, check-ins, cobro) sin un segundo modelo de datos. Los avisos al equipo (`recipients`) quedan vacíos en ese espacio, y está bien. |
| D16 | Se acaba el presupuesto de IA del mes | `ACEPTACION.md` punto 6: nada simulado a la vista salvo lo que depende de credenciales | **No hay «modo demostración» por presupuesto.** Generar y editar conversando → 429 con mensaje claro («puedes seguir editando a mano»). Lo de fondo sigue solo con reglas, marcado `pick.by: "regla"` y `writtenBy: "plantilla"`, que ya son caminos de producción (§16.2). |
| D17 | Valores clínicos de partida | Los puse yo | La tabla de prescripción (§5.2), los factores de energía y las metas (§5.3), y los umbrales de seguridad (§5.6) y del vigilante (§6.2) viven en un solo módulo con pruebas (`packages/shared/src/ai/clinical.ts`) y se listan en `docs/IA-VALORES-CLINICOS.md` para que los revisen un entrenador y una nutricionista. **No bloquean la implementación**; cambiarlos no requiere migración. |
| D18 | Moderar reseñas | Ningún rol actual sirve | **Rol de plataforma nuevo**, `user.platformRole: "staff"`, y rutas `/api/admin/*` (§9.6). |
| D19 | Ajustar un plan vigente | La rotación de días (`nextDayId`) usa los ids de `routine_days`; una copia nueva la reinicia | **Un ajuste (propuesta o hilo `adjust_*`) se aplica en el sitio**: mismo plan, mismos días, `version + 1`, filas cambiadas con id nuevo y las demás intactas. **Un plan nuevo** (hilo `routine` o `diet`) crea una copia, como el `assign` de hoy (§5.5). |

---

## 1. Cómo trabaja la IA aquí

### 1.1 Lo que puede y no puede cada modelo

- **Jev** (TypeSafe System One, `jev-1.14.0` fijo, **nunca** `jev-latest`) solo **clasifica y decide**. Tiene cuatro primitivas:
  - `choice`: elige una entre 1 y 255 opciones y devuelve sus probabilidades;
  - `noul`: probabilidad de «sí»;
  - `score`: un nivel de 1 a 10 en una rúbrica;
  - `box`: un recuadro en una imagen.

  No escribe, no devuelve números libres, no cuenta y no hace streaming. Cobra por token de entrada; las preguntas de un mismo pedido comparten el `state`, así que conviene agruparlas.
- **Luna** (OpenAI, `OPENAI_TEXT_MODEL`, Responses API con `store: false`) solo **redacta**: el porqué, la nota al cliente, la respuesta a un pedido en el hilo, las respuestas sugeridas y los resúmenes. Recibe los hechos ya calculados en JSON y **no calcula**.
- **El código determinista** hace todo lo numérico y lo que es seguridad:
  - filtra el catálogo;
  - fija series, repeticiones y descansos desde tablas;
  - calcula el gasto energético y las metas;
  - resuelve las porciones;
  - suma calorías y macros desde la tabla INS/CENAN;
  - valida;
  - lleva las versiones.

**Consecuencia: ningún número que ve el cliente sale de un modelo.** Cuando Jev tiene que «decir» un número («baja a 1800 kcal», «4 días»), lo hace con `choice` sobre valores discretos que ya están dentro de los límites seguros, así que una opción fuera de rango ni siquiera existe.

### 1.2 Qué significa «streaming»

Como Jev no hace streaming, la generación en vivo por SSE son tres cosas:

1. **pasos** con su detalle («Filtré el catálogo · 61 de 194 ejercicios sirven»);
2. **filas del borrador** a medida que se resuelven («Armando el Día B»);
3. **los deltas de texto de Luna** (el porqué y la respuesta).

### 1.3 Reproducibilidad

El determinismo de Jev no está documentado. Por eso:

- Toda elección de Jev se guarda dentro de la versión del borrador: opción, probabilidad y pedido de origen.
- Deshacer, restaurar o volver a ver un borrador **nunca vuelve a preguntar** a Jev.
- «Regenerar» es un pedido explícito y crea una versión nueva.

### 1.4 Salida de Luna validada

El patrón es el de `writer.ts`, ampliado:

- Cada número del texto (regex sobre dígitos y fracciones) debe estar entre los números de los hechos enviados.
- Tope de palabras por tipo de texto.
- Lista de términos prohibidos: diagnósticos, medicamentos, «te curará» y similares.
- Si algo falla, o Luna no responde en 15 s, **se usa la plantilla** de ese texto y la respuesta lo marca (`writtenBy: "plantilla"`).

### 1.5 Interfaz interna (`apps/api/src/ai`)

```ts
// Se AGREGAN junto a classifier/writer: la foto del plato (ya medida) no se toca. Solo se le suma el registro en `ai_usage`.
interface Decider {           // Jev o simulado
  readonly provider: "jev" | "simulado"
  ask<Q extends Record<string, Question>>(req: { purpose: AiPurpose; state: unknown; questions: Q; image?: Uint8Array }): Promise<Answers<Q> & { usage: { inputTokens: number } }>
}
interface Author {            // Luna o simulado
  readonly provider: "luna" | "simulado"
  write(req: { purpose: AiPurpose; facts: Record<string, unknown>; maxWords: number; onDelta?: (t: string) => void }): Promise<{ text: string; writtenBy: "luna" | "plantilla"; usage: { inputTokens: number; outputTokens: number } }>
}
type AiPurpose = "routine_generate" | "diet_generate" | "chat_edit" | "request_parse" | "proposal_reason" | "client_request"
  | "pain_detect" | "reply_suggest" | "progress_summary" | "checkin_summary" | "day_summary" | "review_moderate"
  | "coach_chat" | "report_summary" | "food_photo" | "client_note"
```

Cada llamada deja una fila en `ai_usage` (§16).

---

## 2. Cuentas, espacios y registro (f)

### 2.1 Tipos de espacio

`orgs.kind` pasa de `"gym" | "trainer"` a:

| `kind` | Quién | Paga | Panel web |
|---|---|---|---|
| `gym` | Organización: dueño y administradores, entrenadores y nutricionistas, clientes | El gym, por sus clientes | Sí (§12) |
| `trainer` | Profesional independiente: su espacio, donde él es `owner` y trabaja | Él, por sus clientes | No (403 en `/api/reports/*`) |
| `personal` | **Usuario directo**: su propio espacio, donde es `client` y no hay `owner` humano | Él, por su cupo | No |

- Un espacio `personal` tiene una sola membresía, `client`, y **la IA hace de profesional** (§8). Nadie más puede entrar: invitar a ese espacio da 403.
- En un espacio `trainer`, el `owner` es también quien trabaja con los clientes. Se agrega `memberships.disciplines` (`["training"]`, `["nutrition"]` o ambas) para saber si arma rutinas, dietas o las dos. Esto vale para cualquier miembro del equipo. En el registro, «Entrenadora», «Nutricionista» y «Las dos» se traducen en esto.

### 2.2 Registro por camino (`entrada.html`)

Primero se crea la cuenta con Better Auth (`/api/auth/sign-up/email`) y después se elige el camino:

- `POST /api/onboarding/professional` `{ spaceName, disciplines: ("training"|"nutrition")[], brandColor? }` → `{ org: Org }`. Crea un espacio `trainer` con la persona como `owner` y sus disciplinas.
- `POST /api/onboarding/gym` `{ name, district, brandColor? }` → `{ org: Org }`. Crea un espacio `gym` con la persona como `owner`. `district` va a `orgs.district`, que sirve para la cercanía del catálogo: un distrito de Lima reconocido («surco», «sjl») se guarda con su nombre («Santiago de Surco»); otro texto, tal cual. `brandColor` inválido → 400. `teamSize` ya no se pide: si llega (versiones viejas de la app), se ignora.
- `POST /api/onboarding/direct` `{ profile: ProfileAnswers, parq: ParqAnswers }` → `{ org: Org, profile: ClientProfile, clearance: Clearance }`. Crea el espacio `personal`, la ficha y el filtro de salud (§2.4). **No genera el plan**: eso lo hace `POST /api/me/coach/plan` (§8.2), para poder mostrar los pasos en vivo.
- Invitación por correo: igual que hoy, `POST /api/invitations/:id/accept`.
- **Invitación por enlace (D5)**:
  - 🏢 `POST /api/invitations` `{ channel: "link", role: "client", name, phone? }` → `{ invitation, link: "https://rutinaclub.com/i/k8F2q", whatsappText }`. `whatsappText` lo redacta una plantilla, no Luna: «Hola Daniel, soy Karla de Gym Titan…».
  - `GET /api/public/invitations/by-code/:code` → lo mismo que `GET /api/public/invitations/:id`, con `invitedBy: { name, image }`.
  - `POST /api/invitations/by-code/:code/accept` (autenticado) → `{ org, role, profileQuestions: true }`. Una sola vez; si ya se usó o venció, 409 o 410.
  - Para clientes, entrenadores y nutricionistas pueden invitar por enlace (es la regla de hoy). Para `trainer` y `nutritionist` («Invitar profesional» en el panel, por WhatsApp) puede hacerlo owner/admin. **`admin` y `owner` nunca se invitan por enlace**, solo por correo.
- 🏢 `POST /api/invitations/:id/resend` → `{ invitation, link }` (owner/admin, o quien la creó). Cambia el código y extiende el vencimiento.

`GET /api/me` agrega a cada membresía `org.kind` (ya venía), `disciplines`, y además:

```ts
type MeExtra = {
  profileComplete: number          // 0..100: avance de la ficha (§3)
  clearance: Clearance | null      // solo si tiene espacio `personal`
  pendingProfileQuestions: boolean // hay preguntas guiadas sin responder en algún espacio
}
```

### 2.3 Cliente invitado: ficha guiada

Al aceptar, la app pide `GET /api/me/profile/questions?context=invited` y muestra las 7 preguntas cortas (§3.3). El cliente puede saltar las que no sepa.

### 2.4 Filtro de salud tipo PAR-Q (usuario directo)

Las 6 preguntas del prototipo se responden con sí o no:

```ts
type ParqAnswers = { heart: boolean; chestPain: boolean; dizziness: boolean; bloodPressure: boolean; joints: boolean; pregnancy: boolean }
type Clearance = {
  status: "clear" | "needs_clearance" | "self_attested"   // self_attested: declaró tener el visto bueno de un médico o profesional
  flags: ("heart"|"chestPain"|"dizziness"|"bloodPressure"|"joints"|"pregnancy")[]
  attestedAt: string | null
}
```

- Todo «no» → `clear`.
- Algún «sí» → `needs_clearance`. Puede:
  - contratar a un profesional del catálogo, que es el camino recomendado; o
  - declarar que tiene el visto bueno (`POST /api/me/clearance/attest` `{ confirm: true }`), que lo pasa a `self_attested`.

  Mientras esté en `needs_clearance`, `POST /api/me/coach/plan` → 409 `{ reason: "NEEDS_CLEARANCE" }`.
- Las marcas siguen después de `self_attested`. Endurecen los límites (§8.3) y cuentan como **señal de riesgo permanente** para lo que tocan:
  - `heart`, `chestPain` y `dizziness`: nada de alta intensidad ni de intervalos;
  - `joints`: sin impacto;
  - `pregnancy`: sin déficit calórico y sin ajustes automáticos de dieta.
- El PAR-Q se puede repetir: `PUT /api/me/parq`.

---

## 3. Ficha del cliente (e)

### 3.1 Datos

Una ficha por persona (D9). Sale de `clients` lo que es del cuerpo: `heightCm`, `birthDate` y `sex` pasan a la ficha, con migración que los copia. `goal` también pasa; la columna vieja se borra en la migración siguiente.

```ts
type Joint = "rodilla" | "espalda_baja" | "hombro" | "codo" | "muneca" | "cadera" | "tobillo" | "cuello"
type ClientProfile = {
  userId: string
  goal: "bajar_grasa" | "ganar_musculo" | "energia" | "rendimiento" | "rehabilitacion" | "mantener" | null
  goalDetail: string | null              // "66 kg para febrero"
  targetWeightKg: number | null; targetDate: string | null
  level: "principiante" | "intermedio" | "avanzado" | null
  experience: string | null              // "1 año entrenando"
  injuries: Injury[]
  equipment: { places: ("gym" | "casa" | "aire_libre")[]; items: Equipment[]; notes: string | null }   // Equipment = los de docs/API.md
  daysPerWeek: number | null; preferredWeekdays: number[]   // 1 = lunes
  sessionMinutes: 20 | 30 | 40 | 45 | 60 | 75 | 90 | null
  timeOfDay: "temprano" | "mediodia" | "tarde" | "noche" | null
  activity: "sedentaria" | "de_pie" | "activa" | "muy_activa" | null    // trabajo: oficina, de pie (farmacia)…
  trainingLikes: string[]; trainingDislikes: string[]                    // "máquinas", "correr"
  foodStyle: ("casa" | "taper" | "poco_tiempo" | "vegetariana" | "vegana")[]
  allergies: Allergen[]; intolerances: Allergen[]; foodDislikes: string[]   // Allergen = §5.6
  heightCm: number | null; birthDate: string | null; sex: "f" | "m" | "x" | null
  measurements: { date: string; weightKg: number | null; waistCm: number | null } | null   // el último check-in o la ficha
  parq: Clearance | null                 // solo lo ve el equipo con acceso; para el cliente es su propio dato
  riskSignals: RiskSignal[]              // abiertas
  completeness: number                   // 0..100
  updatedAt: string
}
type Injury = { id: string; joint: Joint | "otra"; side: "izquierda" | "derecha" | "ambas" | null; description: string
  since: string | null; status: "activa" | "resuelta"; source: "cliente" | "profesional" | "ia_detectada"; confirmedBy: { id: string; name: string } | null; createdAt: string }
type RiskSignal = { id: string; kind: "dolor" | "condicion_medica" | "embarazo" | "perdida_rapida" | "parq"; joint: Joint | null
  detail: string; source: { type: "message" | "checkin" | "coach" | "parq" | "watcher"; refId: string | null; quote: string | null }
  openedAt: string; closedAt: string | null; closedBy: { id: string; name: string } | null }
```

**Historial de la ficha.** `client_profile_changes` guarda cada cambio: campo, antes, después, quién y cuándo. Eso alimenta frases como «Molestia en rodilla derecha anotada el 28 de noviembre».

### 3.2 Endpoints

- `GET /api/me/profile` → `ClientProfile` · `PATCH /api/me/profile` `Partial<ClientProfile editable>` → `ClientProfile`.
- 🏢 `GET /api/clients/:userId/profile` → `ClientProfile` (equipo con acceso al cliente) · `PATCH` igual (equipo con acceso). Cada cambio queda en el historial con `source: "profesional"`.
- 🏢 `GET /api/clients/:userId/profile/history?field=` → `[{ field, before, after, by, at }]`.
- 🏢 `POST /api/clients/:userId/profile/ask` `{ fields: (keyof ClientProfile)[], note? }` → 202. Es el «Le pregunto» y el «Preguntarle a Sofía». Le manda al cliente el aviso `profile_requested` con las preguntas de esos campos. Cuando responde, se reanudan los hilos que esperaban esos datos (§4.4).
- 🏢 `POST /api/clients/:userId/risk-signals/:id/close` `{ note }` → `RiskSignal` (equipo con acceso). «Ya lo revisé».
- `POST /api/me/injuries` `InjuryInput` → `ClientProfile` · `PATCH /api/me/injuries/:id` `{ status?, description? }` → `ClientProfile`: el cliente anota una molestia o la marca resuelta.
- 🏢 `POST /api/clients/:userId/injuries` `InjuryInput` → 201 `ClientProfile` (entra confirmada por quien la anota) · `PATCH /api/clients/:userId/injuries/:id` `InjuryPatch = { status?, description?, confirm? }` → `ClientProfile`.
- Las lesiones no van en `PATCH .../profile`: tienen sus propias rutas (`ProfilePatch` no incluye `injuries`).
- `PUT /api/me/parq` `ParqAnswers` → `Clearance` · `POST /api/me/clearance/attest` `{ confirm: true }` → `Clearance` (`self_attested`; las marcas siguen como señales de riesgo).

Una lesión que **detecta la IA** (§6.3) entra con `source: "ia_detectada"` y `confirmedBy: null`. Se tiene en cuenta para la seguridad de inmediato, pero la ficha la muestra como «por confirmar» hasta que el profesional la confirma: `PATCH /api/clients/:userId/injuries/:id` `{ confirm: true }`.

### 3.3 Preguntas guiadas

Las define el servidor, para que la app solo las dibuje y los textos estén en un solo sitio:

- `GET /api/me/profile/questions?context=invited|direct` → `ProfileStep[]`.
  - `invited`: 7 pasos: objetivo, nivel, lesiones, equipo, días y tiempo, comidas y preferencias, alergias.
  - `direct`: los 6 del prototipo; el PAR-Q es el paso 6.
- `PUT /api/me/profile/answers` `{ stepKey, answers }` → `{ profile, next: stepKey | null }`.

```ts
type ProfileStep = { key: string; index: number; total: number; title: string; hint: string | null
  fields: { key: string; kind: "single" | "multi" | "chips_text" | "number" | "text"; label: string
    options?: { value: string; label: string; hint?: string }[]; optional: boolean; placeholder?: string }[] }
```

### 3.4 La ficha como contexto de la IA

`buildClientContext(orgId, clientId, purpose)` arma un JSON **mínimo** (§17) con esto:

- la ficha;
- la nota del profesional;
- el plan vigente con su versión;
- las últimas 4 semanas de cumplimiento (sesiones hechas y planeadas, series completas por ejercicio);
- la tendencia del peso;
- el resumen de comidas: kcal promedio, días con registro y patrones simples («cena tarde», «salta la media tarde»), calculados por reglas sobre las horas de los registros;
- las señales de riesgo abiertas.

Hoy se usa de verdad (auditoría del 12 de diciembre): la ficha; el último check-in de los últimos 30 días (su peso reemplaza al de la ficha en el cálculo de la dieta y del IMC, y su cintura y su nota se muestran); y, si tiene dieta en el espacio, cuántos de los últimos 7 días registró comidas. También la tendencia del peso (check-ins de las últimas 8 semanas, con 14 días o más entre el primero y el último: «Bajó 2,4 kg en 5 semanas (de 70 kg a 67,6 kg)», `source: "historial"`, en rutina y dieta) y, en la dieta, los patrones de las comidas de los últimos 14 días, por reglas y con 4 días o más con registros: «Suele saltarse media tarde» (sin registro en el 70 % de esos días) y «Cena tarde: suele registrarla a las 22:10 (plan: 20:00)» (hora mediana de registro 90 min o más después de la del plan). La hora es la de registro, no la de comer.

- 🏢 `GET /api/ai/context?clientId=&kind=routine|diet` → `{ uses: ContextFact[], missing: MissingField[] }`. Es el bloque «Usará de su ficha / Falta en la ficha»:
  Los datos del registro van con `source: "registro"`: «64 kg (check-in del 8 dic)», «Cintura 78 cm (check-in del 8 dic)», «Nota del check-in: «…»», «Registró comidas 3 de los últimos 7 días».

```ts
type ContextFact = { key: string; label: string; source: "ficha" | "historial" | "registro" | "pedido" }   // "34 años", "Principiante", "Cena tarde y salta la media tarde"
type MissingField = { field: string; label: string; impact: string /* "Sin esto, la IA evita lo que cargue rodillas y espalda." */
  required: boolean; chips: { label: string; value: unknown }[]; canAskClient: boolean }
```

Campos **requeridos** para generar:

| Tipo | Campos requeridos |
|---|---|
| Rutina | días por semana, lesiones (aunque sea «ninguna») y equipo |
| Dieta | peso, talla, edad y sexo (para el gasto) y alergias (aunque sea «ninguna») |

Si falta uno, la IA **pregunta en el hilo con opciones rápidas** (§4.4) en vez de generar. Lo demás tiene valores prudentes por defecto y se muestra como supuesto («lo dejo como recomendación general»).

---

## 4. Hilos de trabajo con la IA (a)

Un **hilo** es la conversación del profesional con la IA sobre un cliente y una tarea: una rutina nueva, una dieta nueva o el ajuste de un plan. Dentro del hilo vive **un borrador fijado** con versiones. Para no confundirlo con los hilos de mensajes con el cliente (`/api/threads`), las rutas son `/api/ai/threads`.

### 4.1 Tipos

```ts
type AiThreadKind = "routine" | "diet" | "adjust_routine" | "adjust_diet" | "coach"   // coach: el usuario directo con su entrenador IA (§8)
type AiThread = {
  id: string; kind: AiThreadKind
  client: { id: string; name: string; image: string | null } | null   // null = plantilla
  title: string                         // "Rutina para Sofía"
  status: "open" | "waiting_client" | "approved" | "discarded"         // waiting_client: preguntó algo al cliente con "Le pregunto"
  request: string | null                // el pedido inicial tal cual
  draft: { id: string; kind: "routine" | "diet"; currentVersion: number; approvedVersion: number | null; base: PlanRef | null } | null
  proposalId: string | null             // si nació de "Editar" una propuesta (§6)
  createdBy: { id: string; name: string }; createdAt: string; lastActivityAt: string
  provider: "ia" | "simulado"           // "simulado": la app muestra "Modo demostración"
  working: boolean                      // una corrida en cola o andando: «La IA lo está armando»
}
type PlanRef = { kind: "routine" | "diet"; id: string; version: number; name: string }   // plan vigente que se ajusta

type AiMessage = {
  id: string; threadId: string
  author: { kind: "person"; id: string; name: string } | { kind: "ai" } | { kind: "system" }
  body: string                          // texto (de la persona, o de la IA: Luna o plantilla)
  writtenBy: "luna" | "plantilla" | null
  parts: AiPart[]
  runId: string | null
  status: "streaming" | "done" | "failed" | "canceled"
  createdAt: string
}
type AiPart =
  | { type: "facts"; items: ContextFact[] }                                           // "Voy a usar esto de su ficha"
  | { type: "question"; field: string; prompt: string; chips: { label: string; value: unknown }[]; canAskClient: boolean; answered: boolean }
  | { type: "steps"; steps: RunStep[] }                                               // lo que hizo al generar (queda en el hilo)
  | { type: "change"; versionId: string; changes: RowChange[]; undoable: boolean }    // "1 fila cambiada · Deshacer"
  | { type: "suggest"; prompt: string; chips: { label: string; request: string }[] }  // "¿la cambio también?" → chips que mandan un pedido
  | { type: "warnings"; items: SafetyWarning[] }
  | { type: "assigned"; plan: PlanRef; startDate: string; at: string }
  | { type: "handoff"; to: { id: string; name: string; discipline: "training" | "nutrition" }; kind: "diet" | "routine"; status: "offered" | "sent" | "dismissed" }
type RunStep = { key: "context" | "filter" | "split" | "choose" | "prescribe" | "energy" | "meals" | "solve" | "sum" | "validate" | "why" | "interpret" | "apply"
  label: string; detail: string | null; status: "running" | "done" | "skipped" }     // detail: "61 de 194 ejercicios sirven"
```

### 4.2 Borrador versionado

```ts
type DraftVersion = {
  id: string; draftId: string; number: number                     // 1, 2, 3… sin huecos
  kind: "routine" | "diet"
  content: RoutineDraft | DietDraft
  why: string | null                                              // "Por qué así" (Luna o plantilla)
  cause: "generate" | "regenerate" | "chat" | "row" | "undo" | "restore" | "proposal" | "template"
  changes: RowChange[]                                            // contra la versión anterior; VACÍO en `undo` y `restore` (la app no marca «Cambiado»)
  warnings: SafetyWarning[]                                       // resultado de validar ESTA versión (§5.6)
  overrides: { code: string; reason: string; by: { id: string; name: string } }[]
  createdBy: { kind: "ai" } | { kind: "person"; id: string; name: string }
  messageId: string | null
  createdAt: string
}
type RowChange = { rowId: string; op: "replace" | "update" | "add" | "remove"; where: string /* "Día A · lunes" | "Desayuno" */
  before: RoutineRow | DietItem | null; after: RoutineRow | DietItem | null; fields: string[] /* ["sets","restS"] en update */ }

type RoutineDraft = {
  name: string                                     // "Cuerpo completo 3 días"
  split: SplitKey                                  // §5.2
  daysPerWeek: number; sessionMinutes: number
  progression: string                              // texto de plantilla por nivel y objetivo, no de un modelo
  days: { key: string /* "A" */; name: string; weekday: number | null; estMinutes: number; rows: RoutineRow[] }[]
}
type RoutineRow = {
  rowId: string                                    // estable entre versiones: el diff y "Cambiado" lo usan
  exerciseId: string
  exercise: { name: string; primaryMuscle: string; equipment: string; level: string; pattern: MovementPattern }
  sets: number; repsMin: number | null; repsMax: number | null; durationS: number | null   // por tiempo: plancha "3 × 30 s"
  restS: number; targetWeightKg: number | null; notes: string | null
  pick: { by: "jev" | "simulado" | "persona" | "regla"; confidence: number | null; slot: string | null }   // de dónde salió
}
type DietDraft = {
  name: string
  energy: { method: "mifflin_st_jeor" | "referencia"; bmr: number | null; tdee: number | null   // null: plantilla sin cliente
            adjustmentPct: number; label: "Déficit" | "Mantenimiento" | "Superávit" | "Referencia" }
  targets: Macros                                  // meta (kcal y macros)
  totals: Macros                                   // SUMA de los alimentos, de la tabla
  meals: { rowId: string; name: string; time: string; totals: Macros; items: DietItem[] }[]
  tips: string[]                                   // recomendaciones generales de plantilla ("agua") cuando faltan datos
}
type DietItem = { rowId: string; foodId: string; food: { name: string; group: string }
  portion: { label: string /* "1/2 taza" */; grams: number; count: number /* 1, 0.5, 2… */ }
  macros: Macros                                   // calculado: grams/100 × tabla
  pick: { by: "jev" | "simulado" | "persona" | "regla"; confidence: number | null; slot: string | null } }
```

### 4.3 Endpoints de hilos 🏢

Todos exigen el rol que corresponde al tipo de hilo (§15) y acceso al cliente.

**Pedido libre (dirección B, «Nuevo pedido»).**

- `POST /api/ai/requests/parse` `{ text }` → `ParsedRequest`. Jev reconoce «para quién», «qué», los días y el contexto. No crea nada; la app lo muestra como «Pedido entendido» y cada parte se puede cambiar.
  - Para quién: **lo resuelve el código**, comparando las palabras del texto con los nombres de los clientes visibles (sin tildes, con nombre y apellido). Si quedan varios, la app muestra «Cambiar» con esa lista. **Los nombres no van a Jev**, y el nombre se quita del texto antes de mandarlo.
  - Qué: `choice` entre rutina, dieta, ajuste de rutina y ajuste de dieta.
  - Días: `choice` de 1 a 7.
  - Contexto: `noul` por cada dato conocido (de pie todo el día, prefiere máquinas, lesión por articulación…).

```ts
type ParsedRequest = {
  clients: { id: string; name: string; image: string | null; confidence: number }[]   // ordenados; vacío = no se entendió
  template: boolean; kind: AiThreadKind | null; kindConfidence: number
  facts: { field: keyof ClientProfile | "context"; label: string; value: unknown; confidence: number; saveToProfile: boolean }[]
  willUse: ContextFact[]                 // "La IA sumará su ficha: 34 años, 68 kg…"
}
```

**Crear y leer.**

- `POST /api/ai/threads` `{ kind, clientId | null, request?: string, facts?: ParsedRequest["facts"], fromTemplateId?, start?: boolean = true }` → 201 `AiThread`.
  - `start: true` arranca la generación (una corrida, §4.6). La respuesta trae `runId` en la cabecera `X-Run-Id`.
  - Los `facts` con `saveToProfile: true` se guardan en la ficha con historial, `source: "profesional"`.
  - `fromTemplateId`: el borrador parte de la plantilla y la seguridad de **este** cliente cambia las filas que no le sirven. Cada cambio queda como `RowChange` con su motivo. Una plantilla de dieta se lleva además a la meta del cliente.
  - `kind: "diet"` con `clientId: null` es una plantilla de dieta con meta de referencia, que se pregunta si el pedido no la dice.
- `POST /api/ai/threads/batch` `{ kind, clientIds: string[] (≤ 20), request? }` → 201 `AiThread[]`. «Varios clientes» (D12): un hilo por cliente, generados en cola de a uno. Todo o nada: un cliente que no atiende → 404; si alguno tiene a otra persona del equipo para ese plan (la dieta de quien tiene nutricionista) → 403 con `details: { reason: "NOT_YOURS", clients: [{ id, name }] }`, para armarles a los demás; sin cupo para todos → 429. La app lo usa desde «Varios clientes» y «Para los N».
- `GET /api/ai/threads?status=open&clientId=&kind=&limit=&cursor=` → `AiThread[]`.
- `GET /api/ai/threads/:id` → `AiThread & { messages: AiMessage[] /* últimos 50 */; version: DraftVersion | null /* la actual */ }`.
- `GET /api/ai/threads/:id/messages?cursor=` → `AiMessage[]` (paginado como `docs/API.md`).
- `DELETE /api/ai/threads/:id` → 204. Descarta el hilo (`status: "discarded"`); el borrador no se borra hasta pasados 30 días.

**Conversar.**

- `POST /api/ai/threads/:id/messages` `{ body, answer?: { field, value } }` → 202 `{ message: AiMessage, runId }`. Es un mensaje del profesional: un pedido de cambio («cambia la sentadilla por prensa») o la respuesta a una pregunta (`answer`, con un chip o con texto). La respuesta de la IA llega por SSE.
  - Si hay una corrida en curso («Espera o pide algo…»), el mensaje se guarda y su corrida queda **en cola**, y empieza al terminar la actual. Solo puede haber uno en cola: otro → 409 `RUN_IN_PROGRESS`.
- `POST /api/ai/threads/:id/runs/:runId/cancel` → 202. Es el botón «Cancelar». La corrida termina en `canceled` y no crea versión.

**Editar tocando la fila** (no gasta IA). Todas estas devuelven `DraftVersion` y exigen `If-Match: <número de versión actual>`; si no coincide, 409 `{ reason: "VERSION_CHANGED", current }`.

- `PATCH /api/ai/drafts/:draftId/rows/:rowId` con el cuerpo según el tipo:
  - rutina: `{ sets?, repsMin?, repsMax?, durationS?, restS?, targetWeightKg?, notes?, exerciseId? }`;
  - dieta: `{ foodId?, portion?: { label, count } }`.
- `POST /api/ai/drafts/:draftId/rows` `{ where: { dayKey } | { mealRowId }, exerciseId | foodId, ... }`: agrega una fila.
- `DELETE /api/ai/drafts/:draftId/rows/:rowId`: quita una fila.
- `GET /api/ai/drafts/:draftId/rows/:rowId/alternatives?limit=6` → `Alternative[]`. Es «Del catálogo, parecidos» y «Cambiar por, del mismo grupo». Son **reglas, sin IA**:
  - ejercicios del mismo patrón de movimiento que pasan el filtro de seguridad del cliente, ordenados por parecido de equipo y nivel;
  - alimentos del mismo grupo con la porción ya calculada para dar kcal parecidas.

```ts
type Alternative = { exerciseId?: string; foodId?: string; name: string; detail: string /* "máquina" | "1 mediana · 152" */; macros?: Macros; warnings: SafetyWarning[] }
```

**Deshacer y versiones.**

- `POST /api/ai/drafts/:draftId/undo` → `DraftVersion`. Crea una versión **nueva** con el contenido de la anterior (`cause: "undo"`); nunca borra. Las versiones `undo` y `restore` llevan `changes: []`.
- `GET /api/ai/drafts/:draftId/versions` → `DraftVersion[]` sin `content`, solo los metadatos. `GET .../versions/:number` → `DraftVersion`.
- `POST /api/ai/drafts/:draftId/restore` `{ number }` → `DraftVersion` (`cause: "restore"`).
- `POST /api/ai/drafts/:draftId/regenerate` `{ scope: "all" | { dayKey } | { mealRowId }, request? }` → 202 `{ runId }`.

**Advertencias.**

- `POST /api/ai/drafts/:draftId/overrides` `{ code, rowId?, reason }` → `DraftVersion`. El profesional acepta una advertencia que se puede pasar por alto (§5.6). Queda registrado.

**Aprobar y asignar.**

- `POST /api/ai/threads/:id/approve` → `{ plan: Routine | Diet, message: AiMessage }`, con este cuerpo:

```ts
{ version: number            // EXACTA: la que el profesional vio; si no es la actual → 409 VERSION_CHANGED
  startDate: string          // "Lunes 14", "Mañana" o "Elegir fecha" → YYYY-MM-DD; no antes de hoy en la zona del espacio
  clientNote: string         // lo que leerá el cliente (borrador de Luna, editable); ≤ 600
  notifyClient: boolean = true
  idempotencyKey: string }   // repetir con la misma clave devuelve el mismo resultado
```

  Qué hace:
  1. **Vuelve a validar la seguridad con la ficha de hoy.** Si apareció un bloqueo nuevo, por ejemplo una lesión anotada después de generar, responde 409 `{ reason: "SAFETY_BLOCK", warnings }`. Si hay una advertencia nueva sin aceptar, responde 409 `{ reason: "NEEDS_OVERRIDE", warnings }`.
  2. Convierte el borrador en el plan del cliente (D19):
     - hilo `routine` o `diet`: una copia nueva que reemplaza al plan activo anterior, como hace hoy `assign`;
     - hilo `adjust_*`: aplica los cambios **en el sitio** sobre el plan base. Si el plan ya no está en la versión del borrador (`draft.base.version`) → 409 `SUPERSEDED`.
  3. Guarda `approvedBy`, `approvedAt`, `threadId` y `draftVersionId` en el plan.
  4. Manda `routine_assigned` o `diet_assigned` con la nota.
  5. Deja en el hilo el `AiPart` `assigned`.
  6. Si es una plantilla (`client: null`), guarda `isTemplate: true` y no asigna.
  7. Si el hilo era un ajuste que nació de una propuesta, la propuesta queda `edited_approved` (§6).
- `POST /api/ai/threads/:id/client-note` → `{ text, writtenBy }`. Redacta la nota al cliente con Luna, que es lo que se ve en la pantalla «Asignar a Sofía». La genera la primera vez que se abre esa pantalla y queda guardada en el hilo.

**Pasar al otro profesional** («¿le aviso a Valeria?»).

- `POST /api/ai/threads/:id/handoff` `{ toUserId, kind: "diet" | "routine" }` → `{ thread: AiThread }`.
  - Crea un hilo para el otro profesional, con el mismo cliente, `request` vacío y la ficha como contexto.
  - Le manda el aviso `ai_handoff`.
  - `toUserId` tiene que ser del equipo y tener la disciplina que hace falta. Si el cliente tiene nutricionista asignado, la IA ofrece a ese.

### 4.4 Preguntar lo que falta

Si al arrancar una corrida falta un campo requerido (§3.4), la IA **no genera**. Deja un mensaje con:

- `facts`: lo que usará;
- `question`: lo que falta, con opciones rápidas.

Si la pregunta tiene `canAskClient`, se puede elegir «Le pregunto»: el hilo pasa a `waiting_client` y se llama a `POST /api/clients/:id/profile/ask`. Cuando el cliente responde, el hilo vuelve a `open`, recibe un mensaje de sistema («Sofía respondió: ninguna lesión») y el profesional sigue.

La pregunta la decide la regla, no el modelo. Luna solo la redacta, y hay plantilla por campo.

### 4.5 Editar conversando

Cada mensaje del profesional se interpreta en tres preguntas a Jev, agrupadas en **un solo pedido**. El `state` lleva el borrador como lista de filas y el pedido:

1. `operation`: `choice` entre las operaciones de la tabla.
2. `target`: `choice` entre las filas del borrador («Día A · Sentadilla goblet con kettlebell»), o entre días o comidas según la operación.
3. `value`: `choice` entre valores discretos **ya acotados por las reglas de seguridad**, cuando la operación lo pide (series de 1 a 6, kcal en pasos de 50 dentro de los límites, días de 2 a 6…).

| Rutina | Dieta |
|---|---|
| `replace_exercise`, `update_prescription` (series, reps, descanso, peso), `add_exercise`, `remove_exercise`, `move_day` (día de la semana), `change_days` (regenera), `change_session_time`, `avoid` (equipo, articulación o patrón: reemplazo en lote), `regenerate_day`, `rename`, `question`, `other` | `change_kcal`, `exclude` (alimento, grupo o alérgeno, como «sin lácteos»: reemplazo en lote), `replace_food`, `change_portion`, `change_meal_time`, `add_meal`, `remove_meal`, `more_protein`, `question`, `other` |

Para elegir el reemplazo, el código arma los candidatos con las mismas reglas de alternativas y Jev elige con `choice`, con el pedido como contexto. Esto puede ir en el mismo pedido o en uno segundo si la operación no se sabía de antemano. Después:

- Las porciones y las kcal se vuelven a resolver (§5.4).
- Se crea la versión (`cause: "chat"`) y se valida.
- Luna redacta qué hizo, con los hechos: filas cambiadas, kcal antes y después, proteína antes y después. Por ejemplo: «Quité los 2 lácteos… queda en 1529 kcal y baja 5 g de proteína».

Si la confianza de `operation` o de `target` es menor que 0.5, **no cambia nada**: pregunta con opciones rápidas (las 3 más probables).

**«¿La cambio también?»** Tras un `replace_exercise`, el código busca otras filas del mismo patrón con la misma característica (por ejemplo, otra sentadilla con carga libre). Si hay, deja una parte `suggest` con opciones que mandan el pedido ya armado.

### 4.6 Corridas y SSE

Una **corrida** (`ai_runs`) es una generación, regeneración o interpretación de un mensaje.

- Su estado y sus eventos se **guardan** en `ai_run_events`, que se borra a las 24 h. Así una conexión que se cae no pierde nada.
- Hay **una corrida a la vez por hilo**: otra mientras corre → 409 `{ reason: "RUN_IN_PROGRESS", runId }`.
- Las corridas van en una cola en memoria, con concurrencia configurable (`AI_RUN_CONCURRENCY`, por defecto 2, por la memoria del VPS).
- Al reiniciar la API, las corridas a medias quedan `failed` con el mensaje «Se interrumpió, vuelve a intentarlo».

**`GET /api/ai/threads/:id/stream`** → `text/event-stream`. Sesión y organización como en `/api/threads/:clientId/stream` (`X-Org-Id` o `?orgId=`).

| Evento | Datos | Cuándo |
|---|---|---|
| `ready` | `{ threadId, activeRunId: string \| null }` | Al conectar (`retry: 3000`) |
| `run` | `{ runId, status: "running" \| "done" \| "failed" \| "canceled", purpose }` | Al empezar y al terminar una corrida |
| `step` | `{ runId } & RunStep` | Cada paso («Filtré el catálogo · 61 de 194») |
| `row` | `{ runId, where: { dayKey } \| { mealRowId }, row: RoutineRow \| DietItem }` | Cada fila que se resuelve, **provisional** hasta `version` |
| `text` | `{ runId, messageId, delta }` | Deltas de Luna (el porqué y la respuesta) |
| `version` | `DraftVersion` | Versión guardada |
| `message` | `AiMessage` | Mensaje completo (de la persona o de la IA) |
| `thread` | `AiThread` | Cambió el estado del hilo (aprobado, esperando al cliente…) |
| `closed` | `{ message }` | Se perdió el acceso; luego se cierra |

- Latido cada 25 s.
- El `id:` del SSE es `<runId>:<seq>`. Con `Last-Event-ID`, o `?lastEventId=`, se reenvían los eventos posteriores de esa corrida.
- Si la corrida ya terminó y se borraron sus eventos, se manda `thread`, `version` y el último `message`.

**Límite conocido (D14):** los eventos en vivo salen del proceso (`Realtime`). Con una sola réplica no hay problema. Para escalar hay que publicar por `LISTEN/NOTIFY` de Postgres; el diseño ya lo permite porque todo está en la base.

---

## 5. Generación con el catálogo real y reglas de seguridad (b)

### 5.1 Requisito de datos: enriquecer el catálogo (la dependencia más grande)

Hoy un ejercicio solo tiene músculo, equipo y nivel, y un alimento no tiene alérgenos. **Sin estos datos no hay seguridad**, y no se deben inferir en tiempo real. Se agregan a la semilla con este proceso:

1. Se construyen **fuera de línea**, con reglas y una pasada de Jev para sugerir.
2. **Una persona los revisa** y quedan en `seed/data/*.json` versionado.
3. Una prueba exige que todos los ejercicios y los alimentos aptos para planes tengan todos los campos.

| Ejercicios (todos los del catálogo) | Tipo | Para qué |
|---|---|---|
| `pattern` | `MovementPattern`: `sentadilla`, `bisagra`, `zancada`, `empuje_h`, `empuje_v`, `jalon_h`, `jalon_v`, `core_estabilidad`, `core_rotacion`, `gemelo`, `aislamiento_brazo`, `aislamiento_pierna`, `cardio`, `movilidad` | Plantillas por día y reemplazos parecidos |
| `jointLoad` | `Record<Joint, 0 \| 1 \| 2 \| 3>` | Excluir lo que carga una lesión |
| `impact` | `boolean` (saltos, carrera) | PAR-Q de articulaciones, sobrepeso, embarazo, principiante en las primeras 2 semanas |
| `timed` | `boolean` (plancha, isométricos) | Series por tiempo (`durationS`) |
| `stance` | `"de_pie" \| "sentado" \| "apoyado" \| "suelo"` | Preferencias como «se cansa de pie» |
| `freeWeight` | `boolean` | Preferencia por máquinas y progresión prudente |

| Alimentos | Tipo | Para qué |
|---|---|---|
| `allergens` | `("lactosa" \| "gluten" \| "mariscos" \| "pescado" \| "mani" \| "frutos_secos" \| "huevo" \| "soya")[]` | **Bloqueo absoluto** |
| `planner` | `boolean`: forma habitual de consumo (cocido o listo), no un insumo crudo ni industrial raro | Lo que la IA puede elegir para un plan |
| `diet` | `("vegetariana" \| "vegana")[]` | Estilo de comida |
| `mealTypes` | `("desayuno" \| "media_manana" \| "almuerzo" \| "media_tarde" \| "cena")[]` | Qué tiene sentido en cada comida |
| `defaultPortion` | etiqueta de `portions` | Porción casera inicial |

**Tamaños medidos del catálogo y su efecto en Jev** (`choice` admite hasta 255 opciones):

- Ejercicios: **unos 200 → caben en una sola pregunta** (la cifra sale de los datos). Aun así, siempre se filtran antes por seguridad, equipo y patrón; en la práctica quedan entre 5 y 40 por hueco.
- Alimentos: **1631**, por grupo:

| carnes | cereales | pescados | frutas | verduras | tuberculos | leguminosas | otros | grasas | bebidas | lacteos | azucares | huevos |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 438 | 248 | 171 | 163 | 143 | 102 | 94 | 77 | 57 | 53 | 38 | 26 | 21 |

  Cada hueco de comida pide un grupo y además se filtra por `planner`, `mealTypes`, alérgenos, estilo y lo que no le gusta. Si aun así quedan más de 255 (solo podría pasar con `carnes`), se ordenan por `catalogRank` y lo común primero, y se toman los 255 primeros. La meta de `planner` es que ningún grupo pase de 200.

### 5.2 Rutina: pasos de la generación

| Paso (`RunStep.key`) | Quién | Qué |
|---|---|---|
| `context` | código | Contexto mínimo (§3.4) y campos que faltan (§4.4) |
| `filter` | código | Catálogo apto según: equipo disponible; nivel ≤ el del cliente (principiante: solo principiante); sin `jointLoad ≥ 2` en una articulación con lesión activa o señal de dolor abierta; sin `impact` si corresponde; preferencias (`stance`, máquinas). Detalle: «61 de 194 ejercicios sirven» |
| `split` | Jev `choice` | Entre las **plantillas de división válidas para esos días**: cuerpo completo ×3, torso/pierna, empuje/jalón/pierna, etc. Están en código (`packages/shared/ai/splits.ts`). Cada día es una lista de **huecos** por patrón; por ejemplo, Día A: `sentadilla`, `empuje_h`, `jalon_h`, `bisagra`, `core_estabilidad` |
| `choose` | Jev `choice` | **Un pedido con una pregunta por hueco**: las opciones son los ejercicios filtrados de ese patrón y el `state`, el contexto y el pedido. Si se repite un ejercicio en un mismo día o se pasa el límite de variedad, se toma el siguiente por probabilidad. Cada fila sale por SSE (`row`) |
| `prescribe` | código | Series, reps y descanso desde la **tabla objetivo × nivel × patrón** (abajo). Peso inicial: `null` para principiantes; para los demás, el récord reciente × 0.8 si existe |
| `validate` | código | Tiempo estimado por día: series × (trabajo + descanso) + 5 min, ≤ `sessionMinutes` × 1.1; si se pasa, se quitan huecos accesorios. Volumen semanal por músculo. Reglas del §5.6 |
| `why` | Luna | «Por qué así», ≤ 45 palabras, con los hechos: nivel, división, días, minutos, filtros aplicados y preferencia usada |

**Tabla de prescripción (valores de partida, se pueden ajustar en código):**

| Objetivo \ nivel | principiante | intermedio | avanzado |
|---|---|---|---|
| ganar fuerza | 3 × 8–10 · 90 s | 4 × 5–8 · 120 s | 4–5 × 3–6 · 150 s |
| ganar músculo | 3 × 10–12 · 75 s | 4 × 8–12 · 90 s | 4 × 6–12 · 90 s |
| bajar grasa y energía | 3 × 10–15 · 60 s | 3–4 × 10–12 · 60 s | 4 × 8–12 · 60 s |
| core (`timed`) | 3 × 20–30 s · 45 s | 3 × 30–45 s · 45 s | 3 × 45–60 s · 45 s |

**Progresión** (texto de plantilla):

- Principiante: «Semanas 1 y 2, técnica con 3 repeticiones en reserva. Desde la 3, +2,5 kg cuando complete todas las series».
- Intermedio y avanzado: doble progresión (primero repeticiones, luego peso).

### 5.3 Dieta: pasos de la generación

| Paso | Quién | Qué |
|---|---|---|
| `context` | código | Contexto, alergias, estilo, horarios y patrones de registro |
| `energy` | código | **Mifflin-St Jeor** con peso, talla, edad y sexo (con `sex: "x"`, el promedio de las dos fórmulas). Factor de actividad por ocupación (`activity`) y días de entrenamiento: entre 1.2 y 1.725. Ajuste por objetivo: bajar grasa −15 % a −20 % (máx. −500 kcal); ganar músculo +10 %; lo demás, 0. **Después se acota la meta al rango permitido**: nunca bajo el piso absoluto de `KCAL_FLOOR` y, para el usuario directo, nunca bajo el BMR (se achica el déficit). Así una generación nunca produce un bloqueo. Metas: proteína 1.8 g/kg para bajar grasa o ganar músculo, 1.4 g/kg en otro caso (con IMC ≥ 30, sobre el peso a IMC 25); grasa 25 % de las kcal y ≥ 0.6 g/kg; carbos, el resto. Detalle: «Gasto estimado 1950 kcal · déficit moderado: unas 1560 kcal» |
| `meals` | Jev `choice` | Entre **estructuras de comidas**: 3, 4 o 5 comidas con horas, según horario, trabajo y patrones («desayuno rápido», «almuerzo de táper», «cena antes de las 9»). Cada comida tiene **huecos por grupo**; por ejemplo, Desayuno: cereal + lácteo (o sustituto) + fruta. Están en código, con su parte de las kcal del día |
| `choose` | Jev `choice` | Una pregunta por hueco, con los alimentos filtrados de ese grupo como opciones (§5.1). Un solo pedido |
| `solve` | código | **Resolver porciones** (§5.4) |
| `sum` | código | Totales por comida y del día **desde la tabla** |
| `validate` | código | kcal del día dentro de ±5 % de la meta; proteína ≥ 90 % de la meta; §5.6 |
| `why` | Luna | «Por qué así», con déficit, kcal, proteína y las preferencias que se respetaron |

### 5.4 Resolver porciones (sin IA)

Para cada comida, cada alimento elegido toma una porción de su lista `portions` (porción casera) multiplicada por 0.5, 1, 1.5 o 2. Se buscan todas las combinaciones (como mucho 5 alimentos × 8 opciones, unas 33 mil, en milisegundos) y se elige la que minimiza:

`|kcal − meta de la comida| / meta + 0.5 × max(0, proteína meta − proteína) / proteína meta + 0.1 × (porciones fraccionarias)`

Después, una pasada del día corrige el error que se acumula moviendo la comida con más margen.

`macros = grams / 100 × fila de la tabla`. Se redondea **solo al mostrar**: kcal al entero, macros al gramo.

### 5.5 Almacenamiento de la dieta: de intercambios a alimentos

Hoy una dieta tiene `diet_meals.exchanges` (intercambios por grupo) y un `exampleMenu` en texto. Pasa a esto:

- Nueva tabla **`diet_meal_items`**: `id`, `mealId`, `foodId`, `portionLabel`, `portionCount`, `grams`, `order`, y una **foto de los macros al aprobar**: `kcal`, `proteinG`, `carbsG`, `fatG`. Así el historial no cambia si se edita un alimento propio del espacio.
- `diets` agrega `energy` (jsonb), `version` y `source` (`"ia" | "manual" | "legado"`). `kcalTarget` y los macros de `diets` pasan a ser **la meta**; los totales salen de los ítems.
- **`exchanges` y `exampleMenu` se mantienen en las dietas viejas** (`source: "legado"`) y la app las sigue mostrando como hoy. Las dietas nuevas los dejan vacíos. No se convierte nada automáticamente.
- Un **ajuste** se aplica en el sitio (D19): las filas sin cambios conservan su id, así que `nextDayId`, el historial «previo» de cada serie y los récords siguen funcionando.
- `GET /api/me/plan` y `GET /api/food-logs` (`targets`) siguen igual: `targets` = `kcalTarget` y macros de `diets`. `Diet` suma `meals[].items: DietItem[]` y `totals`.
- Rutinas:
  - `routine_exercises` agrega `durationS` (`repsMin` y `repsMax` pasan a ser opcionales cuando hay `durationS`) y `pausedAt` y `pausedReason` (§8.4);
  - `routine_days` agrega `weekday` y `estMinutes`;
  - `routines` agrega `split`, `progression`, `version`, `source`, `approvedBy`, `approvedAt`, `threadId` y `draftVersionId`.

### 5.6 Reglas de seguridad: bloqueos y advertencias

```ts
type SafetyWarning = { code: SafetyCode; severity: "block" | "warn"; overridable: boolean; message: string; rowId: string | null; facts: Record<string, unknown> }
```

| Código | Regla | Profesional | Usuario directo (IA sola) |
|---|---|---|---|
| `ALLERGEN` | Alimento con un alérgeno o intolerancia de la ficha | **Bloqueo** (si la ficha está mal, se corrige la ficha) | Bloqueo |
| `INJURY_LOAD` | Ejercicio con `jointLoad ≥ 2` en una articulación con lesión activa o dolor abierto | Advertencia, se puede pasar con motivo | Bloqueo |
| `KCAL_FLOOR` | kcal < 1200 en mujeres, 1500 en hombres o 1350 con `x` (piso absoluto) | Advertencia, se puede pasar con motivo | Bloqueo |
| `BELOW_BMR` | kcal < BMR × 0.9. Con actividad 1.2 y −20 %, la meta queda en 0.96 × BMR, así que un sedentario normal **no** la activa | Advertencia | Imposible: el paso `energy` acota la meta al BMR |
| `DEFICIT_MAX` | Déficit > 25 % del gasto (directo: > 20 %) | Advertencia | Bloqueo |
| `PREGNANCY` | Embarazo o posparto < 6 meses con déficit, impacto o `jointLoad.espalda_baja ≥ 2` | Advertencia | Bloqueo (y sin ajustes automáticos) |
| `LEVEL` | Ejercicio de nivel mayor al del cliente | Advertencia | Bloqueo |
| `IMPACT` | `impact` con PAR-Q de articulaciones, IMC ≥ 30 o principiante en sus 2 primeras semanas | Advertencia | Bloqueo |
| `PARQ_INTENSITY` | Alta intensidad con PAR-Q de corazón, dolor de pecho o mareo | Advertencia | Bloqueo |
| `PROGRESSION` | Subida de carga > 10 % por semana o de volumen > 20 % por semana | Advertencia | Bloqueo (directo: máx. +2,5 kg o +1 serie por semana) |
| `TIME_OVER` | Día estimado > tiempo disponible + 15 % | Advertencia | Se recorta solo |
| `VOLUME` | > 20 series semanales por músculo | Advertencia | Se recorta solo |
| `PROTEIN_HIGH` | > 2.5 g/kg | Advertencia | Bloqueo |
| `RISK_OPEN` | Señal de riesgo abierta que toca lo que se cambia | Advertencia en la propuesta | No se ajusta solo (§8.4) |
| `NOT_IN_CATALOG` | `exerciseId` o `foodId` que no es del catálogo global ni del espacio | Bloqueo (400) | Bloqueo |
| `UNTAGGED` | Ejercicio o alimento propio del espacio sin datos de seguridad (los creados antes de la 0005) | Advertencia: solo se puede poner a mano; la IA nunca lo elige | La IA nunca lo elige |

**Ejercicios y alimentos propios.** Desde la migración 0005, `POST /api/exercises` exige `pattern`, `jointLoad`, `impact`, `timed` y `stance`, y `POST /api/foods` exige `allergens` (lista vacía explícita si no tiene) y `planner`. Así `ALLERGEN` e `INJURY_LOAD` se pueden evaluar también con ellos. Los que ya existen quedan `UNTAGGED` hasta que alguien los completa con `PATCH`.

- La IA **nunca propone** algo que viole un bloqueo, porque los filtros lo dejan fuera antes de preguntarle a Jev.
- Las advertencias aparecen cuando **el profesional** edita una fila a mano o cuando la ficha cambió.
- Aprobar con una advertencia sin aceptar → 409 `NEEDS_OVERRIDE`.
- La IA nunca da indicaciones médicas. Luna tiene prohibidos los diagnósticos y los medicamentos (§1.4), y ante una señal grave (dolor de pecho, desmayo, falta de aire) el texto es una plantilla fija: «busca atención médica».

---

## 6. Propuestas automáticas y bandeja «Por aprobar» (c)

### 6.1 Tipos

```ts
type Proposal = {
  id: string; client: { id: string; name: string; image: string | null }
  kind: "routine_adjust" | "diet_adjust" | "progression" | "change_request" | "review_inherited_plan"
  source: "watcher" | "client" | "coach" | "catalog"
  status: "pending" | "approved" | "edited_approved" | "discarded" | "superseded" | "expired" | "auto_applied" | "blocked_risk"
  priority: "risk" | "client_waiting" | "normal"
  title: string                         // "Cambiar la sentadilla por prensa"
  reason: string                        // 1 línea: "No completó la sentadilla 2 semanas y reportó dolor de rodilla."
  why: string                           // párrafo de Luna: "La rodilla le molesta al bajar con carga libre…"
  evidence: Evidence[]                  // "En qué se basa"
  plan: PlanRef & { scope: { dayId?: string; dayName?: string; mealId?: string } }   // versión base
  changes: RowChange[]                  // antes y después
  appliesTo: { kind: "permanent" } | { kind: "date"; date: string }                 // "solo por hoy"
  warnings: SafetyWarning[]
  clientNote: string | null             // borrador de Luna, editable al aprobar
  request: { kind: ChangeRequestKind; text: string; createdAt: string } | null      // si vino del cliente (§7)
  threadId: string | null               // si se editó
  createdAt: string; expiresAt: string; decidedBy: { id: string; name: string } | null; decidedAt: string | null
}
type Evidence =
  | { type: "sets_incomplete"; exercise: { id: string; name: string }; dayName: string; sessions: { date: string; done: number; planned: number }[] }
  | { type: "quote"; source: "checkin" | "message" | "request"; refId: string; date: string; text: string }
  | { type: "profile"; field: string; text: string; since: string | null }
  | { type: "load_stall"; exercise: { id: string; name: string }; weeks: number; topSet: { weightKg: number; reps: number } }
  | { type: "easy_completion"; exercise: { id: string; name: string }; sessions: number }
  | { type: "adherence"; weeks: number; planned: number; done: number }
  | { type: "weight_trend"; points: { date: string; kg: number }[]; weeklyPct: number }
  | { type: "food_logs"; days: number; loggedDays: number; avgKcal: number; targetKcal: number }
```

### 6.2 El vigilante (job)

`jobs/watcher.ts` corre dentro del proceso de la API, igual que los recordatorios:

- **Cuándo**:
  - una pasada completa cada noche a las 03:00 en la zona de cada espacio;
  - además, **por evento**, con 10 minutos de espera para juntar varios: al terminar un entrenamiento, al llegar un check-in o al llegar un mensaje del cliente.
- **Qué evalúa**: cada cliente activo con plan aprobado, con las **reglas deterministas** de la tabla. Jev solo interviene en la detección de dolor en el texto (§6.3).
- **Cómo arma la propuesta**: con el mismo motor de edición de los hilos (las operaciones del §4.5, decididas por regla), los mismos filtros de seguridad y Jev para elegir el reemplazo. Luna redacta `reason`, `why` y `clientNote`.

| Regla | Señal | Propuesta |
|---|---|---|
| `sets_incomplete` | Un ejercicio con < 75 % de sus series hechas en las 2 últimas sesiones de ese día | Bajar volumen o reemplazar por otro del mismo patrón con menos carga articular (si hay dolor, ver §6.3) |
| `easy_completion` | Todas las series y repeticiones al tope en 2 sesiones seguidas | `progression`: +2,5 kg (o +1 rep si no hay peso) |
| `load_stall` | Mismo peso y reps ≥ 3 semanas con todas las series hechas | Cambiar el rango o la variante |
| `adherence_low` | < 50 % de las sesiones planeadas en 2 semanas | Menos días o sesiones más cortas |
| `weight_flat` | Peso ±0.2 % por semana en 3 semanas, con cumplimiento ≥ 70 % y objetivo de bajar o subir | Dieta: −100 a −150 kcal (o +150) dentro de los límites |
| `weight_fast` | Pérdida > 1 % por semana en 2 semanas | Dieta: subir kcal **y** abrir señal de riesgo `perdida_rapida` |
| `food_off_plan` | Registra ≥ 5 de 7 días y la media se desvía > 15 % de la meta | Ajustar la estructura (por ejemplo, mover kcal a la cena si cena tarde) |
| `pain_reported` | Dolor detectado en un check-in, un mensaje o un pedido (§6.3) | Reemplazar los ejercicios que cargan esa articulación |

- **Sin duplicados.** `dedupeKey = clientId:regla:objetivo:semana ISO`. Como máximo 3 propuestas pendientes por cliente.
- **Enfriamiento.** Tras «Descartar», la misma regla y el mismo objetivo no vuelven a proponerse en 14 días. El motivo del descarte (`no_aplica`, `ya_lo_hice`, `otro`) se guarda para medir.
- **Vencimiento.** Una propuesta `pending` vence a los 7 días (`expired`), o el mismo día si es `appliesTo: date`.
- **Base de versión.** Al aprobar, si `plan.version` ya no es la del plan vigente (alguien lo cambió), la propuesta pasa a `superseded` y el vigilante la recalcula en su próxima pasada → 409 `{ reason: "SUPERSEDED" }`.

### 6.3 Detección de dolor y de riesgo en el texto

Cada check-in con nota, cada mensaje del cliente y cada pedido de cambio pasa por **un pedido de Jev solo de texto** (`purpose: "pain_detect"`). El texto va sin los datos de la cuenta: se quitan el nombre del cliente y del profesional cuando aparecen tal cual; el resto del texto libre va como se escribió (§17.2). Las preguntas:

- `noul` «¿habla de dolor o lesión física propia?»;
- `choice` de la articulación (`Joint`, `otra` o `ninguna`);
- `choice` del lado;
- `noul` de **señales de alarma**: dolor de pecho, desmayo, falta de aire, hinchazón fuerte o no poder apoyar;
- `noul` de embarazo.

| Resultado | Qué pasa |
|---|---|
| dolor ≥ 0.7 | Se abre una `RiskSignal` con la cita, se agrega una `Injury` `ia_detectada` sin confirmar y el vigilante corre `pain_reported` |
| alarma ≥ 0.6 | Aviso `risk_flag` con prioridad al profesional. Al usuario directo, la plantilla fija de atención médica. **No se ajusta nada solo** |
| dolor entre 0.4 y 0.7 | Solo se marca en la bandeja («Lucía mencionó molestias, revisa») |

### 6.4 Bandeja «Por aprobar» e Inicio 🏢

- `GET /api/ai/inbox` → `Inbox`. Es todo el Inicio, tanto para la dirección A como para la B.

```ts
type Inbox = {
  greeting: { name: string; date: string }
  summary: { text: string; writtenBy: "luna" | "plantilla"; facts: Record<string, number> } | null   // "Hoy entrenan 14 de tus 31…" (cacheado 1 h)
  proposals: { total: number; items: Proposal[] }     // ORDEN DEL MAZO: risk → client_waiting → más antigua primero
  drafts: { total: number; items: AiThread[] }       // rutinas y dietas nuevas con borrador listo, sin aprobar (20 más recientes)
  hireRequests: HireRequest[]                         // §9
  attention: { client: { id: string; name: string; image: string | null }
    kind: "no_workout" | "no_food_log" | "checkin_pending" | "membership_expiring" | "no_plan" | "profile_incomplete" | "pain_mentioned"
    detail: string; action: { kind: "create_routine" | "create_diet" | "review_checkin" | "open_chat" | "open_profile"; id?: string } }[]
  day: DayItem[]                                      // "Tu día", línea de tiempo
}
type DayItem = { time: string; client: { id: string; name: string } | null
  kind: "workout_planned" | "workout_live" | "workout_done" | "workout_missed" | "checkin_review" | "inactive_nudge"
  title: string; detail: string /* "Entrenando ahora · serie 2 de press" */; workoutId?: string; checkinId?: string }
```

La hora de cada sesión planeada sale de `timeOfDay` de la ficha o de la hora del recordatorio de entrenamiento. Una sesión en curso (`workouts` sin `finishedAt`) es `workout_live`, con su avance.

**En vivo.** `GET /api/notifications/stream` suma el evento `inbox` `{ changed: ("proposals" | "attention" | "day" | "hireRequests")[] }`, y la app vuelve a pedir esa parte. Se manda al crear o decidir una propuesta, al empezar o terminar un entrenamiento, al llegar un check-in y al llegar una solicitud.

**Propuestas:**

- `GET /api/ai/proposals?status=pending&clientId=&limit=&cursor=` → `Proposal[]`.
- `GET /api/ai/proposals/:id` → `Proposal`.
- `POST /api/ai/proposals/:id/approve` `{ clientNote?, idempotencyKey }` → `{ proposal, plan }`. Revalida la seguridad, revisa la versión base y aplica: un cambio permanente sube `version` del plan; uno de un día crea un `plan_override` (§7.3). Avisa al cliente con la nota.
- `POST /api/ai/proposals/:id/edit` → `{ thread: AiThread }`. Abre un hilo `adjust_*` con el borrador = plan vigente + los cambios de la propuesta. Al aprobar el hilo, la propuesta queda `edited_approved`.
- `POST /api/ai/proposals/:id/discard` `{ reason: "no_aplica" | "ya_lo_hice" | "otro", note? }` → `Proposal`.

---

## 7. Pedido de cambio del cliente (d)

### 7.1 Tipos y endpoints

```ts
type ChangeRequestKind = "equipment" | "pain" | "time" | "other"   // "No tengo el equipo", "Me duele algo", "Tengo menos tiempo", "Otra cosa"
type ChangeRequest = {
  id: string; kind: ChangeRequestKind; text: string; date: string           // por defecto hoy
  status: "preparing" | "waiting" | "approved" | "rejected" | "canceled" | "expired"
  professional: { id: string; name: string; typicalResponseMinutes: number | null }   // "suele responder en 1 h"
  decision: { by: { id: string; name: string }; note: string | null; at: string } | null
  createdAt: string
}
```

- 🏢 `POST /api/me/change-requests` `{ kind, text (≤ 500), date? }` → 201 `ChangeRequest` (cliente).
  1. Pasa el texto por la detección de dolor (§6.3). Si encuentra dolor, el `kind` pasa a `pain` aunque el cliente haya elegido otro.
  2. Arma la alternativa con el motor del §4.5, con las restricciones del texto. Por ejemplo, para «no tengo barra, mancuernas de 6 y 10 kg», Jev usa `noul` por cada equipo para saber qué hay ese día.
  3. Crea una `Proposal` (`kind: "change_request"`, `source: "client"`, `priority: "client_waiting"`, `appliesTo: { kind: "date", date }` salvo que el texto pida algo permanente).
  4. Avisa al profesional asignado (`change_request_submitted`).

  Como máximo 3 pedidos abiertos por cliente → 429.
- 🏢 `GET /api/me/change-requests?status=` → `ChangeRequest[]` · `GET /api/me/change-requests/:id` → `ChangeRequest`.
- 🏢 `POST /api/me/change-requests/:id/cancel` → `ChangeRequest`.

Mientras espera, la app muestra «Esperando a Karla» con su pedido, **sin la alternativa de la IA** (D1). La sugerencia «puedes calentar: 5 minutos de movilidad de hombros» es una plantilla por tipo de día, no IA.

### 7.2 Quién aprueba

El profesional aprueba con los endpoints de propuestas (§6.4).

- Con `autoApproveEquipmentSwaps` (D6) y las condiciones de D6, la propuesta queda `auto_applied` en el momento y el profesional la ve en su bandeja como «aplicado solo».
- **Un pedido de dolor nunca se aprueba solo.**
- Si nadie la decide antes del final del día, vence (`expired`) y el cliente recibe `change_request_decided` con «Hoy sigue tu plan normal».

### 7.3 Cambios «solo por hoy»

`plan_overrides`: `orgId`, `clientId`, `date`, `routineDayId`, `rows` (jsonb, filas como `RoutineRow` con ids `ovr_<rowId>`), `proposalId` y `label` («En casa · con mancuernas»).

- `GET /api/me/plan` suma `today: { date, routineDayId, override: { label, rows } | null }`.
- `POST /api/workouts` con un override usa esas filas. `workout_sets.routineExerciseId` guarda el id `ovr_…`; esa columna no tiene clave foránea, así que el historial no se rompe.
- Al día siguiente el override deja de aplicarse, sin hacer nada: «El jueves que viene vuelve el plan normal».

---

## 8. Usuario directo: entrenador IA y límites

### 8.1 Regla

En un espacio `personal` la IA aplica sin aprobación, **dentro de los límites del §8.3**. Todo lo que aplica queda como `Proposal` con `status: "auto_applied"`; eso arma la tarjeta «Ajusté tu plan esta semana», con su botón «Preguntar».

### 8.2 Endpoints (cliente en su espacio `personal`) 🏢

**El usuario directo no usa `/api/ai/*`**: esas rutas son del equipo y le responden 403 (§15). Tiene las suyas, sobre su único hilo `coach`:

- `GET /api/me/coach/stream` → SSE con los mismos eventos del §4.6, solo de su hilo `coach`.
- `POST /api/me/coach/plan` → 202 `{ threadId, runId }`. Genera la rutina y la dieta iniciales. Los pasos se ven por `GET /api/me/coach/stream`: «Rutina de 3 días en casa», «Sin saltos ni impacto los primeros días», «Dieta sin lactosa de unas 1600 kcal», «Cuándo revisar tu avance». Al terminar se **aprueban solas** si no hay ningún bloqueo; si hay alguno, se recortan solas o el paso queda en «necesita un profesional».
- `GET /api/me/coach` → `{ threadId, adjustments: Proposal[] /* las últimas auto_applied */, riskBlocked: Proposal[] }`.
- `POST /api/me/coach/messages` `{ body }` → 202 `{ message, runId }`. Es el chat con el entrenador IA y usa el hilo `coach`. Jev clasifica la intención con `choice` entre:
  - `question_general`: responde Luna con hechos del plan;
  - `shorten_today`: un override de hoy con un circuito de lo más importante, con el tiempo como límite;
  - `swap_equipment`: un override de hoy;
  - `move_session`: mueve la sesión de esa semana a otro día, con override en las dos fechas;
  - `pain_report`: el camino de riesgo del §8.4;
  - `diet_question`;
  - `plan_change`: un cambio permanente; pasa por la regla del vigilante y sus límites;
  - `other`.

  Luna redacta la respuesta y dice qué dejó hecho («Te lo dejé listo en Hoy, solo por esta vez»).
- `GET /api/me/coach/messages?cursor=` → `AiMessage[]`.
- Suscripción (sin pasarela, §10): `GET /api/me/subscription` → `{ status: "none" | "trial" | "active" | "lapsed", trialEndsAt: string | null }` · `POST /api/me/subscription/trial` → igual. **La prueba (14 días) la arranca la API**: al crear el espacio personal (`POST /api/onboarding/direct`) y, en espacios de antes que nunca la tuvieron, la primera vez que usan al entrenador (`POST /api/me/coach/plan` o `/messages`); la app no tiene que pedirla (el `POST …/trial` queda por compatibilidad y no la reinicia). Si ya pagó, no se abre prueba. **Sin montos**: «Ver planes» abre la web.
- **Prueba vencida** (`lapsed`): el plan sigue visible y se entrena (`/me/plan`, entrenamientos, comidas, check-ins). El entrenador IA queda en pausa hasta suscribirse: `POST /api/me/coach/messages` y `POST /api/me/coach/plan` → `409 { reason: "SUBSCRIPTION_LAPSED" }` con un mensaje amable sin montos, y el vigilante no ajusta nada solo (lo de riesgo sí se registra). No se borra nada. La app muestra el botón «Seguir con mi entrenador IA».

### 8.3 Límites prudentes

Son más estrictos que los de un profesional:

- todo lo marcado «Bloqueo» en la columna del directo del §5.6;
- progresión: como máximo +2,5 kg **o** +1 serie por ejercicio por semana, y solo con `easy_completion` en 2 sesiones;
- kcal: nunca por debajo del piso, déficit ≤ 20 % y cambios de ±150 kcal como máximo cada 2 semanas;
- sin ejercicios de nivel mayor;
- sin impacto en las 2 primeras semanas;
- como máximo un ajuste automático por semana en la rutina y otro en la dieta.

### 8.4 Señal de riesgo: no ajusta solo

Pasa con dolor, condición médica, embarazo o pérdida de peso rápida:

1. La propuesta queda `blocked_risk`: no se aplica.
2. **Única acción automática permitida**, porque es protectora: **pausar** los ejercicios con `jointLoad ≥ 2` en esa articulación (`routine_exercises.pausedAt`). La app los muestra «en pausa». Nada se sube y nada se agrega.
3. Luna, con una plantilla de respaldo fija, escribe que no lo ajusta sola y recomienda un profesional. Si es una señal de alarma: «ve a un médico».
4. Opciones: «Buscar un profesional» (catálogo filtrado por esa articulación, §9.2) o «Seguir con el torso por ahora».
5. La señal sigue abierta hasta que el usuario la marca resuelta (`PATCH /api/me/injuries/:id`). Al cerrarla, los ejercicios pausados vuelven **con −1 serie** la primera semana.

---

## 9. Catálogo de profesionales (g)

### 9.1 Perfil público (opt-in)

```ts
type ProProfile = {
  userId: string; visible: boolean
  displayName: string; initials: string; color: string
  image: string | null                                          // la foto de su cuenta; null: iniciales sobre su color
  title: string | null                                          // su oficio tal como quiere verse (máx. 40): «Entrenadora», «Entrenadora y nutricionista»; null: la app muestra «Entrenamiento personal» o «Nutrición» según disciplines. En PUT /api/me/pro-profile es opcional: sin el campo se conserva; vacío o null lo borra
  disciplines: ("training" | "nutrition")[]; headline: string    // "Entrenadora · Coach Karla · Gym Titan"
  bio: string (≤ 600); specialties: Specialty[]                  // "rodilla_espalda", "bajar_grasa", "principiantes", "sin_lactosa"…
  goals: ("bajar_grasa" | "ganar_musculo" | "rehabilitacion" | "rendimiento")[]
  modality: ("presencial" | "online")[]; districts: string[]; languages: string[]
  acceptsClients: boolean
  hireOrgId: string                                              // espacio donde entra quien la contrata (su independiente o el gym, §9.4)
  orgs: { id: string; name: string; kind: OrgKind }[]
  stats: ProStats
}
type ProStats = {                                                // de los últimos 90 días, calculado cada noche
  rating: number | null; reviewsCount: number                    // rating = promedio simple; el orden usa el bayesiano
  activeClients: number; responseMedianMinutes: number | null; compliancePct: number | null
  computedAt: string
}
```

- `GET /api/me/pro-profile` → `ProProfile | null` · `PUT /api/me/pro-profile` → `ProProfile`.
  - Solo puede crearlo quien es `trainer`, `nutritionist`, `owner` o `admin` con disciplinas.
  - `hireOrgId` tiene que ser un espacio suyo: uno `trainer` del que es owner, o un `gym` que lo permita (`orgs.catalogEnabled`, que el owner o admin activa en Ajustes).
- **Sin precio** (D3).

### 9.2 Búsqueda

- `GET /api/catalog/professionals?q=&goal=&specialty=&discipline=&modality=&district=&minRating=&available=true&joint=&near=<distrito>&limit=20&cursor=` → `ProCard[]` (paginado). Es pública para cualquier usuario autenticado, sin 🏢.
  - `joint` filtra por la especialidad que corresponde: rodilla → `rodilla_espalda` y `rehabilitacion`.
  - `near` es un distrito; las distancias salen de una tabla fija de centroides de los distritos de Lima.

```ts
type ProCard = Pick<ProProfile, "userId" | "displayName" | "initials" | "color" | "image" | "disciplines" | "title" | "headline" | "specialties" | "modality" | "districts"> & { stats: ProStats; distanceKm: number | null }
```

- `GET /api/catalog/professionals/:userId` → `ProProfile & { reviews: Review[] /* 3 últimas */ }` · `GET .../reviews?cursor=` → `Review[]`.

**Orden** (no hay forma de pagar para subir):

`score = 0.40·R + 0.25·C + 0.20·T + 0.15·D`

- `R` = rating bayesiano: `(n·prom + 10·4.0) / (n + 10)`, normalizado de 1–5 a 0–1;
- `C` = cumplimiento medio de sus clientes, 0–1;
- `T` = `1 − min(respuesta en minutos, 1440) / 1440`;
- `D` = cercanía: 1 si está en el mismo distrito, decae hasta 0 a 15 km. Si es solo `online`, vale 0.5.

Sin `acceptsClients`, no aparece. Con menos de 3 clientes activos, `C` y `T` usan el promedio del catálogo, para no castigar al que recién empieza. Las fórmulas viven en código y se cambian sin migración.

### 9.3 Contratar

```ts
type HireRequest = {
  id: string; from: { id: string; name: string; initials: string; district: string | null }
  to: { userId: string; name: string }; status: "pending" | "accepted" | "rejected" | "canceled" | "expired"
  message: string; shareHistory: boolean
  snapshot: { profile: ClientProfile; riskSignals: RiskSignal[]; sessions: number; compliancePct: number | null; plan: PlanRef[] }   // lo que ve el profesional
  searchedFor: { goal?: string; joint?: string; district?: string } | null   // "Buscó «bajar grasa» y «rehabilitación» en Surco"
  aiRecommended: boolean                                                       // "La IA de su app le recomendó un profesional"
  createdAt: string; expiresAt: string; decidedAt: string | null; rejectReason: string | null
}
```

- `POST /api/catalog/professionals/:userId/requests` `{ message (≤ 500), shareHistory: boolean = true }` → 201 `HireRequest`.
  - Lo puede pedir quien tiene espacio `personal` y **no** tiene una solicitud pendiente.
  - Vence a los 7 días.
  - Avisa al profesional (`hire_request`).
- `GET /api/me/hire-requests` → `HireRequest[]` (las suyas) · `POST /api/me/hire-requests/:id/cancel`.
- 🏢 `GET /api/hire-requests?status=pending` → `HireRequest[]` (el profesional, en su `hireOrgId`).
- 🏢 `POST /api/hire-requests/:id/accept` → `{ client: ClientDetail }`. Ejecuta el traspaso (§9.5); el profesional queda como `trainerId` o `nutritionistId` según sus disciplinas.
- 🏢 `POST /api/hire-requests/:id/reject` `{ reason? }` → `HireRequest`.

### 9.4 Dónde entra el cliente

- Entra en el espacio `hireOrgId` del perfil.
- Si es un gym: entra como `client` del gym, asignado a ese profesional, y **lo paga el gym**. Por eso el gym tiene que haber activado `catalogEnabled`.
- Si el profesional es independiente: entra en su espacio `trainer` y lo paga él.

### 9.5 Traspaso de datos (D10)

**Al aceptar**, todo en una transacción. Con `shareHistory: false` solo se hace lo marcado con †.

| Tabla del espacio `personal` | Qué pasa |
|---|---|
| `memberships` / `clients` † | Se crea la membresía `client` en el destino (`clients.origin = "catalog"`, `trainerId` o `nutritionistId`). La del espacio personal queda `inactive` con `pausedAt` |
| `client_profiles` † | Nada: es de la persona (D9). El destino la ve desde ahora |
| `workouts`, `workout_sets` | **Se mueven** (`org_id` al destino) |
| `checkins` y sus fotos (`files`) | Se mueven, archivos incluidos (`files.org_id`) |
| `food_logs`, `food_photos` y sus fotos | Se mueven |
| `routines` y `diets` **vigentes** del cliente | Se mueven como plan vigente y se crea la propuesta `review_inherited_plan` («Revisa el plan que trae Andrea»). Las no vigentes se quedan |
| `routine_exercises.pausedAt` | Se mantienen. El profesional decide al revisar |
| `plan_overrides` futuros | Se borran |
| `messages` y el hilo `coach` (chat con la IA) | **No se mueven**: son su conversación privada con la IA y se quedan en el espacio personal |
| `ai_threads` del espacio personal | No se mueven |
| `client_active_month` † | El mes en curso del espacio personal se borra (D4) |
| `notifications` | Se quedan (son de la persona) |
| Señales de riesgo † | Siguen abiertas (son de la persona). El profesional las ve en la solicitud y en la ficha |

**Al dejar al profesional**:

- Con `DELETE /api/team/...`, o cuando el cliente se va: `POST /api/me/leave` `{ orgId }`.
- Si tenía un espacio `personal`, este se reactiva y **se copia** el historial de ese espacio: entrenamientos, check-ins, comidas y fotos, con archivos duplicados. También el plan vigente, que en el espacio personal queda sujeto a los límites del directo, así que se revalida y se recorta.
- El espacio del profesional conserva sus registros como hoy con un cliente inactivo.
- Los días de cobro siguen la regla D4.

### 9.6 Puntuar

```ts
type Review = { id: string; author: { displayName: string /* "Lucía F." */ }; stars: 1 | 2 | 3 | 4 | 5; tags: ReviewTag[]
  comment: string | null; reply: { text: string; at: string } | null; status: "published" | "held" | "removed"; createdAt: string; editedAt: string | null }
type ReviewTag = "responde_rapido" | "explica_bien" | "planes_a_medida" | "me_motiva"
```

- `GET /api/me/reviewable` → `[{ professional: { userId, name }, weeksTogether, existing: Review | null, canWriteAt: string | null }]`.
  - Para puntuar hay que haber sido cliente asignado a ese profesional **al menos 14 días**. Para eso se agrega `client_assignments` (`orgId`, `clientId`, `staffId`, `discipline`, `from`, `to`), que guarda el historial de asignaciones. Hoy solo existe la asignación actual.
  - **Una oportunidad por mes**: si ya puntuó en los últimos 30 días, `canWriteAt` dice desde cuándo puede actualizar.
  - La tarjeta «¿Cómo te va con Karla?» aparece a las 4 semanas.
- `POST /api/catalog/professionals/:userId/reviews` `{ stars, tags, comment? (≤ 600) }` → `Review`. Si ya tenía una, la reemplaza; la anterior queda en el historial.
- `POST /api/reviews/:id/reply` `{ text (≤ 400) }` → `Review` (el profesional, una respuesta editable).
- `POST /api/reviews/:id/report` `{ reason: "ofensiva" | "falsa" | "otra", note? }` → 202.

**Moderación con Jev** (`purpose: "review_moderate"`). Se quita el nombre del autor y el del profesional; el resto del texto va tal cual. Las preguntas son `noul`:

- ofensiva o insultos;
- datos personales (teléfonos, direcciones, salud de terceros);
- no habla de la experiencia (spam);
- posible conflicto (habla como el propio profesional).

| Resultado | Estado |
|---|---|
| Alguna ≥ 0.8 | `held` |
| Alguna entre 0.5 y 0.8, o 3 reportes | `held` y a la cola de revisión |
| El resto | `published` |

Sin texto, se publica directo.

- **Revisión de la plataforma**: rol de plataforma nuevo, `user.platformRole: "staff" | null` (no es de ningún espacio):
  - `GET /api/admin/reviews?status=held` → `Review[]`;
  - `POST /api/admin/reviews/:id/decide` `{ status: "published" | "removed", note }`.
- Un profesional no puede puntuarse ni moderar las reseñas de su espacio.

---

## 10. Cobro por usuario (h)

Solo **conteo**: sin montos ni pasarela.

### 10.1 Definición (D4)

- **Cuenta pagadora** = un espacio: `gym`, `trainer` o `personal`.
- **Usuario cobrable en un mes** = cliente con al menos una «señal de uso» en ese espacio ese mes, en la zona horaria del espacio. Una señal de uso es:
  - cualquier pedido autenticado con `X-Org-Id` de ese espacio y rol `client`;
  - o, en un espacio `personal`, cualquier pedido del usuario.
- Un middleware marca la señal (`client_active_month`, idempotente) **una vez por día por persona y espacio**, con un caché en memoria para no escribir en cada pedido.
- El uso de un cliente `inactive` (pausado) **no** cuenta: solo cuenta el uso mientras está `active`. Por eso «pausado después de usar» cuenta en el mes en que usó la app antes de la pausa.
- Un usuario directo que acepta como cliente la invitación de un profesional pasa igual que al contratar: su espacio personal se pausa (sin la copia del historial) y su entrenador IA responde `409 PAUSED`.
- El **job diario actual** (`runActiveClientsJob`), que cuenta por `status`, **se retira**. La tabla se queda, con columnas nuevas.
- **Corte**: los meses anteriores al despliegue se quedan como están (definición por estado) y `history` los marca con `definition: "estado"`. Desde el mes del despliegue, `definition: "uso"`. El mes del corte se cuenta por uso desde ese día y suma los marcados por el job viejo ese mes.
- No cuentan:
  - el equipo;
  - las invitaciones sin aceptar;
  - los clientes que no abrieron la app en el mes, aunque estén `active`.

  Se cuentan aparte, para mostrarlos en «Pausados este mes» e «Invitaciones sin aceptar».

### 10.2 Endpoints 🏢 (owner/admin; en un espacio `trainer`, su owner)

- `GET /api/billing/summary?month=YYYY-MM` → `BillingSummary`. Es «Mi plan» (`plan.html`) y el bloque «Usuarios de tu cuenta» del panel.

```ts
type BillingSummary = {
  month: string; closesOn: string                 // último día del mes en la zona del espacio
  activeToday: number                             // clientes `active`
  joinedThisMonth: number; fromCatalogThisMonth: number
  billable: number                                // usaron la app en el mes
  breakdown: { activeAndUsed: number; pausedAfterUse: number; catalog: number }
  pendingInvitations: number                      // no se cobran
  history: { month: string; billable: number; definition: "estado" | "uso" }[]  // 6 meses
}
```

- `GET /api/billing/users?month=&cursor=` → `[{ client: { id, name, image }, firstUseAt, origin: "invited" | "catalog", status, pausedAt }]`.
- En un espacio `personal`, `GET /api/me/subscription` (§8.2).

---

## 11. Mensajes con respuesta sugerida y resúmenes IA (i)

### 11.1 Respuesta sugerida 🏢

- `GET /api/threads/:clientId/suggestion` → `{ id, body, writtenBy, basedOn: { messageId, facts: string[] }, risk: "none" | "pain" | "alarm" } | null`.
  - Solo la ve el equipo con acceso.
  - Solo hay sugerencia si el último mensaje es del cliente y no tiene respuesta. Si no, `null`.
  - Se calcula **al pedirla** y queda guardada por `messageId` del último mensaje, así que abrir el chat otra vez no gasta.
- Cómo se arma:
  1. **Jev**: la detección de dolor del §6.3 (ya hecha al llegar el mensaje) y `choice` del tema: entrenamiento, dieta, dolor, horario o logística, ánimo, otro.
  2. **Luna** redacta con los últimos 10 mensajes, la ficha mínima, el plan de hoy y las sesiones recientes.

  Con dolor, el texto pide prudencia sin diagnóstico y propone abrir un ajuste. Con alarma, no hay sugerencia libre: va la plantilla de atención médica.
- Enviar: el `POST /api/threads/:clientId/messages` de siempre, con `suggestionId` opcional y `suggestionEdited: boolean`, para medir en reportes cuántas se usan y cuántas se editan. **Nunca se envía sola.**

### 11.2 Resumen de progreso 🏢

- `GET /api/clients/:userId/progress/summary?weeks=4` → `ProgressSummary`. Se guarda por un hash de los datos de entrada y solo se recalcula si algo cambió.

```ts
type ProgressSummary = { text: string; writtenBy: "luna" | "plantilla"; weeks: number
  facts: { compliancePct: number | null; complianceDelta: number | null; weightKg: number | null; weightDeltaKg: number | null
    waistCm: number | null; waistDeltaCm: number | null; photos: number; lastPhotoAt: string | null }
  lifts: { exercise: { id: string; name: string }; from: string; to: string; trend: "up" | "flat" | "down"; detail: string }[]   // "10 → 12,5 kg en 4 semanas", "2 de 4 series desde el 30 nov"
  pendingProposalId: string | null }   // "ya te propuse cambiarla por prensa"
```

Los números los calcula el código y Luna los cita. La validación del §1.4 asegura que el texto no traiga números que no estén en `facts`.

### 11.3 Resumen del check-in 🏢

- Al llegar un check-in se encola su resumen. `Checkin` suma `aiSummary: { text, writtenBy, flags: ("pain" | "weight_fast" | "photos")[] } | null`.
- El resumen cubre los cambios de peso y medidas contra el anterior, la cita de la nota si hay dolor y el cumplimiento de esas semanas.
- `POST /api/checkins/:id/summary/refresh` → lo vuelve a calcular.

### 11.4 Resumen del día

Va en `Inbox.summary` (§6.4): plantilla + Luna con los conteos del día, guardado 1 hora.

---

## 12. Panel de organización: reportes y equipo (j)

Solo para espacios `gym`. Owner y admin; el resto → 403.

### 12.1 Reportes 🏢

- `GET /api/reports/overview?period=week|month|quarter&from=YYYY-MM-DD` → `ReportsOverview`:

```ts
type ReportsOverview = {
  range: { from: string; to: string }; previous: { from: string; to: string }
  activeUsers: { value: number; delta: number }                   // cobrables del período (D4)
  compliance: { value: number | null; deltaPoints: number | null }      // entrenamiento
  dietCompliance: { value: number | null; deltaPoints: number | null }  // días con comidas registradas / días con dieta vigente
  retention: { value: number | null; kept: number; of: number }         // de quienes usaron la app en todo el período anterior, cuántos la usan en este
  proposals: { reviewed: number; approved: number; edited: number; discarded: number; autoApplied: number }
  timeToApprove: { medianMinutes: number | null; deltaMinutes: number | null }
  weeklyCompliance: { weekStart: string; pct: number | null }[]   // 8 semanas
  summary: { text: string; writtenBy: "luna" | "plantilla"; bullets: string[] } | null   // "Valeria tarda 5 h en aprobar dietas…"
  catalog: { newClients: number }
}
```

- `GET /api/reports/professionals?period=` → `[{ person: Person, role, clients, compliance /* entrenamiento de los que entrena */, dietCompliance /* dieta de los que alimenta */, proposals: { approved, edited, discarded }, timeToApproveMedianMinutes, inactive7d }]`.
- Los datos salen de:
  - `ai_proposals`: `createdAt` y `decidedAt`;
  - `workouts` contra las sesiones planeadas;
  - `food_logs` contra los días con dieta vigente (`diets.startDate`);
  - `client_use_days` (usuarios activos y retención).

  El resumen se guarda por período. Luna solo redacta los hechos que calculó el código.

### 12.2 Equipo 🏢

Se conserva:

- `GET /api/team`, que agrega `catalog: { visible, rating } | null`, `lastActiveAt` (última sesión usada) y `disciplines`;
- `PATCH /api/team/:userId`, que agrega `disciplines`;
- `DELETE /api/team/:userId`;
- `/api/invitations` (correo y enlace) y `.../resend`;
- `PATCH /api/clients/:userId` `{ trainerId, nutritionistId }` para asignar, que ahora escribe además en `client_assignments`.
- `GET /api/clients?status=active&missing=trainer|nutritionist&staffId=&q=`: la lista para asignar en Equipo («Clientes»); `missing` trae a los que no tienen entrenador o nutricionista.

Marca y ajustes: `PATCH /api/orgs/current`, que agrega:

- `catalogEnabled`;
- `autoApproveEquipmentSwaps` (D6);
- `district`.

---

## 13. Endpoints que se retiran

**Se retiran** (404 después de que la app y el panel nuevos salgan; durante la transición responden con la cabecera `Deprecation: true`):

| Endpoint | Lo reemplaza |
|---|---|
| `GET /api/dashboard` | `GET /api/reports/overview` (panel) y `GET /api/ai/inbox` (app) |
| `GET /api/billing/usage` | `GET /api/billing/summary` |
| `POST /api/routines`, `PUT /api/routines/:id`, `POST /api/routines/:id/assign` | Hilos: `POST /api/ai/threads` (rutina o plantilla), ediciones del borrador y `POST /api/ai/threads/:id/approve` |
| `POST /api/diets`, `PUT /api/diets/:id`, `POST /api/diets/:id/assign` | Igual que las rutinas |
| `PATCH /api/clients/:userId` con `goal`, `heightCm`, `birthDate` o `sex` | `PATCH /api/clients/:userId/profile`. Se quedan `status`, `endsAt`, `membershipEndsAt`, `trainerId`, `nutritionistId` y `notes` |
| `job:active-clients` (cuenta por `status`) | El middleware de uso (§10.1) |
| `POST /api/orgs` `{ name, kind }` (**retirado: 404**) | `POST /api/onboarding/professional` y `/gym`. El espacio `personal` solo se crea por `/api/onboarding/direct` |

**Se quedan** (la app los usa; el panel deja de usarlos):

- `GET /api/routines` y `GET /api/routines/:id`;
- `DELETE /api/routines/:id` (archiva la plantilla), y lo mismo para dietas;
- `/api/exercises` y `/api/foods` (la Biblioteca, con ejercicios y alimentos propios);
- `/api/clients` (lista);
- `/api/checkins`, `/api/progress`, `/api/workouts`, `/api/food-*`, `/api/threads`;
- `/api/notifications` y `/api/devices`.

**El panel web** solo llama a:

- `/api/me`;
- `/api/orgs/current*`;
- `/api/team*`;
- `/api/invitations*`;
- `/api/clients` (para asignar);
- `/api/reports/*`;
- `/api/billing/*`;
- `/api/notifications*`.

Quitar las pantallas viejas del panel es trabajo del agente del panel, no de la API.

---

## 14. Migraciones y trabajo de semilla

Siguen la numeración de `packages/db/drizzle`. Cada una es una migración de Drizzle con su SQL revisado a mano. Ninguna borra datos hasta la última, que es aparte.

| # | Nombre | Contenido |
|---|---|---|
| 0004 | `cuentas_y_ficha` | `orgs.kind` + `personal`; `orgs.district`, `catalogEnabled`, `autoApproveEquipmentSwaps`, `trialStartedAt`, `trialEndsAt`; `memberships.disciplines`; `invitations.channel`, `code` (único), `name`, `phone`, con `email` que admite null; `clients.origin`, `pausedAt`; **`client_profiles`** (copia `heightCm`, `birthDate`, `sex` y `goal` desde `clients`, quedándose con el registro más reciente si hay varios); `client_profile_changes`; `client_injuries`; `risk_signals`; `parq_responses`; `client_assignments` (se siembra con la asignación actual y `from = clients.createdAt`); `user.platformRole` |
| 0005 | `catalogo_seguro` | `exercises`: `pattern`, `joint_load` (jsonb), `impact`, `timed`, `stance`, `free_weight`. `foods`: `allergens`, `planner`, `diet_styles`, `meal_types`, `default_portion`. Los valores los pone la semilla (§14.1) |
| 0006 | `planes_ia` | `routines`: `split`, `progression`, `version`, `source`, `approved_by`, `approved_at`, `thread_id`, `draft_version_id`. `routine_days`: `weekday`, `est_minutes`. `routine_exercises`: `duration_s`, `reps_min` y `reps_max` que admiten null, `paused_at`, `paused_reason`. `diets`: `energy`, `version`, `source` (las existentes = `legado`). **`diet_meal_items`**. **`plan_overrides`** |
| 0007 | `hilos_ia` | **`ai_threads`**, **`ai_messages`**, **`ai_drafts`**, **`ai_draft_versions`** (`content` jsonb; único por `draft_id`, `number`), **`ai_runs`**, **`ai_run_events`** (`run_id`, `seq`, `type`, `data`; se purga a las 24 h), **`ai_usage`** |
| 0008 | `propuestas` | **`ai_proposals`** (`dedupe_key` único, `base_version`, `evidence`, `changes`, `applies_to`…), **`change_requests`**, **`reply_suggestions`** (`message_id` único), **`ai_summaries`** (`kind`, `subject_id`, `input_hash`, `text`, `facts`) |
| 0009 | `catalogo_profesionales` | **`pro_profiles`**, **`pro_stats`**, **`hire_requests`**, **`reviews`**, **`review_history`**, **`review_reports`** |
| 0009 (real) | `cobro_por_uso` | `client_active_month`: `first_use_at`, `origin`; **`client_use_days`**; `orgs.usage_since`; **`report_summaries`** |
| 0011 | `limpieza` (aparte, después de que salgan la app y el panel nuevos) | Borra `clients.goal`, `height_cm`, `birth_date` y `sex` |

`notifications.kind` (el enum del texto) suma los tipos del §19. Ninguna tabla nueva usa `ON DELETE CASCADE` sobre `user` para un historial que deba quedar anónimo: siguen la regla de `delete-user` (§17.3).

### 14.1 Trabajo de semilla (antes de la generación real)

1. **Ejercicios** (`seed/scripts/exercises/*.ts`): agregar los 6 campos a los 194, en un borrador hecho por reglas (por nombre y equipo) y una pasada de Jev para sugerir `pattern` y `jointLoad`. **Una persona los revisa** con una tabla en `seed/data/exercise-safety.review.csv`.
2. **Alimentos** (`build-foods.ts`): `allergens` por reglas, según nombre y grupo, más una lista de excepciones revisada a mano; `planner`, `mealTypes` y `defaultPortion` por reglas y revisión.
3. Pruebas de la semilla:
   - todo ejercicio tiene `pattern` y `jointLoad` completos;
   - ningún grupo con `planner` pasa de 255;
   - todo alimento que contiene «leche», «queso», «yogur»… tiene `lactosa`.
4. `splits.ts` y `meal-structures.ts` en `packages/shared`, con pruebas que comprueban que cada hueco tiene al menos 3 ejercicios o alimentos aptos para un perfil «sin equipo» y otro «gym completo».

---

## 15. Permisos por rol

«Con acceso» se define como en `docs/API.md`. «Disc.» es tener la disciplina: `training` para rutinas y `nutrition` para dietas. Si un gym no tiene nutricionista asignado al cliente, sigue valiendo la regla de hoy: el entrenador puede hacer la dieta.

| Acción | owner | admin | trainer | nutritionist | client | directo (`personal`) |
|---|---|---|---|---|---|---|
| Pedido libre, contexto, hilos de rutina | ✔ | ✔ | ✔ con acceso | – (ver) | – | su hilo `coach` |
| Hilos de dieta | ✔ | ✔ | ✔ sin nutricionista asignado | ✔ con acceso | – | su hilo `coach` |
| Aprobar y asignar un borrador | ✔ | ✔ | ✔ el suyo* | ✔ el suyo* | – | automático con límites |
| Aceptar una advertencia (`overrides`) | ✔ | ✔ | ✔ | ✔ | – | – |
| Ver, aprobar y descartar propuestas | ✔ | ✔ | sus clientes* | sus clientes* | – | – |
| Pedido de cambio | – | – | – | – | ✔ (el suyo) | vía coach |
| Ficha: ver | ✔ | ✔ | con acceso | con acceso | la suya | la suya |
| Ficha: editar | ✔ | ✔ | con acceso | con acceso | la suya | la suya |
| Pedirle la ficha al cliente | ✔ | ✔ | con acceso | con acceso | – | – |
| Cerrar una señal de riesgo | ✔ | ✔ | con acceso | con acceso | – | marcar resuelta |
| Respuesta sugerida y resúmenes IA | ✔ | ✔ | con acceso | con acceso | – | – |
| Perfil público del catálogo | ✔ con disc. | ✔ con disc. | ✔ | ✔ | – | – |
| Aceptar o rechazar solicitudes | en su `hireOrgId` | en su `hireOrgId` | las suyas | las suyas | – | – |
| Contratar desde el catálogo | – | – | – | – | – | ✔ |
| Puntuar, responder reseña | – | – | responder | responder | puntuar (≥ 14 días) | puntuar (si fue cliente) |
| Reportes del panel | ✔ (`gym`) | ✔ (`gym`) | – | – | – | – |
| Cobro: resumen y usuarios | ✔ | ✔ | – | – | – | su suscripción |
| Uso de IA del espacio (§16) | ✔ | ✔ | – | – | – | – |
| Moderar reseñas | — `platformRole: "staff"` — | | | | | |

\* «El suyo»: el hilo lo creó esa persona o el cliente está asignado a ella. Con `staffSeesAllClients`, cualquiera del equipo con la disciplina que corresponde.

El usuario directo trabaja con su hilo `coach` **solo por `/api/me/coach*`** (§8.2). Para él, `/api/ai/*` también responde 403.

**Lo que el cliente nunca ve:** borradores, hilos, versiones, propuestas pendientes (tampoco la alternativa de su propio pedido, D1), resúmenes IA, respuestas sugeridas y la nota interna. Los endpoints del cliente leen **solo** las rutinas y dietas convertidas en plan y los `plan_overrides` aprobados. Una prueba lo verifica pidiendo como cliente cada ruta de `/api/ai/*` y esperando un 403.

---

## 16. Costos de IA por llamada y límites de uso

### 16.1 Tokens por llamada (estimados)

Los valores se miden con un banco de pruebas, igual que se hizo con la foto. Jev cobra **solo los tokens de entrada**. Luna cobra entrada y salida.

| `purpose` | Jev (entrada) | Luna (entrada / salida) | Pedidos a Jev | Notas |
|---|---|---|---|---|
| `food_photo` (hoy) | ~12 700 | ~300 / ~60 | 2 en paralelo | Medido |
| `request_parse` | 1 500–4 000 | — | 1 | Crece con la lista de clientes (≤ 255) |
| `routine_generate` | 8 000–18 000 | ~700 / ~120 (porqué) | 2: división y huecos | ~15 huecos × opciones filtradas |
| `diet_generate` | 10 000–25 000 | ~800 / ~120 | 2: estructura y huecos | Depende de `planner` por grupo |
| `chat_edit` | 2 000–6 000 | ~500 / ~80 | 1–2 | |
| `client_request` | 2 000–5 000 | ~400 / ~60 | 1–2 | |
| `proposal_reason` | 0–4 000 (reemplazo) | ~700 / ~150 (motivo, porqué y nota) | 0–1 | |
| `pain_detect` | 300–600 | — | 1 | Por mensaje del cliente, check-in con nota y pedido |
| `reply_suggest` | 400–800 | ~1 500 / ~90 | 1 | Solo al pedirla, guardada |
| `progress_summary`, `checkin_summary` | — | ~800 / ~110 | 0 | Guardadas por hash |
| `day_summary`, `report_summary` | — | ~600 / ~100 | 0 | Guardadas 1 h o por período |
| `review_moderate` | 300–600 | — | 1 | |
| `coach_chat` | 1 500–4 000 | ~1 000 / ~120 | 1 | |
| `client_note` | — | ~500 / ~80 | 0 | |

**Fórmula de costo** (solo para Rutina Club; nunca se muestra a usuarios):

`costo = jevIn × AI_RATE_JEV_INPUT + lunaIn × AI_RATE_LUNA_INPUT + lunaOut × AI_RATE_LUNA_OUTPUT`

- Las tarifas, por millón de tokens, van en variables de entorno del servidor y **no se escriben en el repo**.
- `pnpm --filter @easygym/api job:ai-costs --month=` imprime el total por propósito y por espacio en la terminal del operador.
- `ai_usage` guarda los tokens, no dinero: `id`, `orgId`, `userId`, `clientId`, `purpose`, `provider`, `model`, `inputTokens`, `outputTokens`, `latencyMs`, `ok`, `runId`, `createdAt`.

🏢 `GET /api/ai/usage?month=` (owner/admin) → `{ byPurpose: [{ purpose, calls, jevInputTokens, lunaInputTokens, lunaOutputTokens }], budget: { tokensUsed, tokensLimit } }`. **Sin montos.**

### 16.2 Límites

Todos se configuran por entorno. Al pasarse, la respuesta es 429 `limit_reached` con `Retry-After`. **Lo que no usa IA sigue funcionando**: editar filas, alternativas, deshacer, aprobar y ver.

| Límite | Valor por defecto |
|---|---|
| Generaciones (rutina o dieta, incluido regenerar) por profesional por día | 40 |
| Ediciones por chat por profesional por día | 300 |
| Respuestas sugeridas por profesional por día | 200 |
| Corridas simultáneas en la API (`AI_RUN_CONCURRENCY`) | 2 |
| Usuario directo: plan inicial / regenerar por día | 3 |
| Usuario directo: mensajes al coach por día | 40 |
| Pedidos de cambio abiertos por cliente | 3 |
| `pain_detect` por cliente por día | 30 (los demás se marcan para revisión sin IA) |
| Presupuesto mensual de tokens de Jev por espacio | `AI_MONTHLY_JEV_TOKENS_PER_BILLABLE_USER × max(cobrables, 5)` |

- Al 80 % del presupuesto, el owner recibe el aviso `ai_budget_warning`.
- Al 100 % (D16):
  - generar, regenerar, editar conversando, respuestas sugeridas y coach → 429 `limit_reached` («Se acabó el uso de IA de este mes. Puedes seguir editando a mano.»);
  - lo de fondo (vigilante, detección de dolor, resúmenes) sigue **solo con reglas y plantillas**: el léxico de dolor, los reemplazos en el orden de las reglas y los textos de plantilla, marcados `pick.by: "regla"` y `writtenBy: "plantilla"`. **No** se marca como simulado ni se muestra «Modo demostración».

  No se corta el servicio.

---

## 17. Datos de salud y privacidad

### 17.1 Qué es sensible

- la ficha: lesiones, alergias, medidas y PAR-Q;
- las señales de riesgo;
- las citas de dolor;
- los hilos de IA que las mencionan;
- las fotos de check-in.

Solo las ve el equipo con acceso y la propia persona. **Nunca** salen en el catálogo: la solicitud de contratar comparte la ficha solo con el profesional elegido, y solo con `shareHistory`.

### 17.2 Qué se envía a los modelos (mínimo)

- **A Jev**: datos estructurados de la ficha sin identificadores (sin nombre, correo, teléfono ni ids), el pedido del profesional, las filas del borrador y los textos a clasificar. **Ningún nombre va como opción de Jev**: el cliente del pedido libre lo resuelve el código (§4.3). En el texto libre del profesional o del cliente se quitan los nombres conocidos (del cliente y del profesional) cuando aparecen tal cual, y en el pedido de un hilo también los de los demás clientes del espacio («para Sofía y Diego»), pero estos solo escritos con mayúscula, para no borrar «dolores de espalda» si hay una Dolores; lo demás va como se escribió, y la app avisa: «No escribas datos que no hagan falta».
- **A Luna**: el **nombre de pila**, como hoy, y los hechos calculados. Se usa `store: false`.
- No se envían fotos de check-in a ningún modelo. La foto del plato sigue como hoy.

### 17.3 Borrado

| Tabla nueva | `delete-user` del cliente | `delete-user` del profesional | Borrar el espacio |
|---|---|---|---|
| `client_profiles`, `client_profile_changes`, `client_injuries`, `risk_signals`, `parq_responses` | **Se borran** | — | Quedan (son de la persona); se borra solo lo del espacio |
| `ai_threads`, `ai_messages`, `ai_drafts`, `ai_draft_versions`, `ai_runs` del cliente | **Se borran** (citan salud) | Quedan, con autor «Cuenta eliminada» | Se borran |
| `ai_proposals`, `change_requests`, `reply_suggestions`, `ai_summaries` | Se borran | Quedan anónimos | Se borran |
| `plan_overrides`, `diet_meal_items` | Quedan con el plan anónimo (regla de hoy) | — | Se borran |
| `pro_profiles`, `pro_stats` | — | **Se borran** (sale del catálogo) | Se recalcula `hireOrgId` (si era ese espacio, `acceptsClients = false`) |
| `hire_requests` | Se borran | Se borran | Se borran las de ese espacio |
| `reviews`, `review_history`, `review_reports` escritas | **Se borran** y se recalcula el rating | Las recibidas se borran | — |
| `client_assignments` | Quedan con el id anónimo | Quedan con el id anónimo | Se borran |
| `ai_usage` | `userId` y `clientId` → null | `userId` → null | Se borran |
| `client_active_month`, `client_use_days` | Quedan con el id anónimo (base del cobro) | — | Se borran |
| `report_summaries` | — | — | Se borran |
| Espacio `personal` | **Se borra entero** (no tiene a nadie más) | — | — |

---

## 18. Modo simulado y pruebas sin claves

Se extiende la regla de `docs/SPEC.md`: sin `TYPESAFE_API_KEY` u `OPENAI_API_KEY` todo corre **simulado y determinista**, y la respuesta lo dice (`provider: "simulado"` en `AiThread`, `PhotoAnalysis` e `Inbox.summary`), así que la app muestra «Modo demostración». Además, **`AI_MODE=simulado`** lo fuerza aunque haya claves; lo usan el CI y el e2e del panel.

- **`SimulatedDecider`** (Jev):
  - `choice` → **coincidencia de palabras, y si empata, el orden del código**.
    - Se normalizan el texto del `state` (pedido o mensaje) y el `criteria` de cada opción: minúsculas, sin tildes, palabras de ≥ 3 letras.
    - Gana la opción que más palabras comparte con el pedido.
    - Cada opción de operación trae en su `criteria` sus palabras clave. Por ejemplo, `exclude`: «sin, quita, saca, excluye, no come, no toma»; `replace_exercise`: «cambia, por, reemplaza».
    - Con el código: «sin lácteos» → `exclude` y el objetivo `lacteos`; «cambia la sentadilla por prensa» → `replace_exercise`, la fila «Sentadilla…» y el reemplazo «Prensa de piernas».
    - Sin coincidencias, gana la primera opción en el orden del código (parecido, nivel, `catalogRank`), así que elige «lo que elegiría la regla».
    - Probabilidades fijas: 0.78 para la ganadora, luego 0.12, 0.05…; con un empate sin coincidencias, 0.4, que fuerza la pregunta de aclaración del §4.5.
  - `noul` → un léxico por pregunta («duele», «dolor», «molesta» + nombres de articulaciones; «pecho», «desmayo», «mareo» para alarma; «embarazada»), que da 0.9 o 0.1.
  - `score` → el nivel del medio.
  - `box` → como hoy.
  - Los tokens se informan con una estimación: caracteres / 4.
- **`SimulatedAuthor`** (Luna): la **plantilla de cada `purpose`** con los hechos, enviada por SSE en trozos de 3 palabras sin espera, o con `AI_SIM_DELAY_MS` para las demos.
- **Reloj fijo**: `deps.now()` en todos los servicios y jobs nuevos; las pruebas lo fijan, como pide la memoria de pruebas de la app.
- Banco de pruebas con claves reales: **fuera del repo y fuera del CI**, como el de la foto. Lleva 10 fichas de ejemplo y mide:
  - cero bloqueos violados;
  - error de kcal;
  - tokens por `purpose`;
  - acuerdo de Jev con un profesional en una muestra.

**Qué se prueba en el CI sin claves** (vitest + PGlite, `apps/api/test`):

| Área | Pruebas |
|---|---|
| Ficha, PAR-Q, preguntas guiadas | Respuestas → ficha; `needs_clearance` bloquea el plan del directo; historial de cambios |
| Generar una rutina | Filtros (lesión de rodilla → ningún ejercicio con `jointLoad.rodilla ≥ 2`), división, prescripción desde la tabla, tiempo ≤ sesión, eventos SSE en orden (`run` → `step`… → `row`… → `version` → `message` → `run done`) |
| Generar una dieta | kcal dentro de ±5 % de la meta; **totales = suma exacta de la tabla**; sin alérgenos; piso de kcal |
| Editar | «cambia la sentadilla por prensa» y «sin lácteos» con el léxico simulado; `If-Match`; deshacer y restaurar sin volver a llamar al decisor (prueba con un contador de llamadas) |
| Aprobar | Versión exacta; idempotencia; revalidación (agregar una lesión después de generar → `SAFETY_BLOCK`); el cliente ve el plan solo después de aprobar |
| Regla de oro | Todas las rutas `/api/ai/*` como cliente → 403; `GET /api/me/plan` no cambia mientras hay propuestas o borradores |
| Vigilante | Datos sembrados → la propuesta esperada, con evidencia; sin duplicados; enfriamiento; `SUPERSEDED` si el plan cambió |
| Pedido de cambio | Override de un día; vence; D1 (el cliente nunca recibe la alternativa: `GET /api/me/change-requests/:id` no trae filas); D6 con el interruptor |
| Directo | `auto_applied` dentro de los límites; señal de riesgo → `blocked_risk` + pausa; progresión limitada |
| Catálogo | Orden por la fórmula; contratar → traspaso (cada tabla del §9.5); dejar → copia; puntuar solo tras 14 días; moderación por léxico |
| Cobro | Señal de uso → cuenta; el equipo no cuenta; pausado después de usar cuenta; mes del traspaso |
| Reportes | Números con datos sembrados |
| Corridas | Cancelar; reconexión con `Last-Event-ID`; reinicio → `failed`; 409 `RUN_IN_PROGRESS` |
| Límites | 429 al pasarse; modo plantilla al pasarse del presupuesto |
| Luna validada | Un texto con un número inventado → plantilla |
| Borrado | Cada fila del §17.3 |

---

## 19. Avisos nuevos

Se suman a `NotificationKind`, con bandeja + push y su preferencia:

| `kind` | A quién | Preferencia |
|---|---|---|
| `proposal_created` | profesional asignado (uno por cliente por día, agrupado: «3 propuestas por aprobar») | `plan` |
| `change_request_submitted` | profesional asignado | `messages` |
| `change_request_decided` | cliente | `plan` |
| `plan_auto_adjusted` | usuario directo | `plan` |
| `risk_flag` | profesional asignado, o owner y admin si no hay | siempre (no se puede apagar) |
| `profile_requested` | cliente | `plan` |
| `ai_handoff` | profesional que recibe | `plan` |
| `hire_request` | profesional | `messages` |
| `hire_decided` | usuario directo | `messages` |
| `review_received` | profesional | `messages` |
| `ai_budget_warning` | owner del espacio | siempre |

---

## 20. Otros puntos del prototipo

- **Estado en la lista de clientes** (Todos, Atención, Sin plan, Propuesta). `GET /api/clients` suma `state: "al_dia" | "atencion" | "sin_plan" | "propuesta"` y `stateDetail` («Sin entrenar hace 9 días»), con el filtro `?state=`. Se calcula con las mismas reglas de `Inbox.attention` y las propuestas pendientes. Hecho (`services/inbox.ts` › `clientStates`): manda la propuesta por aprobar; después, la atención (dolor, check-in sin revisar, no entrena, no registra comidas, membresía por vencer, ficha incompleta); después, lo que le falta del plan que arma quien mira («No tiene rutina ni dieta»). `null` si el cliente no está activo. La ficha (`GET /api/clients/:id`) trae los mismos `state` y `stateDetail`. Las fechas de `detail` van legibles («Check-in del 9 dic sin revisar», «Su membresía vence el 15 dic»).
- **«¿Le escribo?»** (cliente que no viene). `GET /api/threads/:clientId/suggestion?intent=nudge` → un borrador proactivo de Luna aunque el último mensaje no sea del cliente. Mismas reglas del §11.1, y nunca se envía solo.
- **«Ver lo que ve Lucía».** 🏢 `GET /api/clients/:userId/plan-view` → lo mismo que `GET /api/me/plan` de ese cliente (equipo con acceso), override de hoy incluido.
- **«En dos semanas reviso».** `Proposal.followUpAt` (por defecto 14 días para los reemplazos por dolor). En esa fecha el vigilante vuelve a mirar: si no hay dolor abierto y el cliente completa lo que reemplazó, propone volver al ejercicio original con −1 serie.
- **Recipients en un espacio `personal`.** No hay owner ni admin. Los avisos al equipo no tienen a quién llegar y no se mandan; la IA es quien «revisa» (D15).

## 21. Lista de comprobación (a–j y lo pedido)

| Pedido | Dónde |
|---|---|
| a) Hilos, mensajes, borrador versionado, ediciones por chat y por fila, deshacer, aprobar y asignar con fecha, SSE | §4 (4.1–4.6) |
| b) Jev solo del catálogo; kcal y macros desde la tabla; Luna redacta; seguridad | §1, §5 (5.1–5.6) |
| c) Vigilante, propuestas con antes y después y motivo, bandeja | §6 |
| d) Pedido del cliente → propuesta | §7 |
| e) Ficha como contexto, preguntas guiadas | §3 |
| f) Tipos de cuenta, registro, PAR-Q, señales de riesgo | §2, §8 |
| g) Catálogo: perfil, búsqueda, contratar, aceptar o rechazar, puntuar, moderar, orden | §9 |
| h) Cobro por usuario, sin montos | §10, D4 |
| i) Respuestas sugeridas, resúmenes de progreso y de check-in | §11 |
| j) Panel: reportes, equipo, qué se retira | §12, §13 |
| Migraciones | §14 |
| Permisos por rol | §15 |
| Costos por llamada (tokens) y límites | §16 |
| Qué se prueba sin claves | §18 |
| Datos de salud, borrado | §17 |
| Conflictos y decisiones | §0 |
