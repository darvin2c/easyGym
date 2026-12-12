// El hilo de trabajo con la IA tal como lo cuenta la API (docs/API-IA.md §4): el hilo, sus mensajes
// con partes, y lo que llega en vivo por SSE. La conversión desde JSON vive aquí para que el
// repositorio real y las pruebas usen la misma.

import '../models/json.dart';
import 'models.dart';

List<Json> listOfJson(Object? v) => listOf(v, (j) => j);

/// En qué está el hilo.
enum AiThreadStatus { open, waitingClient, approved, discarded }

class AiThreadInfo {
  const AiThreadInfo({
    required this.id,
    required this.kind,
    required this.title,
    required this.clientName,
    this.clientId,
    this.status = AiThreadStatus.open,
    this.draftId,
    this.currentVersion = 0,
    this.approvedVersion,
    this.demo = false,
    this.adjust = false,
  });
  final String id;

  /// Una plantilla: el hilo no tiene cliente y al aprobarse se guarda en la biblioteca (D12).
  bool get template => clientId == null && !adjust;
  final DraftKind kind;

  /// Un ajuste del plan que ya tiene (`adjust_*`): al aprobar se aplica en el sitio.
  final bool adjust;

  /// "Rutina para Sofía".
  final String title;
  final String? clientId;
  final String clientName;
  final AiThreadStatus status;
  final String? draftId;
  final int currentVersion;
  final int? approvedVersion;

  /// La API corre sin modelos (`provider: "simulado"`): la app lo dice.
  final bool demo;

  factory AiThreadInfo.fromJson(Json j) {
    final client = j['client'] is Map ? asJson(j['client']) : null;
    final draft = j['draft'] is Map ? asJson(j['draft']) : null;
    return AiThreadInfo(
      id: str(j['id']) ?? '',
      kind: str(j['kind'])?.contains('diet') == true ? DraftKind.diet : DraftKind.routine,
      title: str(j['title']) ?? '',
      clientId: client == null ? null : str(client['id']),
      clientName: client == null ? '' : str(client['name']) ?? '',
      status: switch (str(j['status'])) {
        'waiting_client' => AiThreadStatus.waitingClient,
        'approved' => AiThreadStatus.approved,
        'discarded' => AiThreadStatus.discarded,
        _ => AiThreadStatus.open,
      },
      draftId: draft == null ? null : str(draft['id']),
      currentVersion: draft == null ? 0 : (draft['currentVersion'] as num?)?.toInt() ?? 0,
      approvedVersion: draft == null ? null : (draft['approvedVersion'] as num?)?.toInt(),
      demo: str(j['provider']) == 'simulado',
      adjust: str(j['kind'])?.startsWith('adjust') == true,
    );
  }
}

/// Quién escribió un mensaje del hilo.
enum AiAuthor { person, ai, system }

/// Una parte de un mensaje: lo que usará de la ficha, una pregunta, lo que hizo…
sealed class AiPart {
  const AiPart();

