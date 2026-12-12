import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:clock/clock.dart';
import 'package:easygym/app.dart';
import 'package:easygym/pro/fake.dart';
import 'package:easygym/pro/library.dart';
import 'package:easygym/state/services.dart';
import 'package:easygym/ui/direct/subscription_screen.dart' show mySubscriptionProvider;
import 'package:flutter/rendering.dart' show OffsetLayer;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_api.dart';
import 'support/harness.dart';
import 'support/phase4.dart';

/// Capturas del pulido (docs/app-ia/pulido/): la app con sus fuentes reales a 412 dp, a 360 dp con
/// la letra al 130 % y en oscuro. Solo corre con `--dart-define=CAPTURAS=true` y escribe en
/// `CAPTURAS_DIR` (por omisión `build/capturas`).
const _on = bool.fromEnvironment('CAPTURAS');
final _dir = Platform.environment['CAPTURAS_DIR'] ?? 'build/capturas';

Future<void> _snap(WidgetTester tester, String name) async {
  await settle(tester, 30);
  // De paso, los botones que TalkBack no puede tocar en esta pantalla.
  final dead = deadButtons(tester);
  if (dead.isNotEmpty) debugPrint('A11Y> $name: ${dead.join(' | ')}');
  await tester.runAsync(() async {
    final view = tester.binding.renderViews.first;
    final layer = view.debugLayer! as OffsetLayer;
    // La capa de la vista ya viene en píxeles físicos (lógicos × devicePixelRatio).
    final size = view.size * tester.view.devicePixelRatio;
    final image = await layer.toImage(Offset.zero & size);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final f = File('$_dir/$name.png')..createSync(recursive: true);
    f.writeAsBytesSync(png!.buffer.asUint8List());
  });
}

/// En las capturas, un desborde no corta el recorrido: queda a la vista (la franja amarilla y
/// negra) y lo atrapan pulido_test y la suite con PULIDO=true.
void _keepGoingOnOverflow() {
  final original = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) {
      debugPrint('OVERFLOW> ${d.exceptionAsString().split('\n').first}');
      return;
    }
    original?.call(d);
  };
  addTearDown(() => FlutterError.onError = original);
}

/// El SSE del entrenador IA (`/api/me/coach/stream`), con un `retry` largo para no repetirlo.
FakeRaw _coachStream(List<(String, Map<String, Object?>)> events) => FakeRaw([
  'retry: 600000\nevent: ready\ndata: ${jsonEncode({'threadId': 'coach', 'activeRunId': null})}\n\n',
  for (final (event, data) in events) 'event: $event\ndata: ${jsonEncode(data)}\n\n',
].join());

Map<String, Object?> _coachMsg(String id, String body, List<Map<String, Object?>> parts) =>
    {'id': id, 'author': {'kind': 'ai'}, 'body': body, 'parts': parts, 'status': 'done', 'runId': 'r1'};

const _planSteps = [
  {'key': 'split', 'label': 'Rutina de 3 días en casa', 'detail': 'Unos 40 minutos por sesión', 'status': 'done'},
  {'key': 'validate', 'label': 'Revisé que cada ejercicio te sirva', 'detail': null, 'status': 'done'},
];

/// Andrea con su entrenador IA: [messages] ya conversados, [events] en vivo y su prueba.
FakeApi _coachApi({
  bool dark = false,
  String subscription = 'trial',
  List<Object> messages = const [],
  List<(String, Map<String, Object?>)> events = const [],
}) => directApi(dark: dark)
  ..on('GET', '/api/me/coach', (_) => {'adjustments': <Object>[], 'declined': <Object>[]})
  ..on('GET', '/api/me/coach/messages', (_) => messages)
  ..on('GET', '/api/me/coach/stream', (_) => _coachStream(events))
  ..on('GET', '/api/me/subscription', (_) => {'status': subscription, 'trialEndsAt': '2026-12-06T23:59:00-05:00'});

