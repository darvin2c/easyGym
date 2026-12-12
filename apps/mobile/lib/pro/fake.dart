import 'dart:async';

import 'package:clock/clock.dart';

import '../core/api/api_client.dart' show ApiException;
import '../models/diet.dart';
import '../models/training.dart';
import 'ai_thread.dart';
import 'library.dart';
import 'threads.dart';
import 'models.dart';
import 'repository.dart';

// Implementaciones de muestra y deterministas (sin azar ni reloj propio): las pruebas y la app sin
// API las usan. Cuentan la misma historia que el prototipo (apps/prototipo-ia, rama prototipo-ia):
// Karla en Gym Titan, Sofía sin plan, la rodilla de Lucía y la dieta de Milagros.

/// Escribe [text] de a palabras, como llega una respuesta en streaming.
Stream<AiEvent> typed(String text, Duration pace) async* {
  final words = text.split(' ');
  for (var i = 0; i < words.length; i++) {
    if (pace > Duration.zero) await Future<void>.delayed(pace);
    yield AiText(i == 0 ? words[i] : ' ${words[i]}');
  }
}

class FakeProRepository implements ProRepository {
  FakeProRepository({this.firstName = 'Karla'});
  final String firstName;

  /// Las plantillas que guardó la IA de muestra ([FakeAiRepository.saved]): van primero.
  List<LibraryTemplate> shelf = const [];
  final _done = <String>{};

  static const proposals = [
    Proposal(
      id: 'p-lucia-rodilla',
      kind: 'Ajuste',
      clientName: 'Lucía Fernández',
      clientInitials: 'LF',
      plan: 'Torso / Pierna 4 días',
      reason: 'No completó la sentadilla 2 semanas y reportó dolor de rodilla.',
      before: 'Sentadilla con barra 4 × 8',
      after: 'Prensa de piernas 3 × 10',
      age: 'hace 2 h',
      clientId: 'lucia',
      title: 'Cambiar la sentadilla por prensa',
      why:
          'La rodilla le molesta al bajar con carga libre; la prensa le deja controlar el rango con la espalda apoyada. '
          'En dos semanas reviso si puede volver.',
      scope: 'Pierna 1',
      evidence: [
        Evidence(
          kind: EvidenceKind.sets,
          text: 'Hizo 2 de 4 series de sentadilla los 2 últimos lunes',
          chips: [(label: '30 nov', ok: false), (label: '7 dic', ok: false)],
        ),
        Evidence(
          kind: EvidenceKind.quote,
          text: 'En su check-in del martes: «Me duele la rodilla derecha al bajar en la sentadilla, desde la semana pasada.»',
        ),
        Evidence(kind: EvidenceKind.profile, title: 'Su ficha', text: 'Molestia en rodilla derecha desde el 28 nov'),
      ],
      changes: [
        ProposalChange(
          op: 'replace',
          where: 'Pierna 1 · lunes',
          before: DraftRow(id: 'r1', name: 'Sentadilla con barra', amount: '4 × 8', sets: 4, repsMin: 8, repsMax: 8, restS: 90),
          after: DraftRow(id: 'r1', name: 'Prensa de piernas', amount: '3 × 10', sets: 3, repsMin: 10, repsMax: 10, restS: 90),
        ),
      ],
      clientNote: 'Lucía, cambié la sentadilla por prensa mientras se calma tu rodilla. Baja hasta donde no duela y avísame cómo te sientes.',
      priority: ProposalPriority.normal,
    ),
    Proposal(
      id: 'p-lucia-barra',
      kind: 'Pedido de cambio',
      clientName: 'Lucía Fernández',
      clientInitials: 'LF',
      plan: 'Hoy · Torso 2',
      reason: '«Hoy entreno en casa, no tengo barra.» Cambian solo los dos ejercicios de polea.',
      before: 'Jalón al pecho 4 × 10',
      after: 'Remo con mancuerna 4 × 10',
      age: 'hace 12 min',
      clientId: 'lucia',
      title: 'En casa · con mancuernas',
      request: 'Hoy entreno en casa, no tengo barra. Tengo mancuernas de 6 y 10 kg.',
      scope: 'Torso 2',
      priority: ProposalPriority.clientWaiting,
      changes: [
        ProposalChange(
          op: 'replace',
          where: 'Torso 2 · hoy',
          before: DraftRow(id: 'j', name: 'Jalón al pecho', amount: '4 × 10'),
          after: DraftRow(id: 'j', name: 'Remo con mancuerna a una mano', amount: '4 × 10'),
        ),
        ProposalChange(
          op: 'replace',
          where: 'Torso 2 · hoy',
          before: DraftRow(id: 't', name: 'Extensión de tríceps en polea', amount: '3 × 12'),
          after: DraftRow(id: 't', name: 'Extensión de tríceps tras nuca con mancuerna', amount: '3 × 12'),
        ),
      ],
      clientNote: 'Dale con todo, Lucía. El 10 kg para el remo.',
    ),
    Proposal(
      id: 'p-renzo-dieta',
      kind: 'Dieta',
      clientName: 'Renzo Castillo',
      clientInitials: 'RC',
      plan: 'Volumen 2600 kcal',
      reason: 'Sube de peso más lento que su meta tres semanas seguidas.',
      before: '2600 kcal',
      after: '2800 kcal',
      age: 'ayer',
    ),
  ];

  @override
  Future<ProHome> home() async => ProHome(
    firstName: firstName,
    summary: () {
      final n = proposals.where((p) => !_done.contains(p.id)).length;
      return 'Hoy entrenan 3 de tus 9 clientes.${n == 0 ? '' : ' Tienes $n ${n == 1 ? 'propuesta' : 'propuestas'} por aprobar.'} 4 clientes necesitan tu atención.';
    }(),
    ideas: const [
      Idea(
        clientId: 'sofia',
        initials: 'SR',
        text: 'Sofía Rojas no tiene plan',
        action: 'Armar rutina',
        request: 'Rutina para Sofía, 3 días, empieza de cero. Trabaja de pie todo el día y prefiere máquinas.',
      ),
      Idea(
        clientId: 'milagros',
        initials: 'MC',
        text: 'Milagros Chávez necesita dieta',
        action: 'Armar dieta',
        request: 'Dieta para Milagros. Desayuna rápido y almuerza de táper. Quiere bajar 4 kg para marzo.',
      ),
    ],
    proposals: [for (final p in proposals) if (!_done.contains(p.id)) p],
    requests: [
      for (final r in const [
        JoinRequest(id: 'hr-andrea', name: 'Andrea Quispe', initials: 'AQ', summary: 'Bajar grasa · molestia de rodilla · Surco'),
      ])
        if (!_done.contains(r.id)) r,
    ],
    attention: const [
      Attention(clientId: 'carlos', name: 'Carlos Huamán', since: '9 d', reason: 'No entrena: te dejé un mensaje listo', urgent: true),
      Attention(clientId: 'ana', name: 'Ana Paredes', since: '3 d', reason: 'No registra comidas desde el lunes'),
      Attention(clientId: 'milagros', name: 'Milagros Chávez', since: 'mar', reason: 'Check-in sin revisar · bajó 0,6 kg'),
      Attention(clientId: 'piero', name: 'Piero Gutiérrez', since: 'sáb', reason: 'Su membresía vence el sábado'),
    ],
  );