  static AiPart? fromJson(Json j) => switch (str(j['type'])) {
    'facts' => FactsPart([for (final f in listOfJson(j['items'])) str(f['label']) ?? '']),
    'question' => QuestionPart(
      field: str(j['field']) ?? '',
      prompt: str(j['prompt']) ?? '',
      chips: [for (final c in listOfJson(j['chips'])) (label: str(c['label']) ?? '', value: c['value'])],
      canAskClient: j['canAskClient'] == true,
      answered: j['answered'] == true,
    ),
    'steps' => StepsPart([for (final s in listOfJson(j['steps'])) AiStep.fromJson(s)]),
    'change' => const ChangePart(),
    'suggest' => SuggestPart(
      prompt: str(j['prompt']) ?? '',
      chips: [for (final c in listOfJson(j['chips'])) (label: str(c['label']) ?? '', request: str(c['request']) ?? '')],
    ),
    'warnings' => WarningsPart([for (final w in listOfJson(j['items'])) safetyFromJson(w)]),
    'assigned' => AssignedPart(
      DateTime.tryParse(str(j['startDate']) ?? '') ?? DateTime.now(),
      kind: j['plan'] is Map ? str(asJson(j['plan'])['kind']) : null,
      name: j['plan'] is Map ? str(asJson(j['plan'])['name']) : null,
      planId: j['plan'] is Map ? str(asJson(j['plan'])['id']) : null,
    ),
    'today_override' => TodayOverridePart(
      date: str(j['date']) ?? '',
      label: str(j['label']) ?? '',
      minutes: toInt(j['minutes']),
      rows: [for (final r in listOfJson(j['rows'])) routineRowFromJson(r)],
      rounds: toInt(j['rounds']),
      restBetweenRoundsS: toInt(j['restBetweenRoundsS']),
    ),
    'risk' => RiskPart(
      title: str(j['title']) ?? '',
      body: str(j['body']) ?? '',
      paused: [for (final p in listOfJson(j['paused'])) (name: str(p['exerciseName']) ?? '', rowId: str(p['rowId']))],
      alarm: str(j['alarm']),
      joint: str(j['joint']),
    ),
    'actions' => ActionsPart([
      for (final a in listOfJson(j['items']))
        CoachAction(
          label: str(a['label']) ?? '',
          action: str(a['action']) ?? 'send',
          request: str(a['request']),
          joint: str(asJson(a['query'])['joint']),
          goal: str(asJson(a['query'])['goal']),
        ),
    ]),
    _ => null,
  };
}

class FactsPart extends AiPart {
  const FactsPart(this.items);
  final List<String> items;
}

/// Lo que falta para armar: se responde tocando una opción (se manda su `value`, no su texto).
class QuestionPart extends AiPart {
  const QuestionPart({required this.field, required this.prompt, required this.chips, this.canAskClient = false, this.answered = false});
  final String field;
  final String prompt;
  final List<({String label, Object? value})> chips;
  final bool canAskClient;
  final bool answered;
}

class StepsPart extends AiPart {
  const StepsPart(this.steps);
  final List<AiStep> steps;
}

/// "1 fila cambiada · Deshacer": lo dice la barra de cambios con la versión.
class ChangePart extends AiPart {
  const ChangePart();
}

/// "¿La cambio también?": cada opción manda un pedido ya armado.
class SuggestPart extends AiPart {
  const SuggestPart({required this.prompt, required this.chips});
  final String prompt;
  final List<({String label, String request})> chips;
}

class WarningsPart extends AiPart {
  const WarningsPart(this.items);
  final List<SafetyNote> items;
}

class AssignedPart extends AiPart {
  const AssignedPart(this.startDate, {this.kind, this.name, this.planId});
  final DateTime startDate;

  /// El plan que quedó (en una plantilla, su id en la biblioteca: se usa con `?plantilla=`).
  final String? planId;

  /// `routine` o `diet`, y su nombre ("Rutina en casa · 3 días"), si la API los manda.
  final String? kind;
  final String? name;
}

/// "Te lo dejé listo en Hoy": el cambio de solo hoy que hizo el entrenador IA (usuario directo).
class TodayOverridePart extends AiPart {
  const TodayOverridePart({required this.date, required this.label, required this.rows, this.minutes, this.rounds, this.restBetweenRoundsS});
  final String date;

  /// "Hoy · circuito".
  final String label;
  final int? minutes;
  final List<DraftRow> rows;

  /// En circuito: vueltas y descanso entre vueltas.
  final int? rounds;
  final int? restBetweenRoundsS;
}

/// "Esto no lo ajusto sola": una señal de riesgo. Solo pausa lo que carga esa zona.
class RiskPart extends AiPart {
  const RiskPart({required this.title, required this.body, this.paused = const [], this.alarm, this.joint});
  final String title;
  final String body;
  final List<({String name, String? rowId})> paused;

  /// "Si el dolor es fuerte, se hincha o no puedes apoyar, ve a un médico".
  final String? alarm;
  final String? joint;
}

/// Lo que se puede hacer después: abrir Hoy, buscar un profesional, seguir o mandar un pedido.
class CoachAction {
  const CoachAction({required this.label, required this.action, this.request, this.joint, this.goal});
  final String label;

  /// `open_today`, `open_catalog`, `keep_going` o `send`.
  final String action;

  /// Lo que se manda con `send`.
  final String? request;

