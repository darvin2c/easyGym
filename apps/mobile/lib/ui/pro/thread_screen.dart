import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/api_client.dart' show ApiException;
import '../../pro/ai_thread.dart';
import '../../pro/models.dart';
import '../../pro/repository.dart';
import '../../state/services.dart';
import '../common.dart';
import '../fx/kit.dart';
import '../hilo/hilo.dart';
import 'client_picker.dart';
import 'library_screen.dart' show proTemplatesProvider;
import 'pro_common.dart';

/// Lo que se ve en el hilo, en orden.
sealed class ThreadItem {}

class MineItem extends ThreadItem {
  MineItem(this.text);
  final String text;
}

/// Lo que dice la IA. Si trae opciones ([question]), tocar una llama a [onOption].
class AiItem extends ThreadItem {
  AiItem({this.text = '', this.streaming = false, this.facts, this.question, this.answer, this.onOption, this.warnings});
  final String text;
  final bool streaming;
  final List<String>? facts;
  final AiQuestion? question;
  final String? answer;
  final void Function(String option)? onOption;
  final List<SafetyNote>? warnings;
}

/// El borrador fijado: siempre muestra la última versión.
class DraftItem extends ThreadItem {}

/// Se asignó: [start] es el día en que empieza ("lunes 14").
class AssignedItem extends ThreadItem {
  AssignedItem(this.start);
  final String start;
}

/// La plantilla quedó guardada en la biblioteca.
class SavedTemplateItem extends ThreadItem {}

class StatusItem extends ThreadItem {
  StatusItem(this.text);
  final String text;
}

/// Lo que se habló antes de abrir el hilo (para quién, qué): solo vive en la app.
class _Local {
  _Local.mine(this.text) : mine = true, options = null, onOption = null, sticky = false;
  _Local.ai(this.text, {this.options, this.onOption, this.sticky = false}) : mine = false;
  final bool mine;

  /// Opciones que se pueden tocar varias veces (abrir cada hilo de «varios clientes»): no se contestan.
  final bool sticky;
  final String text;
  final List<String>? options;
  final void Function(String)? onOption;
  String? answer;
}

/// El hilo de trabajo con la IA: pedido → ficha y pregunta → borrador → conversar o tocar filas →
/// asignar. Nada le llega al cliente hasta deslizar en "Asignar".
///
/// Lo que pasa en el servidor llega como eventos ([AiRepository.watch]) y este controlador los
/// junta: los mensajes por id (llegan repetidos al reconectar), el texto que se escribe por id de
/// mensaje, las filas provisionales mientras se arma y la versión, que reemplaza todo.
class ThreadController extends ChangeNotifier {
  ThreadController(this.ai, {this.onNotice});
  final AiRepository ai;

  /// Para avisar algo que no va en el hilo ("El borrador cambió…").
  void Function(String text)? onNotice;

  final _local = <_Local>[];
  ParsedRequest? request;

  /// Desde una plantilla de la biblioteca (`?plantilla=`): el borrador parte de ella y la seguridad
  /// del cliente cambia lo que no le sirva (`fromTemplateId`). Solo rutinas.
  String? templateId;

  /// Abre el selector de clientes (lo pone la pantalla); null si se cerró sin elegir. Con [multi], varios.
  Future<List<ClientPick>?> Function({bool multi, DraftKind? kind})? pickClients;

  /// Abre otro hilo (los de «varios clientes») o la lista de lo que quedó abierto.
  void Function(String threadId)? onOpenThread;
  void Function()? onOpenList;

  /// Con la plantilla guardada: abre la biblioteca, o un hilo nuevo que parte de ella (`?plantilla=`).
  void Function()? onOpenLibrary;
  void Function(String templateId, String name)? onUseTemplate;
  AiThreadInfo? thread;
  final _messages = <AiMsg>[];
  final _texts = <String, String>{};
  final _textRun = <String, String>{};
  final _purposes = <String, String>{};
  final _versions = <DraftVersion>[];
  final _provisional = <String, List<DraftRow>>{};
  final _answers = <String, String>{};
  final _asked = <String>{};
  String? activeRun;
  final _finished = <String>{};
  AiStep? _step;
  bool _pending = false;
  String? editing;
  List<Alternative> alternatives = const [];
  StreamSubscription<AiThreadEvent>? _sub;
  bool _disposed = false;

  bool get busy => _pending || activeRun != null;

  /// La versión que se ve (la última que guardó el servidor).
  DraftVersion? get version => _versions.lastOrNull;

  DraftKind get kind => thread?.kind ?? request?.kind ?? DraftKind.routine;

  /// Una plantilla: sin cliente; al aprobarse se guarda en la biblioteca y no se le asigna a nadie.
  bool get template => thread?.template ?? request?.template ?? false;
  String get clientName => thread?.clientName ?? request?.clientName ?? '';

  /// El borrador como lo pinta la tarjeta: las versiones vistas, o lo que se va armando.
  Draft? get draft {
    if (_versions.isNotEmpty) return Draft(kind: kind, clientName: clientName, versions: List.of(_versions));
    if (_provisional.isEmpty) return null;
    return Draft(
      kind: kind,
      clientName: clientName,
      versions: [
        DraftVersion(
          title: kind == DraftKind.diet ? 'Armando la dieta' : 'Armando la rutina',
          complete: false,
          sections: [
            for (final e in _provisional.entries)
              DraftSection(title: e.key.length <= 2 ? 'Día ${e.key}' : e.key, rows: List.of(e.value)),
          ],
        ),
      ],
    );
  }