  @override
  Future<List<ClientRow>> clients() async => const [
    ClientRow(id: 'lucia', name: 'Lucía Fernández', initials: 'LF', detail: 'Torso / Pierna 4 días · ajuste por aprobar', state: ClientState.proposal),
    ClientRow(id: 'carlos', name: 'Carlos Huamán', initials: 'CH', detail: 'Sin entrenar hace 9 días', state: ClientState.attention),
    ClientRow(id: 'ana', name: 'Ana Paredes', initials: 'AP', detail: 'Sin registrar comidas desde el lunes', state: ClientState.attention),
    ClientRow(id: 'milagros', name: 'Milagros Chávez', initials: 'MC', detail: 'Check-in del martes sin revisar', state: ClientState.attention),
    ClientRow(id: 'piero', name: 'Piero Gutiérrez', initials: 'PG', detail: 'Membresía vence el sábado', state: ClientState.attention),
    ClientRow(id: 'sofia', name: 'Sofía Rojas', initials: 'SR', detail: 'Entró el lunes · sin rutina', state: ClientState.noPlan),
    ClientRow(id: 'jorge', name: 'Jorge Vásquez', initials: 'JV', detail: '5 de 5 sesiones esta semana', state: ClientState.onTrack),
    ClientRow(id: 'renzo', name: 'Renzo Castillo', initials: 'RC', detail: 'Ajuste de dieta por aprobar', state: ClientState.proposal),
    ClientRow(id: 'daniela', name: 'Daniela Soto', initials: 'DS', detail: '4 de 4 sesiones · registró todo', state: ClientState.onTrack),
  ];

  @override
  Future<List<Conversation>> conversations() async => const [
    Conversation(clientId: 'lucia', name: 'Lucía Fernández', initials: 'LF', last: '¿Puedo hacer cardio si me duele la rodilla?', when: '10:05', unread: 2),
    Conversation(clientId: 'milagros', name: 'Milagros Chávez', initials: 'MC', last: 'Te mandé mi check-in', when: 'mar', unread: 1),
    Conversation(clientId: 'jorge', name: 'Jorge Vásquez', initials: 'JV', last: 'Tú: Buenísimo, sube 2,5 kg el lunes', when: 'lun'),
    Conversation(clientId: 'carlos', name: 'Carlos Huamán', initials: 'CH', last: 'Tú: ¿Todo bien? Te extrañamos', when: 'dom'),
  ];

  @override
  Future<List<ChatLine>> chat(String clientId) async => switch (clientId) {
    'lucia' => const [
      ChatLine(mine: false, text: 'Me duele la rodilla derecha al bajar en la sentadilla, desde la semana pasada.', time: 'mar 18:40'),
      ChatLine(mine: true, text: 'Gracias por avisar. Esta semana no la fuerces, baja solo hasta donde no duela.', time: 'mar 19:02'),
      ChatLine(mine: false, text: '¿Puedo hacer cardio si me duele la rodilla? Estaba pensando en salir a correr el sábado.', time: '10:05'),
    ],
    _ => const [ChatLine(mine: false, text: 'Hola, ¿cómo voy?', time: 'lun')],
  };

  @override
  Future<void> sendMessage(String clientId, String text, {String? suggestionId, bool suggestionEdited = false}) async {}

  @override
  Future<List<LibraryItem>> library() async => [
    for (final e in sampleLibraryExercises)
      LibraryItem(
        name: e.name,
        detail: '${muscleLabel(e.primaryMuscle)} · ${equipmentLabel(e.equipment)} · ${e.level}',
        exercise: e,
      ),
  ];

  @override
  Future<LibraryPage<Food>> foods(String q, {String? cursor}) async {
    final words = _fold(q).split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    return LibraryPage([
      for (final f in sampleFoods)
        if (words.every(_fold(f.name).contains)) f,
    ]);
  }

  @override
  Future<List<LibraryTemplate>> templates() async => [...shelf, ...sampleTemplates];

  @override
  Future<List<OpenThread>> openThreads() async => sampleOpenThreads(clock.now());

  @override
  Future<Proposal> proposal(String proposalId) async => proposals.firstWhere((p) => p.id == proposalId);

  @override
  Future<ProposalOutcome> approve(String proposalId, {String? clientNote, required String key}) async {
    _done.add(proposalId);
    return ProposalOutcome(status: 'approved', note: clientNote ?? (await proposal(proposalId)).clientNote);
  }

  @override
  Future<ProposalOutcome> discard(String proposalId, {String reason = 'no_aplica', String? note}) async {
    _done.add(proposalId);
    return const ProposalOutcome(status: 'discarded');
  }

  /// En la muestra, editar abre un hilo de ajuste nuevo con la IA de muestra.
  @override
  Future<String> editProposal(String proposalId) async => 'edit-$proposalId';
}

/// Un hilo de muestra: lo que guardaría el servidor.
class _FakeThread {
  _FakeThread(this.info, this.request);
  AiThreadInfo info;
  final ParsedRequest request;
  final messages = <AiMsg>[];
  final versions = <DraftVersion>[];
  final events = StreamController<AiThreadEvent>.broadcast();
  String? activeRun;

  /// La corrida que arranca al crear (plantilla): empieza cuando alguien escucha, para no perder eventos.
  String? startOnWatch;
}

/// La IA de muestra: cuenta la historia del prototipo con los mismos eventos que la API real.
class FakeAiRepository implements AiRepository {
  /// Entre palabra y palabra (cero en pruebas).
  FakeAiRepository({this.pace = const Duration(milliseconds: 28)});
  final Duration pace;
  final _threads = <String, _FakeThread>{};

  /// Lo aprobado sin cliente: plantillas de la biblioteca.
  final saved = <LibraryTemplate>[];
  var _seq = 0;