  /// Filtros del catálogo con `open_catalog`.
  final String? joint;
  final String? goal;
}

class ActionsPart extends AiPart {
  const ActionsPart(this.items);
  final List<CoachAction> items;
}

class AiStep {
  const AiStep({required this.label, this.detail, this.running = false, this.skipped = false});
  final String label;
  final String? detail;
  final bool running;

  /// No se hizo (p. ej. la dieta que no se pudo armar ahora, o que necesita un profesional).
  final bool skipped;

  factory AiStep.fromJson(Json j) => AiStep(
    label: str(j['label']) ?? '',
    detail: str(j['detail']),
    running: str(j['status']) == 'running',
    skipped: str(j['status']) == 'skipped',
  );
}

class AiMsg {
  const AiMsg({
    required this.id,
    required this.author,
    required this.body,
    this.parts = const [],
    this.runId,
    this.streaming = false,
    this.failed = false,
  });
  final String id;
  final AiAuthor author;
  final String body;
  final List<AiPart> parts;
  final String? runId;
  final bool streaming;
  final bool failed;

  T? part<T extends AiPart>() {
    for (final p in parts) {
      if (p is T) return p;
    }
    return null;
  }

  factory AiMsg.fromJson(Json j) {
    final author = j['author'] is Map ? str(asJson(j['author'])['kind']) : null;
    return AiMsg(
      id: str(j['id']) ?? '',
      author: switch (author) {
        'person' => AiAuthor.person,
        'ai' => AiAuthor.ai,
        _ => AiAuthor.system,
      },
      body: str(j['body']) ?? '',
      parts: [for (final p in listOfJson(j['parts'])) ?AiPart.fromJson(p)],
      runId: str(j['runId']),
      streaming: str(j['status']) == 'streaming',
      failed: str(j['status']) == 'failed',
    );
  }
}

/// El hilo al abrirlo: cómo está, sus mensajes y el borrador actual.
class AiSnapshot {
  const AiSnapshot({required this.thread, this.messages = const [], this.version, this.runId});
  final AiThreadInfo thread;
  final List<AiMsg> messages;
  final DraftVersion? version;

  /// La corrida que arrancó al crearlo (o la que está en curso).
  final String? runId;
}

/// Lo que llega en vivo de un hilo.
sealed class AiThreadEvent {
  const AiThreadEvent();
}

/// Conectado: si hay una corrida en curso, cuál.
class AiReady extends AiThreadEvent {
  const AiReady(this.activeRunId);
  final String? activeRunId;
}

class AiRun extends AiThreadEvent {
  const AiRun(this.runId, {required this.running, this.purpose, this.failed = false});
  final String runId;
  final bool running;
  final bool failed;

  /// "generate", "regenerate", "chat"…
  final String? purpose;
}

class AiStepEvent extends AiThreadEvent {
  const AiStepEvent(this.runId, this.step);
  final String runId;
  final AiStep step;
}

/// Una fila resuelta mientras se arma: provisional hasta que llegue la versión.
class AiRowEvent extends AiThreadEvent {
  const AiRowEvent(this.runId, this.section, this.row);
  final String runId;

  /// El día ("A") o la comida a la que va.
  final String section;
  final DraftRow row;
}

class AiTextEvent extends AiThreadEvent {
  const AiTextEvent(this.runId, this.messageId, this.delta);
  final String runId;
  final String messageId;
  final String delta;
}

class AiVersionEvent extends AiThreadEvent {
  const AiVersionEvent(this.version);
  final DraftVersion version;
}

class AiMessageEvent extends AiThreadEvent {
  const AiMessageEvent(this.message);
  final AiMsg message;
}

class AiThreadChanged extends AiThreadEvent {
  const AiThreadChanged(this.thread);
  final AiThreadInfo thread;
}

/// Se perdió el acceso al hilo.
class AiClosed extends AiThreadEvent {
  const AiClosed(this.message);
  final String message;
}

// ——— Conversión del borrador ———

SafetyNote safetyFromJson(Json j) => SafetyNote(
  code: str(j['code']) ?? '',
  message: str(j['message']) ?? '',
  block: str(j['severity']) == 'block',
  overridable: j['overridable'] == true,
  rowId: str(j['rowId']),
);