void main() {
  setUpAll(() async {
    await initFormats();
    if (_on) await loadAppFonts();
  });

  Future<void> go(WidgetTester tester, String path, {bool push = true, Object? extra}) async {
    final r = ProviderScope.containerOf(tester.element(find.byType(EasyGymApp))).read(routerProvider);
    push ? r.push(path, extra: extra) : r.go(path, extra: extra);
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await settle(tester, 4);
    await tester.tap(f, warnIfMissed: false);
    await settle(tester);
  }

  for (final (tag, size, scale, dark) in [
    ('412', const Size(412, 915), 1.0, false),
    ('360-130', const Size(360, 740), 1.3, false),
    ('412-oscuro', const Size(412, 915), 1.0, true),
  ]) {
    // Por su cuenta y en la entrada manda el tema del teléfono (la marca de Rutina Club).
    void systemDark(WidgetTester tester) {
      if (!dark) return;
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    }

    testWidgets('entrada $tag', skip: !_on, (tester) async {
      _keepGoingOnOverflow();
      final sem = tester.ensureSemantics();
      debugDisableShadows = false; // sombras reales (flutter_test las pinta como bloques)
      systemDark(tester);
      // La portada en su cuadro final (el borrador aprobado), no a mitad de la animación.
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await pumpApp(tester, demoApi(), signedIn: false, size: size, textScale: scale);
      await _snap(tester, 'entrada-inicio-$tag');
      await tap(tester, find.byKey(const Key('go-start')));
      await _snap(tester, 'entrada-caminos-$tag');
      debugDisableShadows = true;
      sem.dispose();
    });

    testWidgets('entrada formularios $tag', skip: !_on, (tester) async {
      _keepGoingOnOverflow();
      final sem = tester.ensureSemantics();
      debugDisableShadows = false;
      systemDark(tester);
      final api = demoApi()..on('POST', '/api/auth/request-password-reset', (_) => {'status': true});
      await pumpApp(tester, api, signedIn: false, size: size, textScale: scale);
      Future<void> type(String key, String text) async {
        await tester.ensureVisible(find.byKey(Key(key)));
        await tester.enterText(find.byKey(Key(key)), text);
        await settle(tester, 4);
      }

      Future<void> unfocus() async {
        FocusManager.instance.primaryFocus?.unfocus();
        await settle(tester, 10);
      }

      await tap(tester, find.byKey(const Key('go-login')));
      await unfocus();
      await _snap(tester, 'entrada-entrar-$tag');
      await tap(tester, find.byKey(const Key('login-submit')));
      await unfocus();
      await _snap(tester, 'entrada-entrar-errores-$tag');
      // Con el teclado arriba: el botón sigue a la vista.
      tester.view.viewInsets = FakeViewPadding(bottom: 300 * tester.view.devicePixelRatio);
      await settle(tester, 10);
      await _snap(tester, 'entrada-entrar-teclado-$tag');
      tester.view.resetViewInsets();
      await settle(tester, 10);
      await tap(tester, find.byKey(const Key('go-forgot')));
      await unfocus();
      await _snap(tester, 'entrada-olvide-$tag');
      await type('forgot-email', 'andrea@correo.pe');
      await tap(tester, find.byKey(const Key('forgot-submit')));
      await _snap(tester, 'entrada-enviado-$tag');
      await tap(tester, find.byKey(const Key('entry-back')));
      await tap(tester, find.byKey(const Key('entry-back')));
      await tap(tester, find.byKey(const Key('go-start')));
      await tap(tester, find.byKey(const Key('go-signup')));
      await unfocus();
      await _snap(tester, 'entrada-crear-$tag');
      await tap(tester, find.byKey(const Key('entry-back')));
      await tap(tester, find.byKey(const Key('go-pro')));
      await type('signup-name', 'Rosa Quispe');
      await type('signup-email', 'rosa@correo.pe');
      await type('signup-password', 'clave-segura-1');
      await unfocus();
      await _snap(tester, 'entrada-crear-pro-$tag');
      await tap(tester, find.byKey(const Key('signup-submit')));
      await unfocus();
      await _snap(tester, 'entrada-espacio-$tag');
      await tap(tester, find.byKey(const Key('entry-back')));
      await tap(tester, find.byKey(const Key('entry-back')));
      await tap(tester, find.byKey(const Key('go-gym')));
      await type('signup-name', 'Jorge Salas');
      await type('signup-email', 'jorge@correo.pe');
      await type('signup-password', 'clave-segura-1');
      await tap(tester, find.byKey(const Key('signup-submit')));
      await unfocus();
      await _snap(tester, 'entrada-gym-$tag');
      debugDisableShadows = true;
      sem.dispose();
    });

    testWidgets('invitacion $tag', skip: !_on, (tester) async {
      _keepGoingOnOverflow();
      final sem = tester.ensureSemantics();
      debugDisableShadows = false;
      systemDark(tester);
      final expires = DateTime.now().add(const Duration(days: 6));
      final api = demoApi()
        ..on('GET', '/api/me', (_) => {'user': {'id': 'u-ana', 'name': 'Ana Torres', 'email': 'ana@correo.pe', 'phone': null, 'image': null}, 'memberships': []})
        ..on('GET', '/api/public/invitations/inv-1', (_) => {
          'id': 'inv-1',
          'email': 'ana@correo.pe',
          'role': 'client',
          'status': 'pending',
          'expiresAt': DateTime(expires.year, expires.month, expires.day, 12).toUtc().toIso8601String(),
          'org': {'name': 'Coach Karla', 'kind': 'trainer', 'brand': {'color': '#db2777', 'appTheme': 'light'}},
          'invitedBy': {'name': 'Karla Mendoza', 'image': null},
        });
      await pumpApp(tester, api, signedIn: false, size: size, textScale: scale);
      await tap(tester, find.byKey(const Key('go-start')));
      await tap(tester, find.byKey(const Key('go-invitation')));
      FocusManager.instance.primaryFocus?.unfocus();
      await _snap(tester, 'invitacion-codigo-$tag');
      await go(tester, '/invitacion/inv-1', push: false);
      await _snap(tester, 'invitacion-tarjeta-$tag');
      await tap(tester, find.byKey(const Key('invitation-accept')));
      FocusManager.instance.primaryFocus?.unfocus();
      await _snap(tester, 'invitacion-unirse-$tag');
      debugDisableShadows = true;
      sem.dispose();
    });

    testWidgets('equipo $tag', skip: !_on, (tester) async {
      _keepGoingOnOverflow();
      final sem = tester.ensureSemantics();
      debugDisableShadows = false;
      systemDark(tester);
      Map<String, dynamic> invitation() => {
        'id': 'inv-9',
        'email': 'karla@demo.pe',
        'role': 'trainer',
        'status': 'pending',
        'expiresAt': DateTime.now().add(const Duration(days: 5)).toUtc().toIso8601String(),
        'org': {'name': 'Gym Fuerza', 'kind': 'gym', 'brand': {'color': '#2563eb', 'appTheme': dark ? 'dark' : 'light'}},
        'invitedBy': {'name': 'Rosa Paredes', 'image': null},
      };
      final api = proApi(dark: dark)
        ..on('GET', '/api/me/invitations', (_) => [invitation()])
        ..on('GET', '/api/public/invitations/inv-9', (_) => invitation());
      await pumpApp(tester, api, size: size, textScale: scale);
      await _snap(tester, 'equipo-inicio-$tag');
      await tap(tester, find.byKey(const Key('org-chip')));
      await _snap(tester, 'equipo-selector-$tag');
      debugDisableShadows = true;
      sem.dispose();
    });

    testWidgets('equipo invitacion $tag', skip: !_on, (tester) async {
      _keepGoingOnOverflow();
      final sem = tester.ensureSemantics();
      debugDisableShadows = false;
      systemDark(tester);
      final api = demoApi()
        ..on('GET', '/api/public/invitations/inv-9', (_) => {
          'id': 'inv-9',
          'email': 'rosa@correo.pe',
          'role': 'trainer',
          'status': 'pending',
          'expiresAt': DateTime.now().add(const Duration(days: 5)).toUtc().toIso8601String(),
          'org': {'name': 'Gym Fuerza', 'kind': 'gym', 'brand': {'color': '#2563eb', 'appTheme': dark ? 'dark' : 'light'}},
          'invitedBy': {'name': 'Rosa Paredes', 'image': null},
        });
      await pumpApp(tester, api, signedIn: false, size: size, textScale: scale);
      await go(tester, '/invitacion/inv-9', push: false);
      await _snap(tester, 'equipo-invitacion-$tag');
      debugDisableShadows = true;
      sem.dispose();
    });

    testWidgets('equipo sin espacio $tag', skip: !_on, (tester) async {
      _keepGoingOnOverflow();
      final sem = tester.ensureSemantics();
      debugDisableShadows = false;
      systemDark(tester);
      final api = demoApi()
        ..on('GET', '/api/me', (_) => {
          'user': {'id': 'ana', 'name': 'Ana Torres', 'email': 'ana@correo.pe', 'phone': null, 'image': null},
          'memberships': [],
        })
        ..on('GET', '/api/me/invitations', (_) => [
          {
            'id': 'inv-9',
            'email': 'ana@correo.pe',
            'role': 'client',
            'status': 'pending',
            'expiresAt': DateTime.now().add(const Duration(days: 5)).toUtc().toIso8601String(),
            'org': {'name': 'Gym Fuerza', 'kind': 'gym', 'brand': {'color': '#2563eb', 'appTheme': dark ? 'dark' : 'light'}},
            'invitedBy': {'name': 'Rosa Paredes', 'image': null},
          },
        ]);
      await pumpApp(tester, api, size: size, textScale: scale);
      await _snap(tester, 'equipo-sin-espacio-$tag');
      debugDisableShadows = true;
      sem.dispose();
    });

    testWidgets('retomar $tag', skip: !_on, (tester) async {
      _keepGoingOnOverflow();
      final sem = tester.ensureSemantics();
      debugDisableShadows = false;
      systemDark(tester);
      await pumpApp(tester, proApi(dark: dark), size: size, textScale: scale);
      // Inicio, desplazado hasta debajo del compositor (donde va «Para retomar»).
      await tester.drag(find.byKey(const Key('pro-home')), const Offset(0, -420));
      await _snap(tester, 'retomar-inicio-$tag');
      await go(tester, '/pro/hilos');
      await _snap(tester, 'retomar-lista-$tag');
      debugDisableShadows = true;
      sem.dispose();
    });

    testWidgets('ficha $tag', skip: !_on, (tester) async {
      _keepGoingOnOverflow();
      final sem = tester.ensureSemantics();
      debugDisableShadows = false;
      systemDark(tester);
      await pumpApp(tester, proApi(role: 'trainer', dark: dark), withServices: demo4, size: size, textScale: scale);
      await go(tester, '/pro/cliente/lucia?nombre=Lucía Fernández');
      await _snap(tester, 'ficha-arriba-$tag');
      await scrollTo(tester, find.byKey(const Key('checkin-ck2')), const Key('client-progress'));
      await tester.drag(find.byKey(const Key('client-progress')), const Offset(0, -120));
      await settle(tester);
      await _snap(tester, 'ficha-checkin-$tag');
      final review = find.byKey(const Key('checkin-review-open-ck2'));
      if (review.evaluate().isNotEmpty) {
        await scrollTo(tester, review, const Key('client-progress'));
        await tester.tap(review);
        await settle(tester);
      }
      await _snap(tester, 'ficha-revisar-$tag');
      debugDisableShadows = true;
      sem.dispose();
    });

    testWidgets('ajuste $tag', skip: !_on, (tester) async {
      await withClock(Clock.fixed(DateTime(2026, 12, 10, 10, 24)), () async {
        _keepGoingOnOverflow();
        final sem = tester.ensureSemantics();
        debugDisableShadows = false;
        systemDark(tester);
        await pumpApp(tester, proApi(dark: dark), size: size, textScale: scale);
        await go(tester, '/pro/hilo', extra: 'Ajusta la rutina de Sofía: menos piernas');
        await _snap(tester, 'ajuste-rutina-$tag');
        await go(tester, '/pro/hilo', extra: 'Ajusta la dieta de Milagros');
        await _snap(tester, 'ajuste-sin-plan-$tag');
        debugDisableShadows = true;
        sem.dispose();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
      });
    });

    testWidgets('plantilla $tag', skip: !_on, (tester) async {
      await withClock(Clock.fixed(DateTime(2026, 12, 10, 10, 24)), () async {
        _keepGoingOnOverflow();
        final sem = tester.ensureSemantics();
        debugDisableShadows = false;
        systemDark(tester);
        await pumpApp(tester, proApi(dark: dark), size: size, textScale: scale);
        await go(tester, '/pro/hilo?plantilla=tpl-fullbody', extra: 'Arma una rutina a partir de mi plantilla «Full body 3 días».');
        await _snap(tester, 'plantilla-pregunta-$tag');
        final pick = find.byKey(const Key('answer-Elegir cliente'));
        if (pick.evaluate().isNotEmpty) {
          await tester.tap(pick);
          await settle(tester);
        }
        await _snap(tester, 'plantilla-selector-$tag');
        debugDisableShadows = true;
        sem.dispose();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
      });
    });

    testWidgets('sin cliente $tag', skip: !_on, (tester) async {
      await withClock(Clock.fixed(DateTime(2026, 12, 10, 10, 24)), () async {
        _keepGoingOnOverflow();
        final sem = tester.ensureSemantics();
        debugDisableShadows = false;
        systemDark(tester);
        // Un espacio sin plantillas: el vacío de la biblioteca ofrece crear una.
        await pumpApp(
          tester,
          proApi(dark: dark),
          size: size,
          textScale: scale,
          withServices: (b) => Services(
            api: b.api,
            secure: b.secure,
            local: b.local,
            push: b.push,
            pro: _EmptyShelf(),
            ai: b.ai,
            dictation: b.dictation,
            insights: b.insights,
            catalog: b.catalog,
            billing: b.billing,
            coach: b.coach,
          ),
        );
        await go(tester, '/pro/biblioteca?seccion=plantillas', push: false);
        await _snap(tester, 'sin-cliente-vacio-$tag');
        await go(tester, '/pro/hilo', extra: 'Rutina de 3 días para principiantes en gym');
        await _snap(tester, 'sin-cliente-pregunta-$tag');
        await tap(tester, find.byKey(const Key('answer-Sin cliente: guardar como plantilla')));
        await _snap(tester, 'sin-cliente-borrador-$tag');
        await tap(tester, find.byKey(const Key('to-assign')));
        await _snap(tester, 'sin-cliente-guardada-$tag');
        await tap(tester, find.byKey(const Key('answer-Ver en Biblioteca')));
        await _snap(tester, 'sin-cliente-biblioteca-$tag');
        debugDisableShadows = true;
        sem.dispose();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
      });
    });

    testWidgets('varios $tag', skip: !_on, (tester) async {
      await withClock(Clock.fixed(DateTime(2026, 12, 10, 10, 24)), () async {
        _keepGoingOnOverflow();
        final sem = tester.ensureSemantics();
        debugDisableShadows = false;
        systemDark(tester);
        await pumpApp(tester, proApi(dark: dark), size: size, textScale: scale);
        await go(tester, '/pro/hilo', extra: 'Rutina de fuerza para principiantes, 3 días');
        await _snap(tester, 'varios-pregunta-$tag');
        final many = find.byKey(const Key('answer-Varios clientes'));
        if (many.evaluate().isNotEmpty) {
          await tester.tap(many);
          await settle(tester);
          for (final id in ['lucia', 'carlos', 'ana']) {
            await tester.ensureVisible(find.byKey(Key('pick-$id')));
            await tester.pump();
            await tester.tap(find.byKey(Key('pick-$id')));
            await tester.pump();
          }
          // De vuelta arriba: la nota y los primeros elegidos.
          await tester.drag(find.byKey(const Key('pick-ana')), const Offset(0, 900));
          await settle(tester);
          await _snap(tester, 'varios-selector-$tag');
          await tester.tap(find.byKey(const Key('client-picker-done')));
          await settle(tester);
        } else {
          await _snap(tester, 'varios-selector-$tag');
        }
        await _snap(tester, 'varios-listo-$tag');
        debugDisableShadows = true;
        sem.dispose();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
      });
    });

    testWidgets('directo $tag', skip: !_on, (tester) async {
      _keepGoingOnOverflow();
      final sem = tester.ensureSemantics();
      debugDisableShadows = false; // sombras reales (flutter_test las pinta como bloques)
      systemDark(tester);
      await pumpApp(tester, directApi(dark: dark), withServices: demo4, size: size, textScale: scale);
      await _snap(tester, 'directo-hoy-$tag');
      await go(tester, '/profesionales?joint=rodilla', push: false);
      await _snap(tester, 'directo-catalogo-$tag');
      await tap(tester, find.byKey(const Key('filter-rating')));
      await _snap(tester, 'directo-catalogo-puntuacion-$tag');
      await tap(tester, find.text('4,5 o más'));
      await tap(tester, find.byKey(const Key('filter-specialty')));
      await _snap(tester, 'directo-catalogo-especialidad-$tag');
      await tap(tester, find.text('Rodilla y espalda').last);
      await _snap(tester, 'directo-catalogo-filtrado-$tag');
      await go(tester, '/profesional/karla');
      await _snap(tester, 'directo-perfil-$tag');
      await tester.scrollUntilVisible(find.byKey(const Key('review-report-rv1')), 200,
          scrollable: find.byType(Scrollable).first);
      await _snap(tester, 'directo-perfil-resenas-$tag');
      await tap(tester, find.byKey(const Key('review-report-rv1')));
      await _snap(tester, 'directo-reportar-$tag');
      Navigator.of(tester.element(find.byKey(const Key('report-send')))).pop();
      await settle(tester);
      await tap(tester, find.byKey(const Key('profile-hire')));
      await _snap(tester, 'directo-contratar-$tag');
      debugDisableShadows = true;
      sem.dispose();
    });

    for (final (state, api) in [
      (
        'armando',
        () => _coachApi(dark: dark, events: [
          ('run', {'runId': 'r1', 'status': 'running', 'purpose': 'generate'}),
          ('step', {'runId': 'r1', ..._planSteps.first}),
        ]),
      ),
      (
        'listo',
        () => _coachApi(dark: dark, messages: [
          _coachMsg('m1', 'Listo, Andrea: ya tienes Cuerpo completo 3 días y Plan para bajar · 1548 kcal en Mi plan.', [
            {
              'type': 'steps',
              'steps': [
                ..._planSteps,
                {'key': 'energy', 'label': 'Dieta de unas 1550 kcal', 'detail': '5 comidas al día', 'status': 'done'},
              ],
            },
            {'type': 'assigned', 'plan': {'kind': 'routine', 'id': 'p1', 'name': 'Cuerpo completo 3 días'}, 'startDate': '2026-12-12'},
            {'type': 'assigned', 'plan': {'kind': 'diet', 'id': 'p2', 'name': 'Plan para bajar · 1548 kcal'}, 'startDate': '2026-12-12'},
          ]),
        ]),
      ),
      (
        'a-medias',
        () => _coachApi(dark: dark, messages: [
          _coachMsg('m1', 'Listo, Andrea: ya tienes Cuerpo completo 3 días en Mi plan. No pude armar tu dieta ahora; reinténtalo en un momento.', [
            {
              'type': 'steps',
              'steps': [
                ..._planSteps,
                {'key': 'energy', 'label': 'Dieta', 'detail': 'No se pudo armar ahora', 'status': 'skipped'},
              ],
            },
            {'type': 'assigned', 'plan': {'kind': 'routine', 'id': 'p1', 'name': 'Cuerpo completo 3 días'}, 'startDate': '2026-12-12'},
            {
              'type': 'actions',
              'items': [
                {'label': 'Reintentar la dieta', 'action': 'retry_plan'},
              ],
            },
          ]),
        ]),
      ),
      (
        'en-pausa',
        () => _coachApi(dark: dark, subscription: 'lapsed', messages: [
          {'id': 'u1', 'author': {'kind': 'person'}, 'body': 'Hoy solo tengo 20 minutos', 'parts': <Object>[], 'status': 'done'},
          _coachMsg('m1', 'Te dejé listo en Hoy, solo por esta vez, un circuito con lo más importante de tu Día A.', []),
        ]),
      ),
    ]) {
      testWidgets('entrenador $state $tag', skip: !_on, (tester) async {
        _keepGoingOnOverflow();
        final sem = tester.ensureSemantics();
        debugDisableShadows = false; // sombras reales (flutter_test las pinta como bloques)
        systemDark(tester);
        await pumpApp(tester, api(), size: size, textScale: scale);
        await tap(tester, find.byKey(const Key('tab-/entrenador')));
        await _snap(tester, 'entrenador-$state-$tag');
        debugDisableShadows = true;
        sem.dispose();
      });
    }

    testWidgets('directo cuenta $tag', skip: !_on, (tester) async {
      _keepGoingOnOverflow();
      final sem = tester.ensureSemantics();
      debugDisableShadows = false; // sombras reales (flutter_test las pinta como bloques)
      systemDark(tester);
      var status = 'trial';
      final api = directApi(dark: dark)
        ..on('GET', '/api/me/coach', (_) => {'adjustments': <Object>[], 'declined': <Object>[]})
        ..on('GET', '/api/me/subscription', (_) => {
          'status': status,
          'trialEndsAt': DateTime.now().add(Duration(days: status == 'trial' ? 9 : -2)).toIso8601String(),
        });
      await pumpApp(tester, api, size: size, textScale: scale);
      await tap(tester, find.byKey(const Key('tab-/progreso')));
      await _snap(tester, 'directo-progreso-$tag');
      await tap(tester, find.byKey(const Key('tab-/entreno')));
      await _snap(tester, 'directo-entreno-$tag');
      await go(tester, '/perfil');
      await tester.scrollUntilVisible(find.byKey(const Key('go-subscription')), 300, scrollable: find.byType(Scrollable).first);
      await _snap(tester, 'directo-cuenta-$tag');
      await tap(tester, find.byKey(const Key('go-subscription')));
      await _snap(tester, 'directo-suscripcion-prueba-$tag');
      Navigator.of(tester.element(find.byKey(const Key('my-subscription')))).pop();
      await settle(tester);
      status = 'lapsed';
      ProviderScope.containerOf(tester.element(find.byType(EasyGymApp))).invalidate(mySubscriptionProvider);
      await settle(tester);
      await tap(tester, find.byKey(const Key('go-subscription')));
      await _snap(tester, 'directo-suscripcion-vencida-$tag');
      debugDisableShadows = true;
      sem.dispose();
    });

    testWidgets('profesional $tag', skip: !_on, (tester) async {
      _keepGoingOnOverflow();
      final sem = tester.ensureSemantics();
      debugDisableShadows = false; // sombras reales (flutter_test las pinta como bloques)
      await pumpApp(tester, proApi(dark: dark), withServices: demo4, size: size, textScale: scale);
      await _snap(tester, 'pro-inicio-$tag');
      await go(tester, '/pro/solicitud/hr-andrea');
      await _snap(tester, 'pro-solicitud-$tag');
      await go(tester, '/pro/plan');
      await _snap(tester, 'pro-mi-plan-$tag');
      await go(tester, '/pro/perfil-publico');
      await _snap(tester, 'pro-perfil-publico-$tag');
      await go(tester, '/pro', push: false);
      await tap(tester, find.byKey(const Key('deck-open')));
      await _snap(tester, 'pro-propuesta-$tag');
      await go(tester, '/pro', push: false);
      await tap(tester, find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('idea-')).first);
      await _snap(tester, 'pro-hilo-$tag');
      await go(tester, '/pro/clientes', push: false);
      await _snap(tester, 'pro-clientes-$tag');
      await go(tester, '/pro/cliente/lucia?nombre=Lucía Fernández');
      await _snap(tester, 'pro-ficha-$tag');
      await go(tester, '/pro/mensajes', push: false);
      await _snap(tester, 'pro-mensajes-$tag');
      await go(tester, '/pro/mensajes/lucia');
      await _snap(tester, 'pro-chat-$tag');
      await go(tester, '/pro/biblioteca', push: false);
      await _snap(tester, 'pro-biblioteca-$tag');
      await tap(tester, find.text('Peso muerto rumano con mancuernas'));
      await _snap(tester, 'pro-ejercicio-$tag');
      // Se cierra la ficha tocando fuera (va en el navegador raíz).
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      await tap(tester, find.text('Alimentos'));
      await _snap(tester, 'pro-biblioteca-alimentos-$tag');
      await tap(tester, find.byKey(const Key('food-f-arroz-pollo')));
      await _snap(tester, 'pro-alimento-$tag');
      await go(tester, '/pro/biblioteca', push: false);
      await tap(tester, find.text('Plantillas'));
      await _snap(tester, 'pro-biblioteca-plantillas-$tag');
      await tap(tester, find.byKey(const Key('template-tpl-fullbody')));
      await _snap(tester, 'pro-plantilla-rutina-$tag');
      await go(tester, '/pro/biblioteca/plantilla/tpl-deficit');
      await _snap(tester, 'pro-plantilla-dieta-$tag');
      debugDisableShadows = true;
      sem.dispose();
    });

    // La web, /funciones/tu-marca: la app con los colores de cada espacio (Coach Rosa en azul; Coach Karla en
    // rosado y oscuro). Una sola medida, la del teléfono de la web.
    testWidgets('marca $tag', skip: !_on || tag != '412', (tester) async {
      await withClock(Clock.fixed(DateTime(2026, 12, 10, 10, 24)), () async {
        _keepGoingOnOverflow();
        final sem = tester.ensureSemantics();
        debugDisableShadows = false;
        final me = fixture('me') as Map<String, dynamic>;
        final ms = (me['memberships'] as List).cast<Map<String, dynamic>>();
        Map<String, dynamic> org(Map<String, dynamic> base, String id, String name, String color, String theme) => {
          ...base['org'] as Map<String, dynamic>,
          'id': id,
          'name': name,
          'kind': 'trainer',
          'brand': {'color': color, 'appTheme': theme, 'logoUrl': null},
        };
        final rosa = org(ms[1], 'org-rosa', 'Coach Rosa', '#2563eb', 'light');
        final rosaMe = {
          'user': {'id': 'rosa', 'name': 'Rosa Quispe', 'email': 'rosa@correo.pe', 'phone': null, 'image': null},
          'memberships': [
            {'org': rosa, 'role': 'owner', 'clientStatus': null, 'disciplines': ['training', 'nutrition']},
          ],
        };

        // 1. Crear el espacio: nombre, qué arma y el color azul.
        await pumpApp(tester, demoApi(), signedIn: false, size: size, textScale: scale);
        Future<void> type(String key, String text) async {
          await tester.ensureVisible(find.byKey(Key(key)));
          await tester.enterText(find.byKey(Key(key)), text);
          await settle(tester, 4);
        }

        await tap(tester, find.byKey(const Key('go-start')));
        await tap(tester, find.byKey(const Key('go-pro')));
        await type('signup-name', 'Rosa Quispe');
        await type('signup-email', 'rosa@correo.pe');
        await type('signup-password', 'clave-segura-1');
        await tap(tester, find.byKey(const Key('signup-submit')));
        await type('space-name', 'Coach Rosa');
        await tap(tester, find.byKey(const Key('discipline-both')));
        await tap(tester, find.byKey(const Key('space-color-#2563eb')));
        FocusManager.instance.primaryFocus?.unfocus();
        await settle(tester, 10);
        await _snap(tester, 'marca-espacio');
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));

        // 2. Su inicio, sus clientes y su biblioteca en azul.
        await pumpApp(tester, proApi()..on('GET', '/api/me', (_) => rosaMe), size: size, textScale: scale);
        await _snap(tester, 'marca-inicio');
        await go(tester, '/pro/clientes', push: false);
        await _snap(tester, 'marca-clientes');
        await go(tester, '/pro/biblioteca', push: false);
        await _snap(tester, 'marca-biblioteca');
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));

        // 3. La invitación que le llega a su cliente, con su color.
        final invited = demoApi()
          ..on('GET', '/api/me', (_) => {'user': {'id': 'u-dan', 'name': 'Daniel Ríos', 'email': 'daniel@correo.pe', 'phone': null, 'image': null}, 'memberships': []})
          ..on('GET', '/api/public/invitations/inv-rosa', (_) => {
            'id': 'inv-rosa',
            'email': 'daniel@correo.pe',
            'role': 'client',
            'status': 'pending',
            'expiresAt': DateTime(2026, 12, 17, 12).toUtc().toIso8601String(),
            'org': {'name': 'Coach Rosa', 'kind': 'trainer', 'brand': {'color': '#2563eb', 'appTheme': 'light'}},
            'invitedBy': {'name': 'Rosa Quispe', 'image': null},
          });
        await pumpApp(tester, invited, signedIn: false, size: size, textScale: scale);
        await go(tester, '/invitacion/inv-rosa', push: false);
        await _snap(tester, 'marca-invitacion');
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));

        // 4. Su ficha, en azul: «¿Te duele algo?».
        final client = demoApi()
          ..on('GET', '/api/me', (_) => {
            'user': {'id': 'u-dan', 'name': 'Daniel Ríos', 'email': 'daniel@correo.pe', 'phone': null, 'image': null},
            'memberships': [
              {'org': rosa, 'role': 'client', 'clientStatus': 'active'},
            ],
          })
          ..on('GET', '/api/me/profile/questions', (_) => [
            {
              'key': 'lesiones', 'index': 1, 'total': 3, 'title': '¿Te duele algo o tuviste alguna lesión?',
              'hint': 'La IA evita lo que te pueda hacer daño.',
              'fields': [
                {'key': 'injuries', 'kind': 'multi', 'label': 'Lesiones o molestias', 'optional': false, 'options': [
                  for (final (v, l) in const [('ninguna', 'Ninguna'), ('rodilla', 'Rodilla'), ('espalda_baja', 'Espalda baja'), ('hombro', 'Hombro'), ('tobillo', 'Tobillo'), ('muneca', 'Muñeca'), ('otra', 'Otra')])
                    {'value': v, 'label': l},
                ]},
                {'key': 'injuriesNote', 'kind': 'text', 'label': '¿Algo más que deba saber?', 'optional': true, 'placeholder': 'Por ejemplo: me operé el menisco en 2022'},
              ],
            },
            for (final (k, title) in const [('dias', '¿Cuántos días puedes entrenar?'), ('alergias', '¿Alguna alergia?')])
              {
                'key': k, 'index': 0, 'total': 0, 'title': title, 'hint': null,
                'fields': [
                  {'key': k, 'kind': 'single', 'label': title, 'optional': false, 'options': [
                    {'value': 'a', 'label': 'Sí'}, {'value': 'b', 'label': 'No'},
                  ]},
                ],
              },
          ]);
        await pumpApp(tester, client, size: size, textScale: scale);
        await go(tester, '/ficha', push: false);
        await tap(tester, find.text('Rodilla'));
        FocusManager.instance.primaryFocus?.unfocus();
        await settle(tester, 10);
        await _snap(tester, 'marca-ficha');
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));

        // 5. Lucía con Coach Karla en rosado y oscuro, y sus dos espacios.
        final lucia = clientApi()
          ..on('GET', '/api/me', (_) => {
            ...me,
            'memberships': [ms[1], ms[0]],
          });
        await pumpApp(tester, lucia, withServices: demo4, size: size, textScale: scale);
        await _snap(tester, 'hoy-oscuro');
        await tap(tester, find.byKey(const Key('org-chip')));
        await _snap(tester, 'organizaciones');
        debugDisableShadows = true;
        sem.dispose();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
      });
    });

    testWidgets('cliente $tag', skip: !_on, (tester) async {
      _keepGoingOnOverflow();
      final sem = tester.ensureSemantics();
      debugDisableShadows = false; // sombras reales (flutter_test las pinta como bloques)
      await pumpApp(tester, clientApi(dark: dark), withServices: demo4, size: size, textScale: scale);
      await _snap(tester, 'cliente-hoy-$tag');
      await go(tester, '/entreno', push: false);
      await _snap(tester, 'cliente-entreno-$tag');
      await go(tester, '/hoy', push: false);
      await tap(tester, find.byKey(const Key('start-workout')));
      await _snap(tester, 'cliente-sesion-$tag');
      await go(tester, '/comer', push: false);
      await _snap(tester, 'cliente-comer-$tag');
      await go(tester, '/comer/foto');
      await _snap(tester, 'cliente-foto-$tag');
      await go(tester, '/progreso', push: false);
      await _snap(tester, 'cliente-progreso-$tag');
      await go(tester, '/progreso/checkin');
      await _snap(tester, 'cliente-checkin-$tag');
      await go(tester, '/mensajes', push: false);
      await _snap(tester, 'cliente-mensajes-$tag');
      debugDisableShadows = true;
      sem.dispose();
    });
  }
}

/// Un espacio recién creado: sin plantillas de muestra, solo las que guarde la IA.
class _EmptyShelf extends FakeProRepository {
  @override
  Future<List<LibraryTemplate>> templates() async => List.of(shelf);
}
