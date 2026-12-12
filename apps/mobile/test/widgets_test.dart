import 'dart:convert';
import 'dart:io';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:clock/clock.dart' show Clock, withClock;
import 'package:easygym/app.dart';
import 'package:easygym/core/api/api_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:easygym/core/theme/app_theme.dart';
import 'package:easygym/models/json.dart';
import 'package:easygym/models/training.dart';
import 'package:dio/dio.dart' show FormData;
import 'package:flutter/services.dart';
import 'package:easygym/ui/fx/trend_chart.dart';
import 'package:easygym/ui/progress/photo_viewer.dart';
import 'package:easygym/ui/progress/checkin_screen.dart' show measureFormatter;
import 'package:easygym/ui/progress/progress_tab.dart' show latestMeasures, earliestMeasures;
import 'package:easygym/core/format.dart';
import 'package:easygym/ui/today/today_screen.dart';
import 'package:easygym/ui/fx/motion.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:easygym/ui/common.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:easygym/ui/fx/brand_fx.dart';
import 'package:easygym/ui/fx/kit.dart';
import 'package:easygym/ui/fx/rolling_number.dart';
import 'package:easygym/ui/food/nutrition.dart';
import 'package:easygym/models/diet.dart';
import 'package:material_ui/material_ui.dart';

import 'package:easygym/ui/workout/exercise_sheet.dart' show isMistake;

import 'support/fake_api.dart';
import 'support/harness.dart';