  Future<void> _wait(int steps) async {
    if (pace > Duration.zero) await Future<void>.delayed(pace * steps);
  }

  String _id(String prefix) => '$prefix-${++_seq}';

  @override
  Future<ParsedRequest?> parse(String text) async {
    final t = text.toLowerCase();
    // «Ajusta la rutina de Sofía»: el plan que ya tiene.
    final adjust = t.contains('ajust');
    if (t.contains('milagros') || (t.contains('dieta') && !t.contains('sof') && !t.contains('plantilla'))) {
      return ParsedRequest(
        clientId: 'milagros',
        clientName: 'Milagros Chávez',
        kind: DraftKind.diet,
        adjust: adjust,
        text: text,
        context: 'Desayuno rápido · almuerzo de táper',
      );
    }
    if (t.contains('sof')) {
      return ParsedRequest(
        clientId: 'sofia',
        clientName: 'Sofía Rojas',
        kind: DraftKind.routine,
        adjust: adjust,
        text: text,
        days: '3 · lun, mié, vie',
        context: 'De pie todo el día · prefiere máquinas',
      );
    }
    // Los demás clientes, por su nombre: qué pidió solo si lo dice («rutina», «dieta»).
    final words = t.split(RegExp('[^a-záéíóúüñ]+')).toSet();
    for (final e in _names.entries) {
      if (!words.contains(e.value.split(' ').first.toLowerCase())) continue;
      final diet = t.contains('dieta') || t.contains('comida');
      return ParsedRequest(
        clientId: e.key,
        clientName: e.value,
        kind: diet ? DraftKind.diet : DraftKind.routine,
        kindKnown: diet || t.contains('rutina'),
        adjust: adjust,
        text: text,
      );
    }
    // «Plantilla de rutina…» sin nombrar a nadie: sin cliente, como la API (`template: true`, sin clientes).
    if (t.contains('plantilla')) {
      return ParsedRequest(clientId: '', clientName: '', kind: t.contains('dieta') ? DraftKind.diet : DraftKind.routine, text: text, template: true);
    }
    return null;
  }

  _FakeThread _thread(String id) => _threads[id] ?? (throw StateError('Hilo $id no existe'));

  AiSnapshot _snap(_FakeThread t) => AiSnapshot(
    thread: t.info,
    messages: List.of(t.messages),
    version: t.versions.lastOrNull,
    runId: t.activeRun,
  );

  void _emit(_FakeThread t, AiThreadEvent e) {
    switch (e) {
      case AiMessageEvent(:final message):
        final i = t.messages.indexWhere((m) => m.id == message.id);
        if (i < 0) {
          t.messages.add(message);
        } else {
          t.messages[i] = message;
        }
      case AiVersionEvent(:final version):
        t.versions.add(version);
        t.info = AiThreadInfo(
          id: t.info.id,
          kind: t.info.kind,
          title: t.info.title,
          clientId: t.info.clientId,
          clientName: t.info.clientName,
          status: t.info.status,
          draftId: t.info.draftId,
          currentVersion: version.number,
        );
      case AiThreadChanged(:final thread):
        t.info = thread;
      default:
        break;
    }
    if (!t.events.isClosed) t.events.add(e);
  }

  @override
  Future<AiSnapshot> create(ParsedRequest request) async {
    final diet = request.kind == DraftKind.diet;
    final first = request.clientName.split(' ').first;
    // Milagros todavía no tiene dieta: no hay nada que ajustar (como la API).
    if (request.adjust && diet) {
      throw const ApiException('invalid', 'No tiene una dieta por alimentos que ajustar. Crea una nueva.', status: 400, reason: 'NO_PLAN');
    }
    final id = _id('hilo');
    if (request.template) {
      if (diet) {
        throw const ApiException('invalid', 'Las plantillas de dieta necesitan un cliente: sin su peso y talla no se calcula la energía.', status: 400);
      }
      // Sin ficha que leer ni a quién preguntarle: la API arma enseguida.
      final t = _FakeThread(AiThreadInfo(id: id, kind: DraftKind.routine, title: 'Plantilla de rutina', clientName: '', draftId: 'borrador-$id'), request);
      _threads[id] = t;
      t.messages.add(AiMsg(id: _id('m'), author: AiAuthor.person, body: request.text));
      final run = _id('corrida');
      t.activeRun = run;
      t.startOnWatch = run;
      return _snap(t);
    }
    final t = _FakeThread(
      AiThreadInfo(
        id: id,
        kind: diet ? DraftKind.diet : DraftKind.routine,
        title: request.adjust ? 'Ajuste de la rutina de $first' : (diet ? 'Dieta para $first' : 'Rutina para $first'),
        clientId: request.clientId,
        clientName: request.clientName,
        draftId: 'borrador-$id',
        adjust: request.adjust,
      ),
      request,
    );
    _threads[id] = t;
    if (request.adjust) {
      // Como la API: el borrador v1 es la rutina que ya tiene, tal cual; se cambia conversando o tocando.
      t.versions.add(sofiaRoutine.stamped(1, const {}));
      t.messages
        ..add(AiMsg(id: _id('m'), author: AiAuthor.person, body: request.text))
        ..add(
          AiMsg(
            id: _id('m'),
            author: AiAuthor.ai,
            body: 'Esta es la rutina que $first tiene hoy. Dime qué cambio o toca una fila; al aprobar, se cambia en su plan.',
          ),
        );
      return _snap(t);
    }
    t.messages
      ..add(AiMsg(id: _id('m'), author: AiAuthor.person, body: request.text))
      ..add(
        AiMsg(
          id: _id('m'),
          author: AiAuthor.ai,
          body: 'Voy a usar esto de su ficha:',
          parts: diet
              ? const [
                  FactsPart(['31 años', '72 kg · 1,60 m', 'Bajar grasa', 'Entrena 3 días', 'Oficina', 'Sin alergias', 'No le gusta el hígado', 'Cena tarde']),
                  QuestionPart(
                    field: 'mealsPerDay',
                    prompt: 'Me falta una cosa: ¿cuántas comidas al día le acomodan?',
                    chips: [(label: '3', value: 3), (label: '4', value: 4), (label: '5, con dos meriendas', value: 5)],
                    canAskClient: true,
                  ),
                ]
              : const [
                  FactsPart(['34 años', '68 kg · 1,63 m', 'Principiante', 'Gym completo', '45 min', 'Ganar fuerza']),
                  QuestionPart(
                    field: 'injuries',
                    prompt: 'Me falta una cosa: ¿tiene lesiones o molestias?',
                    chips: [(label: 'Ninguna', value: <String>[]), (label: 'Rodilla', value: ['rodilla']), (label: 'Espalda', value: ['espalda_baja'])],
                    canAskClient: true,
                  ),
                ],
        ),
      );
    return _snap(t);
  }

