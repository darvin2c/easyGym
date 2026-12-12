import 'package:clock/clock.dart';
import 'package:easygym/app.dart';
import 'package:easygym/pro/ai_thread.dart';
import 'package:easygym/pro/api_ai.dart';
import 'package:easygym/pro/fake.dart';
import 'package:easygym/pro/library.dart';
import 'package:easygym/pro/models.dart';
import 'package:easygym/state/services.dart';
import 'package:easygym/ui/pro/thread_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_api.dart';
import 'support/harness.dart';
import 'support/phase4.dart';

/// Guarda lo que se pidió crear.
class _Rec extends FakeAiRepository {
  _Rec() : super(pace: Duration.zero);
  final created = <ParsedRequest>[];
  ParsedRequest? Function(String text)? parseAs;

  @override
  Future<ParsedRequest?> parse(String text) async => parseAs != null ? parseAs!(text) : await super.parse(text);

  @override
  Future<AiSnapshot> create(ParsedRequest request) {
    created.add(request);
    return super.create(request);
  }
}

/// Un espacio recién creado: sin plantillas de muestra, solo las que guarde la IA.
class _EmptyShelf extends FakeProRepository {
  @override
  Future<List<LibraryTemplate>> templates() async => List.of(shelf);
}

/// Plantilla con IA sin cliente (D12): el hilo la arma sin ficha y al aprobarla queda en Biblioteca →
/// Plantillas, sin asignarse a nadie.
void main() {
  setUpAll(initFormats);

  GoRouter router(WidgetTester tester) => ProviderScope.containerOf(tester.element(find.byType(EasyGymApp))).read(routerProvider);

  Future<_Rec> open(WidgetTester tester, {String? text, String path = '/pro/hilo', bool emptyShelf = false, Size? size, double? scale}) async {
    final rec = _Rec();
    await pumpApp(
      tester,
      proApi(),
      size: size,
      textScale: scale,
      withServices: (b) {
        final s = Services(
          api: b.api,
          secure: b.secure,
          local: b.local,
          push: b.push,
          pro: emptyShelf ? _EmptyShelf() : FakeProRepository(),
          ai: rec,
          dictation: b.dictation,
          insights: b.insights,
          catalog: b.catalog,
          billing: b.billing,
          coach: b.coach,
        );
        return s;
      },
    );
    if (text != null || path != '/pro/hilo') {
      router(tester).push(path, extra: text);
      await settle(tester);
    }
    return rec;
  }

  Future<void> done(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  const noClient = Key('answer-Sin cliente: guardar como plantilla');

  testWidgets('sin cliente en el pedido: «Sin cliente» la arma, se guarda como plantilla y aparece en Biblioteca', (tester) async {
    await withClock(Clock.fixed(DateTime(2026, 12, 10, 10, 24)), () async {
      final rec = await open(tester, text: 'Rutina de 3 días para principiantes');
      expect(find.byKey(const Key('answer-Elegir cliente')), findsOneWidget);
      expect(find.byKey(const Key('answer-Varios clientes')), findsOneWidget);
      await tapIn(tester, find.byKey(noClient));
      await settle(tester);
      // Sin cliente: se pide como plantilla de rutina, sin clientId.
      final req = rec.created.single;
      expect((req.template, req.kind, req.text), (true, DraftKind.routine, 'Rutina de 3 días para principiantes'));
      expect(find.text('Plantilla de rutina'), findsOneWidget);
      expect(find.text('Sin cliente · se guarda en tu biblioteca'), findsOneWidget);
      // Nadie «la ve»: no se dice que un cliente aún no lo ve.
      expect(find.textContaining('aún no'), findsNothing);
      expect(find.text('Guardar como plantilla'), findsOneWidget);
      expect(find.text('Listo para asignar'), findsNothing);

      // Se guarda aquí mismo, sin la pantalla de asignar.
      await tapIn(tester, find.byKey(const Key('to-assign')));
      await settle(tester);
      expect(find.byKey(const Key('template-saved')), findsOneWidget);
      expect(find.text('Guardada como plantilla'), findsOneWidget);
      expect(find.text('Guardada en tu biblioteca'), findsOneWidget);
      expect(find.byKey(const Key('to-assign')), findsNothing);
      expect(find.byKey(const Key('assigned')), findsNothing);

      await tapIn(tester, find.byKey(const Key('answer-Ver en Biblioteca')));
      await settle(tester);
      expect(router(tester).routerDelegate.currentConfiguration.uri.path, '/pro/biblioteca');
      // Abre en Plantillas, con la nueva primero.
      expect(find.text('Cuerpo completo 3 días'), findsOneWidget);
      expect(find.text('Full body 3 días'), findsOneWidget);
      await done(tester);
    });
  });

  testWidgets('«Usarla para un cliente» abre un hilo que parte de la plantilla guardada', (tester) async {
    await withClock(Clock.fixed(DateTime(2026, 12, 10, 10, 24)), () async {
      await open(tester, text: 'Rutina de 3 días para principiantes');
      await tapIn(tester, find.byKey(noClient));
      await settle(tester);
      await tapIn(tester, find.byKey(const Key('to-assign')));
      await settle(tester);
      await tapIn(tester, find.byKey(const Key('answer-Usarla para un cliente')));
      await settle(tester);
      final opened = tester.widgetList<ThreadScreen>(find.byType(ThreadScreen, skipOffstage: false)).last;
      expect(opened.templateId, startsWith('tpl-ia-'));
      // Pregunta para quién, partiendo de la plantilla.
      expect(find.byKey(const Key('answer-Elegir cliente')), findsOneWidget);
      await done(tester);
    });
  });

  testWidgets('«Plantilla de rutina…» se entiende sin cliente: no pregunta para quién', (tester) async {
    await withClock(Clock.fixed(DateTime(2026, 12, 10, 10, 24)), () async {
      final rec = await open(tester, text: 'Plantilla de rutina de 4 días para intermedios');
      expect(find.byKey(noClient), findsNothing);
      expect(find.byKey(const Key('answer-Elegir cliente')), findsNothing);
      expect(rec.created.single.template, isTrue);
      expect(find.text('Guardar como plantilla'), findsOneWidget);
      await done(tester);
    });
  });

  testWidgets('una dieta sin cliente no se arma: lo dice y ofrece una plantilla de rutina', (tester) async {
    await withClock(Clock.fixed(DateTime(2026, 12, 10, 10, 24)), () async {
      final rec = _Rec();
      await pumpApp(
        tester,
        proApi(),
        withServices: (b) => Services(
          api: b.api,
          secure: b.secure,
          local: b.local,
          push: b.push,
          pro: b.pro,
          ai: rec,
          dictation: b.dictation,
          insights: b.insights,
          catalog: b.catalog,
          billing: b.billing,
          coach: b.coach,
        ),
      );
      // Como la API: 0 clientes, pero se entendió que es una dieta.
      rec.parseAs = (t) => ParsedRequest(clientId: '', clientName: '', kind: DraftKind.diet, text: t);
      router(tester).push('/pro/hilo', extra: 'Dieta de 1800 kcal');
      await settle(tester);
      await tapIn(tester, find.byKey(noClient));
      await settle(tester);
      expect(find.textContaining('Una dieta necesita a alguien'), findsOneWidget);
      expect(rec.created, isEmpty);
      await tapIn(tester, find.byKey(const Key('answer-Una plantilla de rutina')));
      await settle(tester);
      expect((rec.created.single.template, rec.created.single.kind), (true, DraftKind.routine));
      await done(tester);
    });
  });

  testWidgets('vacío de Plantillas: «Crear una con la IA» abre el hilo y lo que se escribe arma la plantilla', (tester) async {
    await withClock(Clock.fixed(DateTime(2026, 12, 10, 10, 24)), () async {
      final rec = await open(tester, emptyShelf: true);
      router(tester).go('/pro/biblioteca?seccion=plantillas');
      await settle(tester);
      expect(find.textContaining('Aún no tienes plantillas'), findsOneWidget);
      await tapIn(tester, find.byKey(const Key('template-new')));
      await settle(tester);
      expect(find.text('Plantilla nueva'), findsOneWidget);
      expect(find.textContaining('Te armo una plantilla de rutina, sin cliente'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('composer')), '3 días, principiantes, en gym');
      await tester.pump();
      await tapIn(tester, find.byKey(const Key('composer-action')));
      await settle(tester);
      expect(rec.created.single.template, isTrue);
      await tapIn(tester, find.byKey(const Key('to-assign')));
      await settle(tester);
      await tapIn(tester, find.byKey(const Key('answer-Ver en Biblioteca')));
      await settle(tester);
      // Ya no está vacío: se volvió a leer.
      expect(find.textContaining('Aún no tienes plantillas'), findsNothing);
      expect(find.text('Cuerpo completo 3 días'), findsOneWidget);
      await done(tester);
    });
  });

  for (final (name, size, scale) in [
    ('360 dp, letra al 130 %', const Size(360, 740), 1.3),
    ('412 dp', const Size(412, 915), 1.0),
  ]) {
    testWidgets('las tres opciones y la tarjeta de guardada sin desbordes y tocables para TalkBack ($name)', (tester) async {
      await withClock(Clock.fixed(DateTime(2026, 12, 10, 10, 24)), () async {
        final sem = tester.ensureSemantics();
        await open(tester, text: 'Rutina de 3 días para principiantes', size: size, scale: scale);
        expectButtonsActionable(tester, 'pregunta');
        await tapIn(tester, find.byKey(noClient));
        await settle(tester);
        await tapIn(tester, find.byKey(const Key('to-assign')));
        await settle(tester);
        expectButtonsActionable(tester, 'guardada');
        sem.dispose();
        await done(tester);
      });
    });
  }

  group('Con la API', () {
    test('sin clientes y con template: una plantilla; sin template: no se entendió para quién, con lo que pidió', () async {
      var template = true;
      final api = FakeApi()
        ..on('POST', '/api/ai/requests/parse', (r) => {
          'clients': <Object>[],
          'template': template,
          'kind': 'diet',
          'kindConfidence': 0.9,
          'facts': <Object>[],
          'willUse': <Object>[],
        });
      final repo = ApiAiRepository(fakeServices(api).api);
      final t = (await repo.parse('Plantilla de dieta'))!;
      expect((t.template, t.noClient, t.kind), (true, false, DraftKind.diet));
      template = false;
      final n = (await repo.parse('Dieta de 1800'))!;
      expect((n.template, n.noClient, n.kind, n.kindKnown), (false, true, DraftKind.diet, true));
    });

    test('crear una plantilla manda clientId null; el hilo sin cliente es plantilla y lo guardado trae su id', () async {
      final thread = {
        'id': 't1',
        'kind': 'routine',
        'title': 'Plantilla de rutina',
        'status': 'open',
        'client': null,
        'draft': null,
        'lastActivityAt': '2026-12-10T10:00:00Z',
      };
      final api = FakeApi()
        ..on('POST', '/api/ai/threads', (r) => thread)
        ..on('GET', '/api/ai/threads/t1', (_) => {...thread, 'messages': <Object>[], 'version': null});
      final repo = ApiAiRepository(fakeServices(api).api);
      final snap = await repo.create(const ParsedRequest(clientId: '', clientName: '', kind: DraftKind.routine, text: 'x', template: true));
      final sent = api.requests.firstWhere((r) => r.method == 'POST').json;
      expect(sent.containsKey('clientId'), isTrue);
      expect((sent['kind'], sent['clientId']), ('routine', null));
      expect(snap.thread.template, isTrue);
      final msg = AiMsg.fromJson({
        'id': 'm1',
        'author': {'kind': 'system'},
        'body': 'Guardado como plantilla.',
        'parts': [
          {
            'type': 'assigned',
            'plan': {'kind': 'routine', 'id': 'r9', 'version': 1, 'name': 'Cuerpo completo 3 días'},
            'startDate': '2026-12-10',
          },
        ],
      });
      expect(msg.part<AssignedPart>()?.planId, 'r9');
      // Un hilo con cliente o un ajuste no son plantilla.
      expect(AiThreadInfo.fromJson({...thread, 'client': {'id': 'u1', 'name': 'Ana'}}).template, isFalse);
    });
  });
}
