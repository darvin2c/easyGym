import 'package:easygym/app.dart';
import 'package:easygym/catalog/fake.dart';
import 'package:easygym/catalog/models.dart';
import 'package:easygym/models/json.dart' show dayKey;
import 'package:easygym/models/notification.dart';
import 'package:easygym/models/training.dart';
import 'package:easygym/state/notifications.dart' show OpenRequest;
import 'package:easygym/pro/ai_thread.dart';
import 'package:easygym/pro/insights.dart';
import 'package:easygym/state/mode.dart';
import 'package:easygym/state/services.dart';
import 'package:easygym/ui/catalog/catalog_screen.dart';
import 'package:easygym/ui/direct/coach_screen.dart';
import 'package:easygym/ui/fx/kit.dart';
import 'package:easygym/ui/pro/thread_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_api.dart';
import 'support/harness.dart';
import 'support/phase4.dart';

GoRouter _router(WidgetTester tester) => ProviderScope.containerOf(tester.element(find.byType(EasyGymApp))).read(routerProvider);

String _path(WidgetTester tester) => _router(tester).routerDelegate.currentConfiguration.uri.path;

Future<void> _tap(WidgetTester tester, Finder f) async {
  await reveal(tester, f);
  await tester.ensureVisible(f);
  await settle(tester, 4);
  // Que no quede bajo la barra flotante de abajo (el alto real: 860, o 740 en el barrido).
  final h = tester.view.physicalSize.height / tester.view.devicePixelRatio;
  final screen = tester.binding.renderViews.first.size.height.isFinite ? tester.binding.renderViews.first.size.height : h;
  final bottom = tester.getRect(f).bottom;
  final list = find.ancestor(of: f, matching: find.byType(Scrollable));
  if (bottom > screen - 150 && list.evaluate().isNotEmpty) {
    await tester.drag(list.first, Offset(0, -(bottom - (screen - 260))));
    await settle(tester, 6);
  }
  await tester.tap(f);
  await settle(tester);
}

/// Deja que se vaya el aviso de abajo (su temporizador).
Future<void> _toastsGone(WidgetTester tester) => tester.pump(const Duration(seconds: 5));

Future<void> _say(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const Key('composer')), text);
  await tester.pump();
  await _tap(tester, find.byKey(const Key('composer-action')));
}