  @override
  Future<List<AiThreadInfo>> createBatch(DraftKind kind, List<String> clientIds, String request) async => [
    for (final id in clientIds)
      (await create(
        ParsedRequest(clientId: id, clientName: _names[id] ?? id, kind: kind, text: request),
      )).thread,
  ];

  static const _names = {
    'lucia': 'Lucía Fernández',
    'carlos': 'Carlos Huamán',
    'ana': 'Ana Paredes',
    'milagros': 'Milagros Chávez',
    'piero': 'Piero Gutiérrez',
    'sofia': 'Sofía Rojas',
    'jorge': 'Jorge Vásquez',
    'renzo': 'Renzo Castillo',
    'daniela': 'Daniela Soto',
  };

  @override
  Future<AiSnapshot> load(String threadId) async => _snap(_thread(threadId));

  @override
  Stream<AiThreadEvent> watch(String threadId) async* {
    final t = _thread(threadId);
    yield AiReady(t.activeRun);
    final run = t.startOnWatch;
    if (run != null) {
      t.startOnWatch = null;
      // En la cola de eventos: ya suscrito al flujo de abajo.
      unawaited(Future(() => _generate(t, run)));
    }
    yield* t.events.stream;
  }

  @override
  Future<({AiMsg message, String? runId})> send(String threadId, String body, {String? field, Object? value}) async {
    final t = _thread(threadId);
    if (t.activeRun != null) {
      throw const ApiException('conflict', 'Espera a que la IA termine o cancela lo que está haciendo.', status: 409, reason: 'RUN_IN_PROGRESS');
    }
    final mine = AiMsg(id: _id('m'), author: AiAuthor.person, body: body);
    _emit(t, AiMessageEvent(mine));
    final run = _id('corrida');
    t.activeRun = run;
    if (t.versions.isEmpty) {
      unawaited(_generate(t, run));
    } else {
      unawaited(_revise(t, run, body));
    }
    return (message: mine, runId: run);
  }

  Future<void> _generate(_FakeThread t, String run) async {
    final diet = t.info.kind == DraftKind.diet;
    final full = diet ? milagrosDiet : sofiaRoutine;
    _emit(t, AiRun(run, running: true, purpose: 'generate'));
    _emit(
      t,
      AiStepEvent(run, AiStep(label: diet ? 'Eligiendo de las Tablas Peruanas' : 'Armando el Día A', detail: diet ? '1631 alimentos' : '61 de 194 ejercicios sirven', running: true)),
    );
    await _wait(4);
    for (final r in full.sections.first.rows) {
      _emit(t, AiRowEvent(run, full.sections.first.title, r));
    }
    await _wait(4);
    _emit(t, AiStepEvent(run, AiStep(label: diet ? 'Sumando calorías y macros' : 'Armando el Día B y el Día C', running: true)));
    await _wait(10);
    final msg = _id('m');
    final v1 = full.stamped(1, const {});
    _emit(
      t,
      AiVersionEvent(
        // Una plantilla no habla de nadie: su por qué es del plan.
        t.info.template
            ? DraftVersion(
                title: v1.title,
                why: 'Para quien empieza: 3 días de cuerpo completo con máquinas y mancuernas, sesiones de 45 min y técnica antes que peso.',
                sections: v1.sections,
                number: 1,
              )
            : v1,
      ),
    );
    _emit(
      t,
      AiMessageEvent(
        AiMsg(
          id: msg,
          author: AiAuthor.ai,
          body: full.why ?? '',
          runId: run,
          parts: const [
            StepsPart([AiStep(label: 'Leí su ficha'), AiStep(label: 'Filtré el catálogo'), AiStep(label: 'Armé el borrador')]),
          ],
        ),
      ),
    );
    t.activeRun = null;
    _emit(t, AiRun(run, running: false, purpose: 'generate'));
  }

  Future<void> _revise(_FakeThread t, String run, String instruction) async {
    final text = instruction.toLowerCase();
    final v = t.versions.last;
    final diet = t.info.kind == DraftKind.diet;
    _emit(t, AiRun(run, running: true, purpose: 'chat'));
    final msg = _id('m');
    Future<void> say(String reply) async {
      final words = reply.split(' ');
      for (var i = 0; i < words.length; i++) {
        if (pace > Duration.zero) await Future<void>.delayed(pace);
        _emit(t, AiTextEvent(run, msg, i == 0 ? words[i] : ' ${words[i]}'));
      }
    }

    DraftVersion? next;
    String reply;
    List<AiPart> parts = const [];
    if (!diet && text.contains('prensa') && v.row('a1')?.name != 'Prensa de piernas') {
      reply =
          'Hecho en el Día A: **Prensa de piernas 3 × 10**. Sofía la aprende más rápido y descansa la espalda. '
          'El viernes tiene sentadilla hack, que es guiada en máquina: ¿la cambio también?';
      next = v.replace('a1', (r) => r.copyWith(name: 'Prensa de piernas', note: 'Cuádriceps · máquina'));
      parts = const [ChangePart()];
    } else if (diet && (text.contains('lácte') || text.contains('lacte'))) {
      reply =
          'Quité los 2 lácteos: **bebida de soya** en el desayuno y **palta** en la media tarde. '
          'Queda en **1529 kcal** y baja 5 g de proteína; sigue dentro de su meta.';
      next = milagrosSinLacteos;
      parts = const [ChangePart()];
    } else {
      reply = 'No encontré qué cambiar con eso. Nómbrame el ejercicio o el alimento, o toca su fila para cambiarlo tú.';
    }
    await say(reply);
    if (next != null) _emit(t, AiVersionEvent(next.stamped(v.number + 1, _diff(v, next))));
    _emit(t, AiMessageEvent(AiMsg(id: msg, author: AiAuthor.ai, body: reply, runId: run, parts: parts)));
    t.activeRun = null;
    _emit(t, AiRun(run, running: false, purpose: 'chat'));
  }

  static Map<String, DraftRow?> _diff(DraftVersion before, DraftVersion after) => {
    for (final r in after.rows)
      if (before.row(r.id) case final old? when old != r) r.id: old,
  };

  @override
  Future<void> cancel(String threadId, String runId) async {}

