import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';

import '../core/api/api_client.dart';
import '../models/json.dart';
import 'ai_thread.dart';
import 'models.dart';
import 'repository.dart';

/// La IA contra la API (`/api/ai/*`, docs/API-IA.md §4).
class ApiAiRepository implements AiRepository {
  ApiAiRepository(this.api, {this.maxBackoff = const Duration(seconds: 15)});
  final ApiClient api;
  final Duration maxBackoff;

  @override
  Future<ParsedRequest?> parse(String text) async {
    final j = asJson(await api.post('/api/ai/requests/parse', body: {'text': text}));
    final clients = [
      for (final c in listOfJson(j['clients']))
        ClientPick(id: str(c['id']) ?? '', name: str(c['name']) ?? '', confidence: (c['confidence'] as num?)?.toDouble() ?? 0),
    ];
    final kind = str(j['kind']);
    final facts = listOfJson(j['facts']);
    // Sin cliente: una plantilla («Plantilla de rutina de 3 días», D12), o no se entendió para quién y
    // se pregunta (con lo que pidió, para no volver a adivinarlo).
    if (clients.isEmpty) {
      return ParsedRequest(
        clientId: '',
        clientName: '',
        template: j['template'] == true,
        kind: kind != null && kind.contains('diet') ? DraftKind.diet : DraftKind.routine,
        kindKnown: kind != null && kind.isNotEmpty,
        text: text,
        facts: facts,
      );
    }
    String? labelOf(String field) {
      for (final f in facts) {
        if (str(f['field']) == field) return str(f['label']);
      }
      return null;
    }

    // Varios con el mismo parecido: que elija. Uno claramente mejor: ese.
    final best = clients.first;
    final tied = clients.where((c) => c.confidence >= best.confidence - 0.001).toList();
    return ParsedRequest(
      clientId: best.id,
      clientName: best.name,
      // adjust_diet es un ajuste de la dieta (antes se leía como una dieta nueva).
      kind: kind != null && kind.contains('diet') ? DraftKind.diet : DraftKind.routine,
      adjust: kind?.startsWith('adjust_') == true,
      kindKnown: kind != null && kind.isNotEmpty,
      text: text,
      days: labelOf('daysPerWeek'),
      context: [
        for (final f in facts)
          if (str(f['field']) != 'daysPerWeek') ?str(f['label']),
      ].join(' · '),
      candidates: tied.length > 1 ? tied : const [],
      allNamed: tied.length > 1 && best.confidence >= 0.999,
      facts: facts,
    );
  }