  /// Cuántas filas cambió la última versión (la barra de "Deshacer").
  int get changedCount => _versions.length > 1 ? draft!.changedCount : 0;

  /// Ya se asignó: el cliente lo ve y el borrador no se toca más aquí.
  bool get assigned =>
      thread?.status == AiThreadStatus.approved || _messages.any((m) => m.part<AssignedPart>() != null);

  bool get waitingClient => thread?.status == AiThreadStatus.waitingClient;

  bool get ready => version != null && !busy && !assigned && !waitingClient;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_sub?.cancel());
    super.dispose();
  }

  void _fail(Object e) {
    if (e is ApiException) {
      onNotice?.call(switch (e.reason) {
        'RUN_IN_PROGRESS' => 'La IA todavía está en eso. Espera o cancélalo.',
        'VERSION_CHANGED' => 'El borrador cambió: te muestro la versión nueva.',
        _ => e.message,
      });
    } else {
      onNotice?.call('Algo falló. Vuelve a intentarlo.');
    }
  }

  // ——— Lo que se ve ———

  /// El hilo en orden: lo hablado antes de abrirlo, los mensajes y el borrador en su lugar.
  List<ThreadItem> get items {
    final out = <ThreadItem>[];
    for (final l in _local) {
      out.add(
        l.mine
            ? MineItem(l.text)
            : AiItem(
                text: l.text,
                question: l.options == null ? null : AiQuestion(text: '', options: l.options!),
                answer: l.answer,
                onOption: l.onOption == null
                    ? null
                    : (o) {
                        if (l.sticky) return l.onOption!(o);
                        if (l.answer != null || busy) return;
                        l.answer = o;
                        _local.add(_Local.mine(o));
                        l.onOption!(o);
                      },
              ),
      );
    }
    var draftShown = false;
    final seen = <String>{};
    for (var i = 0; i < _messages.length; i++) {
      final m = _messages[i];
      seen.add(m.id);
      // El pedido ya está arriba si se escribió aquí.
      if (i == 0 && m.author == AiAuthor.person && _local.isNotEmpty) continue;
      if (_isDraftMessage(m)) {
        if (!draftShown && draft != null) out.add(DraftItem());
        draftShown = true;
        continue;
      }
      out.addAll(_itemsOf(m, i));
    }
    // Lo que se está escribiendo y aún no llegó como mensaje.
    for (final e in _texts.entries) {
      if (seen.contains(e.key)) continue;
      if (_isGenerationRun(_textRun[e.key])) continue;
      out.add(AiItem(text: e.value, streaming: true));
    }
    if (!draftShown && draft != null) out.add(DraftItem());
    if (activeRun != null && !_texts.keys.any((k) => !seen.contains(k) && !_isGenerationRun(_textRun[k]))) {
      final s = _step;
      out.add(StatusItem(s == null ? 'Pensando' : (s.detail == null ? s.label : '${s.label} · ${s.detail}')));
    } else if (_pending) {
      out.add(StatusItem(thread == null ? 'Leyendo tu pedido' : 'Pensando'));
    }
    return out;
  }

  bool _isGenerationRun(String? runId) {
    final p = runId == null ? null : _purposes[runId];
    return p == 'generate' || p == 'regenerate';
  }

  /// El mensaje con que la IA entrega el borrador: su texto es el "por qué", que va en la tarjeta.
  bool _isDraftMessage(AiMsg m) => m.author == AiAuthor.ai && (m.part<StepsPart>() != null || _isGenerationRun(m.runId));

  List<ThreadItem> _itemsOf(AiMsg m, int index) {
    if (m.author == AiAuthor.person) return [MineItem(m.body)];
    final assignedPart = m.part<AssignedPart>();
    if (assignedPart != null && template) {
      final id = assignedPart.planId;
      return [
        SavedTemplateItem(),
        AiItem(
          text: 'Cuando la uses con alguien, parto de ella y cambio lo que no le sirva según su ficha.',
          question: AiQuestion(text: '', options: [_seeLibrary, if (id != null) _useIt]),
          onOption: (o) => o == _useIt && id != null ? onUseTemplate?.call(id, assignedPart.name ?? draft?.current.title ?? '') : onOpenLibrary?.call(),
        ),
      ];
    }
    if (assignedPart != null) {
      return [
        AssignedItem(startLabel(assignedPart.startDate)),
        AiItem(
          text: kind == DraftKind.diet
              ? 'Te aviso si no registra sus comidas o si algo no le cae bien.'
              : 'Te aviso si no completa una sesión o si algo le molesta.',
        ),
      ];
    }
    final q = m.part<QuestionPart>();
    final suggest = m.part<SuggestPart>();
    final text = _texts[m.id] != null && m.streaming ? _texts[m.id]! : m.body;
    AiQuestion? question;
    String? answer;
    void Function(String)? onOption;
    if (q != null) {
      final first = clientName.split(' ').first;
      question = AiQuestion(
        text: q.prompt,
        options: [for (final c in q.chips) c.label, if (q.canAskClient) 'Le pregunto a $first'],
      );
      answer = _answers[m.id] ?? (q.answered || _messages.skip(index + 1).any((x) => x.author == AiAuthor.person)
          ? _nextPersonBody(index) ?? ''
          : null);
      if (waitingClient && answer == null && _asked.contains(m.id)) answer = 'Le pregunto a $first';
      onOption = (o) => _answer(m, q, o);
    } else if (suggest != null) {
      question = AiQuestion(text: suggest.prompt, options: [for (final c in suggest.chips) c.label]);
      answer = _answers[m.id] ?? (_messages.skip(index + 1).any((x) => x.author == AiAuthor.person) ? '' : null);
      onOption = (o) {
        final chip = suggest.chips.firstWhere((c) => c.label == o);
        _answers[m.id] = o;
        unawaited(send(chip.request));
      };
    }
    // La pregunta en la tarjeta solo si dice algo distinto del mensaje.
    final body = text;
    if (question != null && question.text.trim() == body.trim()) {
      question = AiQuestion(text: '', options: question.options);
    }
    return [
      AiItem(
        text: m.failed && body.isEmpty ? 'No pude terminar. Vuelve a pedírmelo.' : body,
        streaming: m.streaming,
        facts: m.part<FactsPart>()?.items,
        question: question,
        answer: answer,
        onOption: onOption,
        warnings: m.part<WarningsPart>()?.items,
      ),
    ];
  }

  String? _nextPersonBody(int index) {
    for (final x in _messages.skip(index + 1)) {
      if (x.author == AiAuthor.person) return x.body;
    }
    return null;
  }

  // ——— Lo que llega ———

  void _upsert(AiMsg m) {
    // El mensaje propio que se mostró al instante cede su lugar al del servidor.
    if (m.author == AiAuthor.person) {
      final temp = _messages.indexWhere((x) => x.id.startsWith('local-') && x.body == m.body);
      if (temp >= 0) {
        _messages[temp] = m;
        _messages.removeWhere((x) => x.id == m.id && !identical(x, m));
        return;
      }
    }
    final i = _messages.indexWhere((x) => x.id == m.id);
    if (i < 0) {
      _messages.add(m);
    } else {
      _messages[i] = m;
    }
    if (!m.streaming) {
      _texts.remove(m.id);
    }
  }

  void _setVersion(DraftVersion v) {
    if (_versions.isNotEmpty && v.number <= _versions.last.number) {
      // Ya vista (reenvío al reconectar), o vieja.
      if (_versions.any((x) => x.number == v.number)) return;
    }
    _versions.add(v);
    _provisional.clear();
    if (editing != null && v.row(editing!) == null) editing = null;
  }

  void _ingest(AiSnapshot s) {
    thread = s.thread;
    for (final m in s.messages) {
      _upsert(m);
    }
    if (s.version != null) _setVersion(s.version!);
    if (s.runId != null && activeRun == null) activeRun = s.runId;
  }

  void _onEvent(AiThreadEvent e) {
    switch (e) {
      case AiReady(:final activeRunId):
        activeRun = activeRunId;
        // Lo que pasó mientras no se escuchaba (o antes de conectar) se lee de una vez.
        unawaited(_refresh());
      case AiRun(:final runId, :final running, :final purpose, :final failed):
        if (purpose != null) _purposes[runId] = purpose;
        if (running) {
          activeRun = runId;
          _step = null;
        } else {
          _finished.add(runId);
          if (activeRun == runId) activeRun = null;
          _step = null;
          _provisional.clear();
          _texts.removeWhere((id, _) => _textRun[id] == runId);
          if (failed) onNotice?.call('La IA no pudo terminar. Vuelve a intentarlo.');
          if (!failed && _isGenerationRun(runId)) HapticFeedback.lightImpact();
        }
      case AiStepEvent(:final step):
        _step = step;
      case AiRowEvent(:final section, :final row):
        final rows = _provisional.putIfAbsent(section, () => []);
        final i = rows.indexWhere((r) => r.id == row.id);
        if (i < 0) {
          rows.add(row);
        } else {
          rows[i] = row;
        }
      case AiTextEvent(:final runId, :final messageId, :final delta):
        _textRun[messageId] = runId;
        _texts[messageId] = (_texts[messageId] ?? '') + delta;
      case AiVersionEvent(:final version):
        _setVersion(version);
      case AiMessageEvent(:final message):
        _upsert(message);
      case AiThreadChanged(thread: final t):
        thread = t;
      case AiClosed(:final message):
        onNotice?.call(message);
        unawaited(_sub?.cancel());
    }
    _notify();
  }

  Future<void> _refresh() async {
    final id = thread?.id;
    if (id == null) return;
    try {
      _ingest(await ai.load(id));
      _notify();
    } catch (_) {
      // Sin conexión: el flujo reconecta y vuelve a pedirlo.
    }
  }

  void _listen(String id) {
    unawaited(_sub?.cancel());
    _sub = ai.watch(id).listen(_onEvent, onError: (_) {});
  }

  // ——— Lo que hace el profesional ———

  /// Vuelve a un hilo que ya existe.
  Future<void> openThread(String id) async {
    _pending = true;
    _notify();
    try {
      _ingest(await ai.load(id));
      _listen(id);
    } catch (e) {
      _fail(e);
    }
    _pending = false;
    _notify();
  }

  /// Lo que escribe (o dicta) el profesional.
  Future<void> send(String text) async {
    if (busy) return;
    final t = thread;
    if (t == null) {
      final waiting = _local.lastWhereOrNull((l) => !l.mine && l.onOption != null && l.answer == null);
      _local.add(_Local.mine(text));
      if (_awaitingTemplate && waiting == null) {
        _awaitingTemplate = false;
        return _template(text);
      }
      if (waiting != null) {
        waiting.answer = text;
        return waiting.onOption!(text);
      }
      return _start(text);
    }
    // Una pregunta sin responder: lo escrito es la respuesta.
    for (var i = _messages.length - 1; i >= 0; i--) {
      final m = _messages[i];
      if (m.author == AiAuthor.person) break;
      final q = m.part<QuestionPart>();
      if (q != null && !q.answered && _answers[m.id] == null) {
        _answers[m.id] = text;
        return _post(text, field: q.field, value: text);
      }
    }
    return _post(text);
  }

  Future<void> _post(String body, {String? field, Object? value}) async {
    final t = thread;
    if (t == null) return;
    _pending = true;
    // Se ve al instante; el servidor lo confirma con su id.
    final temp = AiMsg(id: 'local-${_messages.length}', author: AiAuthor.person, body: body);
    _messages.add(temp);
    _notify();
    try {
      final sent = await ai.send(t.id, body, field: field, value: value);
      _upsert(sent.message);
      // Ocupada desde ya, aunque el evento de la corrida aún no llegue.
      if (sent.runId != null && !_finished.contains(sent.runId)) activeRun = sent.runId;
    } catch (e) {
      _messages.remove(temp);
      _fail(e);
    }
    _pending = false;
    _notify();
  }

  Future<void> _start(String text) async {
    _pending = true;
    _notify();
    ParsedRequest? parsed;
    try {
      parsed = await ai.parse(text);
    } catch (e) {
      _pending = false;
      _fail(e);
      _notify();
      return;
    }
    _pending = false;
    // Desde una plantilla, «a partir de mi plantilla» no pide otra: se pregunta para quién.
    if (parsed == null || parsed.noClient || (parsed.template && templateId != null)) return _askWho(text, hint: parsed);
    return _decide(parsed);
  }

  /// No se entendió para quién: se elige de la lista o se escribe el nombre. Lo elegido se suma al
  /// pedido y se vuelve a entender (así queda también qué pidió).
  void _askWho(String text, {ParsedRequest? hint}) {
    final pick = pickClients;
    final fromTemplate = templateId != null;
    late final _Local ask;
    ask = _Local.ai(
      fromTemplate
          ? '¿Para quién es? Parto de tu plantilla y lo que no le sirva según su ficha lo cambio por algo parecido.'
          : pick == null
          ? '¿Para quién es? Escribe su nombre, por ejemplo «Rutina para Sofía, 3 días».'
          : '¿Para quién es? Elígelo o escribe su nombre. Si es para varios, armo uno para cada uno.',
      // Desde una plantilla, de a uno: cada rutina parte de ella con la ficha de ese cliente.
      options: fromTemplate && pick == null ? null : [if (pick != null) _pickOne, if (pick != null && !fromTemplate) _pickMany, if (!fromTemplate) _noClient],
      onOption: (o) async {
        if (o == _noClient) return _template(text, kind: hint != null && hint.kindKnown ? hint.kind : null);
        if (pick == null || (o != _pickOne && o != _pickMany)) return _start('$text. Para $o.');
        final many = o == _pickMany;
        final picked = await pick(multi: many);
        _local.removeLast(); // La opción tocada: va lo elegido.
        if (picked == null || picked.isEmpty) {
          ask.answer = null;
          return _notify();
        }
        final names = picked.map((c) => c.name).toList();
        ask.answer = o;
        _local.add(_Local.mine(_names(names)));
        if (many) return _batch(text, picked);
        return _start('$text. Para ${names.single}.');
      },
    );
    _local.add(ask);
    _notify();
  }

  static const _pickOne = 'Elegir cliente';
  static const _pickMany = 'Varios clientes';
  static const _noClient = 'Sin cliente: guardar como plantilla';
  static const _seeLibrary = 'Ver en Biblioteca';
  static const _useIt = 'Usarla para un cliente';

  /// Una plantilla, sin cliente (D12): siempre una rutina; una dieta necesita el peso y la talla de alguien.
  Future<void> _template(String text, {DraftKind? kind}) async {
    if (kind == null) {
      _pending = true;
      _notify();
      ParsedRequest? p;
      try {
        p = await ai.parse(text);
      } catch (_) {}
      _pending = false;
      kind = p != null && p.kindKnown ? p.kind : DraftKind.routine;
    }
    return _decide(ParsedRequest(clientId: '', clientName: '', kind: kind, text: text, template: true));
  }

  /// Desde la biblioteca o Inicio: una plantilla nueva, que se describe en el siguiente mensaje.
  void startTemplate() {
    _local.add(
      _Local.ai(
        'Te armo una plantilla de rutina, sin cliente: queda en tu biblioteca y la usas con quien quieras. '
        'Cuéntame cuántos días, para qué nivel y dónde entrenan.',
      ),
    );
    _awaitingTemplate = true;
    _notify();
  }

  bool _awaitingTemplate = false;

  /// Cómo nombrarlos en corto: el nombre de pila, o el completo si dos lo comparten.
  static List<String> _labels(List<String> names) {
    final first = [for (final n in names) n.split(' ').first];
    return [for (var i = 0; i < names.length; i++) first.where((f) => f == first[i]).length > 1 ? names[i] : first[i]];
  }

  static String _names(List<String> names) {
    final l = _labels(names);
    return l.length < 2 ? l.join() : '${l.sublist(0, l.length - 1).join(', ')} y ${l.last}';
  }

  /// «Varios clientes»: qué se arma (del pedido, o se pregunta) y un hilo para cada uno.
  Future<void> _batch(String text, List<ClientPick> picked, {DraftKind? kind}) async {
    if (kind == null) {
      ParsedRequest? p;
      try {
        // Con el primer nombre para que se entienda; solo interesa qué pidió.
        p = await ai.parse('$text. Para ${picked.first.name}.');
      } catch (_) {}
      if (p != null && p.kindKnown) return _batch(text, picked, kind: p.kind);
      _local.add(
        _Local.ai(
          '¿Qué les armo?',
          options: const ['Una rutina', 'Una dieta'],
          onOption: (o) => _batch(text, picked, kind: o == 'Una dieta' ? DraftKind.diet : DraftKind.routine),
        ),
      );
      return _notify();
    }
    _pending = true;
    _notify();
    try {
      final threads = await ai.createBatch(kind, [for (final c in picked) c.id], text);
      final plan = kind == DraftKind.diet ? 'dietas' : 'rutinas';
      final labels = _labels([for (final t in threads) t.clientName]);
      const all = 'Ver todas en Para retomar';
      _local.add(
        _Local.ai(
          'Estoy armando ${threads.length} $plan, una para cada uno, con su ficha. Van de a una: ábrelas cuando quieras. '
          'Cada una se revisa y se aprueba aparte, porque lo que le sirve a uno puede no servirle a otro.',
          options: [...labels, all],
          sticky: true,
          onOption: (o) {
            final i = labels.indexOf(o);
            if (i >= 0) {
              onOpenThread?.call(threads[i].id);
            } else {
              onOpenList?.call();
            }
          },
        ),
      );
    } on ApiException catch (e) {
      final theirs = e.reason == 'NOT_YOURS' ? _notYours(e) : const <String>{};
      final others = [for (final c in picked) if (!theirs.contains(c.id)) c];
      if (theirs.isEmpty) {
        _failBatch(e, text);
      } else {
        final who = _names([for (final c in picked) if (theirs.contains(c.id)) c.name]);
        final many = theirs.length > 1;
        _local.add(
          _Local.ai(
            kind == DraftKind.diet
                ? '$who ya ${many ? 'tienen' : 'tiene'} nutricionista en tu equipo: ${many ? 'sus dietas las arma' : 'su dieta la arma'} esa persona.'
                : '$who: ${e.message}',
            options: others.isEmpty ? null : ['Armar para ${others.length == 1 ? _names([others.single.name]) : 'los otros ${others.length}'}'],
            onOption: others.isEmpty ? null : (_) => _batch(text, others, kind: kind),
          ),
        );
        if (others.isEmpty) _askWho(text);
      }
    } catch (e) {
      _failBatch(e, text);
    }
    _pending = false;
    _notify();
  }

  static Set<String> _notYours(ApiException e) => {
    for (final c in (e.details?['clients'] as List?) ?? const [])
      if (c is Map && c['id'] is String) c['id'] as String,
  };

  /// No se armó ninguno (sin conexión, el tope del día…): se dice y se puede volver a elegir.
  void _failBatch(Object e, String text) {
    _fail(e);
    _local.add(_Local.ai('No armé ninguno.'));
    _askWho(text);
  }

  /// Antes de abrir el hilo: que quede claro para quién y qué.
  Future<void> _decide(ParsedRequest p) async {
    // Desde una plantilla: siempre una rutina nueva que parte de ella.
    if (templateId != null && p.templateId == null) p = p.pick(kind: DraftKind.routine, adjust: false, templateId: templateId);
    if (p.template && p.kind == DraftKind.diet) {
      _local.add(
        _Local.ai(
          'Una dieta necesita a alguien: sin su peso y su talla no calculo la energía. '
          'Pídemela con su nombre, o te armo una plantilla de rutina.',
          options: const ['Una plantilla de rutina'],
          onOption: (_) => _decide(p.pick(kind: DraftKind.routine, adjust: false)),
        ),
      );
      return _notify();
    }
    if (p.candidates.length > 1) {
      // Nombró a varios («para Sofía y Diego»): también puede ser para todos. Dos con el mismo nombre, no.
      final firsts = {for (final c in p.candidates) c.name.split(' ').first.toLowerCase()};
      final all = p.allNamed && firsts.length == p.candidates.length && templateId == null && !p.adjust
          ? 'Para los ${p.candidates.length}'
          : null;
      _local.add(
        _Local.ai(
          '¿Para quién es?',
          options: [for (final c in p.candidates) c.name, ?all],
          onOption: (o) => o == all
              ? _batch(p.text, p.candidates, kind: p.kindKnown ? p.kind : null)
              : _decide(p.pick(client: p.candidates.firstWhere((c) => c.name == o))),
        ),
      );
      return _notify();
    }
    if (!p.kindKnown && !p.template) {
      _local.add(
        _Local.ai(
          '¿Qué le armo a ${p.clientName.split(' ').first}?',
          options: const ['Una rutina', 'Una dieta'],
          onOption: (o) => _decide(p.pick(kind: o == 'Una dieta' ? DraftKind.diet : DraftKind.routine)),
        ),
      );
      return _notify();
    }
    request = p;
    _pending = true;
    _notify();
    try {
      final snap = await ai.create(p);
      _ingest(snap);
      _listen(snap.thread.id);
    } on ApiException catch (e) {
      if (!p.adjust || e.reason != 'NO_PLAN') {
        _fail(e);
        _pending = false;
        return _notify();
      }
      // Pidió ajustar y no tiene ese plan: se ofrece armar uno nuevo con el mismo pedido.
      request = null;
      final diet = p.kind == DraftKind.diet;
      final first = p.clientName.split(' ').first;
      _local.add(
        _Local.ai(
          diet
              ? '$first no tiene una dieta por alimentos que ajustar. ¿Le armo una nueva con lo que pediste?'
              : '$first no tiene una rutina vigente que ajustar. ¿Le armo una nueva con lo que pediste?',
          options: [diet ? 'Armar una dieta nueva' : 'Armar una rutina nueva'],
          onOption: (_) => _decide(p.pick(adjust: false)),
        ),
      );
    } catch (e) {
      _fail(e);
    }
    _pending = false;
    _notify();
  }

  Future<void> _answer(AiMsg m, QuestionPart q, String option) async {
    if (busy || _answers[m.id] != null || q.answered) return;
    final t = thread;
    if (t == null) return;
    if (option.startsWith('Le pregunto')) {
      _answers[m.id] = option;
      _asked.add(m.id);
      _notify();
      try {
        await ai.askClient(t.clientId ?? '', q.field);
        onNotice?.call('Le preguntamos a ${t.clientName.split(' ').first}. Seguimos cuando responda.');
      } catch (e) {
        _answers.remove(m.id);
        _asked.remove(m.id);
        _fail(e);
      }
      _notify();
      return;
    }
    final chip = q.chips.firstWhere((c) => c.label == option);
    _answers[m.id] = option;
    await _post(option, field: q.field, value: chip.value);
  }

  /// Detiene lo que la IA está haciendo.
  Future<void> cancelRun() async {
    final t = thread, run = activeRun;
    if (t == null || run == null) return;
    try {
      await ai.cancel(t.id, run);
    } catch (e) {
      _fail(e);
    }
  }

  /// Toca una fila: la abre (o cierra) para editarla ahí.
  Future<void> open(String? rowId) async {
    editing = rowId;
    alternatives = const [];
    _notify();
    final draftId = thread?.draftId;
    if (rowId == null || draftId == null) return;
    try {
      final alts = await ai.alternatives(draftId, rowId);
      if (editing == rowId) {
        alternatives = alts;
        _notify();
      }
    } catch (_) {
      // Sin parecidos: igual se edita.
    }
  }

  Future<void> _versioned(Future<DraftVersion> Function(String draftId, int version) call) async {
    final draftId = thread?.draftId, v = version;
    if (draftId == null || v == null) return;
    _pending = true;
    _notify();
    try {
      _setVersion(await call(draftId, v.number));
    } catch (e) {
      _fail(e);
      if (e is ApiException && e.reason == 'VERSION_CHANGED') await _refresh();
    }
    _pending = false;
    _notify();
  }

  Future<void> edit(String rowId, DraftEdit change) => _versioned((d, v) => ai.editRow(d, v, rowId, change));

  Future<void> undo() => _versioned(ai.undo);

  /// Volvió de "Asignar" con el mensaje de asignado.
  void markAssigned(AiMsg message) {
    editing = null;
    _upsert(message);
    _notify();
  }

  /// Una plantilla se aprueba aquí mismo: no hay a quién asignarla ni nota que escribir.
  Future<bool> saveTemplate() async {
    final t = thread, v = version;
    if (t == null || v == null || busy) return false;
    _pending = true;
    _notify();
    var ok = false;
    try {
      markAssigned(await ai.approve(t.id, version: v.number, start: DateTime.now(), note: '', key: 'plantilla-${t.id}-v${v.number}'));
      ok = true;
    } catch (e) {
      _fail(e);
    }
    _pending = false;
    _notify();
    return ok;
  }
}

