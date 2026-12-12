import '../models/training.dart' show Exercise;

// Lo que ve el profesional: su inicio, sus clientes y los hilos con la IA.
// Estos tipos son los de la UI; `ai_api.dart` los llena desde la API (docs/API-IA.md §4) y
// `fake.dart` desde datos de muestra.

/// Qué se arma con la IA.
/// Qué plan: rutina o dieta. Si es un ajuste del que ya tiene va aparte ([ParsedRequest.adjust]).
enum DraftKind { routine, diet }

/// Una fila del borrador: un ejercicio o un alimento.
class DraftRow {
  const DraftRow({
    required this.id,
    required this.name,
    required this.amount,
    this.note,
    this.kcal,
    this.refId,
    this.sets,
    this.repsMin,
    this.repsMax,
    this.durationS,
    this.restS,
    this.portionLabel,
    this.portionCount,
  });

  /// Estable entre versiones: así se sabe qué fila cambió.
  final String id;
  final String name;

  /// "3 × 10", "1/2 taza"…
  final String amount;

  /// Lo que va debajo del nombre (grupo muscular, porción casera, "en vez de…").
  final String? note;

  /// Solo en dietas.
  final int? kcal;

  /// El ejercicio o el alimento del catálogo.
  final String? refId;

  // La prescripción, tal cual la manda la API (para editarla tocando sin adivinar del texto).
  final int? sets;
  final int? repsMin;
  final int? repsMax;
  final int? durationS;
  final int? restS;

  // La porción casera de un alimento: "1/2 taza" × 1.
  final String? portionLabel;
  final double? portionCount;

  DraftRow copyWith({String? name, String? amount, String? note, int? kcal}) => DraftRow(
    id: id,
    name: name ?? this.name,
    amount: amount ?? this.amount,
    note: note ?? this.note,
    kcal: kcal ?? this.kcal,
    refId: refId,
    sets: sets,
    repsMin: repsMin,
    repsMax: repsMax,
    durationS: durationS,
    restS: restS,
    portionLabel: portionLabel,
    portionCount: portionCount,
  );

  @override
  bool operator ==(Object other) =>
      other is DraftRow &&
      other.id == id &&
      other.name == name &&
      other.amount == amount &&
      other.note == note &&
      other.kcal == kcal;

  @override
  int get hashCode => Object.hash(id, name, amount, note, kcal);
}

/// Un día de la rutina o una comida de la dieta.
class DraftSection {
  const DraftSection({required this.title, required this.rows, this.trailing});
  final String title;

  /// "45 min", "385 kcal"…
  final String? trailing;
  final List<DraftRow> rows;
}

/// Calorías y macros de una dieta (de las Tablas Peruanas).
class DietTotals {
  const DietTotals({required this.kcal, required this.protein, required this.carbs, required this.fat});
  final int kcal;
  final int protein;
  final int carbs;
  final int fat;
}

/// Una versión del borrador. La IA (o el profesional) crea una nueva por cada cambio.
class DraftVersion {
  const DraftVersion({
    required this.title,
    required this.sections,
    this.why,
    this.totals,
    this.complete = true,
    this.number = 0,
    this.changes,
    this.warnings = const [],
  });
  final String title;

  /// 1, 2, 3… (0 mientras se arma).
  final int number;

  /// Lo que cambió contra la versión anterior: fila → cómo era (null si es nueva). La API lo manda
  /// en cada versión (vacío al deshacer); si falta, se compara con la anterior.
  final Map<String, DraftRow?>? changes;

  /// Lo que la seguridad advierte de esta versión.
  final List<SafetyNote> warnings;

  /// "Por qué así", escrito por la IA.
  final String? why;
  final List<DraftSection> sections;
  final DietTotals? totals;

  /// `false` mientras la IA todavía la está armando (las secciones que faltan van como esqueleto).
  final bool complete;

  Iterable<DraftRow> get rows => sections.expand((s) => s.rows);

  /// La misma versión con otro número y otros cambios (la versión que guarda el servidor).
  DraftVersion stamped(int number, Map<String, DraftRow?> changes) => DraftVersion(
    title: title,
    why: why,
    totals: totals,
    complete: complete,
    sections: sections,
    number: number,
    changes: changes,
    warnings: warnings,
  );

  DraftRow? row(String id) {
    for (final r in rows) {
      if (r.id == id) return r;
    }
    return null;
  }

