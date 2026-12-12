// La app del profesional sobre la API simulada con respuestas reales (test/fixtures/api/pro, de la
// semilla demo) y los repositorios de producción: lo que pro_test prueba con los falsos, aquí con
// lo que de verdad manda y recibe la API.
import 'package:clock/clock.dart';
import 'package:easygym/app.dart';
import 'package:easygym/ui/hilo/hilo.dart';
import 'package:easygym/ui/pro/thread_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_api.dart';
import 'support/harness.dart';
import 'support/pro_api.dart';

void main() {
  setUpAll(initFormats);

  // El día en que se grabaron las respuestas.
  final today = DateTime(2026, 12, 12, 9, 30);

  GoRouter router(WidgetTester tester) => ProviderScope.containerOf(tester.element(find.byType(EasyGymApp))).read(routerProvider);
  String path(WidgetTester tester) => router(tester).state.uri.toString();

  Future<void> open(WidgetTester tester, Finder f) async {
    await tapIn(tester, f);
    await settle(tester, 30);
  }

  group('Inicio', () {
    testWidgets('el saludo, las ideas, el mazo de propuestas y quién necesita atención', (tester) async {
      await withClock(Clock.fixed(today), () async {
        final api = realProApi();
        await pumpApp(tester, api, withServices: withRealPro);
        await settle(tester, 30);
        expect(find.text('¿Qué armamos hoy,\nKarla?'), findsOneWidget);
        // Las ideas: los check-ins que esperan revisión.
        expect(find.text('Lucía envió su check-in'), findsOneWidget);
        expect(find.text('Sofía envió su check-in'), findsOneWidget);
        // El mazo: 6 propuestas, arriba la de Lucía con el antes y el después.
        expect(find.text('1 DE 6'), findsOneWidget);
        expect(find.text('Lleva 3 semanas con 12.5 kg × 10 en press inclinado con mancuernas.'), findsOneWidget);
        expect(find.textContaining('Press de banca plano con mancuernas'), findsOneWidget);
        // Atención: 8 avisos de 4 personas, uno por persona.
        await reveal(tester, find.text('NECESITAN ATENCIÓN · 4'));
        expect(find.text('NECESITAN ATENCIÓN · 4'), findsOneWidget);
        expect(find.text('No registra comidas hace 3 días · y 1 cosa más'), findsOneWidget);
        expect(find.text('Su membresía vence el 15 dic · y 1 cosa más'), findsOneWidget);
        expect(api.calls('GET', '/api/ai/inbox'), hasLength(1));
      });
    });

    testWidgets('su ficha: el resumen y los check-ins de Lucía', (tester) async {
      await withClock(Clock.fixed(today), () async {
        final api = realProApi();
        await pumpApp(tester, api, withServices: withRealPro);
        await settle(tester, 30);
        router(tester).push('/pro/cliente/$luciaId?nombre=Lucía Fernández');
        await settle(tester, 30);
        await reveal(tester, find.byKey(const Key('progress-summary')));
        expect(find.byKey(const Key('progress-summary')), findsOneWidget);
        expect(api.calls('GET', '/api/clients/$luciaId/progress/summary').single.query, {'weeks': '4'});
        expect(api.calls('GET', '/api/checkins').single.query, {'clientId': luciaId});
      });
    });

    testWidgets('aprobar del mazo: la API recibe una sola aprobación y el mazo sigue con la siguiente', (tester) async {
      await withClock(Clock.fixed(today), () async {
        final api = realProApi();
        await pumpApp(tester, api, withServices: withRealPro);
        await settle(tester, 30);
        await open(tester, find.byKey(const Key('deck-approve')));
        final approve = api.calls('POST', '/api/ai/proposals/$luciaProposal/approve').single;
        expect((approve.json['idempotencyKey'] as String?)?.isNotEmpty, isTrue, reason: 'reintentar no aprueba dos veces');
        expect(approve.json.containsKey('clientNote'), isFalse, reason: 'sin nota no manda nota');
        expect(find.text('Aprobado: Lucía ya lo ve.'), findsOneWidget);
        // Lo que devuelve la API después: 5 por aprobar y arriba otra.
        expect(find.text('1 DE 5'), findsOneWidget);
        expect(find.text('Lleva 3 semanas con 12.5 kg × 10 en press inclinado con mancuernas.'), findsNothing);
        await tester.pump(const Duration(seconds: 6));
      });
    });

    testWidgets('abrir la propuesta: por qué y en qué se basa; aprobar con una nota para Lucía', (tester) async {
      await withClock(Clock.fixed(today), () async {
        final api = realProApi();
        await pumpApp(tester, api, withServices: withRealPro);
        await settle(tester, 30);
        await open(tester, find.byKey(const Key('deck-open')));
        expect(path(tester), startsWith('/pro/propuesta/$luciaProposal'));
        expect(find.byKey(const Key('evidence')), findsOneWidget);
        await reveal(tester, find.byKey(const Key('proposal-note')));
        await tester.enterText(find.byKey(const Key('proposal-note')), 'Prueba el plano con buena técnica.');
        await open(tester, find.byKey(const Key('proposal-approve')));
        final approve = api.calls('POST', '/api/ai/proposals/$luciaProposal/approve').single;
        expect(approve.json['clientNote'], 'Prueba el plano con buena técnica.');
        await reveal(tester, find.byKey(const Key('proposal-approved')));
        expect(find.byKey(const Key('proposal-approved')), findsOneWidget);
        await tester.pump(const Duration(seconds: 6));
      });
    });
  });

  testWidgets('Clientes: los cuatro de Karla con el estado que da la API', (tester) async {
    await withClock(Clock.fixed(today), () async {
      final api = realProApi();
      await pumpApp(tester, api, withServices: withRealPro);
      await settle(tester, 30);
      await open(tester, find.text('Clientes'));
      for (final name in ['Ana Paredes', 'Lucía Fernández', 'Milagros Chávez', 'Sofía Rojas']) {
        await reveal(tester, find.text(name));
        expect(find.text(name), findsWidgets, reason: name);
      }
      // El porqué de cada estado lo escribe la API (#58): Ana necesita atención, Sofía tiene una propuesta.
      await reveal(tester, find.text('No registra comidas hace 3 días'));
      expect(find.text('No registra comidas hace 3 días'), findsOneWidget);
      await reveal(tester, find.text('Cambiar sentadilla con barra por sentadilla con mancuernas'));
      expect(find.text('Cambiar sentadilla con barra por sentadilla con mancuernas'), findsOneWidget);
      expect(api.calls('GET', '/api/clients'), isNotEmpty);
    });
  });

  testWidgets('Biblioteca: los ejercicios del catálogo y los alimentos de a 30, con lo que se busca', (tester) async {
    await withClock(Clock.fixed(today), () async {
      final api = realProApi();
      await pumpApp(tester, api, withServices: withRealPro);
      await settle(tester, 30);
      await open(tester, find.text('Biblioteca'));
      // La respuesta (174 KB, la real) dio la decodifica en otro isolate: necesita tiempo real.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
      await settle(tester, 10);
      expect(api.calls('GET', '/api/exercises').single.query, {'limit': '300'});
      expect(find.text('Abdominal con balón medicinal'), findsOneWidget, reason: 'el primero del catálogo');
      await tester.enterText(find.byKey(const Key('library-search')), 'press inclinado');
      await settle(tester, 6);
      expect(find.text('Press inclinado con mancuernas'), findsOneWidget);
      expect(find.text('Press inclinado en máquina Smith'), findsOneWidget);
      expect(find.text('Abdominal con balón medicinal'), findsNothing);

      // Alimentos: los pide a la API de a 30, con lo que se escribe.
      await tester.enterText(find.byKey(const Key('library-search')), '');
      await open(tester, find.text('Alimentos'));
      await tester.enterText(find.byKey(const Key('library-search')), 'arroz');
      await tester.pump(const Duration(milliseconds: 400));
      await settle(tester, 10);
      expect(api.calls('GET', '/api/foods').last.query, {'q': 'arroz', 'limit': '30'});
    });
  });

  testWidgets('Crear con IA: el pedido se entiende en la API y el hilo se crea con su cliente y lo que dijo', (tester) async {
    await withClock(Clock.fixed(today), () async {
      final api = realProApi();
      await pumpApp(tester, api, withServices: withRealPro);
      await settle(tester, 30);
      const request = 'Rutina para Sofía, 3 días, empieza de cero. Trabaja de pie todo el día y prefiere máquinas.';
      await tester.enterText(find.byKey(const Key('pro-request')), request);
      await tester.pump();
      await open(tester, find.byKey(const Key('pro-request-action')));
      expect(find.byType(ThreadScreen), findsOneWidget);
      expect(api.calls('POST', '/api/ai/requests/parse').single.json, {'text': request});
      final create = api.calls('POST', '/api/ai/threads').single.json;
      expect(create['kind'], 'routine');
      expect(create['clientId'], sofiaId);
      expect(create['request'], request);
      // Lo que la API entendió viaja con el pedido (se guarda en su ficha).
      expect([for (final f in create['facts'] as List) (f as Map)['field']], containsAll(['daysPerWeek', 'equipment']));
      expect(find.text('Rutina para Sofía'), findsWidgets);
      await tester.pump(const Duration(seconds: 6));
    });
  });
  group('Mensajes', () {
    // Lucía le escribió a Karla por la rodilla (grabado: lo mandó Lucía y la IA sugirió la respuesta).
    const pain = 'Karla, me duele un poco la rodilla al correr. ¿Corro igual el sábado?';

    Future<String> openLucia(WidgetTester tester, FakeApi api) async {
      await pumpApp(tester, api, withServices: withRealPro);
      await settle(tester, 30);
      await open(tester, find.text('Mensajes'));
      await open(tester, find.byKey(const Key('conversation-$luciaId')));
      return (proFixture('suggestion-lucia')! as Map)['body'] as String;
    }

    testWidgets('la conversación de Lucía y la respuesta que sugiere la IA; enviarla dice de qué sugerencia salió', (tester) async {
      await withClock(Clock.fixed(today), () async {
        final api = realProApi();
        final suggested = await openLucia(tester, api);
        await reveal(tester, find.text(pain));
        expect(find.text(pain), findsOneWidget);
        expect(find.text('Sí, baja 5 kg y cuida la técnica. La próxima semana subimos.'), findsOneWidget);
        expect(api.calls('GET', '/api/threads/$luciaId/messages').single.query, {'limit': '50'});
        // Habla de dolor: la API lo marca y la app lo dice.
        await reveal(tester, find.byKey(const Key('suggestion')));
        expect(find.text(suggested), findsOneWidget);
        expect(find.textContaining('habla de dolor'), findsOneWidget);
        expect(api.calls('POST', '/api/threads/$luciaId/messages'), isEmpty, reason: 'no se envía sola');

        await open(tester, find.byKey(const Key('pro-chat-send')));
        final sent = api.calls('POST', '/api/threads/$luciaId/messages').single.json;
        expect(sent, {'body': suggested, 'suggestionId': 'f56c665b-5e52-4334-aa5c-2dea76e3236f', 'suggestionEdited': false});
        expect(find.descendant(of: find.byType(MyBubble), matching: find.text(suggested)), findsOneWidget);
        expect(find.byKey(const Key('suggestion')), findsNothing);
      });
    });

    testWidgets('editar la sugerencia antes de mandarla: la API sabe que se cambió', (tester) async {
      await withClock(Clock.fixed(today), () async {
        final api = realProApi();
        await openLucia(tester, api);
        await open(tester, find.byKey(const Key('suggestion-edit')));
        const mine = 'Mejor no corras el sábado. El lunes ajustamos tu rutina para cuidar la rodilla.';
        await tester.enterText(find.byKey(const Key('pro-chat-input')), mine);
        await open(tester, find.byKey(const Key('pro-chat-send')));
        final sent = api.calls('POST', '/api/threads/$luciaId/messages').single.json;
        expect(sent['body'], mine);
        expect(sent['suggestionId'], 'f56c665b-5e52-4334-aa5c-2dea76e3236f');
        expect(sent['suggestionEdited'], isTrue);
      });
    });
  });

  group('Editar el borrador', () {
    const bench = 'Press de banca plano con mancuernas', flyes = 'Aperturas planas con mancuernas';

    Future<FakeApi> openDraft(WidgetTester tester, {bool stale = false}) async {
      final api = realProApi(staleDraft: stale);
      await pumpApp(tester, api, withServices: withRealPro);
      await settle(tester, 30);
      router(tester).push('/pro/hilo?id=$hiloId');
      await settle(tester, 30);
      return api;
    }

    Future<void> swapAndAddSet(WidgetTester tester, FakeApi api) async {
      await open(tester, find.byKey(const Key('row-$hiloRow')));
      expect(api.calls('GET', '/api/ai/drafts/$hiloDraft/rows/$hiloRow/alternatives').single.query, {'limit': '6'});
      await reveal(tester, find.byKey(const Key('swap-$flyes')));
      expect(find.byKey(const Key('swap-Press inclinado con mancuernas')), findsOneWidget);
      await tapIn(tester, find.byKey(const Key('swap-$flyes')));
      await tester.pump();
      await tapIn(tester, find.bySemanticsLabel('Más Series'));
      await tester.pump();
      await open(tester, find.byKey(const Key('editor-close')));
    }

    testWidgets('cambiar el ejercicio y las series va en una sola edición con su versión; deshacer vuelve', (tester) async {
      await withClock(Clock.fixed(today), () async {
        final api = await openDraft(tester);
        expect(find.text('Rutina para Sofía'), findsWidgets);
        await reveal(tester, find.text(bench));
        expect(find.text(bench), findsOneWidget);

        await swapAndAddSet(tester, api);
        final patch = api.calls('PATCH', '/api/ai/drafts/$hiloDraft/rows/$hiloRow').single;
        expect(patch.headers['If-Match'], '7', reason: 'sobre la versión que ve');
        final alt = (proFixture('hilo-alternatives')! as List).first as Map;
        expect(patch.json, {'exerciseId': alt['exerciseId'], 'sets': 4}, reason: 'solo lo que cambió');
        await reveal(tester, find.byKey(const Key('changed-$hiloRow')));
        expect(find.byKey(const Key('changed-$hiloRow')), findsOneWidget);
        expect(find.text(flyes), findsWidgets);
        expect(find.text('1 fila cambiada'), findsOneWidget);

        await open(tester, find.byKey(const Key('undo')));
        expect(api.calls('POST', '/api/ai/drafts/$hiloDraft/undo').single.headers['If-Match'], '8');
        expect(find.byKey(const Key('change-bar')), findsNothing);
        await reveal(tester, find.text(bench));
        expect(find.text(bench), findsOneWidget);
      });
    });

    testWidgets('si el borrador cambió en otro lado, lo dice y trae la versión nueva', (tester) async {
      await withClock(Clock.fixed(today), () async {
        final api = await openDraft(tester, stale: true);
        await reveal(tester, find.text(bench));
        final reads = api.calls('GET', '/api/ai/threads/$hiloId').length;
        await swapAndAddSet(tester, api);
        expect(find.text('El borrador cambió: te muestro la versión nueva.'), findsOneWidget);
        expect(api.calls('GET', '/api/ai/threads/$hiloId').length, greaterThan(reads), reason: 'vuelve a leer el hilo');
        expect(find.byKey(const Key('change-bar')), findsNothing);
        await tester.pump(const Duration(seconds: 6));
      });
    });
  });

  group('Recién llegado, sin clientes (respuestas de un entrenador recién unido a su gym)', () {
    FakeApi fresh() => realProApi()
      ..on('GET', '/api/ai/inbox', (_) => proFixture('inbox-nuevo'))
      ..on('GET', '/api/clients', (_) => proFixture('clients-nuevo'))
      ..on('GET', '/api/threads', (_) => proFixture('threads-nuevo'))
      ..on('GET', '/api/ai/threads', (_) => const []);

    testWidgets('Inicio no dice «Todo al día»: dice que aún no hay clientes e invita al primero', (tester) async {
      await withClock(Clock.fixed(today), () async {
        await pumpApp(tester, fresh(), withServices: withRealPro);
        await settle(tester, 30);
        expect(find.text('Todo al día'), findsNothing);
        expect(find.byKey(const Key('all-caught-up')), findsNothing);
        expect(find.text('Aún no tienes clientes'), findsOneWidget);
        expect(find.byKey(const Key('pro-day-summary')), findsNothing);
        await open(tester, find.byKey(const Key('no-clients-invite')));
        expect(find.byKey(const Key('invite-sheet')), findsOneWidget);
      });
    });

    testWidgets('Clientes y Mensajes vacíos lo dicen, sin «0 activos» ni una tarjeta en blanco', (tester) async {
      await withClock(Clock.fixed(today), () async {
        await pumpApp(tester, fresh(), withServices: withRealPro);
        await settle(tester, 30);
        await open(tester, find.text('Clientes'));
        expect(find.byKey(const Key('clients-empty')), findsOneWidget);
        expect(find.text('0 activos'), findsNothing);
        await open(tester, find.text('Mensajes'));
        expect(find.byKey(const Key('messages-empty')), findsOneWidget);
        expect(find.text('Sin conversaciones'), findsOneWidget);
      });
    });
  });
}