  @override
  Future<void> askClient(String clientId, String field) async {
    for (final t in _threads.values) {
      if (t.info.clientId == clientId) {
        _emit(
          t,
          AiThreadChanged(
            AiThreadInfo(
              id: t.info.id,
              kind: t.info.kind,
              title: t.info.title,
              clientId: t.info.clientId,
              clientName: t.info.clientName,
              status: AiThreadStatus.waitingClient,
              draftId: t.info.draftId,
              currentVersion: t.info.currentVersion,
            ),
          ),
        );
      }
    }
  }

  @override
  Future<List<Alternative>> alternatives(String draftId, String rowId) async {
    final t = _threads.values.firstWhere((t) => t.info.draftId == draftId);
    final row = t.versions.last.row(rowId);
    List<Alternative> names(List<String> list) => [for (final n in list) Alternative(id: n, name: n)];
    if (t.info.kind == DraftKind.diet) {
      return names(switch (rowId) {
        'd2' => const ['Bebida de soya', 'Leche descremada'],
        'l2' => const ['Quinua cocida', 'Papa amarilla'],
        _ => const ['Mandarina', 'Granadilla'],
      });
    }
    final note = row?.note ?? '';
    if (note.startsWith('Espalda')) return names(const ['Remo en máquina', 'Jalón al pecho']);
    if (note.startsWith('Cuádriceps')) return names(const ['Prensa de piernas', 'Sentadilla en máquina Smith']);
    if (note.startsWith('Pecho')) return names(const ['Press de pecho en máquina', 'Aperturas en máquina']);
    return names(const ['Plancha', 'Dead bug']);
  }

  _FakeThread _byDraft(String draftId) => _threads.values.firstWhere((t) => t.info.draftId == draftId);

  void _versionCheck(_FakeThread t, int version) {
    final current = t.versions.lastOrNull?.number ?? 0;
    if (current != version) {
      throw ApiException('conflict', 'El borrador cambió: mira la versión nueva.', status: 409, reason: 'VERSION_CHANGED', details: {'current': current});
    }
  }

  @override
  Future<DraftVersion> editRow(String draftId, int version, String rowId, DraftEdit edit) async {
    final t = _byDraft(draftId);
    _versionCheck(t, version);
    final v = t.versions.last;
    final old = v.row(rowId);
    if (old == null) return v;
    String amount;
    int? kcal = old.kcal;
    if (edit.diet) {
      final count = edit.portionCount ?? old.portionCount ?? 1;
      final base = old.portionLabel ?? old.amount;
      amount = count == 1 ? base : '${_fmt(count)} × $base';
      if (kcal != null && edit.portionCount != null) kcal = (kcal / (old.portionCount ?? 1) * count).round();
    } else {
      final sets = edit.sets ?? old.sets;
      final reps = edit.repsMin ?? old.repsMin;
      final secs = edit.durationS ?? old.durationS;
      amount = sets == null ? old.amount : prescriptionText(sets: sets, repsMin: reps, repsMax: edit.repsMax ?? reps, durationS: secs);
    }
    final next = v
        .replace(
          rowId,
          (r) => DraftRow(
            id: r.id,
            name: edit.name ?? r.name,
            amount: amount,
            note: r.note,
            kcal: kcal,
            refId: edit.refId ?? r.refId,
            sets: edit.sets ?? r.sets,
            repsMin: edit.repsMin ?? r.repsMin,
            repsMax: edit.repsMax ?? r.repsMax,
            durationS: edit.durationS ?? r.durationS,
            restS: edit.restS ?? r.restS,
            portionLabel: r.portionLabel,
            portionCount: edit.portionCount ?? r.portionCount,
          ),
        )
        .stamped(v.number + 1, {rowId: old});
    t.versions.add(next);
    return next;
  }

  static String _fmt(double v) => v == v.roundToDouble() ? '${v.round()}' : v.toString().replaceAll('.', ',');

  @override
  Future<DraftVersion> undo(String draftId, int version) async {
    final t = _byDraft(draftId);
    _versionCheck(t, version);
    if (t.versions.length < 2) return t.versions.last;
    final back = t.versions[t.versions.length - 2].stamped(version + 1, const {});
    t.versions.add(back);
    return back;
  }

  /// Motivos con que el profesional aceptó advertencias (código → motivo).
  final accepted = <String, String>{};

  @override
  Future<void> acceptWarning(String draftId, SafetyNote warning, {required String reason}) async {
    await _wait(2);
    accepted['${warning.code}:${warning.rowId}'] = reason;
  }

  @override
  Future<String> note(String threadId) async {
    await _wait(4);
    return _thread(threadId).info.kind == DraftKind.diet
        ? 'Milagros, aquí está tu dieta. El desayuno se arma en 3 minutos y el almuerzo aguanta en táper. '
              'Si algo no te gusta, me escribes y lo cambiamos.'
        : 'Sofía, empezamos con 3 días de cuerpo completo. Las dos primeras semanas son para aprender la técnica, '
              'sin apuro. Casi todo es sentada o apoyada, para que no te canses de pie. Cualquier molestia, escríbeme.';
  }

  final _approved = <String, AiMsg>{};

  @override
  Future<AiMsg> approve(String threadId, {required int version, required DateTime start, required String note, required String key}) async {
    final done = _approved[key];
    if (done != null) return done;
    final t = _thread(threadId);
    _versionCheck(t, version);
    await _wait(6);
    if (t.info.template) {
      final v = t.versions.last;
      final planId = 'tpl-ia-${t.info.id}';
      saved.add(LibraryTemplate.routine(Routine(id: planId, name: v.title, createdByName: 'Karla Mendoza', byAi: true, days: _days(v))));
      final msg = AiMsg(
        id: _id('m'),
        author: AiAuthor.system,
        body: 'Guardado como plantilla.',
        parts: [AssignedPart(start, kind: 'routine', name: v.title, planId: planId)],
      );
      _approved[key] = msg;
      _emit(t, AiMessageEvent(msg));
      _emit(
        t,
        AiThreadChanged(
          AiThreadInfo(
            id: t.info.id,
            kind: t.info.kind,
            title: t.info.title,
            clientName: '',
            status: AiThreadStatus.approved,
            draftId: t.info.draftId,
            currentVersion: version,
            approvedVersion: version,
          ),
        ),
      );
      return msg;
    }
    final msg = AiMsg(
      id: _id('m'),
      author: AiAuthor.system,
      body: 'Asignado a ${t.info.clientName.split(' ').first}.',
      parts: [AssignedPart(start)],
    );
    _approved[key] = msg;
    _emit(t, AiMessageEvent(msg));
    _emit(
      t,
      AiThreadChanged(
        AiThreadInfo(
          id: t.info.id,
          kind: t.info.kind,
          title: t.info.title,
          clientId: t.info.clientId,
          clientName: t.info.clientName,
          status: AiThreadStatus.approved,
          draftId: t.info.draftId,
          currentVersion: version,
          approvedVersion: version,
        ),
      ),
    );
    return msg;
  }