void main() {
  setUpAll(initFormats);

  group('Entrar', () {
    testWidgets('sin sesión da la bienvenida; entrar con la clave mala dice qué pasó y con la buena abre Hoy', (
      tester,
    ) async {
      final api = demoApi();
      final s = await pumpApp(tester, api, signedIn: false);
      // Empezar lleva a los caminos (invitación, profesional, gym o por su cuenta).
      expect(find.byKey(const Key('go-start')), findsOneWidget);
      // TalkBack: cada opción es un botón con su nombre.
      final semantics = tester.ensureSemantics();
      expect(tester.getSemantics(find.byKey(const Key('go-login'))).label, 'Ya tengo cuenta');
      semantics.dispose();
      await tester.tap(find.byKey(const Key('go-login')));
      await settle(tester);
      await tester.enterText(find.byKey(const Key('login-email')), 'lucia@demo.pe');
      await tester.enterText(find.byKey(const Key('login-password')), 'mala');
      await tester.tap(find.byKey(const Key('login-submit')));
      await settle(tester);
      expect(find.text('Correo o contraseña incorrectos.'), findsOneWidget);
      // La contraseña vuelve con el foco y seleccionada: se reescribe sin tocar nada.
      final pass = tester.widget<TextField>(find.byKey(const Key('login-password')));
      expect(pass.focusNode!.hasFocus, isTrue);
      expect(pass.controller!.selection, const TextSelection(baseOffset: 0, extentOffset: 4));

      await tester.enterText(find.byKey(const Key('login-password')), 'demo1234');
      await tester.tap(find.byKey(const Key('login-submit')));
      await settle(tester);
      expect(find.text('Hola, Lucía'), findsOneWidget);
      expect(await s.secure.read('auth.token'), 'tok-123');
    });
  });

  group('Mi cuenta', () {
    Map<String, dynamic> me({bool verified = true, String? image}) {
      final m = fixture('me') as Map<String, dynamic>;
      final user = Map<String, dynamic>.from(m['user'] as Map)
        ..['emailVerified'] = verified
        ..['image'] = image;
      return {...m, 'user': user};
    }

    /// Los avisos se quedan unos segundos: se espera a que se vayan antes de terminar.
    Future<void> toastsGone(WidgetTester tester) => tester.pump(const Duration(seconds: 5));

    Future<void> openProfile(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('profile-button')));
      await settle(tester, 30);
      expect(find.text('Mi cuenta'), findsOneWidget);
    }

    testWidgets('datos: valida el celular, guarda solo si cambió y muestra el correo verificado', (tester) async {
      final api = demoApi()..on('GET', '/api/me', (_) => me());
      api.on('PATCH', '/api/me', (r) => {...(me()['user'] as Map), 'name': r.json['name'], 'phone': r.json['phone']});
      await pumpApp(tester, api);
      await openProfile(tester);
      expect(find.byKey(const Key('email-verified')), findsOneWidget);
      expect(find.byKey(const Key('verify-card')), findsNothing);
      expect(find.byKey(const Key('profile-save')), findsNothing, reason: 'sin cambios no hay botón');

      await reveal(tester, find.byKey(const Key('profile-phone')));
      await tester.enterText(find.byKey(const Key('profile-phone')), '999-abc');
      await settle(tester);
      await tapIn(tester, find.byKey(const Key('profile-save')));
      await settle(tester);
      expect(find.text('Solo números, espacios y un + al inicio.'), findsOneWidget);
      expect(api.calls('PATCH', '/api/me'), isEmpty);

      await reveal(tester, find.byKey(const Key('profile-phone')));
      await tester.enterText(find.byKey(const Key('profile-phone')), '+51 987 654 321');
      await settle(tester);
      await tapIn(tester, find.byKey(const Key('profile-save')));
      await settle(tester, 30);
      expect(api.calls('PATCH', '/api/me').single.json, {'name': 'Lucía Fernández', 'phone': '+51 987 654 321'});
      expect(find.text('Datos guardados'), findsOneWidget);
      expect(find.byKey(const Key('profile-save')), findsNothing, reason: 'guardado: ya no hay cambios');
      await reveal(tester, find.byKey(const Key('email-verified')));
      expect(find.byKey(const Key('email-verified')), findsOneWidget, reason: 'guardar no pierde el estado del correo');
      await toastsGone(tester);
    });

    testWidgets('foto: se elige de la galería, se sube y aparece', (tester) async {
      final api = demoApi()..on('GET', '/api/me', (_) => me());
      api.on('PUT', '/api/me/photo', (_) => {...(me()['user'] as Map), 'image': 'http://10.0.2.2:8787/api/avatars/u/a1.jpg'});
      await pumpApp(tester, api, pickImage: (_) async => UploadImage(bytes: Uint8List.fromList([1, 2, 3]), filename: 'yo.jpg'));
      final semantics = tester.ensureSemantics();
      await openProfile(tester);
      expect(tester.getSemantics(find.byKey(const Key('profile-photo'))).label, 'Agregar foto de perfil');
      await tester.tap(find.byKey(const Key('profile-photo')));
      await settle(tester);
      expect(find.byKey(const Key('photo-remove')), findsNothing, reason: 'sin foto no hay nada que quitar');
      await tester.tap(find.byKey(const Key('photo-gallery')));
      await settle(tester, 30);
      expect(api.calls('PUT', '/api/me/photo').single.body, isA<FormData>());
      expect(find.text('Foto guardada'), findsOneWidget);
      final img = tester.widgetList<Image>(find.byType(Image)).map((i) => i.image).whereType<ResizeImage>().map((r) => r.imageProvider);
      expect(img.whereType<NetworkImage>().map((n) => n.url), contains('http://api.test/api/avatars/u/a1.jpg'));
      expect(tester.getSemantics(find.byKey(const Key('profile-photo'))).label, 'Cambiar foto de perfil');
      semantics.dispose();
      await toastsGone(tester);
    });

    testWidgets('correo sin confirmar: explica y reenvía el enlace', (tester) async {
      final api = demoApi()..on('GET', '/api/me', (_) => me(verified: false));
      api.on('POST', '/api/auth/send-verification-email', (_) => {'status': true});
      await pumpApp(tester, api);
      await openProfile(tester);
      expect(find.byKey(const Key('email-unverified')), findsOneWidget);
      await tapIn(tester, find.byKey(const Key('verify-resend')));
      await settle(tester, 20);
      expect(api.calls('POST', '/api/auth/send-verification-email').single.json, {'email': 'lucia@demo.pe'});
      expect(find.textContaining('Enviado.'), findsOneWidget);
    });

    testWidgets('cambiar contraseña: la actual mala va en su campo; bien, guarda el token nuevo', (tester) async {
      final api = demoApi()..on('GET', '/api/me', (_) => me());
      api.on('POST', '/api/auth/change-password', (r) {
        if (r.json['currentPassword'] != 'demo1234') {
          return const FakeResponse(400, {
            'error': {'code': 'invalid', 'message': 'La contraseña no es correcta.', 'reason': 'INVALID_PASSWORD'},
          });
        }
        return const FakeResponse(200, {'token': 'tok-nuevo'});
      });
      final s = await pumpApp(tester, api);
      await openProfile(tester);
      await scrollTo(tester, find.byKey(const Key('go-password')), const Key('profile-list'));
      await tapIn(tester, find.byKey(const Key('go-password')));
      await settle(tester, 30);
      await reveal(tester, find.byKey(const Key('password-current')));
      await tester.enterText(find.byKey(const Key('password-current')), 'mala');
      await reveal(tester, find.byKey(const Key('password-new')));
      await tester.enterText(find.byKey(const Key('password-new')), 'corta');
      await tapIn(tester, find.byKey(const Key('password-submit')));
      await settle(tester);
      expect(find.text('Usa al menos 8 caracteres.'), findsOneWidget);
      expect(api.calls('POST', '/api/auth/change-password'), isEmpty);

      await reveal(tester, find.byKey(const Key('password-new')));
      await tester.enterText(find.byKey(const Key('password-new')), 'Pesas2026!');
      await tapIn(tester, find.byKey(const Key('password-submit')));
      await settle(tester);
      expect(find.text('No es tu contraseña actual.'), findsOneWidget);

      await reveal(tester, find.byKey(const Key('password-current')));
      await tester.enterText(find.byKey(const Key('password-current')), 'demo1234');
      await tapIn(tester, find.byKey(const Key('password-submit')));
      await settle(tester, 30);
      expect(api.calls('POST', '/api/auth/change-password').last.json['revokeOtherSessions'], isTrue);
      expect(await s.secure.read('auth.token'), 'tok-nuevo');
      expect(find.text('Mi cuenta'), findsOneWidget, reason: 'vuelve a Mi cuenta');
      await toastsGone(tester);
    });

    testWidgets('sesiones: reconoce cada dispositivo, cierra una y luego las demás', (tester) async {
      // A mediodía: "hace 3 h" no cruza la medianoche (de madrugada sería "ayer").
      await withClock(Clock.fixed(DateTime(2026, 12, 10, 12)), () async {
        Map<String, Object> session(String id, String ua, Duration ago) => {
          'id': id,
          'token': 'tk-$id',
          'userAgent': ua,
          'createdAt': DateTime(2026, 12, 10, 12).subtract(ago).toUtc().toIso8601String(),
          'updatedAt': DateTime(2026, 12, 10, 12).subtract(ago).toUtc().toIso8601String(),
        };
        final api = demoApi()..on('GET', '/api/me', (_) => me());
        api
          ..on('GET', '/api/auth/list-sessions', (_) => [
            session('s1', 'RutinaClub/1.0.0 (Android 14; Pixel 7)', const Duration(minutes: 2)),
            session('s2', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36', const Duration(hours: 3)),
            session('s3', 'easyGym/1.0.0 (Android 13; Samsung SM-A546E)', const Duration(days: 4)),
          ])
          ..on('GET', '/api/auth/get-session', (_) => {'session': {'id': 's1'}, 'user': {}})
          ..on('POST', '/api/auth/revoke-session', (_) => {'status': true})
          ..on('POST', '/api/auth/revoke-other-sessions', (_) => {'status': true});
        await pumpApp(tester, api);
        await openProfile(tester);
        await scrollTo(tester, find.byKey(const Key('go-sessions')), const Key('profile-list'));
        await tapIn(tester, find.byKey(const Key('go-sessions')));
        await settle(tester, 30);
        expect(find.descendant(of: find.byKey(const Key('session-current')), matching: find.text('Pixel 7')), findsOneWidget);
        expect(find.text('Este teléfono'), findsOneWidget);
        expect(find.text('Chrome'), findsOneWidget);
        expect(find.textContaining('Panel web en Windows · Activa hace 3 h'), findsOneWidget);
        expect(find.text('Samsung SM-A546E'), findsOneWidget);

        await tapIn(tester, find.byKey(const Key('session-close-s2')));
        await settle(tester, 20);
        expect(api.calls('POST', '/api/auth/revoke-session').single.json, {'token': 'tk-s2'});
        expect(find.text('Chrome'), findsNothing);

        await tapIn(tester, find.byKey(const Key('sessions-close-others')));
        await settle(tester);
        await tapIn(tester, find.text('Cerrar').last);
        await settle(tester, 20);
        expect(api.calls('POST', '/api/auth/revoke-other-sessions'), hasLength(1));
        expect(find.byKey(const Key('sessions-only-here')), findsOneWidget);
        await toastsGone(tester);
      });
    });

    testWidgets('eliminar: dueño de una organización lo dice; contraseña mala en su campo; bien, sale', (tester) async {
      var owner = true;
      final api = demoApi()..on('GET', '/api/me', (_) => me());
      api.on('POST', '/api/auth/delete-user', (r) {
        if (r.json['password'] != 'demo1234') {
          return const FakeResponse(400, {
            'error': {'code': 'invalid', 'message': 'La contraseña no es correcta.', 'reason': 'INVALID_PASSWORD'},
          });
        }
        if (owner) {
          return const FakeResponse(409, {
            'error': {
              'code': 'conflict',
              'message': 'Antes de eliminar tu cuenta, pasa la organización a otra persona o elimínala.',
              'reason': 'OWNS_ORGANIZATIONS',
              'details': {
                'orgs': [{'id': 'o1', 'name': 'Gym Titan'}],
              },
            },
          });
        }
        return {'success': true};
      });
      PackageInfo.setMockInitialValues(
        appName: 'Rutina Club',
        packageName: 'com.rutinaclub.app',
        version: '1.0.0',
        buildNumber: '1',
        buildSignature: '',
      );
      final s = await pumpApp(tester, api);
      await openProfile(tester);
      await scrollTo(tester, find.byKey(const Key('go-delete')), const Key('profile-list'));
      // Al pie, el nombre de la app con su versión.
      await scrollTo(tester, find.byKey(const Key('app-version')), const Key('profile-list'));
      expect(find.text('Versión 1.0.0'), findsOneWidget);
      expect(tester.widget<Semantics>(find.byKey(const Key('app-version'))).properties.label, 'Rutina Club 1.0.0');
      await scrollTo(tester, find.byKey(const Key('go-delete')), const Key('profile-list'));
      await tapIn(tester, find.byKey(const Key('go-delete')));
      await settle(tester, 30);
      expect(find.text('Se borra'), findsOneWidget);

      Future<void> attempt(String password) async {
        await reveal(tester, find.byKey(const Key('delete-password')));
        await tester.enterText(find.byKey(const Key('delete-password')), password);
        await scrollTo(tester, find.byKey(const Key('delete-submit')), const Key('form-list'));
        await tapIn(tester, find.byKey(const Key('delete-submit')));
        await settle(tester);
        await tapIn(tester, find.text('Eliminar'));
        await settle(tester, 30);
      }

      await attempt('mala');
      expect(find.text('No es tu contraseña.'), findsOneWidget);
      await attempt('demo1234');
      expect(find.textContaining('Eres dueño de Gym Titan'), findsOneWidget);
      expect(await s.secure.read('auth.token'), 'tok-123', reason: 'sigue con sesión');

      owner = false;
      await attempt('demo1234');
      expect(await s.secure.read('auth.token'), isNull);
      // La entrada se despide una vez (en su hoja, sin un aviso que tape el logo) y luego da la bienvenida.
      expect(find.byKey(const Key('farewell')), findsOneWidget);
      expect(find.text('Tu cuenta se eliminó'), findsOneWidget);
      expect(find.text('Hasta pronto.'), findsOneWidget);
      await tapIn(tester, find.byKey(const Key('farewell-ok')));
      await settle(tester);
      expect(find.byKey(const Key('go-login')), findsOneWidget);
    });

    testWidgets('cerrar sesión pide confirmar', (tester) async {
      final api = demoApi();
      final s = await pumpApp(tester, api);
      await openProfile(tester);
      await scrollTo(tester, find.byKey(const Key('sign-out')), const Key('profile-list'));
      await tester.tap(find.byKey(const Key('sign-out')));
      await settle(tester);
      await tester.tap(find.text('Quedarme'));
      await settle(tester);
      expect(await s.secure.read('auth.token'), 'tok-123');
      await tester.tap(find.byKey(const Key('sign-out')));
      await settle(tester);
      await tester.tap(find.text('Cerrar sesión').last);
      await settle(tester, 30);
      expect(find.byKey(const Key('go-login')), findsOneWidget);
      expect(await s.secure.read('auth.token'), isNull);
    });
  });

  group('Entrar, crear cuenta e invitación', () {
    Map<String, dynamic> meJson() => fixture('me') as Map<String, dynamic>;
    Map<String, dynamic> karlaOrg() =>
        (meJson()['memberships'] as List).cast<Map<String, dynamic>>()[1]['org'] as Map<String, dynamic>;
    Map<String, dynamic> invitation({String status = 'pending', String email = 'ana@correo.pe', String role = 'client'}) => {
      'id': 'inv-1',
      'email': email,
      'role': role,
      'status': status,
      // Al mediodía de dentro de 6 días: "now + 6 días 2 h" cruzaba la medianoche después de las 22:00.
      'expiresAt': () {
        final n = DateTime.now();
        return DateTime(n.year, n.month, n.day + 6, 12).toUtc().toIso8601String();
      }(),
      'org': {'name': 'Coach Karla', 'kind': 'trainer', 'brand': karlaOrg()['brand']},
      if (status == 'pending') 'invitedBy': {'name': 'Karla Mendoza', 'image': null},
    };

    /// Una persona nueva: sin organizaciones hasta aceptar la invitación.
    FakeApi newcomerApi({String status = 'pending', String email = 'ana@correo.pe'}) {
      final api = demoApi();
      var joined = false;
      final ana = {'id': 'u-ana', 'name': 'Ana Torres', 'email': 'ana@correo.pe', 'phone': null, 'image': null};
      api
        ..on(
          'GET',
          '/api/me',
          (_) => {
            'user': ana,
            'memberships': joined ? [(meJson()['memberships'] as List)[1]] : [],
          },
        )
        ..on('POST', '/api/auth/sign-up/email', (r) {
          if (r.json['email'] == 'lucia@demo.pe') {
            // Como responde la API: error traducido y el código original en `reason`.
            return const FakeResponse(409, {
              'error': {
                'code': 'conflict',
                'message': 'Ya existe una cuenta con ese correo. Usa otro o inicia sesión.',
                'reason': 'USER_ALREADY_EXISTS_USE_ANOTHER_EMAIL',
              },
            });
          }
          return const FakeResponse(200, {'token': 'tok-ana'}, {'set-auth-token': 'tok-ana'});
        })
        ..on('GET', '/api/public/invitations/inv-1', (_) => invitation(status: status, email: email))
        ..on('POST', '/api/invitations/inv-1/accept', (r) {
          if (r.headers['authorization'] != null && email != 'ana@correo.pe') {
            return const FakeResponse(403, {
              'error': {'code': 'forbidden', 'message': 'Esta invitación es para otra@correo.pe. Entra con ese correo.'},
            });
          }
          joined = true;
          return {'org': karlaOrg()};
        });
      return api;
    }

    /// Abre un enlace como lo haría Android (la ruta llega a go_router).
    Future<void> openLink(WidgetTester tester, String link) async {
      ProviderScope.containerOf(tester.element(find.byType(EasyGymApp))).read(routerProvider).go(link);
      await settle(tester, 30);
    }

    testWidgets('entrar valida en el campo antes de llamar al servidor', (tester) async {
      final api = demoApi();
      await pumpApp(tester, api, signedIn: false);
      await tester.tap(find.byKey(const Key('go-login')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('login-submit')));
      await settle(tester);
      expect(find.text('Escribe tu correo.'), findsOneWidget);
      expect(find.text('Escribe tu contraseña.'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('login-email')), 'lucia@demo');
      await tester.enterText(find.byKey(const Key('login-password')), 'x');
      await tester.tap(find.byKey(const Key('login-submit')));
      await settle(tester);
      expect(find.text('Ese correo no parece válido.'), findsOneWidget);
      expect(api.requests.where((r) => r.path.startsWith('/api/auth')), isEmpty);
      // Atrás vuelve a la bienvenida (no sale de la app).
      await tester.tap(find.byKey(const Key('entry-back')));
      await settle(tester);
      expect(find.byKey(const Key('go-start')), findsOneWidget);
    });

    testWidgets('olvidé mi contraseña: pide el enlace con el correo ya escrito y dice adónde llegó', (tester) async {
      final api = demoApi()..on('POST', '/api/auth/request-password-reset', (_) => {'status': true});
      await pumpApp(tester, api, signedIn: false);
      await tester.tap(find.byKey(const Key('go-login')));
      await settle(tester);
      await tester.enterText(find.byKey(const Key('login-email')), 'lucia@demo.pe');
      await tester.tap(find.byKey(const Key('go-forgot')));
      await settle(tester);
      expect(tester.widget<TextField>(find.byKey(const Key('forgot-email'))).controller!.text, 'lucia@demo.pe');
      await tester.tap(find.byKey(const Key('forgot-submit')));
      await settle(tester);
      expect(api.calls('POST', '/api/auth/request-password-reset').single.json, {'email': 'lucia@demo.pe'});
      expect(find.byKey(const Key('forgot-sent')), findsOneWidget);
      expect(find.text('Revisa tu correo.'), findsOneWidget);
      expect(find.textContaining('lucia@demo.pe', findRichText: true), findsOneWidget);
      // Reenviar espera su turno.
      expect(find.textContaining(RegExp(r'Reenviar en 0:[23]\d')), findsOneWidget);
      expect(tester.widget<TextButton>(find.byKey(const Key('forgot-resend'))).onPressed, isNull);
      await tester.tap(find.byKey(const Key('forgot-back')));
      await settle(tester);
      expect(tester.widget<TextField>(find.byKey(const Key('login-email'))).controller!.text, 'lucia@demo.pe');
    });

    testWidgets('crear cuenta: medidor de la clave y correo ya usado con atajo a Entrar', (tester) async {
      final api = newcomerApi();
      await pumpApp(tester, api, signedIn: false);
      await tapIn(tester, find.byKey(const Key('go-start')));
      await settle(tester);
      await tapIn(tester, find.byKey(const Key('go-signup')));
      await settle(tester);
      expect(find.text('Al menos 8 caracteres'), findsOneWidget);
      await reveal(tester, find.byKey(const Key('signup-password')));
      await tester.enterText(find.byKey(const Key('signup-password')), 'abc');
      await settle(tester, 4);
      expect(find.text('Al menos 8 caracteres (faltan 5)'), findsOneWidget, reason: 'completo, sin cortar');
      expect(find.byIcon(Icons.check_circle_rounded), findsNothing);
      await reveal(tester, find.byKey(const Key('signup-password')));
      await tester.enterText(find.byKey(const Key('signup-password')), 'Pesas2026!x!');
      await settle(tester, 4);
      expect(find.text('Al menos 8 caracteres'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget, reason: 'cumplido: check verde');
      expect(find.text('Fuerte'), findsOneWidget);

      await reveal(tester, find.byKey(const Key('signup-name')));
      await tester.enterText(find.byKey(const Key('signup-name')), 'Lucía Fernández');
      await reveal(tester, find.byKey(const Key('signup-email')));
      await tester.enterText(find.byKey(const Key('signup-email')), 'lucia@demo.pe');
      await tapIn(tester, find.byKey(const Key('signup-submit')));
      await settle(tester);
      expect(find.text('Ya hay una cuenta con ese correo.'), findsOneWidget);
      await tapIn(tester, find.descendant(of: find.byKey(const Key('auth-error')), matching: find.text('Entrar')));
      await settle(tester);
      expect(tester.widget<TextField>(find.byKey(const Key('login-email'))).controller!.text, 'lucia@demo.pe');
    });

    testWidgets('enlace de invitación: la marca y quién invita, un botón, solo nombre y contraseña, y entra directo', (
      tester,
    ) async {
      final api = newcomerApi();
      final s = await pumpApp(tester, api, signedIn: false);
      await openLink(tester, 'https://app.rutinaclub.com/invitacion/inv-1');
      expect(find.byKey(const Key('invitation-card')), findsOneWidget);
      expect(find.text('Coach Karla'), findsOneWidget);
      expect(find.text('ENTRENADOR'), findsOneWidget);
      expect(find.text('Te invita Karla Mendoza', findRichText: true), findsOneWidget);
      expect(find.text('Vence en 6 días'), findsOneWidget);
      expect(
        BrandColors.read(tester.element(find.byKey(const Key('invitation-card')))).dark,
        isTrue,
        reason: 'la pantalla toma la marca (oscura) de Coach Karla',
      );
      final semantics = tester.ensureSemantics();
      expect(tester.getSemantics(find.byKey(const Key('invitation-accept'))).label, 'Unirme a Coach Karla');
      semantics.dispose();

      await tester.tap(find.byKey(const Key('invitation-accept')));
      await settle(tester);
      final email = tester.widget<TextField>(find.byKey(const Key('signup-email')));
      expect(email.controller!.text, 'ana@correo.pe');
      expect(email.readOnly, isTrue);
      expect(find.text('Solo falta tu nombre'), findsOneWidget);
      // Atrás vuelve a la invitación, no sale.
      await tester.tap(find.byKey(const Key('entry-back')));
      await settle(tester);
      expect(find.byKey(const Key('invitation-accept')), findsOneWidget);
      await tester.tap(find.byKey(const Key('invitation-accept')));
      await settle(tester);

      await tester.enterText(find.byKey(const Key('signup-name')), 'Ana Torres');
      await tester.enterText(find.byKey(const Key('signup-password')), 'pesas2026');
      await tester.tap(find.byKey(const Key('signup-submit')));
      // Al entrar la sesión cambia y el formulario se vuelve a montar: ningún campo toma el foco
      // (en el teléfono, el teclado saltaba sobre la celebración y sobre Inicio).
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>(), isNull);
      }
      expect(find.text('¡Ya eres parte de Coach Karla!'), findsOneWidget);
      // El primer cuadro de Hoy ya tiene la marca (oscura) de Coach Karla: sin pasar por el tema claro.
      for (var i = 0; i < 60 && find.text('Hola, Ana').evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(BrandColors.read(tester.element(find.text('Hola, Ana'))).dark, isTrue);
      await settle(tester, 40);

      final order = [for (final r in api.requests) '${r.method} ${r.path}'];
      expect(order.indexOf('POST /api/invitations/inv-1/accept'), lessThan(order.lastIndexOf('GET /api/me')));
      expect(api.calls('POST', '/api/auth/sign-up/email').single.json, {
        'name': 'Ana Torres',
        'email': 'ana@correo.pe',
        'password': 'pesas2026',
      });
      expect(find.text('Hola, Ana'), findsOneWidget);
      expect(find.byKey(const Key('noorg-invite')), findsNothing, reason: 'no pasa por "sin gym"');
      expect(await s.secure.read('auth.token'), 'tok-ana');
    });

    testWidgets('el esquema propio rutinaclub:// abre la misma invitación', (tester) async {
      final api = newcomerApi();
      await pumpApp(tester, api, signedIn: false);
      await openLink(tester, 'rutinaclub://invitacion/inv-1');
      expect(find.byKey(const Key('invitation-accept')), findsOneWidget);
      expect(api.calls('GET', '/api/public/invitations/inv-1'), hasLength(1));
    });

    testWidgets('si ya tiene cuenta con ese correo, crear cuenta pasa a pedir solo la contraseña', (tester) async {
      final api = newcomerApi(email: 'lucia@demo.pe');
      await pumpApp(tester, api, signedIn: false);
      await openLink(tester, '/invitacion/inv-1');
      await tester.tap(find.byKey(const Key('invitation-accept')));
      await settle(tester);
      await tester.enterText(find.byKey(const Key('signup-name')), 'Lucía');
      await tester.enterText(find.byKey(const Key('signup-password')), 'pesas2026');
      await tester.tap(find.byKey(const Key('signup-submit')));
      await settle(tester);
      expect(find.text('Entra para unirte'), findsOneWidget);
      expect(find.text('Ya tienes una cuenta con lucia@demo.pe. Escribe tu contraseña para unirte.'), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(const Key('login-email'))).controller!.text, 'lucia@demo.pe');
    });

    testWidgets('entrar a una invitación ajena no deja la sesión a medias', (tester) async {
      final api = newcomerApi(email: 'otra@correo.pe');
      final s = await pumpApp(tester, api, signedIn: false);
      await openLink(tester, '/invitacion/inv-1');
      await tester.tap(find.byKey(const Key('invitation-login')));
      await settle(tester);
      final email = tester.widget<TextField>(find.byKey(const Key('login-email')));
      expect(email.controller!.text, 'otra@correo.pe');
      expect(email.readOnly, isTrue, reason: 'es el correo de la invitación');
      await tester.enterText(find.byKey(const Key('login-password')), 'demo1234');
      await tester.tap(find.byKey(const Key('login-submit')));
      await settle(tester);
      expect(find.text('Esta invitación es para otra@correo.pe. Entra con ese correo.'), findsOneWidget);
      expect(find.byKey(const Key('login-submit')), findsOneWidget);
      expect(await s.secure.read('auth.token'), isNull);
    });

    testWidgets('código a mano: valida, busca y con sesión sin gym une, celebra y abre Hoy', (tester) async {
      final api = newcomerApi();
      await pumpApp(tester, api);
      expect(find.text('Hola, Ana'), findsOneWidget);
      expect(find.text('ana@correo.pe'), findsOneWidget, reason: 'el correo con el que deben invitarte');
      await tapIn(tester, find.byKey(const Key('noorg-invite')));
      await settle(tester);
      await reveal(tester, find.byKey(const Key('invitation-code')));
      await tester.enterText(find.byKey(const Key('invitation-code')), 'basura con espacios');
      await tapIn(tester, find.byKey(const Key('invitation-search')));
      await settle(tester);
      expect(find.text('Eso no parece un enlace de invitación.'), findsOneWidget);
      await reveal(tester, find.byKey(const Key('invitation-code')));
      await tester.enterText(find.byKey(const Key('invitation-code')), 'https://app.rutinaclub.com/invitacion/inv-1');
      await tapIn(tester, find.byKey(const Key('invitation-search')));
      await settle(tester, 30);
      await tapIn(tester, find.byKey(const Key('invitation-accept')));
      await settle(tester, 10);
      expect(find.text('¡Ya eres parte de Coach Karla!'), findsOneWidget);
      await settle(tester, 60);
      expect(find.byKey(const Key('invitation-card')), findsNothing);
      expect(find.text('Coach Karla'), findsWidgets);
    });

    testWidgets('Hoy de alguien que recién llega: sin racha en cero y con su primer paso', (tester) async {
      final api = demoApi();
      final plan = Map<String, dynamic>.from(fixture('plan') as Map)..['streakDays'] = 0;
      api
        ..on('GET', '/api/me/plan', (_) => plan)
        ..on('GET', '/api/checkins', (_) => []);
      await pumpApp(tester, api);
      expect(find.byKey(const Key('streak')), findsNothing, reason: 'sin "0 días" que desanime');
      expect(find.byKey(const Key('first-step')), findsOneWidget);
      expect(find.byKey(const Key('checkin-reminder')), findsNothing, reason: 'sin repetir el aviso pequeño');
      await tapIn(tester, find.text('Hacer mi primer check-in'));
      await settle(tester);
      expect(find.byKey(const Key('checkin-list')), findsOneWidget);
    });

    testWidgets('invitación vencida: lo dice y no ofrece unirse', (tester) async {
      final api = newcomerApi(status: 'expired');
      await pumpApp(tester, api, signedIn: false);
      await tapIn(tester, find.byKey(const Key('go-start')));
      await settle(tester);
      await tapIn(tester, find.byKey(const Key('go-invitation')));
      await settle(tester);
      await reveal(tester, find.byKey(const Key('invitation-code')));
      await tester.enterText(find.byKey(const Key('invitation-code')), 'inv-1');
      await tapIn(tester, find.byKey(const Key('invitation-search')));
      await settle(tester, 30);
      expect(find.text('Esta invitación venció. Pide una nueva a Coach Karla.'), findsOneWidget);
      expect(find.byKey(const Key('invitation-accept')), findsNothing);
      expect(find.byKey(const Key('invitation-inviter')), findsNothing, reason: 'vencida no muestra quién invitó');
    });

    testWidgets('con el teclado el botón queda a la vista; al cerrarlo el título no se ve doble', (tester) async {
      final api = newcomerApi();
      await pumpApp(tester, api, signedIn: false);
      await tester.binding.setSurfaceSize(const Size(412, 915));
      await tester.tap(find.byKey(const Key('go-login')));
      await settle(tester);
      tester.view.viewInsets = FakeViewPadding(bottom: 330 * tester.view.devicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      await settle(tester);
      // El botón principal queda fijo sobre el teclado, a la vista.
      expect(tester.getRect(find.byKey(const Key('login-submit'))).bottom, lessThanOrEqualTo(915 - 330));
      expect(find.byKey(const Key('login-submit')).hitTestable(), findsOneWidget);

      // Opacidad efectiva de cada título "Hola de nuevo." (las de la cabecera que se va y la que llega).
      List<double> visibles() => [
        for (final e in find.byWidgetPredicate((w) => w is Text && w.data?.replaceAll('\n', ' ') == 'Hola de nuevo.').evaluate())
          [
            for (final f in find.ancestor(of: find.byWidget(e.widget), matching: find.byType(FadeTransition)).evaluate())
              (f.widget as FadeTransition).opacity.value,
          ].fold<double>(1, (a, b) => a * b),
      ].where((o) => o > 0.02).toList();

      tester.view.resetViewInsets();
      for (var t = 0; t < 30; t++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(visibles().length, lessThanOrEqualTo(1), reason: 'cuadro $t: dos cabeceras encimadas');
      }
      await settle(tester);
      expect(visibles().length, 1);

      final sheet = find.ancestor(of: find.byKey(const Key('entry-sheet')), matching: find.byType(Container)).first;
      final card = ((tester.widget<Container>(sheet).decoration) as BoxDecoration).color;
      final scaffold = find.ancestor(of: find.byKey(const Key('entry-sheet')), matching: find.byType(Scaffold)).first;
      expect(tester.widget<Scaffold>(scaffold).backgroundColor, card, reason: 'bajo la hoja va su mismo color');
    });

    testWidgets('a 360×640 con el teclado abierto nada se desborda', (tester) async {
      final api = newcomerApi()..on('POST', '/api/auth/request-password-reset', (_) => {'status': true});
      await pumpApp(tester, api, signedIn: false);
      await tester.binding.setSurfaceSize(const Size(360, 640));
      tester.view.viewInsets = FakeViewPadding(bottom: 290 * tester.view.devicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      await settle(tester);
      Future<void> step(String key) async {
        await tester.tap(find.byKey(Key(key)));
        await settle(tester);
      }

      await step('go-login');
      expect(find.byKey(const Key('login-submit')), findsOneWidget);
      await step('entry-back');
      await step('go-start');
      await tester.ensureVisible(find.byKey(const Key('go-signup')));
      await settle(tester, 4);
      await step('go-signup');
      await step('entry-back');
      await step('entry-back');
      await step('go-login');
      await tester.ensureVisible(find.byKey(const Key('go-forgot')));
      await step('go-forgot');
      await openLink(tester, '/invitacion/inv-1');
      await tester.ensureVisible(find.byKey(const Key('invitation-accept')));
      await step('invitation-accept');
      expect(find.byKey(const Key('signup-name')), findsOneWidget);
    });
  });

  group('Hoy', () {
    testWidgets('saludo, racha, entrenamiento del día, calorías y check-in', (tester) async {
      final api = demoApi();
      await pumpApp(tester, api);
      final plan = Plan.fromJson(asJson(fixture('plan')));
      expect(find.text('Hola, Lucía'), findsOneWidget);
      expect(find.bySemanticsLabel('${plan.streakDays} días'), findsOneWidget, reason: 'la racha rueda como odómetro');
      expect(find.text('Gym Titan'), findsOneWidget);
      expect(find.text(plan.nextDay!.name), findsWidgets);
      expect(find.text('Empezar entrenamiento'), findsOneWidget);
      expect(find.text('Dieta de hoy'), findsOneWidget);
      expect(find.text('Foto del plato'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('checkin-reminder')));
      await settle(tester);
      expect(find.text('Check-in semanal'), findsOneWidget);
      // Todo pedido lleva la organización activa.
      expect(api.calls('GET', '/api/me/plan').first.headers['X-Org-Id'], isNotNull);
    });

    testWidgets('rutina nueva que empieza el lunes: dice cuándo, no ofrece entrenarla hoy', (tester) async {
      await withClock(Clock.fixed(DateTime(2026, 12, 11, 12)), () async {
        final api = demoApi();
        final plan = Map<String, dynamic>.from(fixture('plan') as Map);
        plan['routine'] = Map<String, dynamic>.from(plan['routine'] as Map)..['startDate'] = '2026-12-14';
        api.on('GET', '/api/me/plan', (_) => plan);
        await pumpApp(tester, api);
        expect(find.byKey(const Key('routine-starts-later')), findsOneWidget);
        expect(find.text('EMPIEZA EL LUNES 14 DE DICIEMBRE'), findsOneWidget);
        expect(find.text('Empezar entrenamiento'), findsNothing);
      });
    });

    testWidgets('al bajar aparece el vidrio bajo la barra de estado', (tester) async {
      await pumpApp(tester, demoApi());
      Finder glass() => find.descendant(of: find.byType(StatusBarVeil), matching: find.byType(BackdropFilter));
      expect(glass(), findsNothing, reason: 'arriba del todo no hay velo');
      await tester.drag(find.text('Hola, Lucía'), const Offset(0, -300));
      await settle(tester);
      expect(glass(), findsOneWidget);
    });

    testWidgets('cambiar de organización cambia la marca y el modo oscuro', (tester) async {
      final api = demoApi();
      await pumpApp(tester, api);
      BuildContext ctx() => tester.element(find.text('Hola, Lucía'));
      expect(Theme.of(ctx()).brightness, Brightness.light);
      expect(BrandColors.read(ctx()).fill, hexColor('#ff5a1f'));

      await tester.tap(find.byKey(const Key('org-chip')));
      await settle(tester);
      await tester.tap(find.text('Coach Karla').last);
      await settle(tester);
      expect(find.text('Coach Karla'), findsOneWidget);
      expect(Theme.of(ctx()).brightness, Brightness.dark);
      expect(Theme.of(ctx()).scaffoldBackgroundColor, const Color(0xff111111));
      expect(BrandColors.read(ctx()).fill, hexColor('#db2777'));
      final orgId = (((fixture('me') as Map)['memberships'] as List)[1] as Map)['org']['id'];
      expect(api.requests.last.headers['X-Org-Id'], orgId);
    });

    testWidgets('cambiar de pestaña: la nueva entra sobre la anterior, sin cuadro vacío', (tester) async {
      final api = demoApi();
      await pumpApp(tester, api);
      // Las entradas de Hoy que están en cascada (envueltas en su animación).
      Iterable<Element> cascading() => find
          .descendant(of: find.byType(TodayScreen), matching: find.byType(Entrance))
          .evaluate()
          .where((e) {
            Widget? child;
            e.visitChildElements((c) => child = c.widget);
            return child is Animate;
          });
      expect(cascading(), isNotEmpty, reason: 'al abrir la app Hoy entra en cascada');
      await tester.tap(find.text('Mensajes').last);
      await settle(tester, 30);
      expect(find.byKey(const Key('message-input')), findsOneWidget);

      await tester.tap(find.text('Hoy').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      // Desde el primer cuadro: el fondo opaco de Hoy tapa a Mensajes (nunca dos textos encimados)
      // y su contenido ya está, desde un 35 % (nunca un cuadro vacío).
      expect(find.text('Hola, Lucía'), findsOneWidget, reason: 'Hoy ya está entrando');
      final route = find.ancestor(of: find.byType(TodayScreen), matching: find.byType(Stack)).last;
      expect(find.descendant(of: route, matching: find.byType(BrandBackdrop)), findsWidgets, reason: 'su fondo, opaco');
      final fade = tester.widget<FadeTransition>(
        find.ancestor(of: find.byType(TodayScreen), matching: find.byType(FadeTransition)).first,
      );
      expect(fade.opacity.value, inInclusiveRange(0.35, 0.99), reason: 'el contenido a medio aparecer');
      expect(cascading(), isEmpty, reason: 'entra ya armado: la transición es su entrada');
      await settle(tester, 30);
      expect(find.byKey(const Key('message-input')), findsNothing, reason: 'al terminar solo queda Hoy');
      expect(find.text('Hola, Lucía'), findsOneWidget);

      // Volver a Mensajes: el hilo de la vez anterior se ve ya en la transición (sin esqueleto) y
      // se pone al día por debajo.
      final userId = ((fixture('me') as Map)['user'] as Map)['id'] as String;
      final loads = api.calls('GET', '/api/threads/$userId/messages').length;
      await tester.tap(find.text('Mensajes').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byKey(const Key('message-list')), findsOneWidget);
      await settle(tester, 30);
      expect(api.calls('GET', '/api/threads/$userId/messages').length, loads + 1);
      expect(find.byKey(const Key('message-list')), findsOneWidget);
    });

    testWidgets('volver a una pestaña ya vista: cifras, anillos y barras quietos', (tester) async {
      await pumpApp(tester, demoApi());
      const tabs = ['Hoy', 'Entreno', 'Comer', 'Progreso', 'Mensajes'];
      // Primera vuelta: cada pestaña muestra sus valores por primera vez (ruedan).
      Shown.starts = 0;
      for (final t in tabs.skip(1)) {
        await tester.tap(find.text(t).last);
        await settle(tester, 30);
      }
      expect(Shown.starts, greaterThan(0), reason: 'lo nuevo sí rueda');
      expect(find.byType(RollingNumber), findsNothing, reason: 'Mensajes no tiene cifras');

      // Segunda vuelta, en los dos sentidos: todo ya se vio y nada cambió.
      Shown.starts = 0;
      for (final t in [...tabs, ...tabs.reversed]) {
        await tester.tap(find.text(t).last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        if (t == 'Hoy') {
          expect(find.byKey(const Key('streak')), findsOneWidget);
        }
        await settle(tester, 30);
      }
      expect(Shown.starts, 0, reason: 'al volver, la racha, las kcal, el peso y las barras aparecen quietos');
    });

    testWidgets('sin red abre con lo guardado', (tester) async {
      final api = demoApi();
      final s = await pumpApp(tester, api);
      expect(find.text('Hola, Lucía'), findsOneWidget);
      // Segunda vez, sin red: usa la caché del teléfono.
      api.offline = true;
      await tester.pumpWidget(const SizedBox());
      await pumpApp(tester, api, local: s.local);
      expect(find.text('Hola, Lucía'), findsOneWidget);
      expect(find.text('Empezar entrenamiento'), findsOneWidget);
    });
  });

  group('Entrenar', () {
    late Plan plan;
    late RoutineDay day;
    setUp(() {
      plan = Plan.fromJson(asJson(fixture('plan')));
      day = plan.nextDay!;
    });

    Map<String, dynamic> workout(String id, {List<Object?> sets = const []}) => {
      'id': id,
      'clientId': 'u1',
      'routineDayId': day.id,
      'dayName': day.name,
      'startedAt': DateTime.now().toIso8601String(),
      'finishedAt': null,
      'sets': sets,
    };

    testWidgets('series prellenadas, marcar hecha, descanso, sin red y resumen', (tester) async {
      final api = demoApi();
      final re = day.exercises.first;
      api
        ..on(
          'POST',
          '/api/workouts',
          (_) => workout(
            'w1',
            sets: [
              {
                'id': 's1',
                'routineExerciseId': re.id,
                'exerciseId': re.exercise.id,
                'setNumber': 1,
                'weightKg': null,
                'reps': null,
                'done': false,
                'previous': {'weightKg': 40, 'reps': 8},
              },
            ],
          ),
        )
        ..on(
          'GET',
          '/api/exercises/${re.exercise.id}/history',
          (_) => {
            'record': {'weightKg': 45, 'reps': 6, 'date': '2026-12-01'},
            'sessions': [],
          },
        )
        ..on('PUT', '/api/workouts/w1/sets', (_) => workout('w1'))
        ..on('POST', '/api/workouts/w1/finish', (_) => workout('w1'));
      await pumpApp(tester, api);
      await tapIn(tester, find.byKey(const Key('start-workout')));
      await settle(tester);

      expect(find.text(re.exercise.name), findsWidgets);
      expect(find.text('Récord 45 kg'), findsOneWidget);
      expect(find.text('40 × 8'), findsOneWidget, reason: 'la vez anterior');
      final kg = tester.widget<TextField>(
        find.descendant(of: find.byKey(Key('kg-${re.id}-1')), matching: find.byType(TextField)),
      );
      expect(kg.controller!.text, '40');

      // Subo el peso y marco la serie: empieza el descanso y se envía.
      await tester.enterText(find.descendant(of: find.byKey(Key('kg-${re.id}-1')), matching: find.byType(TextField)), '47.5');
      // Se completa manteniendo el ✓.
      await hold(tester, find.byKey(Key('done-${re.id}-1')));
      await settle(tester);
      await reveal(tester, find.byKey(const Key('rest-bar')));
      expect(find.byKey(const Key('rest-bar')), findsOneWidget);
      expect(find.text('Descanso'), findsOneWidget);
      expect(find.text('Récord'), findsOneWidget, reason: '47.5 supera 45');
      expect(find.text('Nuevo récord 47.5 kg'), findsOneWidget, reason: 'la etiqueta de arriba muestra el récord nuevo');
      final put = api.calls('PUT', '/api/workouts/w1/sets').last.json['sets'] as List;
      expect(put.firstWhere((s) => (s as Map)['setNumber'] == 1 && s['routineExerciseId'] == re.id)['weightKg'], 47.5);

      // El descanso cuenta hacia atrás y vibra al terminar.
      final vibrations = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') vibrations.add(call);
        return null;
      });
      await tester.pump(Duration(seconds: re.restSeconds + 1));
      await tester.pump(const Duration(milliseconds: 500));
      await settle(tester, 6);
      expect(find.byKey(const Key('rest-bar')), findsNothing);
      expect(vibrations, isNotEmpty);

      // Sin red a mitad: se guarda local y avisa.
      api.offline = true;
      await hold(tester, find.byKey(Key('done-${re.id}-2')));
      await settle(tester);
      await reveal(tester, find.byKey(const Key('offline-notice')));
      expect(find.byKey(const Key('offline-notice')), findsOneWidget);
      await tapIn(tester, find.byKey(const Key('skip-rest')));
      await settle(tester);

      // Vuelve la red y termina con resumen.
      api.offline = false;
      await scrollTo(tester, find.byKey(const Key('finish-workout')), const Key('session-list'));
      await settle(tester);
      await tapIn(tester, find.byKey(const Key('finish-workout')));
      await settle(tester);
      await tapIn(tester, find.text('Terminar'));
      await settle(tester);
      expect(find.text('¡Sesión terminada!'), findsOneWidget);
      expect(find.textContaining('Nuevo récord en ${re.exercise.name}'), findsOneWidget);
      expect(api.calls('POST', '/api/workouts/w1/finish'), hasLength(1));
      final last = api.calls('PUT', '/api/workouts/w1/sets').last.json['sets'] as List;
      expect(last.where((s) => (s as Map)['done'] == true), hasLength(2));
      final plansBefore = api.calls('GET', '/api/me/plan').length;
      await tapIn(tester, find.text('Listo'));
      await settle(tester);
      // De vuelta en Hoy, el plan (semana, racha, día siguiente) se pide de nuevo.
      expect(find.text('Hola, Lucía'), findsOneWidget);
      expect(api.calls('GET', '/api/me/plan').length, greaterThan(plansBefore));
    });

    testWidgets('atrás durante el descanso cierra el descanso y sigue en la sesión', (tester) async {
      final api = demoApi();
      api.on('POST', '/api/workouts', (_) => workout('w4'));
      await pumpApp(tester, api);
      await tapIn(tester, find.byKey(const Key('start-workout')));
      await settle(tester);
      final re = day.exercises.first;
      await hold(tester, find.byKey(Key('done-${re.id}-1')));
      await settle(tester);
      expect(find.byKey(const Key('rest-bar')), findsOneWidget);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.byKey(const Key('rest-bar')), findsNothing);
      expect(find.byKey(Key('done-${re.id}-2')), findsOneWidget);
    });

    testWidgets('salir a mitad deja la sesión para continuar', (tester) async {
      final api = demoApi();
      api.on('POST', '/api/workouts', (_) => workout('w3'));
      await pumpApp(tester, api);
      await tapIn(tester, find.byKey(const Key('start-workout')));
      await settle(tester);
      await tapIn(tester, find.byTooltip('Volver'));
      await settle(tester);
      await tapIn(tester, find.text('Entreno'));
      await settle(tester);
      expect(find.text('Tienes una sesión de ${day.name} sin terminar.'), findsOneWidget);
      expect(find.text('Continuar'), findsOneWidget);
    });

    testWidgets('ficha del ejercicio: músculos, plan, nota del entrenador, pasos, consejos y errores; sin 3D', (tester) async {
      final api = demoApi();
      final first = day.exercises.first;
      api.on('POST', '/api/workouts', (_) => workout('w2'));
      api.on('GET', '/api/exercises/${first.exercise.id}/history', (_) => {
            'record': {'weightKg': 18, 'reps': 9, 'date': '2026-12-02'},
            'sessions': [],
          });
      await pumpApp(tester, api);
      await tapIn(tester, find.byKey(const Key('start-workout')));
      await settle(tester);
      await tapIn(tester, find.byKey(const Key('exercise-info')));
      await settle(tester, 30);
      expect(find.byKey(const Key('exercise-detail')), findsOneWidget);
      expect(find.text('Pecho · principal'), findsOneWidget);
      expect(find.text('Hombros'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('exercise-plan')), matching: find.text('16 kg')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('exercise-plan')), matching: find.text('90 s')), findsOneWidget);
      expect(find.textContaining('18 kg × 9'), findsOneWidget, reason: 'su mejor marca');
      expect(find.text('Nota de Karla'), findsOneWidget);
      expect(find.text('Calienta con 2 series ligeras antes.'), findsOneWidget);
      expect(find.text('Cómo se hace'), findsWidgets);
      expect(find.text(first.exercise.instructions.first), findsOneWidget);
      // demo3d viene null: no hay hueco ni texto de "demostración".
      expect(find.textContaining('emostración'), findsNothing);

      await scrollTo(tester, find.byKey(const Key('exercise-mistakes')), const Key('exercise-detail'));
      expect(find.descendant(of: find.byKey(const Key('exercise-tips')), matching: find.text('Controla la bajada.')), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(const Key('exercise-mistakes')), matching: find.text('No arquees en exceso la espalda baja.')),
        findsOneWidget,
      );
    });

    test('consejo o error: se separan por cómo están escritos', () {
      expect(isMistake('No arquees en exceso la espalda baja.'), isTrue);
      expect(isMistake('Las rodillas siguen las puntas; no dejes que se metan.'), isTrue);
      expect(isMistake('Evita rebotar abajo.'), isTrue);
      expect(isMistake('Controla la bajada.'), isFalse);
      expect(isMistake('Usa los soportes de seguridad del rack.'), isFalse);
      expect(isMistake('Respira normal durante la plancha.'), isFalse);
    });
  });

  group('Comer', () {
    // A las 8:00 toca el desayuno, que ya tiene registros: la tarjeta lleva AHORA y sus kcal a la vez.
    testWidgets('intercambios con su cantidad, buscar con sugerencia, porción y registrar con aviso', (tester) => withClock(Clock.fixed(DateTime(2026, 12, 8, 8)), () async {
      final api = demoApi();
      api.on(
        'POST',
        '/api/food-logs',
        (r) => {
          'id': 'log-new',
          'date': r.json['date'],
          'mealName': r.json['mealName'],
          'food': {'id': r.json['foodId'], 'name': 'Arroz con pollo'},
          'grams': r.json['grams'],
          'macros': {'kcal': 600, 'proteinG': 30, 'carbsG': 70, 'fatG': 20},
          'source': 'manual',
          'photoUrl': null,
          'createdAt': '2026-12-08T13:24:00.000-05:00',
        },
      );
      await pumpApp(tester, api);
      await tapIn(tester, find.text('Comer').last);
      await settle(tester);
      expect(find.text('Comidas del día'), findsOneWidget);
      expect(find.byType(ExchangeChip), findsWidgets);
      // Los registros llevan su dona de macros.
      expect(find.byType(MacroDonut), findsWidgets);

      await tapIn(tester, find.byKey(const Key('food-add')));
      await settle(tester);
      // Antes de escribir: sugerencias de un toque.
      await tapIn(tester, find.widgetWithText(Pill, 'Arroz'));
      await tester.pump(const Duration(milliseconds: 400));
      await settle(tester);
      expect(api.calls('GET', '/api/foods').last.query['q'], 'arroz');
      await tapIn(tester, find.text('Arroz con pollo'));
      await settle(tester);
      // La porción no repite gramos si ya los dice.
      expect(find.widgetWithText(Pill, '1 plato (450 g)'), findsOneWidget);
      await tapIn(tester, find.byKey(const Key('food-save')));
      await settle(tester);
      expect(api.calls('POST', '/api/food-logs').single.json['grams'], 450.0);
      expect(find.textContaining('Registrado en'), findsOneWidget, reason: 'aviso de vidrio');
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
      expect(find.textContaining('Registrado en'), findsNothing, reason: 'el aviso se va solo');
    }));

    test('subtítulo: nombre de la dieta y la meta, sin repetir kcal', () {
      Diet d(String name) => Diet(id: 'd', name: name, kcalTarget: 1600, proteinG: 0, carbsG: 0, fatG: 0, meals: const []);
      expect(dietSubtitle(d('Déficit 1600 kcal')), 'Dieta déficit · meta 1.600 kcal al día');
      expect(dietSubtitle(d('Dieta keto')), 'Dieta keto · meta 1.600 kcal al día');
    });

    test('porción: sin repetir los gramos', () {
      expect(portionLabel(const Portion(label: '100 g', grams: 100)), '100 g');
      expect(portionLabel(const Portion(label: '1/4 unidad', grams: 50)), '1/4 unidad (50 g)');
    });
  });

  group('Progreso', () {
    testWidgets('peso con curva que se recorre con el dedo, cifras, medidas, récords que se despliegan y check-ins', (
      tester,
    ) async {
      await pumpApp(tester, demoApi());
      await tester.tap(find.text('Progreso').last);
      await settle(tester);
      expect(find.byKey(const Key('weight-card')), findsOneWidget);
      expect(tester.widget<RollingNumber>(find.byKey(const Key('weight-now'))).text, '66.5');
      expect(find.text('−1.8 kg'), findsOneWidget);

      // Al tocar el inicio de la curva, la cifra grande muestra ese punto.
      final chart = find.byType(TrendChart);
      final box = tester.getRect(chart);
      final g = await tester.startGesture(Offset(box.left + 12, box.center.dy));
      await g.moveBy(const Offset(2, 0));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.widget<RollingNumber>(find.byKey(const Key('weight-now'))).text, '68.3');
      await g.up();
      await settle(tester);
      expect(tester.widget<RollingNumber>(find.byKey(const Key('weight-now'))).text, '66.5');

      await scrollTo(tester, find.byKey(const Key('records-card')), const Key('progress-list'));
      expect(find.text('Ver los 13'), findsOneWidget);
      await scrollTo(tester, find.text('Ver los 13'), const Key('progress-list'));
      await tester.tap(find.text('Ver los 13'));
      await settle(tester);
      expect(find.text('Ver menos'), findsOneWidget);
      await scrollTo(tester, find.text('Tus check-ins'), const Key('progress-list'));
      expect(find.text('En revisión'), findsWidgets);
    });

    testWidgets('check-in: vacío avisa; con peso escrito envía solo lo tocado', (tester) async {
      final api = demoApi();
      api.on('POST', '/api/checkins', (r) => (fixture('checkins') as List).first);
      await pumpApp(tester, api);
      await tester.tap(find.text('Progreso').last);
      await settle(tester);
      await tester.tap(find.byKey(const Key('new-checkin')));
      await settle(tester);
      expect(find.text('Check-in'), findsWidgets);
      expect(find.text('El último: 66.5 kg'), findsOneWidget, reason: 'parte del último peso, sin enviarlo');

      await scrollTo(tester, find.byKey(const Key('checkin-save')), const Key('checkin-list'));
      await tester.tap(find.byKey(const Key('checkin-save')));
      await settle(tester);
      expect(find.text('Escribe al menos tu peso, una medida o agrega una foto.'), findsOneWidget);
      expect(api.calls('POST', '/api/checkins'), isEmpty);

      await tester.dragUntilVisible(
        find.byKey(const Key('checkin-weight')),
        find.byKey(const Key('checkin-list')),
        const Offset(0, 300),
      );
      await settle(tester);
      await tester.enterText(find.byKey(const Key('checkin-weight')), '66.1');
      await settle(tester);
      expect(find.text('−0.4 kg desde la última vez'), findsOneWidget);
      await scrollTo(tester, find.byKey(const Key('checkin-save')), const Key('checkin-list'));
      await tester.tap(find.byKey(const Key('checkin-save')));
      await settle(tester);
      final form = api.calls('POST', '/api/checkins').single.body as FormData;
      final data = jsonDecode(form.fields.firstWhere((f) => f.key == 'data').value) as Map;
      expect(data['weightKg'], 66.1);
      expect(data.containsKey('bodyFatPct'), isFalse);
      expect(find.textContaining('Check-in enviado'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
    });

    testWidgets('fotos de dos fechas: comparador antes/ahora y visor', (tester) async {
      final api = demoApi();
      final progress = Map<String, dynamic>.from(fixture('progress') as Map);
      progress['photos'] = [
        {'date': '2026-11-10', 'url': '/api/files/a.jpg', 'checkinId': 'c1'},
        {'date': '2026-12-08', 'url': '/api/files/b.jpg', 'checkinId': 'c2'},
      ];
      api.on('GET', '/api/progress', (_) => progress);
      await pumpApp(tester, api);
      await tester.tap(find.text('Progreso').last);
      await settle(tester);
      await scrollTo(tester, find.byType(CompareSlider), const Key('progress-list'));
      expect(find.text('Antes · ${shortDate('2026-11-10')}'), findsOneWidget);
      expect(find.text('Ahora · ${shortDate('2026-12-08')}'), findsOneWidget);
      await tester.drag(find.byType(CompareSlider), const Offset(-80, 0));
      await settle(tester);
      await scrollTo(tester, find.byKey(const Key('photos-card')), const Key('progress-list'));
      await tester.tap(find.byType(Hero).first);
      await settle(tester);
      expect(find.text('1 / 2'), findsOneWidget);
      await tester.tap(find.byTooltip('Cerrar'));
      await settle(tester);
      expect(find.text('1 / 2'), findsNothing);
    });

    testWidgets('check-in: salir con algo escrito pregunta antes de descartar', (tester) async {
      await pumpApp(tester, demoApi());
      await tester.tap(find.text('Progreso').last);
      await settle(tester);
      await tester.tap(find.byKey(const Key('new-checkin')));
      await settle(tester);
      // Vacío: sale sin preguntar.
      await tester.tap(find.byTooltip('Volver'));
      await settle(tester);
      expect(find.byKey(const Key('checkin-weight')), findsNothing);

      await tester.tap(find.byKey(const Key('new-checkin')));
      await settle(tester);
      await tester.enterText(find.byKey(const Key('checkin-weight')), '66');
      await settle(tester);
      await tester.tap(find.byTooltip('Volver'));
      await settle(tester);
      expect(find.text('¿Descartar el check-in?'), findsOneWidget);
      await tester.tap(find.text('Seguir editando'));
      await settle(tester);
      expect(find.byKey(const Key('checkin-weight')), findsOneWidget);
      // El "atrás" del sistema también pregunta.
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.text('¿Descartar el check-in?'), findsOneWidget);
      await tester.tap(find.text('Descartar'));
      await settle(tester);
      expect(find.byKey(const Key('checkin-weight')), findsNothing);
      expect(find.byKey(const Key('weight-card')), findsOneWidget);
    });

    test('medidas: tres cifras y un decimal como mucho', () {
      TextEditingValue f(String old, String next) =>
          measureFormatter.formatEditUpdate(TextEditingValue(text: old), TextEditingValue(text: next));
      expect(f('73.2', '73.26').text, '73.2');
      expect(f('73.2', '73.2.').text, '73.2');
      expect(f('73', '73,5').text, '73,5');
      expect(f('100', '1000').text, '100');
      expect(f('', 'a').text, '');
    });

    test('medidas: un check-in sin cadera no la borra', () {
      final rows = [
        (date: '2026-11-10', values: {'waistCm': 76.0, 'hipCm': 100.0}),
        (date: '2026-12-08', values: {'waistCm': 73.2}),
      ];
      expect(latestMeasures(rows), {'waistCm': 73.2, 'hipCm': 100.0});
      expect(earliestMeasures(rows), {'waistCm': 76.0, 'hipCm': 100.0});
    });

    test('fechas amables', () {
      final now = DateTime(2026, 12, 8);
      expect(friendlyDate('2026-12-08', now: now), 'Hoy');
      expect(friendlyDate('2026-12-07', now: now), 'Ayer');
      expect(friendlyDate('2025-12-01', now: now), contains('2025'));
      expect(weekdayDate('2026-12-08', now: now), startsWith('Martes 8'));
    });
  });

  group('Mensajes', () {
    const karlaFace = '/api/avatars/karla.webp';
    const karla = {'id': '01a256da-ffc4-7dc5-96e1-3283eb838ac9', 'name': 'Karla Mendoza', 'role': 'trainer', 'image': karlaFace};
    String userId() => ((fixture('me') as Map)['user'] as Map)['id'] as String;

    FakeApi liveApi({String extra = ''}) {
      final api = demoApi();
      var opened = 0;
      api.on('GET', '/api/threads/${userId()}/stream', (_) {
        opened++;
        if (opened > 1) return const FakeRaw('event: ready\ndata: {}\n\n');
        final msg = jsonEncode({
          'id': 'm-live',
          'author': karla,
          'body': '¿Cómo te fue hoy con el jalón?',
          'photoUrls': [],
          'readBy': [],
          'createdAt': '2026-12-08T19:17:00.000-05:00',
        });
        final read = jsonEncode({
          'person': {'id': karla['id'], 'name': karla['name'], 'image': karlaFace},
          'lastReadAt': '2026-12-08T19:17:30.000-05:00',
        });
        return FakeRaw(
          'event: ready\ndata: {}\nretry: 3000\n\nevent: message\nid: m-live\ndata: $msg\n\nevent: read\ndata: $read\n\n$extra',
        );
      });
      return api;
    }

    testWidgets('el hilo llega en vivo y lo mío pasa a visto', (tester) async {
      final api = liveApi();
      await pumpApp(tester, api);
      await tapIn(tester, find.text('Mensajes').last);
      await settle(tester, 30);
      expect(find.text('Sí, baja 5 kg y cuida la técnica. La próxima semana subimos.'), findsOneWidget);
      expect(find.text('¿Cómo te fue hoy con el jalón?'), findsOneWidget, reason: 'llegó por SSE');
      await reveal(tester, find.text('Visto'));
      expect(find.text('Visto'), findsOneWidget, reason: 'Karla leyó después de mi mensaje');
      // Su foto: en su burbuja, en la cabecera (el equipo llega sin foto: se toma del hilo) y en
      // "Visto por", que TalkBack lee con su nombre.
      Set<double> faces() =>
          tester.widgetList<PersonAvatar>(find.byType(PersonAvatar)).where((a) => a.image == karlaFace).map((a) => a.size).toSet();
      // La burbuja de lo que llegó en vivo (sin foto en el evento) también lleva su cara.
      expect(faces(), containsAll(<double>[30, 44, 16]));
      expect(find.bySemanticsLabel(RegExp('Visto por Karla')), findsOneWidget);
      expect(api.calls('POST', '/api/threads/${userId()}/read'), isNotEmpty);
      await tester.pump(const Duration(seconds: 4));
      await settle(tester);
    });

    testWidgets('enviar: si falla queda marcado y se reintenta', (tester) async {
      final api = liveApi();
      var tries = 0;
      api.on('POST', '/api/threads/${userId()}/messages', (r) {
        tries++;
        if (tries == 1) {
          return const FakeResponse(503, {
            'error': {'code': 'down', 'message': 'Sin servicio'},
          });
        }
        return {
          'id': 'm-new',
          'author': {'id': userId(), 'name': 'Lucía Fernández', 'role': 'client'},
          'body': r.json['body'],
          'photoUrls': [],
          'readBy': [],
          'createdAt': '2026-12-08T19:30:00.000-05:00',
        };
      });
      await pumpApp(tester, api);
      await tester.tap(find.text('Mensajes').last);
      await settle(tester, 30);
      await tester.enterText(find.byKey(const Key('message-input')), 'Me fue bien');
      await tester.pump();
      await tester.tap(find.byKey(const Key('message-send')));
      await settle(tester);
      expect(find.text('Me fue bien'), findsOneWidget);
      expect(find.text('No se envió · Toca para reintentar'), findsOneWidget);
      await tester.tap(find.text('Me fue bien'));
      await settle(tester);
      await tester.tap(find.text('Reintentar'));
      await settle(tester);
      expect(tries, 2);
      expect(find.text('No se envió · Toca para reintentar'), findsNothing);
      expect(find.text('Me fue bien'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await settle(tester);
    });

    testWidgets('al leer arriba, un solo control en su franja: flecha que pasa a "1 nuevo"', (tester) async {
      final api = demoApi();
      Map<String, Object?> msg(int i, {String? body}) => {
        'id': 'm$i',
        'author': i.isEven ? karla : {'id': userId(), 'name': 'Lucía Fernández', 'role': 'client'},
        'body': body ?? 'Mensaje número $i del hilo para tener algo que leer arriba',
        'photoUrls': [],
        'readBy': [],
        'createdAt': DateTime.utc(2026, 12, 8, 13).add(Duration(minutes: i * 7)).toIso8601String(),
      };
      final history = [for (var i = 0; i < 24; i++) msg(i)];
      var reading = false; // lo nuevo llega recién cuando ya subiste a leer
      api.on(
        'GET',
        '/api/threads/${userId()}/messages',
        (r) => r.query['after'] == null ? history : [if (reading) msg(40, body: 'Te dejé la rutina nueva')],
      );
      api.on('GET', '/api/threads/${userId()}/stream', (_) => const FakeRaw('event: ready\ndata: {}\n\n'));
      await pumpApp(tester, api);
      await tester.tap(find.text('Mensajes').last);
      await settle(tester, 30);
      expect(find.byKey(const Key('jump-bottom')), findsNothing);

      await tester.drag(find.byKey(const Key('message-list')), const Offset(0, 500));
      await settle(tester);
      expect(find.byKey(const Key('jump-bottom')), findsOneWidget);
      expect(find.text('1 nuevo'), findsNothing);
      reading = true;

      // El flujo en vivo terminó: el sondeo de respaldo trae lo nuevo.
      await tester.pump(const Duration(seconds: 16));
      await settle(tester);
      expect(find.byKey(const Key('jump-bottom')), findsOneWidget, reason: 'el mismo control, no otro');
      expect(find.text('1 nuevo'), findsOneWidget);
      final pill = tester.getRect(find.byKey(const Key('jump-bottom')));
      final list = tester.getRect(find.byKey(const Key('message-list')));
      final composer = tester.getRect(find.byKey(const Key('message-input')));
      expect(pill.top, greaterThanOrEqualTo(list.bottom), reason: 'franja propia: no tapa burbujas');
      expect(pill.bottom, lessThanOrEqualTo(composer.top));

      await tester.tap(find.byKey(const Key('jump-bottom')));
      // Mientras baja y la franja se va, la píldora conserva su texto (no queda vacía).
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 60));
        if (find.byKey(const Key('jump-bottom')).evaluate().isNotEmpty) {
          expect(find.text('1 nuevo'), findsOneWidget, reason: 'cuadro ${i + 1} tras tocar');
        }
      }
      await settle(tester, 30);
      expect(find.byKey(const Key('jump-bottom')), findsNothing);
      expect(find.text('Te dejé la rutina nueva'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await settle(tester);
    });

    testWidgets('sin mensajes: sugerencias que llenan el campo', (tester) async {
      final api = liveApi();
      api.on('GET', '/api/threads/${userId()}/messages', (_) => []);
      api.on('GET', '/api/threads/${userId()}/stream', (_) => const FakeRaw('event: ready\ndata: {}\n\n'));
      await pumpApp(tester, api);
      await tapIn(tester, find.text('Mensajes').last);
      await settle(tester, 30);
      expect(find.text('Escríbele a tu equipo'), findsOneWidget);
      await tapIn(tester, find.text('Tengo una duda con mi dieta'));
      await settle(tester);
      expect(tester.widget<TextField>(find.byKey(const Key('message-input'))).controller!.text, 'Tengo una duda con mi dieta');
      await tester.pump(const Duration(seconds: 4));
      await settle(tester);
    });
  });

  group('Foto del plato', () {
    testWidgets('galería → resultado con cajas y alternativas → confirmar → mensaje de Luna', (tester) async {
      final semantics = tester.ensureSemantics();
      final api = demoApi();
      final photo = fixture('photo') as Map<String, dynamic>;
      final candidates = (photo['candidates'] as List).cast<Map>();
      api
        ..on('POST', '/api/food-photos', (_) => photo)
        ..on(
          'GET',
          '/api/foods',
          (r) => [
            {
              'id': candidates[1]['foodId'],
              'orgId': null,
              'name': candidates[1]['name'],
              'group': 'platos',
              'isDish': true,
              'per100g': {'kcal': 150, 'proteinG': 8, 'carbsG': 15, 'fatG': 6, 'fiberG': null},
              'portions': [],
              'source': 'INS',
            },
          ],
        )
        ..on(
          'POST',
          '/api/food-photos/${photo['id']}/confirm',
          (r) => {
            'foodLog': {
              'id': 'log-9',
              'date': '2026-12-08',
              'mealName': r.json['mealName'],
              'food': {'id': r.json['foodId'], 'name': candidates[1]['name']},
              'grams': 450,
              'macros': {'kcal': 675, 'proteinG': 36, 'carbsG': 67, 'fatG': 27},
              'source': 'photo',
              'photoUrl': null,
              'createdAt': '2026-12-08T13:24:00.000-05:00',
            },
            'totals': {'kcal': 1200, 'proteinG': 70, 'carbsG': 120, 'fatG': 40},
            'targets': {'kcal': 1600, 'proteinG': 110, 'carbsG': 170, 'fatG': 50},
            'message': 'Registré tu plato. Te quedan 400 kcal para hoy.',
          },
        );
      final bytes = File('test/fixtures/plato.jpg').readAsBytesSync();
      await pumpApp(
        tester,
        api,
        pickImage: (_) async => UploadImage(bytes: bytes, filename: 'plato.jpg'),
      );
      await tester.ensureVisible(find.byKey(const Key('photo-button')));
      await settle(tester);
      await tapIn(tester, find.byKey(const Key('photo-button')));
      await settle(tester);
      await tapIn(tester, find.text('Almuerzo'));
      await tapIn(tester, find.byKey(const Key('photo-gallery')));
      await settle(tester);

      expect(find.byKey(const Key('photo-result')), findsOneWidget);
      expect(find.byKey(const Key('demo-mode')), findsOneWidget);
      expect(find.text(candidates.first['name'] as String), findsWidgets);
      expect(find.byKey(Key('box-${(photo['components'] as List).first['name']}')), findsOneWidget);
      await scrollTo(tester, find.textContaining('Te quedan 5 fotos hoy'), const Key('photo-result'));
      expect(find.textContaining('Te quedan 5 fotos hoy'), findsOneWidget);

      // Corrige: elige la alternativa y la porción de 1 plato.
      await tapIn(tester, find.widgetWithText(Pill, candidates[1]['name'] as String));
      await settle(tester);
      await tapIn(tester, find.widgetWithText(Pill, '1 plato · 450 g'));
      await settle(tester);
      expect(find.byKey(const Key('photo-kcal')), findsOneWidget);
      expect(tester.widget<RollingNumber>(find.byKey(const Key('photo-kcal'))).text, '675', reason: '150 kcal × 4.5');

      await scrollTo(tester, find.byKey(const Key('photo-confirm')), const Key('photo-result'));
      await settle(tester);
      await tapIn(tester, find.byKey(const Key('photo-confirm')));
      await settle(tester);
      final sent = api.calls('POST', '/api/food-photos/${photo['id']}/confirm').single.json;
      expect(sent, {'foodId': candidates[1]['foodId'], 'portionFactor': 1.0, 'mealName': 'Almuerzo'});
      expect(find.byKey(const Key('luna-message')), findsOneWidget);
      expect(find.text('Registré tu plato. Te quedan 400 kcal para hoy.'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('sobre el tope diario muestra el mensaje de la API', (tester) async {
      final api = demoApi();
      api.on(
        'POST',
        '/api/food-photos',
        (_) => const FakeResponse(429, {
          'error': {'code': 'limit_reached', 'message': 'Llegaste al tope de 6 fotos por hoy.'},
        }),
      );
      final bytes = File('test/fixtures/plato.jpg').readAsBytesSync();
      await pumpApp(
        tester,
        api,
        pickImage: (_) async => UploadImage(bytes: bytes, filename: 'plato.jpg'),
      );
      await tester.ensureVisible(find.byKey(const Key('photo-button')));
      await settle(tester);
      await tapIn(tester, find.byKey(const Key('photo-button')));
      await settle(tester);
      await tapIn(tester, find.byKey(const Key('photo-camera')));
      await settle(tester);
      expect(find.byKey(const Key('photo-error')), findsOneWidget);
      expect(find.text('Llegaste al tope de 6 fotos por hoy.'), findsOneWidget);
    });
  });
}