  /// Reemplaza la fila [id] (editar tocando).
  DraftVersion replace(String id, DraftRow Function(DraftRow) change) => DraftVersion(
    title: title,
    why: why,
    totals: totals,
    complete: complete,
    number: number,
    warnings: warnings,
    sections: [
      for (final s in sections)
        DraftSection(title: s.title, trailing: s.trailing, rows: [for (final r in s.rows) r.id == id ? change(r) : r]),
    ],
  );
}

/// Un borrador versionado. Lo cambiado es la diferencia entre las dos últimas versiones y
/// "Deshacer" quita la última: la API solo tiene que mandar versiones.
class Draft {
  const Draft({required this.kind, required this.clientName, required this.versions});
  final DraftKind kind;

  /// Quién lo recibirá ("Sofía"). Mientras no se apruebe, no lo ve.
  final String clientName;
  final List<DraftVersion> versions;

  DraftVersion get current => versions.last;
  DraftVersion? get previous => versions.length > 1 ? versions[versions.length - 2] : null;
  bool get canUndo => versions.length > 1;

  /// Las filas que cambiaron en la última versión, con lo que había antes.
  Map<String, DraftRow> get changed {
    final told = current.changes;
    if (told != null) {
      return {
        for (final e in told.entries)
          if (e.value != null && current.row(e.key) != null) e.key: e.value!,
      };
    }
    final before = previous;
    if (before == null) return const {};
    return {
      for (final r in current.rows)
        if (before.row(r.id) case final old? when old != r) r.id: old,
    };
  }

  /// Cuántas filas cambió la última versión (también las agregadas o quitadas).
  int get changedCount => current.changes?.length ?? changed.length;

  Draft push(DraftVersion v) => Draft(kind: kind, clientName: clientName, versions: [...versions, v]);

  Draft undo() => canUndo ? Draft(kind: kind, clientName: clientName, versions: versions.sublist(0, versions.length - 1)) : this;
}

/// Una advertencia de seguridad (alérgeno, lesión…). `block`: no se puede asignar así.
class SafetyNote {
  const SafetyNote({required this.code, required this.message, this.block = false, this.overridable = false, this.rowId});
  final String code;
  final String message;
  final bool block;
  final bool overridable;
  final String? rowId;
}

/// Un parecido del catálogo para cambiar una fila ("Prensa de piernas · máquina").
class Alternative {
  const Alternative({required this.id, required this.name, this.detail, this.warning});
  final String id;
  final String name;
  final String? detail;
  final String? warning;
}

/// Lo editado tocando una fila. Solo va lo que cambió.
class DraftEdit {
  const DraftEdit({
    this.diet = false,
    this.refId,
    this.name,
    this.sets,
    this.repsMin,
    this.repsMax,
    this.durationS,
    this.restS,
    this.portionLabel,
    this.portionCount,
  });
  final bool diet;
  final String? refId;

  /// El nombre del reemplazo (para mostrarlo mientras llega la versión).
  final String? name;
  final int? sets;
  final int? repsMin;
  final int? repsMax;
  final int? durationS;
  final int? restS;
  final String? portionLabel;
  final double? portionCount;

  bool get isEmpty =>
      refId == null && sets == null && repsMin == null && repsMax == null && durationS == null && restS == null && portionCount == null;
}

/// Una pregunta de la IA con respuestas para tocar.
class AiQuestion {
  const AiQuestion({required this.text, required this.options});
  final String text;
  final List<String> options;
}

/// Alguien a quien puede ir el pedido.
class ClientPick {
  const ClientPick({required this.id, required this.name, this.confidence = 1});
  final String id;
  final String name;
  final double confidence;
}

/// El pedido libre, ya entendido: para quién, qué y el contexto.
class ParsedRequest {
  const ParsedRequest({
    required this.clientId,
    required this.clientName,
    required this.kind,
    required this.text,
    this.days,
    this.context,
    this.candidates = const [],
    this.kindKnown = true,
    this.facts = const [],
    this.adjust = false,
    this.templateId,
    this.allNamed = false,
    this.template = false,
  });

  /// Una plantilla: sin cliente (`clientId: null`, D12). Al aprobarse se guarda en la biblioteca.
  /// Solo rutinas: una dieta necesita el peso y la talla de alguien.
  final bool template;

  /// Sin cliente y sin pedir plantilla: no se entendió para quién.
  bool get noClient => clientId.isEmpty && !template;
  final String clientId;
  final String clientName;
  final DraftKind kind;

  /// Si el nombre se parece a varios clientes, todos (el primero es [clientId]).
  final List<ClientPick> candidates;