  @override
  Future<ReplySuggestion?> suggestion(String clientId) async => clientId == 'lucia'
      ? const ReplySuggestion(
          id: 's-lucia',
          body:
              'Mejor no corras por ahora: el impacto carga la rodilla. El sábado haz 30 min de bicicleta suave o elíptica, '
              'y si molesta, paras. El lunes vemos cómo sigue.',
          risk: 'pain',
          facts: ['Mencionó dolor'],
        )
      : null;
}

/// Dictado de prueba: escribe el pedido de Sofía como si se dijera en voz alta.
class FakeDictation implements Dictation {
  FakeDictation({this.pace = const Duration(milliseconds: 90)});
  final Duration pace;

  @override
  Stream<String> listen() async* {
    const said = 'rutina para sofía, 3 días, empieza de cero. trabaja de pie todo el día y prefiere máquinas';
    var text = '';
    for (final w in said.split(' ')) {
      if (pace > Duration.zero) await Future<void>.delayed(pace);
      text = text.isEmpty ? w : '$text $w';
      yield text;
    }
  }
}

const sofiaRoutine = DraftVersion(
  title: 'Cuerpo completo 3 días',
  why: 'Empieza de cero y se cansa de pie: 3 días de cuerpo completo con máquinas, sesiones de 45 min y casi todo sentada o apoyada.',
  sections: [
    DraftSection(title: 'Día A · lunes', trailing: '45 min', rows: [
      DraftRow(id: 'a1', name: 'Sentadilla goblet con kettlebell', amount: '3 × 10', note: 'Cuádriceps · kettlebell'),
      DraftRow(id: 'a2', name: 'Press de pecho en máquina', amount: '3 × 10', note: 'Pecho · máquina'),
      DraftRow(id: 'a3', name: 'Remo sentado en polea baja', amount: '3 × 12', note: 'Espalda · polea'),
      DraftRow(id: 'a4', name: 'Peso muerto rumano con mancuernas', amount: '3 × 10', note: 'Isquiotibiales · mancuernas'),
      DraftRow(id: 'a5', name: 'Plancha', amount: '3 × 30 s', note: 'Abdomen · peso corporal'),
    ]),
    DraftSection(title: 'Día B · miércoles', trailing: '45 min', rows: [
      DraftRow(id: 'b1', name: 'Hip thrust en máquina', amount: '3 × 12', note: 'Glúteos · máquina'),
      DraftRow(id: 'b2', name: 'Jalón al pecho', amount: '3 × 10', note: 'Espalda · polea'),
      DraftRow(id: 'b3', name: 'Press de hombros en máquina', amount: '3 × 10', note: 'Hombros · máquina'),
      DraftRow(id: 'b4', name: 'Curl femoral sentado', amount: '3 × 12', note: 'Isquiotibiales · máquina'),
      DraftRow(id: 'b5', name: 'Plancha lateral', amount: '3 × 20 s', note: 'Abdomen · peso corporal'),
    ]),
    DraftSection(title: 'Día C · viernes', trailing: '45 min', rows: [
      DraftRow(id: 'c1', name: 'Sentadilla hack', amount: '3 × 10', note: 'Cuádriceps · máquina'),
      DraftRow(id: 'c2', name: 'Press inclinado con mancuernas', amount: '3 × 10', note: 'Pecho · mancuernas'),
      DraftRow(id: 'c3', name: 'Remo en máquina', amount: '3 × 12', note: 'Espalda · máquina'),
      DraftRow(id: 'c4', name: 'Extensión de cuádriceps', amount: '3 × 12', note: 'Cuádriceps · máquina'),
      DraftRow(id: 'c5', name: 'Plancha', amount: '3 × 30 s', note: 'Abdomen · peso corporal'),
    ]),
  ],
);

/// Calculada de las Tablas Peruanas (INS/CENAN): 1565 kcal, 116 g de proteína, 186 g de carbohidratos y 40 g de grasa.
const milagrosDiet = DraftVersion(
  title: 'Déficit 1565 kcal',
  why: 'Unas 400 kcal menos que su gasto para bajar sin hambre: proteína en cada comida, un desayuno de 3 minutos y un almuerzo que aguanta en táper.',
  totals: DietTotals(kcal: 1565, protein: 116, carbs: 186, fat: 40),
  sections: [
    DraftSection(title: 'Desayuno · 7:30', trailing: '385 kcal', rows: [
      DraftRow(id: 'd1', name: 'Avena, hojuela cruda', amount: '1/2 taza', kcal: 150),
      DraftRow(id: 'd2', name: 'Yogurt de leche entera', amount: '1 vaso', kcal: 146),
      DraftRow(id: 'd3', name: 'Plátano de seda', amount: '1 unidad', kcal: 89),
    ]),
    DraftSection(title: 'Media mañana · 10:30', trailing: '130 kcal', rows: [
      DraftRow(id: 'm1', name: 'Manzana nacional', amount: '1 unidad', kcal: 75),
      DraftRow(id: 'm2', name: 'Almendra', amount: '1 cucharada', kcal: 55),
    ]),
    DraftSection(title: 'Almuerzo · 13:30', trailing: '555 kcal', rows: [
      DraftRow(id: 'l1', name: 'Pollo, pechuga sin piel, sancochada', amount: '1 porción', kcal: 225),
      DraftRow(id: 'l2', name: 'Arroz blanco corriente', amount: '1/4 taza crudo', kcal: 161),
      DraftRow(id: 'l3', name: 'Lentejas chicas cocidas', amount: '1/2 taza', kcal: 59),
      DraftRow(id: 'l4', name: 'Ensalada', amount: '1/2 plato', kcal: 110),
    ]),
    DraftSection(title: 'Media tarde · 17:00', trailing: '165 kcal', rows: [
      DraftRow(id: 't1', name: 'Queso fresco, reducido en grasa', amount: '1 tajada', kcal: 46),
      DraftRow(id: 't2', name: 'Pan integral', amount: '1 unidad', kcal: 119),
    ]),
    DraftSection(title: 'Cena · 20:00', trailing: '330 kcal', rows: [
      DraftRow(id: 'c1', name: 'Pescado bonito', amount: '1 filete mediano', kcal: 166),
      DraftRow(id: 'c2', name: 'Camote amarillo sin cáscara', amount: '1 mediano', kcal: 143),
      DraftRow(id: 'c3', name: 'Tomate y lechuga', amount: '1 unidad y 1 taza', kcal: 22),
    ]),
  ],
);