  @override
  Future<AiSnapshot> create(ParsedRequest request) async {
    try {
      final res = await api.dio.post<dynamic>(
        '/api/ai/threads',
        data: {
          'kind': request.apiKind,
          if (request.templateId != null) 'fromTemplateId': request.templateId,
          'clientId': request.template ? null : request.clientId,
          'request': request.text,
          if (request.facts.isNotEmpty) 'facts': request.facts,
        },
      );
      final thread = AiThreadInfo.fromJson(asJson(res.data));
      // Lo que ya hizo la IA (la pregunta o la generación) se lee aparte: llega rápido.
      final snap = await load(thread.id);
      return AiSnapshot(thread: snap.thread, messages: snap.messages, version: snap.version, runId: res.headers.value('x-run-id'));
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  @override
  Future<List<AiThreadInfo>> createBatch(DraftKind kind, List<String> clientIds, String request) async => [
    for (final j in listOfJson(
      await api.post(
        '/api/ai/threads/batch',
        body: {'kind': kind == DraftKind.diet ? 'diet' : 'routine', 'clientIds': clientIds, if (request.trim().isNotEmpty) 'request': request},
      ),
    ))
      AiThreadInfo.fromJson(j),
  ];

  @override
  Future<AiSnapshot> load(String threadId) async {
    final j = asJson(await api.get('/api/ai/threads/$threadId'));
    return AiSnapshot(
      thread: AiThreadInfo.fromJson(j),
      messages: [for (final m in listOfJson(j['messages'])) AiMsg.fromJson(m)],
      version: j['version'] is Map ? versionFromJson(asJson(j['version'])) : null,
    );
  }

  @override
  Stream<AiThreadEvent> watch(String threadId) =>
      aiEventStream(api, '/api/ai/threads/$threadId/stream', maxBackoff: maxBackoff);

  @override
  Future<({AiMsg message, String? runId})> send(String threadId, String body, {String? field, Object? value}) async {
    final j = asJson(
      await api.post(
        '/api/ai/threads/$threadId/messages',
        body: {
          'body': body,
          if (field != null) 'answer': {'field': field, 'value': value},
        },
      ),
    );
    return (message: AiMsg.fromJson(asJson(j['message'])), runId: str(j['runId']));
  }

  @override
  Future<void> cancel(String threadId, String runId) => api.post('/api/ai/threads/$threadId/runs/$runId/cancel');

  @override
  Future<void> askClient(String clientId, String field) => api.post(
    '/api/clients/$clientId/profile/ask',
    body: {
      'fields': [field],
    },
  );

  @override
  Future<List<Alternative>> alternatives(String draftId, String rowId) async {
    final list = await api.get('/api/ai/drafts/$draftId/rows/$rowId/alternatives', query: {'limit': 6});
    return [
      for (final a in listOfJson(list))
        Alternative(
          id: str(a['exerciseId']) ?? str(a['foodId']) ?? '',
          name: str(a['name']) ?? '',
          detail: equipmentLabel(str(a['detail'])),
          warning: listOfJson(a['warnings']).map((w) => str(w['message'])).whereType<String>().firstOrNull,
        ),
    ];
  }

  Future<DraftVersion> _versioned(String method, String path, int version, {Object? body}) async {
    try {
      final res = await api.dio.request<dynamic>(
        path,
        data: body ?? {},
        options: Options(method: method, headers: {'If-Match': '$version'}),
      );
      return versionFromJson(asJson(res.data));
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  @override
  Future<DraftVersion> editRow(String draftId, int version, String rowId, DraftEdit edit) => _versioned(
    'PATCH',
    '/api/ai/drafts/$draftId/rows/$rowId',
    version,
    body: edit.diet
        ? {
            'foodId': ?edit.refId,
            if (edit.portionCount != null) 'portion': {'label': edit.portionLabel ?? '', 'count': edit.portionCount},
          }
        : {
      'exerciseId': ?edit.refId,
      'sets': ?edit.sets,
      'repsMin': ?edit.repsMin,
      'repsMax': ?edit.repsMax,
      'durationS': ?edit.durationS,
      'restS': ?edit.restS,
    },
  );

  @override
  Future<DraftVersion> undo(String draftId, int version) => _versioned('POST', '/api/ai/drafts/$draftId/undo', version);

  @override
  Future<void> acceptWarning(String draftId, SafetyNote warning, {required String reason}) async {
    await api.post(
      '/api/ai/drafts/$draftId/overrides',
      body: {'code': warning.code, 'rowId': ?warning.rowId, 'reason': reason},
    );
  }

  @override
  Future<String> note(String threadId) async =>
      str(asJson(await api.post('/api/ai/threads/$threadId/client-note'))['text']) ?? '';

  @override
  Future<AiMsg> approve(String threadId, {required int version, required DateTime start, required String note, required String key}) async {
    final j = asJson(
      await api.post(
        '/api/ai/threads/$threadId/approve',
        body: {
          'version': version,
          'startDate': dayKey(start),
          'clientNote': note,
          'notifyClient': true,
          'idempotencyKey': key,
        },
      ),
    );
    return AiMsg.fromJson(asJson(j['message']));
  }

  // Las respuestas sugeridas llegan con la fase 3 de la API: mientras, la de muestra.
  @override
  Future<ReplySuggestion?> suggestion(String clientId) async {
    final raw = await api.get('/api/threads/$clientId/suggestion');
    if (raw is! Map) return null;
    final j = asJson(raw);
    final body = str(j['body']);
    if (body == null || body.isEmpty) return null;
    return ReplySuggestion(
      id: str(j['id']) ?? '',
      body: body,
      risk: str(j['risk']) ?? 'none',
      facts: [for (final f in (asJson(j['basedOn'])['facts'] as List? ?? const [])) '$f'],
    );
  }
}

/// Los eventos de un hilo de la IA (§4.6) desde [path], en vivo. Reconecta solo con
/// `Last-Event-ID`; un 401, 403 o 404 lo cierra con [AiClosed]. Se deja de escuchar cancelando.
Stream<AiThreadEvent> aiEventStream(ApiClient api, String path, {Duration maxBackoff = const Duration(seconds: 15)}) {
  late final StreamController<AiThreadEvent> out;
  CancelToken? cancel;
  StreamSubscription<SseEvent>? sub;
  Timer? retry;
  String? lastId;
  Duration? serverRetry;
  var failures = 0;
  var stopped = false;
  late final Future<void> Function() connectNow;

  void again() {
    if (stopped) return;
    failures++;
    final backoff = Duration(seconds: 1 << min(failures - 1, 4));
    var wait = serverRetry != null && serverRetry! > backoff ? serverRetry! : backoff;
    if (wait > maxBackoff) wait = maxBackoff;
    retry?.cancel();
    retry = Timer(wait, () => unawaited(connectNow()));
  }

  connectNow = () async {
    if (stopped) return;
    cancel = CancelToken();
    try {
      final stream = await api.openSse(path, lastEventId: lastId, cancel: cancel);
      if (stopped) return;
      sub = stream.listen(
        (e) {
          if (stopped) return;
          if (e.retry != null) serverRetry = e.retry;
          if (e.id != null) lastId = e.id;
          if (e.event == 'ready') failures = 0;
          Object? data;
          try {
            data = jsonDecode(e.data);
          } catch (_) {
            return;
          }
          if (data is! Map) return;
          final ev = aiEventFrom(e.event, asJson(data));
          if (ev == null) return;
          out.add(ev);
          if (ev is AiClosed) {
            stopped = true;
            cancel?.cancel();
          }
        },
        onError: (_) => again(),
        onDone: again,
        cancelOnError: true,
      );
    } catch (e) {
      if (e is ApiException && (e.status == 401 || e.status == 403 || e.status == 404)) {
        out.add(AiClosed(e.message));
        stopped = true;
        return;
      }
      again();
    }
  };

  out = StreamController<AiThreadEvent>(
    onListen: connectNow,
    onCancel: () {
      stopped = true;
      retry?.cancel();
      final s = sub;
      sub = null;
      s
        ?..onData((_) {})
        ..onError((_) {})
        ..onDone(() {});
      cancel?.cancel();
    },
  );
  return out.stream;
}