  /// Los [candidates] los nombró a todos tal cual («para Sofía Rojas y Carlos Huamán»), no son parecidos a un
  /// solo nombre: el pedido puede ser para todos.
  final bool allNamed;

  /// false: no quedó claro si es rutina o dieta.
  final bool kindKnown;

  /// Ajustar el plan que ya tiene (`adjust_routine` / `adjust_diet`) en vez de armar uno nuevo.
  final bool adjust;

  /// Una plantilla de rutina de la biblioteca de la que parte el borrador (`fromTemplateId`).
  final String? templateId;

  /// El `kind` de `POST /api/ai/threads`.
  String get apiKind => '${adjust ? 'adjust_' : ''}${kind == DraftKind.diet ? 'diet' : 'routine'}';

  /// Lo que la IA entendió del pedido, tal cual vino (se devuelve al crear el hilo).
  final List<Map<String, dynamic>> facts;

  ParsedRequest pick({ClientPick? client, DraftKind? kind, bool? adjust, String? templateId, bool? template}) => ParsedRequest(
    clientId: client?.id ?? clientId,
    clientName: client?.name ?? clientName,
    kind: kind ?? this.kind,
    text: text,
    days: days,
    context: context,
    candidates: client == null ? candidates : const [],
    allNamed: client == null && allNamed,
    kindKnown: kind != null || kindKnown,
    facts: facts,
    adjust: adjust ?? this.adjust,
    templateId: templateId ?? this.templateId,
    template: client == null && (template ?? this.template),
  );

  /// Lo que se pidió, tal cual.
  final String text;

  /// "3 · lun, mié, vie".
  final String? days;

  /// "De pie todo el día · prefiere máquinas".
  final String? context;
}

/// Lo que va llegando mientras la IA arma o corrige: texto que se escribe solo y versiones.
sealed class AiEvent {
  const AiEvent();
}

/// Un trozo de la respuesta (streaming).
class AiText extends AiEvent {
  const AiText(this.chunk);
  final String chunk;
}

/// Qué está haciendo ("Armando el Día B · 61 de 194 ejercicios sirven").
class AiStatus extends AiEvent {
  const AiStatus(this.text);
  final String text;
}

/// Una versión del borrador (parcial o completa).
class AiDraft extends AiEvent {
  const AiDraft(this.version);
  final DraftVersion version;
}

/// Lo que la propuesta cambia en una fila: antes y después (`null` si se agrega o se quita).
class ProposalChange {
  const ProposalChange({required this.op, required this.where, this.before, this.after});
  final String op;

  /// "Día C · Cuerpo completo C · viernes".
  final String where;
  final DraftRow? before;
  final DraftRow? after;
}

enum EvidenceKind { sets, quote, profile, stall, easy, adherence, weight, food }

/// "En qué se basa": una línea, a veces con fechas o puntos marcados bien o mal.
class Evidence {
  const Evidence({required this.kind, required this.text, this.title, this.chips = const []});
  final EvidenceKind kind;
  final String? title;
  final String text;
  final List<({String label, bool ok})> chips;
}

enum ProposalPriority { risk, clientWaiting, normal }

/// Una propuesta de la IA que espera aprobación (ajuste, pedido del cliente, dieta).
class Proposal {
  const Proposal({
    required this.id,
    required this.kind,
    required this.clientName,
    required this.clientInitials,
    required this.plan,
    required this.reason,
    required this.before,
    required this.after,
    required this.age,
    this.clientId = '',
    this.title = '',
    this.why,
    this.evidence = const [],
    this.changes = const [],
    this.scope,
    this.date,
    this.warnings = const [],
    this.clientNote,
    this.request,
    this.priority = ProposalPriority.normal,
    this.status = 'pending',
    this.diet = false,
  });
  final String id;

  /// "Ajuste", "Pedido de cambio", "Dieta".
  final String kind;
  final String clientId;
  final String clientName;
  final String clientInitials;

  /// "Torso / Pierna 4 días".
  final String plan;

  /// En una línea, por qué.
  final String reason;
  final String before;
  final String after;

  /// "hace 2 h".
  final String age;

  /// "Con mancuernas · Día C · Cuerpo completo C".
  final String title;

  /// El párrafo de la IA: por qué este cambio.
  final String? why;
  final List<Evidence> evidence;
  final List<ProposalChange> changes;

  /// El día o la comida que toca ("Día C · Cuerpo completo C").
  final String? scope;

  /// Solo por ese día; `null` si el cambio queda en el plan.
  final DateTime? date;
  final List<SafetyNote> warnings;