final milagrosSinLacteos = DraftVersion(
  title: 'Déficit 1529 kcal',
  why: milagrosDiet.why,
  totals: const DietTotals(kcal: 1529, protein: 111, carbs: 182, fat: 39),
  sections: [
    for (final s in milagrosDiet.sections)
      DraftSection(
        title: s.title,
        trailing: switch (s.title) {
          'Desayuno · 7:30' => '330 kcal',
          'Media tarde · 17:00' => '184 kcal',
          _ => s.trailing,
        },
        rows: [
          for (final r in s.rows)
            switch (r.id) {
              'd2' => r.copyWith(name: 'Bebida de soya', amount: '1 vaso', kcal: 91),
              't1' => r.copyWith(name: 'Palta', amount: '1/4 unidad', kcal: 65),
              _ => r,
            },
        ],
      ),
  ],
);

String _fold(String s) {
  const from = 'áàäâéèëêíìïîóòöôúùüûñ';
  const to = 'aaaaeeeeiiiioooouuuun';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  return b.toString();
}

const _tpca = 'INS/CENAN TPCA 2023';

/// Alimentos de muestra, con los valores de las Tablas Peruanas.
const sampleFoods = [
  Food(
    id: 'f-arroz-pollo',
    name: 'Arroz con pollo',
    group: 'carnes',
    isDish: true,
    per100g: Macros(kcal: 142, proteinG: 6.9, carbsG: 22, fatG: 2.3),
    portions: [Portion(label: '1 plato', grams: 450), Portion(label: '1/2 plato', grams: 225)],
    source: _tpca,
  ),
  Food(
    id: 'f-ceviche',
    name: 'Ceviche de pescado',
    group: 'pescados',
    isDish: true,
    per100g: Macros(kcal: 94, proteinG: 15.6, carbsG: 4.4, fatG: 1.4),
    portions: [Portion(label: '1 plato', grams: 300)],
    source: _tpca,
  ),
  Food(
    id: 'f-pollo',
    name: 'Pollo, pechuga sin piel',
    group: 'carnes',
    per100g: Macros(kcal: 120, proteinG: 22.3, fatG: 3.3),
    portions: [Portion(label: '1 filete', grams: 120), Portion(label: '1 palma', grams: 90)],
    source: _tpca,
  ),
  Food(
    id: 'f-quinua',
    name: 'Quinua cocida',
    group: 'cereales',
    per100g: Macros(kcal: 120, proteinG: 4.4, carbsG: 21.3, fatG: 1.9),
    portions: [Portion(label: '1 taza', grams: 185), Portion(label: '1/2 taza', grams: 92)],
    source: _tpca,
  ),
  Food(
    id: 'f-papa',
    name: 'Papa amarilla sancochada',
    group: 'tuberculos',
    per100g: Macros(kcal: 97, proteinG: 2, carbsG: 21.7, fatG: 0.1),
    portions: [Portion(label: '1 unidad mediana', grams: 150)],
    source: _tpca,
  ),
  Food(
    id: 'f-platano',
    name: 'Plátano de seda',
    group: 'frutas',
    per100g: Macros(kcal: 89, proteinG: 1.1, carbsG: 22.8, fatG: 0.3),
    portions: [Portion(label: '1 unidad', grams: 120)],
    source: _tpca,
  ),
  Food(
    id: 'f-avena-karla',
    name: 'Avena con leche y plátano (receta de Karla)',
    group: 'cereales',
    isDish: true,
    per100g: Macros(kcal: 104, proteinG: 4.1, carbsG: 17.9, fatG: 1.9),
    portions: [Portion(label: '1 vaso', grams: 300)],
    source: 'Receta propia',
  ),
];

RoutineExercise _row(String id, String name, String muscle, String equipment, int sets, int min, int max, {String? notes}) =>
    RoutineExercise(
      id: 're-$id',
      order: 0,
      exercise: Exercise(id: 'ex-$id', name: name, primaryMuscle: muscle, equipment: equipment),
      sets: sets,
      repsMin: min,
      repsMax: max,
      restSeconds: 90,
      notes: notes,
    );

/// Plantillas de muestra: dos rutinas y una dieta del espacio de Karla.
final sampleTemplates = [
  LibraryTemplate.routine(
    Routine(
      id: 'tpl-fullbody',
      name: 'Full body 3 días',
      description: 'Para empezar: todo el cuerpo, tres veces por semana, con máquinas y mancuernas.',
      createdByName: 'Karla Mendoza',
      days: [
        RoutineDay(id: 'd1', name: 'Día A', order: 1, exercises: [
          _row('prensa', 'Prensa de piernas', 'cuadriceps', 'maquina', 3, 10, 12),
          _row('remo', 'Remo sentado en polea', 'espalda', 'polea', 3, 10, 12),
          _row('press', 'Press de pecho en máquina', 'pecho', 'maquina', 3, 10, 12),
        ]),
        RoutineDay(id: 'd2', name: 'Día B', order: 2, exercises: [
          _row('goblet', 'Sentadilla goblet con kettlebell', 'cuadriceps', 'kettlebell', 3, 8, 10, notes: 'Baja hasta donde la rodilla no moleste.'),
          _row('jalon', 'Jalón al pecho', 'espalda', 'polea', 3, 10, 12),
          _row('hip', 'Hip thrust en máquina', 'gluteos', 'maquina', 3, 10, 12),
        ]),
        RoutineDay(id: 'd3', name: 'Día C', order: 3, exercises: [
          _row('rumano', 'Peso muerto rumano con mancuernas', 'isquiotibiales', 'mancuernas', 3, 8, 10),
          _row('hombro', 'Press de hombro con mancuernas', 'hombros', 'mancuernas', 3, 10, 12),
          _row('plancha', 'Plancha frontal', 'core', 'peso_corporal', 3, 1, 1),
        ]),
      ],
    ),
  ),
  LibraryTemplate.routine(
    Routine(
      id: 'tpl-gluteo',
      name: 'Glúteo y pierna 2 días',
      createdByName: 'Karla Mendoza',
      days: [
        RoutineDay(id: 'g1', name: 'Pierna', order: 1, exercises: [
          _row('hip2', 'Hip thrust en máquina', 'gluteos', 'maquina', 4, 8, 12),
          _row('zancada', 'Zancada reversa con mancuernas', 'gluteos', 'mancuernas', 3, 10, 10),
        ]),
        RoutineDay(id: 'g2', name: 'Posterior', order: 2, exercises: [
          _row('curl', 'Curl femoral sentado', 'isquiotibiales', 'maquina', 3, 10, 12),
          _row('rumano2', 'Peso muerto rumano con mancuernas', 'isquiotibiales', 'mancuernas', 3, 8, 10),
        ]),
      ],
    ),
  ),
  const LibraryTemplate.diet(
    Diet(
      id: 'tpl-deficit',
      name: 'Déficit suave 1800 kcal',
      kcalTarget: 1800,
      proteinG: 120,
      carbsG: 190,
      fatG: 60,
      notes: 'Para bajar grasa sin pasar hambre: proteína en cada comida.',
      meals: [
        Meal(id: 'm1', name: 'Desayuno', time: '07:30', order: 1, exampleMenu: 'Avena con leche y plátano'),
        Meal(id: 'm2', name: 'Media mañana', time: '10:30', order: 2, exampleMenu: 'Yogur natural con fresas'),
        Meal(id: 'm3', name: 'Almuerzo', time: '13:30', order: 3, exampleMenu: 'Pechuga a la plancha, quinua y ensalada'),
        Meal(id: 'm4', name: 'Cena', time: '19:30', order: 4, exampleMenu: 'Tortilla de verduras con papa sancochada'),
      ],
    ),
  ),
];