extension<T> on List<T> {
  T? lastWhereOrNull(bool Function(T) test) {
    for (var i = length - 1; i >= 0; i--) {
      if (test(this[i])) return this[i];
    }
    return null;
  }
}

/// Lo que necesita la pantalla de asignar.
class AssignArgs {
  const AssignArgs({required this.threadId, required this.draft, required this.version, this.adjust = false, this.draftId});
  final String threadId;
  final String? draftId;
  final Draft draft;
  final int version;

  /// Un ajuste del plan que ya tiene: se aprueba (desde hoy) en vez de asignar uno nuevo.
  final bool adjust;
}

class ThreadScreen extends ConsumerStatefulWidget {
  const ThreadScreen({super.key, this.request = '', this.threadId, this.templateId, this.newTemplate = false});

  /// Una plantilla nueva, sin cliente (`/pro/hilo?nueva=plantilla`): desde la biblioteca o Inicio.
  final bool newTemplate;

  /// Desde una plantilla de rutina de la biblioteca (`/pro/hilo?plantilla=`).
  final String? templateId;

  /// El pedido libre con que se abrió (desde Inicio).
  final String request;

  /// O el hilo al que se vuelve.
  final String? threadId;

  @override
  ConsumerState<ThreadScreen> createState() => _ThreadScreenState();
}