  /// Lo que leerá el cliente al aprobar (la IA lo deja escrito, se puede cambiar).
  final String? clientNote;

  /// Lo que pidió el cliente, si vino de él.
  final String? request;
  final ProposalPriority priority;
  final String status;
  final bool diet;

  String get firstName => clientName.split(' ').first;

  /// Una alarma: no se aprueba, se cierra con una nota.
  bool get blocked => status == 'blocked_risk';
  bool get pending => status == 'pending' || blocked;
}

/// Al decidir: el estado nuevo y, si se aprobó, lo que cambió.
class ProposalOutcome {
  const ProposalOutcome({required this.status, this.note});
  final String status;
  final String? note;
}

/// Alguien del catálogo que quiere entrenar con el profesional.
class JoinRequest {
  const JoinRequest({required this.id, required this.name, required this.initials, required this.summary});
  final String id;
  final String name;
  final String initials;
  final String summary;
}

/// Un cliente que necesita atención, con cuánto lleva así.
class Attention {
  const Attention({
    required this.clientId,
    required this.name,
    required this.since,
    required this.reason,
    this.urgent = false,
    this.more = 0,
  });
  final String clientId;
  final String name;

  /// "9 d", "mar".
  final String since;
  final String reason;
  final bool urgent;

  /// Otras cosas del mismo cliente que también esperan.
  final int more;
}

/// Algo que la IA sugiere armar ("Sofía no tiene plan").
class Idea {
  const Idea({
    required this.clientId,
    required this.initials,
    required this.text,
    required this.action,
    required this.request,
    this.checkin = false,
    this.name,
  });
  final String clientId;

  /// El nombre completo, para su avatar cuando el texto lleva solo el primero.
  final String? name;

  /// Un check-in por revisar: abre la ficha del cliente (con el check-in y para comentarlo), no la IA.
  final bool checkin;
  final String initials;
  final String text;
  final String action;

  /// El pedido que llena al tocarla.
  final String request;
}

class ProHome {
  const ProHome({
    required this.firstName,
    required this.ideas,
    required this.proposals,
    required this.requests,
    required this.attention,
    this.summary,
    this.proposalsTotal,
  });
  final String firstName;
  final List<Idea> ideas;

  /// El día en una línea ("Hoy entrena 1 de tus 4 clientes…").
  final String? summary;
  final List<Proposal> proposals;

  /// Cuántas esperan en total (el mazo trae las primeras).
  final int? proposalsTotal;
  final List<JoinRequest> requests;
  final List<Attention> attention;
}

enum ClientState { proposal, attention, noPlan, onTrack }

/// El estado de la API (`state` de `GET /api/clients` y de la ficha); null si no viene (cliente inactivo).
ClientState? clientStateFromApi(Object? v) => switch (v) {
  'propuesta' => ClientState.proposal,
  'atencion' => ClientState.attention,
  'sin_plan' => ClientState.noPlan,
  'al_dia' => ClientState.onTrack,
  _ => null,
};

class ClientRow {
  const ClientRow({required this.id, required this.name, required this.initials, required this.detail, required this.state});
  final String id;
  final String name;
  final String initials;
  final String detail;
  final ClientState state;
}

class Conversation {
  const Conversation({
    required this.clientId,
    required this.name,
    required this.initials,
    required this.last,
    required this.when,
    this.unread = 0,
  });
  final String clientId;
  final String name;
  final String initials;
  final String last;
  final String when;
  final int unread;
}

/// Un mensaje del hilo con el cliente.
class ChatLine {
  const ChatLine({required this.mine, required this.text, required this.time, this.suggested = false});
  final bool mine;
  final String text;
  final String time;

  /// Lo sugirió la IA y lo aprobó el profesional al enviarlo.
  final bool suggested;
}

/// Una respuesta que la IA sugiere al último mensaje del cliente. Nunca se envía sola.
class ReplySuggestion {
  const ReplySuggestion({required this.id, required this.body, this.risk = 'none', this.facts = const []});
  final String id;
  final String body;

  /// `none`, `pain` (pide prudencia) o `alarm` (la plantilla de atención médica).
  final String risk;

  /// En qué se basó ("Mencionó dolor").
  final List<String> facts;
}

class LibraryItem {
  const LibraryItem({required this.name, required this.detail, this.exercise});
  final String name;
  final String detail;

  /// El ejercicio completo (pasos y consejos) para abrir su ficha; null en los datos de muestra viejos.
  final Exercise? exercise;
}