const _weekdays = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];

/// Nombre del día de la semana (1 = lunes, como `DateTime.weekday`).
String weekdayName(int weekday) => _weekdays[(weekday - 1) % 7];

/// "lunes 14".
String startLabel(DateTime d) => '${weekdayName(d.weekday)} ${d.day}';

const _muscles = {
  'cuadriceps': 'Cuádriceps',
  'isquiotibiales': 'Isquiotibiales',
  'gluteos': 'Glúteos',
  'pecho': 'Pecho',
  'espalda': 'Espalda',
  'hombros': 'Hombros',
  'hombro': 'Hombros',
  'biceps': 'Bíceps',
  'triceps': 'Tríceps',
  'abdomen': 'Abdomen',
  'core': 'Abdomen',
  'pantorrillas': 'Pantorrillas',
  'gemelos': 'Pantorrillas',
  'antebrazo': 'Antebrazo',
  'cuerpo_completo': 'Cuerpo completo',
};

const _equipment = {
  'maquina': 'máquina',
  'polea': 'polea',
  'mancuernas': 'mancuernas',
  'mancuerna': 'mancuernas',
  'barra': 'barra',
  'kettlebell': 'kettlebell',
  'banda': 'banda elástica',
  'banco': 'banco',
  'peso_corporal': 'peso corporal',
  'smith': 'máquina Smith',
};

String _human(String raw) {
  final t = raw.replaceAll('_', ' ').trim();
  return t.isEmpty ? t : t[0].toUpperCase() + t.substring(1);
}

/// "máquina", "peso corporal"… (el catálogo guarda claves sin tildes).
String equipmentLabel(String? raw) => raw == null ? '' : _equipment[raw] ?? _human(raw).toLowerCase();

String muscleLabel(String? raw) => raw == null ? '' : _muscles[raw] ?? _human(raw);

String _num(num v) => v == v.roundToDouble() ? '${v.round()}' : v.toString().replaceAll('.', ',');

/// "3 × 10", "3 × 10–12", "3 × 30 s".
String prescriptionText({int? sets, int? repsMin, int? repsMax, int? durationS}) {
  final s = sets ?? 1;
  if (durationS != null) return '$s × $durationS s';
  if (repsMin == null && repsMax == null) return '$s series';
  if (repsMin == null || repsMax == null || repsMin == repsMax) return '$s × ${repsMin ?? repsMax}';
  return '$s × $repsMin–$repsMax';
}

DraftRow routineRowFromJson(Json j) {
  final ex = j['exercise'] is Map ? asJson(j['exercise']) : const <String, dynamic>{};
  final sets = (j['sets'] as num?)?.toInt();
  final repsMin = (j['repsMin'] as num?)?.toInt();
  final repsMax = (j['repsMax'] as num?)?.toInt();
  final durationS = (j['durationS'] as num?)?.toInt();
  final muscle = muscleLabel(str(ex['primaryMuscle']));
  final gear = equipmentLabel(str(ex['equipment']));
  return DraftRow(
    id: str(j['rowId']) ?? '',
    name: str(ex['name']) ?? '',
    amount: prescriptionText(sets: sets, repsMin: repsMin, repsMax: repsMax, durationS: durationS),
    note: [muscle, gear].where((e) => e.isNotEmpty).join(' · '),
    refId: str(j['exerciseId']),
    sets: sets,
    repsMin: repsMin,
    repsMax: repsMax,
    durationS: durationS,
    restS: (j['restS'] as num?)?.toInt(),
  );
}

DraftRow dietItemFromJson(Json j) {
  final food = j['food'] is Map ? asJson(j['food']) : const <String, dynamic>{};
  final portion = j['portion'] is Map ? asJson(j['portion']) : const <String, dynamic>{};
  final macros = j['macros'] is Map ? asJson(j['macros']) : const <String, dynamic>{};
  final label = str(portion['label']) ?? '';
  final count = (portion['count'] as num?)?.toDouble() ?? 1;
  return DraftRow(
    id: str(j['rowId']) ?? '',
    name: str(food['name']) ?? '',
    amount: count == 1 ? label : '${_num(count)} × $label',
    kcal: (macros['kcal'] as num?)?.round(),
    refId: str(j['foodId']),
    portionLabel: label,
    portionCount: count,
  );
}