/// La biblioteca de muestra, con pasos y consejos para la ficha.
const sampleLibraryExercises = [
  Exercise(
    id: 'ex-prensa',
    name: 'Prensa de piernas',
    primaryMuscle: 'cuadriceps',
    secondaryMuscles: ['gluteos', 'isquiotibiales'],
    equipment: 'maquina',
    instructions: [
      'Siéntate con la espalda y la cadera pegadas al respaldo.',
      'Apoya los pies al ancho de los hombros en el centro de la plataforma.',
      'Baja hasta que las rodillas formen un ángulo de 90 grados.',
      'Empuja con los talones hasta casi estirar las piernas.',
    ],
    tips: ['Exhala al empujar.', 'No bloquees las rodillas arriba.', 'Evita despegar la cadera del asiento.'],
  ),
  Exercise(
    id: 'ex-goblet',
    name: 'Sentadilla goblet con kettlebell',
    primaryMuscle: 'cuadriceps',
    secondaryMuscles: ['gluteos'],
    equipment: 'kettlebell',
    instructions: [
      'Sostén la kettlebell pegada al pecho con las dos manos.',
      'Baja como si te sentaras, con el pecho alto.',
      'Sube empujando el piso con todo el pie.',
    ],
    tips: ['Las rodillas siguen la línea de los pies.', 'No dejes que los talones se levanten.'],
  ),
  Exercise(
    id: 'ex-hip-thrust',
    name: 'Hip thrust en máquina',
    primaryMuscle: 'gluteos',
    secondaryMuscles: ['isquiotibiales'],
    equipment: 'maquina',
    instructions: ['Apoya la espalda alta en el respaldo y el cinturón sobre la cadera.', 'Sube la cadera apretando los glúteos.', 'Baja controlando.'],
    tips: ['Mira al frente, no al techo.', 'No arquees la espalda baja arriba.'],
  ),
  Exercise(
    id: 'ex-rumano',
    name: 'Peso muerto rumano con mancuernas',
    primaryMuscle: 'isquiotibiales',
    secondaryMuscles: ['gluteos'],
    equipment: 'mancuernas',
    level: 'intermedio',
    instructions: ['De pie, con una mancuerna en cada mano.', 'Lleva la cadera atrás con las rodillas apenas dobladas.', 'Sube apretando los glúteos.'],
    tips: ['Las mancuernas van pegadas a las piernas.', 'Nunca redondees la espalda.'],
  ),
  Exercise(
    id: 'ex-curl-femoral',
    name: 'Curl femoral sentado',
    primaryMuscle: 'isquiotibiales',
    equipment: 'maquina',
    instructions: ['Ajusta el rodillo sobre los tobillos.', 'Lleva los talones hacia abajo y atrás.', 'Vuelve despacio.'],
  ),
  Exercise(
    id: 'ex-zancada',
    name: 'Zancada reversa con mancuernas',
    primaryMuscle: 'gluteos',
    secondaryMuscles: ['cuadriceps'],
    equipment: 'mancuernas',
    level: 'intermedio',
    instructions: ['Da un paso largo hacia atrás.', 'Baja hasta que la rodilla de atrás casi toque el piso.', 'Vuelve empujando con la pierna de adelante.'],
    tips: ['El torso va recto.'],
  ),
];

/// Hilos abiertos de muestra: un borrador listo, uno esperando a la clienta y uno a medias.
List<OpenThread> sampleOpenThreads(DateTime now) => [
  OpenThread(
    id: 'th-sofia',
    title: 'Rutina para Sofía',
    clientName: 'Sofía Rojas',
    state: OpenThreadState.draftReady,
    version: 2,
    lastActivityAt: now.subtract(const Duration(minutes: 25)),
  ),
  OpenThread(
    id: 'th-milagros',
    title: 'Dieta para Milagros',
    clientName: 'Milagros Chávez',
    diet: true,
    state: OpenThreadState.waitingClient,
    lastActivityAt: now.subtract(const Duration(hours: 3)),
  ),
  OpenThread(
    id: 'th-diego',
    title: 'Ajuste de la rutina de Diego',
    clientName: 'Diego Paredes',
    adjust: true,
    state: OpenThreadState.unfinished,
    lastActivityAt: now.subtract(const Duration(days: 2)),
  ),
];

/// Los días de un borrador de rutina, como quedan en la biblioteca al guardarlo.
List<RoutineDay> _days(DraftVersion v) => [
  for (var i = 0; i < v.sections.length; i++)
    RoutineDay(
      id: 'dia-$i',
      name: v.sections[i].title.split(' · ').first,
      order: i + 1,
      exercises: [
        for (var j = 0; j < v.sections[i].rows.length; j++)
          RoutineExercise(
            id: 're-${v.sections[i].rows[j].id}',
            order: j,
            exercise: Exercise(id: 'ex-${v.sections[i].rows[j].id}', name: v.sections[i].rows[j].name, primaryMuscle: ''),
            sets: v.sections[i].rows[j].sets ?? 3,
            repsMin: v.sections[i].rows[j].repsMin ?? 10,
            repsMax: v.sections[i].rows[j].repsMax ?? 10,
            restSeconds: 90,
          ),
      ],
    ),
];