void main() {
  setUpAll(initFormats);

  group('Contrato de la fase 4', () {
    test('perfil y fila del catálogo: cifras, sin precio, "Surco y online"', () {
      final p = ProProfile.fromJson({...demoPros.first, 'reviews': demoReviews});
      expect(p.card.displayName, 'Karla Mendoza');
      expect(ratingText(p.card.stats.rating!), '4,9');
      expect(modalityText(p.card.modality, p.card.districts), 'Surco y online');
      expect(responseText(p.card.stats.responseMedianMinutes), '1 h');
      expect(p.reviews, hasLength(3));
      expect(p.toJson().keys, isNot(contains('price')));
    });

    test('el distrito llega por su clave (como lo guarda la API) y se lee por su nombre', () {
      final p = ProProfile.fromJson({...demoPros.first, 'districts': ['santiago_de_surco', 'jesus_maria', 'Miraflores']});
      expect(p.card.districts, ['Surco', 'Jesús María', 'Miraflores']);
      expect(modalityText(p.card.modality, p.card.districts), 'Surco y online');
    });

    test('solicitud: aiSummary, señal de riesgo, lo que buscó y el mensaje propio', () {
      final r = HireRequest.fromJson({
        'id': 'hr1',
        'from': {'id': 'a', 'name': 'Andrea Quispe', 'initials': 'AQ', 'district': 'Surco'},
        'to': {'userId': 'karla', 'name': 'Karla Mendoza'},
        'status': 'pending',
        'message': 'Hola',
        'shareHistory': true,
        'aiSummary': 'Entrena por su cuenta hace 6 semanas.',
        'snapshot': {
          'profile': {'goal': 'bajar_grasa', 'daysPerWeek': 3, 'sessionMinutes': 40, 'intolerances': ['lactosa']},
          'riskSignals': [
            {'id': 's1', 'kind': 'dolor', 'detail': 'dolor en la rodilla derecha', 'joint': 'rodilla', 'openedAt': '2026-12-06'},
          ],
          'sessions': 14,
          'compliancePct': 82,
          'plan': <Object>[],
        },
        'searchedFor': {'goal': 'bajar_grasa', 'joint': 'rodilla', 'district': 'Surco'},
        'aiRecommended': true,
        'createdAt': '2026-12-11T09:59:00-05:00',
        'expiresAt': '2026-12-18T09:59:00-05:00',
      });
      expect(r.aiSummary, 'Entrena por su cuenta hace 6 semanas.');
      expect(r.snapshot.facts, ['Bajar grasa', '3 días · 40 min', 'Sin lactosa']);
      expect(r.snapshot.risks.single.joint, 'rodilla');
      expect(r.searchedFor, 'Buscó «bajar grasa» y «rodilla» en Surco');
      final m = HireMessage.fromJson({'id': 'm', 'author': {'id': 'k', 'name': 'Karla'}, 'mine': true, 'body': 'Hola', 'createdAt': '2026-12-11T10:00:00Z'});
      expect(m.mine, isTrue);
      expect(Reviewable.fromJson({'professional': {'userId': 'karla', 'name': 'Karla Mendoza'}, 'weeksTogether': 4, 'prompt': true}).prompt, isTrue);
    });

    test('entrenador IA: hoy cambiado, riesgo con lo pausado y acciones', () {
      final m = AiMsg.fromJson({
        'id': 'm1',
        'author': {'kind': 'ai'},
        'body': '',
        'status': 'done',
        'parts': [
          {
            'type': 'today_override',
            'date': '2026-12-11',
            'label': 'Hoy · circuito',
            'minutes': 20,
            'rounds': 3,
            'restBetweenRoundsS': 45,
            'rows': [
              {'rowId': 'c1', 'exerciseId': 'c1', 'exercise': {'name': 'Plancha'}, 'sets': 3, 'durationS': 30, 'restS': 45},
            ],
          },
          {
            'type': 'risk',
            'title': 'Un dolor que dura días necesita a una persona',
            'body': '…',
            'paused': [
              {'exerciseName': 'Sentadilla goblet', 'rowId': 'a1'},
            ],
            'alarm': 'Si el dolor es fuerte, ve a un médico.',
            'joint': 'rodilla',
          },
          {
            'type': 'actions',
            'items': [
              {'label': 'Buscar un profesional', 'action': 'open_catalog', 'query': {'joint': 'rodilla'}},
            ],
          },
        ],
      });
      final o = m.part<TodayOverridePart>()!;
      expect((o.minutes, o.rounds, o.restBetweenRoundsS, o.rows.single.durationS), (20, 3, 45, 30));
      expect(m.part<RiskPart>()!.paused.single.name, 'Sentadilla goblet');
      final a = m.part<ActionsPart>()!.items.single;
      expect((a.action, a.joint), ('open_catalog', 'rodilla'));
    });

    test('resúmenes de la IA: progreso y check-in (null si no hay texto)', () {
      final s = ProgressSummary.fromJson({
        'text': 'Bajó 1,7 kg.',
        'writtenBy': 'plantilla',
        'weeks': 4,
        'facts': {'compliancePct': 78, 'complianceDelta': 6, 'weightKg': 66.5, 'weightDeltaKg': -1.7, 'photos': 2},
        'lifts': [
          {'exercise': {'id': 'x', 'name': 'Sentadilla'}, 'from': 'a', 'to': 'b', 'trend': 'down', 'detail': '2 de 4 series'},
        ],
        'pendingProposalId': 'p1',
      });
      expect((s.byLuna, s.compliancePct, s.weightDeltaKg, s.lifts.single.trend), (false, 78, -1.7, 'down'));
      expect(CheckinSummary.maybe({'text': 'Dice que le duele', 'writtenBy': 'luna', 'flags': ['pain']})!.pain, isTrue);
      expect(CheckinSummary.maybe(null), isNull);
      expect(CheckinSummary.maybe({'text': ' '}), isNull);
    });

    test('Mi plan: conteos por uso y por estado', () async {
      final s = await FakeBillingRepository(pace: Duration.zero).summary();
      expect((s.billable, s.pausedAfterUse, s.pendingInvitations), (14, 2, 3));
      expect(s.history.first.byUse, isFalse);
      expect(s.history.last.byUse, isTrue);
    });

    test('avisos de la fase 4: a la solicitud de cada lado, a las reseñas y a Hoy', () {
      expect(routeForNotification('hire_request', data: {'hireRequestId': 'hr1'}), '/pro/solicitud/hr1');
      expect(routeForNotification('hire_decided', data: {'hireRequestId': 'hr1', 'status': 'accepted'}), '/solicitud/hr1');
      expect(routeForNotification('message', data: {'hireRequestId': 'hr1'}), '/solicitud/hr1');
      expect(routeForNotification('message', data: {'hireRequestId': 'hr1'}, pro: true), '/pro/solicitud/hr1');
      expect(routeForNotification('message'), '/mensajes');
      expect(routeForNotification('review_received'), '/pro/perfil-publico');
      expect(routeForNotification('plan_auto_adjusted'), '/hoy');
      expect(OpenRequest.fromData({'kind': 'hire_request', 'hireRequestId': 'hr1'}).data['hireRequestId'], 'hr1');
    });

    test('rutas: el directo tiene catálogo y entrenador, no Mensajes; el cliente al revés', () {
      expect(AppMode.direct.owns('/profesionales'), isTrue);
      expect(AppMode.direct.owns('/entrenador'), isTrue);
      expect(AppMode.direct.owns('/hoy'), isTrue);
      expect(AppMode.direct.owns('/mensajes'), isFalse);
      expect(AppMode.client.owns('/entrenador'), isFalse);
      expect(AppMode.client.owns('/puntuar/karla'), isTrue);
      expect(AppMode.professional.owns('/pro/solicitud/x'), isTrue);
      expect(AppMode.professional.owns('/hoy'), isFalse);
    });
  });

  group('Usuario directo', () {
    test('plan: lo pausado no se entrena; un cambio sin filas es descanso; circuito con minutos', () {
      final day = RoutineDay.fromJson({
        'id': 'd1',
        'name': 'Día A',
        'order': 1,
        'exercises': [
          {'id': 'a1', 'order': 1, 'exercise': {'id': 'x1', 'name': 'Sentadilla goblet'}, 'pausedAt': '2026-12-10T10:00:00Z', 'pausedReason': 'dolor:rodilla'},
          {'id': 'a2', 'order': 2, 'exercise': {'id': 'x2', 'name': 'Remo con mancuerna'}},
        ],
      });
      expect(day.exercises.map((e) => e.id), ['a2']);
      expect(day.paused.single.pausedJoint, 'rodilla');
      expect(RoutineDay.fromJson(day.toJson()).paused, hasLength(1), reason: 'el caché guarda lo pausado');

      final rest = TodayPlan.fromJson({'date': '2026-12-11', 'override': {'label': 'Descanso · tu Día A pasó al domingo', 'minutes': null, 'rows': <Object>[]}});
      expect((rest.rest, rest.minutes), (true, null));
      final circuit = TodayPlan.fromJson({
        'date': '2026-12-11',
        'override': {'label': 'Hoy · circuito', 'minutes': 20, 'rounds': 3, 'restBetweenRoundsS': 45, 'rows': <Object>[]},
      });
      expect((circuit.minutes, circuit.rounds, circuit.restBetweenRoundsS), (20, 3, 45));
    });

    testWidgets('Hoy: lo pausado se ve aparte y no cuenta; un día movido es descanso', (tester) async {
      final plan = fixture('plan') as Map<String, dynamic>;
      final routine = plan['routine'] as Map<String, dynamic>;
      final next = (routine['days'] as List).cast<Map<String, dynamic>>().firstWhere((d) => d['id'] == plan['nextDayId']);
      final exercises = (next['exercises'] as List).cast<Map<String, dynamic>>();
      final total = exercises.length;
      exercises.first['pausedAt'] = '2026-12-10T10:00:00Z';
      exercises.first['pausedReason'] = 'dolor:rodilla';
      final api = directApi()..on('GET', '/api/me/plan', (_) => plan);
      await pumpApp(tester, api);
      expect(find.byKey(const Key('today-paused')), findsOneWidget);
      expect(find.textContaining('En pausa por tu rodilla: ${(exercises.first['exercise'] as Map)['name']}'), findsOneWidget);
      expect(find.textContaining('${total - 1} ejercicios'), findsOneWidget);
    });

    testWidgets('Hoy de descanso: lo dice y el directo puede pedir entrenar igual', (tester) async {
      final plan = fixture('plan') as Map<String, dynamic>;
      plan['today'] = {
        'date': dayKey(DateTime.now()),
        'routineDayId': plan['nextDayId'],
        'override': {'label': 'Descanso · tu Día A pasó al domingo', 'minutes': null, 'rows': <Object>[]},
      };
      await pumpApp(tester, directApi()..on('GET', '/api/me/plan', (_) => plan), withServices: demo4);
      expect(find.byKey(const Key('today-rest')), findsOneWidget);
      expect(find.text('Descanso · tu Día A pasó al domingo'), findsOneWidget);
      expect(find.byKey(const Key('start-workout')), findsNothing);
      await _tap(tester, find.byKey(const Key('rest-train-anyway')));
      expect(tester.widget<TextField>(find.byKey(const Key('composer'))).controller!.text, 'Mejor hago el plan completo hoy');
    });

    testWidgets('con su espacio en pausa por una contratación, el chat lo explica', (tester) async {
      final api = directApi()
        ..on('GET', '/api/me/coach/messages', (_) => const FakeResponse(409, {'error': {'code': 'CONFLICT', 'message': 'En pausa', 'reason': 'PAUSED'}}));
      await pumpApp(tester, api);
      await _tap(tester, find.byKey(const Key('tab-/entrenador')));
      expect(find.byKey(const Key('coach-paused')), findsOneWidget);
      expect(find.byKey(const Key('composer')), findsNothing);
    });

    testWidgets('sin el entrenador en la API: nada inventado en Hoy y el chat dice que llega pronto', (tester) async {
      await pumpApp(tester, directApi());
      expect(_path(tester), '/hoy');
      expect(find.byKey(const Key('coach-adjusted')), findsNothing);
      await _tap(tester, find.byKey(const Key('tab-/entrenador')));
      expect(find.textContaining('llega muy pronto'), findsOneWidget);
      expect(find.byKey(const Key('composer')), findsNothing);
    });

    testWidgets('Ajusté tu plan → Preguntar; hoy en circuito; dolor → pausa y catálogo por rodilla → contratar → hilo corto', (tester) async {
      // El catálogo con la demora de la red: así se ve lo que pasa mientras la lista se vuelve a pedir.
      await pumpApp(tester, directApi(), withServices: (b) {
        final s = demo4(b);
        return Services(
          api: s.api,
          secure: s.secure,
          local: s.local,
          push: s.push,
          pro: s.pro,
          ai: s.ai,
          dictation: s.dictation,
          insights: s.insights,
          catalog: FakeCatalogRepository(pace: const Duration(milliseconds: 150)),
          billing: s.billing,
          coach: s.coach,
        );
      });
      // La tarjeta de lo que ajustó solo, con su porqué y "Preguntar".
      await scrollTo(tester, find.byKey(const Key('coach-adjusted')), const Key('today-list'));
      expect(find.textContaining('el lunes hiciste todas las series sin esfuerzo'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('coach-adjusted-ask')));
      expect(find.byType(CoachScreen), findsOneWidget);
      final field = tester.widget<TextField>(find.byKey(const Key('composer')));
      expect(field.controller!.text, startsWith('Sobre «Subí la sentadilla a 3 × 12»'));

      // Poco tiempo: lo deja listo en Hoy, solo por hoy.
      await _say(tester, 'Hoy solo tengo 20 minutos');
      expect(find.byKey(const Key('coach-today-override')), findsOneWidget);
      expect(find.text('3 vueltas × 12'), findsOneWidget);
      expect(find.text('3 vueltas × 30 s'), findsOneWidget);
      expect(find.text('45 s de descanso entre vueltas'), findsOneWidget);
      expect(find.byKey(const Key('coach-action-open_today')), findsOneWidget);

      // Dolor: no ajusta sola, pausa lo que carga la rodilla y ofrece un profesional.
      await _say(tester, 'Me duele la rodilla al bajar escaleras');
      expect(find.byKey(const Key('coach-risk')), findsOneWidget);
      expect(find.text('Zancada reversa'), findsOneWidget);
      expect(find.byKey(const Key('composer')), findsNothing, reason: 'ante el riesgo, sus dos salidas en vez del campo');
      await _tap(tester, find.byKey(const Key('coach-action-open_catalog')));
      expect(find.byType(CatalogScreen), findsOneWidget);
      expect(find.byKey(const Key('catalog-coach-hint')), findsOneWidget);
      expect(find.textContaining('molestias de rodilla'), findsOneWidget);
      expect(find.byKey(const Key('pro-karla')), findsOneWidget);
      expect(find.textContaining('S/'), findsNothing);

      // Perfil y contratar.
      await _tap(tester, find.byKey(const Key('pro-karla')));
      expect(find.text('31'), findsOneWidget);
      expect(find.textContaining('La tarifa de Karla la acuerdan entre ustedes'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('profile-hire')));
      await _tap(tester, find.byKey(const Key('hire-send')));
      expect(find.text('Cuéntale en una línea qué buscas.'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('hire-message')), 'Hola Karla, me duele la rodilla.');
      await tester.tap(find.byKey(const Key('hire-send')));
      // Mientras la lista se vuelve a pedir, nunca «ya no está» (en el teléfono parpadeaba).
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('Esta solicitud ya no está.'), findsNothing);
      }
      await settle(tester);
      expect(find.text('Solicitud enviada'), findsOneWidget);
      expect(find.text('Karla suele responder en 1 hora.'), findsOneWidget);

      // Mientras espera, le escribe.
      await _say(tester, '¿Trabajas los sábados?');
      expect(find.text('¿Trabajas los sábados?'), findsOneWidget);
      expect(find.byKey(const Key('hire-cancel')), findsOneWidget);
    });
  });

  group('Profesional', () {
    testWidgets('solicitud del catálogo: ficha y resumen de la IA, hilo corto, aceptar y armar su rutina', (tester) async {
      await pumpApp(tester, proApi(), withServices: demo4);
      expect(_path(tester), '/pro');
      await scrollTo(tester, find.byKey(const Key('request-open-hr-andrea')), const Key('pro-home'));
      await _tap(tester, find.byKey(const Key('request-open-hr-andrea')));
      expect(find.text('Solicitud de Andrea Quispe'), findsOneWidget);
      expect(find.textContaining('Su entrenador IA le recomendó un profesional por la rodilla'), findsOneWidget);
      expect(find.text('Señal de riesgo: '), findsNothing);
      expect(find.textContaining('Señal de riesgo'), findsOneWidget);
      expect(find.text('Sin lactosa'), findsOneWidget);

      await _say(tester, '¿Desde cuándo te duele?');
      expect(find.text('¿Desde cuándo te duele?'), findsOneWidget);

      await _tap(tester, find.byKey(const Key('request-accept')));
      await reveal(tester, find.byKey(const Key('request-accepted')));
      expect(find.byKey(const Key('request-accepted')), findsOneWidget);
      expect(find.text('Tu cliente desde hoy'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('request-build-routine')));
      expect(find.byType(ThreadScreen), findsOneWidget);
    });

    testWidgets('rechazar con motivo vuelve al inicio', (tester) async {
      await pumpApp(tester, proApi(), withServices: demo4);
      _router(tester).push('/pro/solicitud/hr-andrea');
      await settle(tester);
      await _tap(tester, find.byKey(const Key('request-reject')));
      await _tap(tester, find.text('No tengo cupo ahora'));
      await _tap(tester, find.byKey(const Key('reject-confirm')));
      expect(find.text('Le avisamos a Andrea.'), findsOneWidget);
      await _toastsGone(tester);
    });

    testWidgets('Mi plan sin el conteo en la API: lo dice con calma, sin error', (tester) async {
      await pumpApp(tester, proApi());
      _router(tester).push('/pro/plan');
      await settle(tester);
      expect(find.byKey(const Key('plan-soon')), findsOneWidget);
    });

    testWidgets('Mi plan: solo el dueño; conteos sin montos', (tester) async {
      await pumpApp(tester, proApi(role: 'trainer'), withServices: demo4);
      _router(tester).push('/perfil');
      await settle(tester);
      await reveal(tester, find.byKey(const Key('go-public-profile')));
      expect(find.byKey(const Key('go-public-profile')), findsOneWidget);
      expect(find.byKey(const Key('go-my-plan')), findsNothing);
      await _toastsGone(tester); // lo que aparece al bajar (a 360/130) deja su temporizador
    });

    testWidgets('Mi plan del dueño', (tester) async {
      await pumpApp(tester, proApi(), withServices: demo4);
      _router(tester).push('/perfil');
      await settle(tester);
      await _tap(tester, find.byKey(const Key('go-my-plan')));
      expect(find.text('Se cobran este mes'), findsOneWidget);
      expect(find.text('14'), findsWidgets);
      expect(find.text('Cierra el 31 de diciembre'), findsOneWidget);
      await scrollTo(tester, find.textContaining('no se cobra en enero'), const Key('my-plan'));
      expect(find.textContaining('no se cobra en enero'), findsOneWidget);
      expect(find.textContaining('S/'), findsNothing);
    });

    testWidgets('perfil público: guardar visible y responder una reseña', (tester) async {
      await pumpApp(tester, proApi(), withServices: demo4);
      _router(tester).push('/pro/perfil-publico');
      await settle(tester);
      await reveal(tester, find.byKey(const Key('pp-headline')));
      await tester.enterText(find.byKey(const Key('pp-headline')), 'Fuerza sin dolor');
      await scrollTo(tester, find.byKey(const Key('pp-save')), const Key('public-profile'));
      await _tap(tester, find.byKey(const Key('pp-save')));
      expect(find.text('Listo: así te ven en el catálogo.'), findsOneWidget);
      await _toastsGone(tester); // a 360/130 el aviso tapa la reseña
      await scrollTo(tester, find.byKey(const Key('reply-rv1')), const Key('public-profile'));
      await _tap(tester, find.byKey(const Key('reply-rv1')));
      await reveal(tester, find.byKey(const Key('reply-text')));
      await tester.enterText(find.byKey(const Key('reply-text')), '¡Gracias, Lucía!');
      await _tap(tester, find.byKey(const Key('reply-send')));
      expect(find.text('Respuesta publicada.'), findsOneWidget);
      await _toastsGone(tester);
    });

    testWidgets('progreso del cliente: resumen de la IA, cifras, ejercicios y check-in con dolor', (tester) async {
      await pumpApp(tester, proApi(), withServices: demo4);
      _router(tester).push('/pro/cliente/lucia?nombre=Lucía Fernández');
      await settle(tester);
      await reveal(tester, find.byKey(const Key('progress-summary')));
      expect(find.byKey(const Key('progress-summary')), findsOneWidget);
      await reveal(tester, find.text('78 %'));
      expect(find.text('78 %'), findsOneWidget);
      expect(find.text('−1.7 kg'), findsOneWidget);
      await scrollTo(tester, find.text('Se cae'), const Key('client-progress'));
      expect(find.text('Se cae'), findsOneWidget);
      await scrollTo(tester, find.byKey(const Key('checkin-ck2')), const Key('client-progress'));
      expect(find.text('Dolor'), findsOneWidget);
    });
  });

  group('Cliente', () {
    testWidgets('«¿Cómo te va con Karla?» → estrellas, etiquetas y texto → publicada', (tester) async {
      await pumpApp(tester, demoApi(), withServices: demo4);
      await scrollTo(tester, find.byKey(const Key('review-prompt')), const Key('today-list'));
      await _tap(tester, find.byKey(const Key('review-open')));
      expect(find.text('¿Cómo te va con Karla?'), findsOneWidget);
      expect(tester.widget<BrandButton>(find.byKey(const Key('review-publish'))).onTap, isNull, reason: 'sin estrellas no se publica');
      await _tap(tester, find.byKey(const Key('star-4')));
      expect(find.text('Muy bien'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('tag-explica_bien')));
      await tester.enterText(find.byKey(const Key('review-comment')), 'Me cambió el plan por mi rodilla.');
      await _tap(tester, find.byKey(const Key('review-publish')));
      expect(find.text('Gracias: tu reseña ya ayuda a otros.'), findsOneWidget);
      expect(_path(tester), '/hoy');
      expect(find.byKey(const Key('review-prompt')), findsNothing);
      await _toastsGone(tester);
    });
  });
}