class _ThreadScreenState extends ConsumerState<ThreadScreen> {
  late final ThreadController _c = ThreadController(
    ref.read(servicesProvider).ai,
    onNotice: (t) {
      if (mounted) context.toast(t);
    },
  )
    ..templateId = widget.templateId
    ..pickClients = ({multi = false, kind}) async {
      if (!mounted) return null;
      return showClientPicker(context, multi: multi);
    }
    ..onOpenThread = (id) {
      if (mounted) context.push(Uri(path: '/pro/hilo', queryParameters: {'id': id}).toString());
    }
    ..onOpenList = () {
      if (mounted) context.push('/pro/hilos');
    }
    ..onOpenLibrary = () {
      if (mounted) {
        final v = '${DateTime.now().millisecondsSinceEpoch}';
        context.go(Uri(path: '/pro/biblioteca', queryParameters: {'seccion': 'plantillas', 'v': v}).toString());
      }
    }
    ..onUseTemplate = (id, name) {
      // Como «Usar como base» en la biblioteca.
      if (mounted) {
        context.push(
          Uri(path: '/pro/hilo', queryParameters: {'plantilla': id}).toString(),
          extra: 'Arma una rutina a partir de mi plantilla «$name».',
        );
      }
    };
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _c.addListener(_changed);
    if (widget.threadId != null) {
      // Desde una propuesta: abre el hilo de ajuste y, si se escribió algo, lo pide enseguida.
      final first = widget.request.trim();
      unawaited(_c.openThread(widget.threadId!).then((_) => first.isEmpty ? null : _c.send(first)));
    } else if (widget.request.trim().isNotEmpty) {
      unawaited(_c.send(widget.request.trim()));
    } else if (widget.newTemplate) {
      _c.startTemplate();
    }
  }

  /// Lo último que se siguió: cuántos elementos había y cuánto texto tenía el último.
  int _seenItems = 0;
  int _seenText = 0;

  /// El borrador: cuando llega, la lista va a su comienzo (título y por qué), no a su final.
  final _draftKey = GlobalKey();

  /// Conversando, el borrador muestra solo lo cambiado hasta que se pide verlo entero.
  bool _showAll = false;
  bool _draftShown = false;

  void _changed() {
    if (!mounted) return;
    setState(() {});
    // Lo nuevo entra por abajo y la lista lo sigue. Tocar, editar o deshacer una fila no mueve la
    // lista: quien edita no pierde su lugar.
    final items = _c.items;
    final last = items.lastOrNull;
    final text = last is AiItem ? last.text.length : 0;
    // Solo si llegó algo (quitar el "trabajando…" no cuenta).
    final grew = items.length > _seenItems || text > _seenText;
    _seenItems = items.length;
    _seenText = text;
    if (_c.changedCount == 0) _showAll = false;
    if (!grew) return;
    if (!_draftShown && _c.draft != null) {
      _draftShown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _draftKey.currentContext;
        if (ctx != null) Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
      });
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 280), curve: Curves.easeOut);
      }
    });
  }

  @override
  void dispose() {
    _c.removeListener(_changed);
    _c.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _dictate() async {
    final text = await dictate(context, ref.read(servicesProvider).dictation);
    if (text != null && text.trim().isNotEmpty) await _c.send(text.trim());
  }

  /// "Asignar" devuelve el día en que empieza; el hilo sigue con la tarjeta de asignado. Una plantilla
  /// se guarda aquí mismo y la biblioteca se vuelve a leer.
  Future<void> _toAssign() async {
    final t = _c.thread, d = _c.draft, v = _c.version;
    if (t == null || d == null || v == null) return;
    if (_c.template) {
      if (await _c.saveTemplate()) {
        ref.invalidate(proTemplatesProvider);
        unawaited(HapticFeedback.mediumImpact());
      }
      return;
    }
    final done = await context.push<AiMsg>('/pro/asignar', extra: AssignArgs(threadId: t.id, draft: d, version: v.number, adjust: t.adjust, draftId: t.draftId));
    if (done != null && mounted) _c.markAssigned(done);
  }

  String get _title {
    final t = _c.thread;
    if (t != null && t.adjust && t.clientName.isNotEmpty) {
      final first = t.clientName.split(' ').first;
      return t.kind == DraftKind.diet ? 'Ajuste de dieta para $first' : 'Ajuste para $first';
    }
    if (t != null && t.title.isNotEmpty) return t.title;
    final r = _c.request;
    if (r == null) return widget.newTemplate ? 'Plantilla nueva' : 'Nuevo pedido';
    if (r.template) return 'Plantilla de rutina';
    final first = r.clientName.split(' ').first;
    return r.kind == DraftKind.diet ? 'Dieta para $first' : 'Rutina para $first';
  }

  String get _subtitle {
    final demo = _c.thread?.demo == true ? 'Modo demostración · ' : '';
    return '$demo${_status()}';
  }

  String _status() {
    if (_c.template && _c.assigned) return 'Guardada en tu biblioteca';
    if (_c.assigned) return _c.thread?.adjust == true ? 'Aprobado' : _c.kind == DraftKind.diet ? 'Asignada' : 'Asignado';
    if (_c.waitingClient) return 'Esperando a ${_c.clientName.split(' ').first}';
    if (_c.editing != null) return 'Editando en el sitio';
    final d = _c.draft;
    if (d == null) return 'Con la IA · nada se envía sin tu visto bueno';
    if (!d.current.complete) return 'Armando el borrador…';
    // Cuenta versiones, no filas (eso lo dice la barra de cambios).
    if (d.current.number > 1) return 'Versión ${d.current.number} del borrador';
    return d.kind == DraftKind.diet ? 'Borrador listo · toca un alimento para cambiarlo' : 'Borrador listo · toca una fila para cambiarla';
  }

  Widget _item(ThreadItem i) => switch (i) {
    MineItem(:final text) => MyBubble(text),
    AiItem() => AiMessage(
      text: i.text,
      streaming: i.streaming,
      children: [
        if (i.facts != null && i.facts!.isNotEmpty) FactChips(i.facts!),
        if (i.warnings != null && i.warnings!.isNotEmpty) SafetyList(i.warnings!),
        if (i.question != null) QuestionCard(question: i.question!, answer: i.answer, onAnswer: (v) => i.onOption?.call(v)),
      ],
    ),
    DraftItem() => DraftCard(
      key: _draftKey,
      draft: _c.draft!,
      editing: _c.editing,
      alternatives: _c.alternatives,
      onTapRow: _c.ready || _c.editing != null ? _c.open : null,
      onEdit: _c.edit,
      showWhy: _c.draft!.current.number <= 1,
      onlyChanged: !_showAll,
      onShowAll: () => setState(() => _showAll = true),
      assigned: _c.assigned,
      adjust: _c.thread?.adjust == true,
      template: _c.template,
    ),
    SavedTemplateItem() => SavedTemplateCard(title: _c.draft?.current.title ?? ''),
    AssignedItem(:final start) => AssignedCard(
      clientName: _c.clientName,
      title: _c.draft?.current.title ?? '',
      start: start,
      adjust: _c.thread?.adjust == true,
    ),
    StatusItem(:final text) => WorkingStatus(text),
  };

  @override
  Widget build(BuildContext context) {
    final g = context.grays;
    final d = _c.draft;
    final items = _c.items;
    return Scaffold(
      backgroundColor: g.canvas,
      appBar: ProAppBar(title: _title, subtitle: _subtitle),
      body: Column(
        children: [
          Expanded(
            child: ListView.separated(
              key: const Key('thread'),
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 24),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 18),
              itemBuilder: (_, i) => _item(items[i]),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: g.card,
              border: Border(top: BorderSide(color: g.border.withValues(alpha: 0.7))),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_c.changedCount > 0 && _c.editing == null && !_c.assigned) ...[
                      ChangeBar(count: _c.changedCount, onUndo: _c.undo),
                      const SizedBox(height: 10),
                    ],
                    ThreadComposer(
                      hint: _c.assigned
                          ? 'Pide algo más…'
                          : d == null
                          ? 'Responde o pide algo…'
                          : (_c.changedCount > 0 ? 'Pide otro cambio…' : 'Pide un cambio…'),
                      enabled: !_c.busy && !_c.waitingClient,
                      onSend: _c.send,
                      onMic: _dictate,
                    ),
                    if (_c.activeRun != null) ...[
                      const SizedBox(height: 8),
                      Center(
                        child: TextButton(
                          key: const Key('cancel-run'),
                          onPressed: _c.cancelRun,
                          child: const Text('Detener', style: TextStyle(fontWeight: FontWeight.w800)),
                        ),
                      ),
                    ],
                    if (_c.ready && _c.editing == null) ...[
                      const SizedBox(height: 10),
                      BrandButton(
                        key: const Key('to-assign'),
                        label: _c.template
                            ? 'Guardar como plantilla'
                            : _c.thread?.adjust == true
                            ? 'Listo para aprobar'
                            : 'Listo para asignar',
                        // Con un cambio a la vista, lo primero es mirarlo (o deshacerlo).
                        secondary: _c.changedCount > 0,
                        onTap: _toAssign,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