DietTotals? _totals(Object? j) {
  if (j is! Map) return null;
  final m = asJson(j);
  int n(String a, String b) => ((m[a] ?? m[b]) as num?)?.round() ?? 0;
  return DietTotals(kcal: n('kcal', 'kcal'), protein: n('proteinG', 'protein'), carbs: n('carbsG', 'carbs'), fat: n('fatG', 'fat'));
}

/// "Día A · lunes" (el nombre largo de la API, "Día A · Cuerpo completo A", se acorta).
String _dayTitle(Json d) {
  final name = str(d['name']) ?? 'Día ${str(d['key']) ?? ''}';
  final short = name.split(' · ').first;
  final wd = (d['weekday'] as num?)?.toInt();
  return wd == null ? name : '$short · ${weekdayName(wd)}';
}

/// Una versión del borrador desde `DraftVersion` de la API.
DraftVersion versionFromJson(Json j) {
  final diet = str(j['kind']) == 'diet';
  final content = j['content'] is Map ? asJson(j['content']) : const <String, dynamic>{};
  final rowOf = diet ? dietItemFromJson : routineRowFromJson;
  final sections = diet
      ? [
          for (final m in listOfJson(content['meals']))
            DraftSection(
              title: [str(m['name']), str(m['time'])].whereType<String>().where((e) => e.isNotEmpty).join(' · '),
              trailing: _totals(m['totals']) == null ? null : '${_totals(m['totals'])!.kcal} kcal',
              rows: [for (final i in listOfJson(m['items'])) dietItemFromJson(i)],
            ),
        ]
      : [
          for (final d in listOfJson(content['days']))
            DraftSection(
              title: _dayTitle(d),
              trailing: (d['estMinutes'] as num? ?? 0) <= 0 ? null : '${(d['estMinutes'] as num).round()} min',
              rows: [for (final r in listOfJson(d['rows'])) routineRowFromJson(r)],
            ),
        ];
  return DraftVersion(
    title: str(content['name']) ?? '',
    why: str(j['why']),
    totals: diet ? _totals(content['totals']) : null,
    sections: sections,
    number: (j['number'] as num?)?.toInt() ?? 0,
    changes: {
      for (final c in listOfJson(j['changes']))
        ?str(c['rowId']): c['before'] is Map ? rowOf(asJson(c['before'])) : null,
    },
    warnings: [for (final w in listOfJson(j['warnings'])) safetyFromJson(w)],
  );
}

/// Lo que llega del SSE de `/api/ai/threads/:id/stream`, ya convertido. `null` si no se usa.
AiThreadEvent? aiEventFrom(String event, Json d) => switch (event) {
  'ready' => AiReady(str(d['activeRunId'])),
  'run' => AiRun(
    str(d['runId']) ?? '',
    running: str(d['status']) == 'running',
    failed: str(d['status']) == 'failed',
    purpose: str(d['purpose']),
  ),
  'step' => AiStepEvent(str(d['runId']) ?? '', AiStep.fromJson(d)),
  'row' => AiRowEvent(
    str(d['runId']) ?? '',
    d['where'] is Map ? str(asJson(d['where'])['dayKey']) ?? str(asJson(d['where'])['mealRowId']) ?? '' : '',
    d['row'] is Map
        ? (asJson(d['row']).containsKey('foodId') ? dietItemFromJson(asJson(d['row'])) : routineRowFromJson(asJson(d['row'])))
        : const DraftRow(id: '', name: '', amount: ''),
  ),
  'text' => AiTextEvent(str(d['runId']) ?? '', str(d['messageId']) ?? '', str(d['delta']) ?? ''),
  'version' => AiVersionEvent(versionFromJson(d)),
  'message' => AiMessageEvent(AiMsg.fromJson(d)),
  'thread' => AiThreadChanged(AiThreadInfo.fromJson(d)),
  'closed' => AiClosed(str(d['message']) ?? 'Ya no tienes acceso a este hilo.'),
  _ => null,
};
