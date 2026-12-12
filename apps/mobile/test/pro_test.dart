import 'package:clock/clock.dart';
import 'package:easygym/core/theme/app_theme.dart';
import 'package:easygym/models/org.dart';
import 'package:easygym/pro/fake.dart';
import 'package:easygym/pro/models.dart';
import 'package:easygym/state/mode.dart';
import 'package:easygym/ui/hilo/hilo.dart';
import 'package:easygym/ui/pro/invite_sheet.dart';
import 'package:easygym/ui/pro/thread_screen.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_api.dart';
import 'support/harness.dart';

Map<String, dynamic> _me() => fixture('me') as Map<String, dynamic>;

/// Karla: entrenadora en Gym Titan y, aparte, cliente en otro espacio.
FakeApi proApi() {
  final me = _me();
  final ms = (me['memberships'] as List).cast<Map<String, dynamic>>();
  final api = demoApi();
  api.on('GET', '/api/me', (_) => {
    'user': {'id': 'u-karla', 'name': 'Karla Mendoza', 'email': 'karla@demo.pe', 'phone': null, 'image': null},
    'memberships': [
      {...ms[0], 'role': 'trainer', 'clientStatus': null},
      ms[1],
    ],
  });
  return api;
}

Membership _m(String role, {String kind = 'gym'}) => Membership.fromJson({
  ...(_me()['memberships'] as List).first as Map<String, dynamic>,
  'role': role,
  'org': {...((_me()['memberships'] as List).first as Map)['org'] as Map<String, dynamic>, 'kind': kind},
});

/// Un componente suelto con el tema de Rutina Club.
Future<void> pumpPiece(WidgetTester tester, Widget child) async {
  await tester.binding.setSurfaceSize(const Size(400, 860));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(Brand.rutinaClub),
      home: MediaQuery(
        data: const MediaQueryData(size: Size(400, 860), disableAnimations: true),
        child: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: child)),
      ),
    ),
  );
  await tester.pump();
}

Draft _sofia() => const Draft(kind: DraftKind.routine, clientName: 'Sofía Rojas', versions: [sofiaRoutine]);

void main() {
  setUpAll(initFormats);

  group('Modo por rol', () {
    test('equipo = profesional; cliente = cliente; espacio personal = directo; sin espacio = ninguno', () {
      for (final r in ['owner', 'admin', 'trainer', 'nutritionist']) {
        expect(modeOf(_m(r)), AppMode.professional, reason: r);
      }
      expect(modeOf(_m('client')), AppMode.client);
      expect(modeOf(_m('client', kind: 'personal')), AppMode.direct);
      expect(modeOf(null), AppMode.none);
      expect(modeOf(null, direct: true), AppMode.direct);
    });

    test('cada modo es dueño de sus rutas; lo común vale en todos', () {
      expect(AppMode.professional.owns('/pro/hilo'), isTrue);
      expect(AppMode.professional.owns('/hoy'), isFalse);
      expect(AppMode.client.owns('/pro'), isFalse);
      expect(AppMode.client.owns('/mensajes'), isTrue);
      for (final m in AppMode.values) {
        expect(m.owns('/perfil'), isTrue);
        expect(m.owns('/avisos'), isTrue);
      }
      expect(AppMode.professional.home, '/pro');
    });

    test('el equipo ya no se descarta: memberships trae todas', () {
      final me = Me.fromJson({
        'user': _me()['user'],
        'memberships': [
          {...(_me()['memberships'] as List)[0] as Map<String, dynamic>, 'role': 'owner'},
          (_me()['memberships'] as List)[1],
        ],
      });
      expect(me.memberships, hasLength(2));
      expect(me.clientMemberships, hasLength(1));
    });
  });

  group('Borrador versionado', () {
    test('lo cambiado es la diferencia de las dos últimas versiones; deshacer quita la última', () {
      var d = _sofia();
      expect(d.changed, isEmpty);
      expect(d.canUndo, isFalse);
      d = d.push(d.current.replace('a1', (r) => r.copyWith(name: 'Prensa de piernas')));
      expect(d.changed.keys, ['a1']);
      expect(d.changed['a1']!.name, 'Sentadilla goblet con kettlebell');
      d = d.push(d.current.replace('b2', (r) => r.copyWith(amount: '4 × 10')));
      expect(d.changed.keys, ['b2'], reason: 'solo lo de la última versión');
      d = d.undo();
      expect(d.changed.keys, ['a1']);
      d = d.undo();
      expect(d.changed, isEmpty);
      expect(d.current.row('a1')!.name, 'Sentadilla goblet con kettlebell');
    });

    test('la IA responde de a palabras (streaming) y la versión llega al final', () async {
      final c = ThreadController(FakeAiRepository(pace: const Duration(milliseconds: 1)));
      await c.send('Rutina para Sofía, 3 días');
      final q = c.items.whereType<AiItem>().firstWhere((i) => i.question != null);
      expect(q.question!.options, ['Ninguna', 'Rodilla', 'Espalda', 'Le pregunto a Sofía']);
      q.onOption!('Ninguna');
      await _until(() => c.version != null && !c.busy);
      expect(c.items.whereType<DraftItem>(), hasLength(1));
      final seen = <String>[];
      var streamingSeen = false;
      c.addListener(() {
        final last = c.items.last;
        if (last is AiItem && last.streaming) {
          streamingSeen = true;
          seen.add(last.text);
        }
      });
      await c.send('cambia la sentadilla por prensa');
      await _until(() => !c.busy && c.version!.number == 2);
      expect(streamingSeen, isTrue);
      expect(seen.length, greaterThan(5), reason: 'llega en trozos');
      expect(seen.first.length, lessThan(seen.last.length));
      final reply = c.items.last as AiItem;
      expect(reply.streaming, isFalse);
      expect(reply.text, startsWith('Hecho en el Día A'));
      expect(c.changedCount, 1);
      c.dispose();
    });
  });

  group('Componentes del hilo', () {
    testWidgets('burbujas: lo mío a la derecha y oscuro; la IA con su marca; el cliente con su avatar', (tester) async {
      await pumpPiece(
        tester,
        const Column(
          children: [
            MyBubble('Rutina para Sofía'),
            AiMessage(text: 'Voy a usar esto de su ficha:'),
            OtherBubble(name: 'Lucía Fernández', text: '¿Puedo hacer cardio?', time: '10:05'),
          ],
        ),
      );
      final mine = tester.getRect(find.text('Rutina para Sofía'));
      expect(mine.right, greaterThan(300), reason: 'a la derecha');
      expect(find.text('IA'), findsOneWidget);
      expect(find.text('LF'), findsOneWidget, reason: 'iniciales, sin caras inventadas');
    });

    testWidgets('texto en streaming lleva cursor; al terminar se va', (tester) async {
      await pumpPiece(tester, const StreamingText('Hecho en el Día A', streaming: true));
      expect(find.byKey(const Key('ai-caret')), findsOneWidget);
      await pumpPiece(tester, const StreamingText('Hecho en el Día A: **Prensa de piernas 3 × 10**.'));
      expect(find.byKey(const Key('ai-caret')), findsNothing);
      expect(find.textContaining('Prensa de piernas', findRichText: true), findsOneWidget);
    });

    testWidgets('ficha y pregunta: al responder queda marcada la elegida y no se puede cambiar', (tester) async {
      String? answered;
      await pumpPiece(
        tester,
        StatefulBuilder(
          builder: (context, set) => Column(
            children: [
              const FactChips(['34 años', 'Principiante']),
              QuestionCard(
                question: const AiQuestion(text: '¿Tiene lesiones?', options: ['Ninguna', 'Rodilla']),
                answer: answered,
                onAnswer: (v) => set(() => answered = v),
              ),
            ],
          ),
        ),
      );
      expect(find.text('34 años'), findsOneWidget);
      await tester.tap(find.byKey(const Key('answer-Rodilla')));
      await tester.pump();
      expect(answered, 'Rodilla');
      await tester.tap(find.byKey(const Key('answer-Ninguna')));
      await tester.pump();
      expect(answered, 'Rodilla', reason: 'respondida no cambia');
    });

    testWidgets('borrador: "aún no lo ve", fila cambiada con lo de antes tachado', (tester) async {
      final d = _sofia().push(sofiaRoutine.replace('a1', (r) => r.copyWith(name: 'Prensa de piernas')));
      await pumpPiece(tester, DraftCard(draft: d));
      expect(find.text('Sofía aún no lo ve'), findsOneWidget);
      expect(find.byKey(const Key('changed-a1')), findsOneWidget);
      final struck = find.byKey(const Key('struck-a1'));
      expect(find.descendant(of: struck, matching: find.text('Sentadilla goblet con kettlebell')), findsOneWidget);
      final line = tester.getRect(find.descendant(of: struck, matching: find.byType(Container)));
      final text = tester.getRect(find.descendant(of: struck, matching: find.byType(Text)));
      expect(line.width, text.width, reason: 'la raya cruza todo lo de antes');
      expect(line.center.dy, closeTo(text.center.dy, 2));
      expect(find.byKey(const Key('changed-a2')), findsNothing);
    });

    testWidgets('dieta: anillo de kcal y macros; "la ve" en femenino', (tester) async {
      await pumpPiece(tester, const DraftCard(draft: Draft(kind: DraftKind.diet, clientName: 'Milagros Chávez', versions: [milagrosDiet])));
      expect(find.byKey(const Key('kcal-ring')), findsOneWidget);
      expect(find.text('1565'), findsOneWidget);
      expect(find.text('kcal al día'), findsOneWidget);
      expect(find.text('116 g'), findsOneWidget);
      expect(find.text('Milagros aún no la ve'), findsOneWidget);
    });

    testWidgets('editar tocando: la fila se abre, − y + cambian y al cerrar se aplica', (tester) async {
      DraftEdit? edited;
      String? open = 'a3';
      await pumpPiece(
        tester,
        StatefulBuilder(
          builder: (context, set) => DraftCard(
            draft: _sofia(),
            editing: open,
            alternatives: const [Alternative(id: 'remo-maquina', name: 'Remo en máquina')],
            onTapRow: (id) => set(() => open = id),
            onEdit: (_, r) => edited = r,
          ),
        ),
      );
      expect(find.byKey(const Key('editor-a3')), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Más Series'));
      await tester.tap(find.byKey(const Key('swap-Remo en máquina')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('editor-close')));
      await tester.pump();
      expect(edited!.sets, 4, reason: 'de 3 a 4 series');
      expect(edited!.repsMin, isNull, reason: 'solo va lo que cambió');
      expect(edited!.refId, 'remo-maquina');
      expect(edited!.name, 'Remo en máquina');
      expect(find.byKey(const Key('editor-a3')), findsNothing);
    });

    testWidgets('barra de cambios: cuenta y deshace', (tester) async {
      var undone = false;
      await pumpPiece(tester, ChangeBar(count: 2, onUndo: () => undone = true));
      expect(find.text('2 filas cambiadas'), findsOneWidget);
      await tester.tap(find.byKey(const Key('undo')));
      expect(undone, isTrue);
    });

    testWidgets('deslizar para asignar: a medias vuelve; hasta el final confirma; con TalkBack se toca', (tester) async {
      var done = 0;
      await pumpPiece(tester, SwipeToConfirm(label: 'Desliza para asignar', onConfirm: () => done++));
      await tester.drag(find.byKey(const Key('swipe-knob')), const Offset(80, 0));
      await tester.pump(const Duration(milliseconds: 400));
      expect(done, 0, reason: 'a medias no asigna');
      await tester.drag(find.byKey(const Key('swipe-knob')), const Offset(400, 0));
      await tester.pump(const Duration(milliseconds: 400));
      expect(done, 1);

      await pumpPiece(tester, SwipeToConfirm(key: const Key('other'), label: 'Desliza para asignar', onConfirm: () => done++));
      final semantics = tester.ensureSemantics();
      final node = tester.getSemantics(find.byKey(const Key('swipe-track')));
      expect(node.label, 'Desliza para asignar');
      node.owner!.performAction(node.id, SemanticsAction.tap);
      await tester.pump();
      expect(done, 2);
      semantics.dispose();
    });
  });

  group('App del profesional', () {
    testWidgets('una entrenadora abre su Inicio; al pasar al espacio donde es cliente ve Hoy', (tester) async {
      await withClock(Clock.fixed(DateTime(2026, 12, 10, 10, 24)), () async {
        await pumpApp(tester, proApi());
        expect(find.byKey(const Key('pro-home')), findsOneWidget);
        expect(find.textContaining('¿Qué armamos hoy,'), findsOneWidget);
        expect(find.textContaining('Karla?'), findsOneWidget);
        expect(find.text('Inicio'), findsOneWidget);
        expect(find.text('Biblioteca'), findsOneWidget);
        expect(find.text('Hoy'), findsNothing, reason: 'no son las pestañas del cliente');
        expect(find.byKey(const Key('deck')), findsOneWidget);
        expect(find.text('1 DE 3'), findsOneWidget);
        await tester.tap(find.byKey(const Key('org-chip')));
        await settle(tester);
        await tester.tap(find.text('Coach Karla').last);
        await settle(tester, 30);
        expect(find.byKey(const Key('pro-home')), findsNothing);
        expect(find.text('Hoy'), findsWidgets);
      });
    });

    testWidgets('aprobar del mazo: sale la de arriba y queda la siguiente', (tester) async {
      await pumpApp(tester, proApi());
      await scrollTo(tester, find.byKey(const Key('deck-approve')), const Key('pro-home'));
      await tester.tap(find.byKey(const Key('deck-approve')));
      await settle(tester);
      expect(find.text('Aprobado: Lucía ya lo ve.'), findsOneWidget);
      expect(find.text('1 DE 2'), findsOneWidget);
      expect(find.text('Pedido de cambio · hace 12 min'.toUpperCase()), findsOneWidget);
      await settle(tester, 100); // el aviso se va solo
    });

    testWidgets('abrir una propuesta: por qué, en qué se basa, antes y después; aprobar con su nota', (tester) async {
      await pumpApp(tester, proApi());
      await scrollTo(tester, find.byKey(const Key('deck-open')), const Key('pro-home'));
      await tester.tap(find.byKey(const Key('deck-open')));
      await settle(tester);
      expect(find.text('Ajuste para Lucía'), findsOneWidget);
      expect(find.textContaining('Propuesto por la IA hace 2 h · 1 de 3'), findsOneWidget);
      expect(find.byKey(const Key('evidence')), findsOneWidget);
      expect(find.text('30 nov'), findsOneWidget);
      expect(find.textContaining('Me duele la rodilla derecha'), findsOneWidget);
      await scrollTo(tester, find.text('El resto de Pierna 1 queda igual'), const Key('proposal'));
      expect(find.text('Sentadilla con barra'), findsOneWidget);
      expect(find.text('Prensa de piernas'), findsOneWidget);
      expect(find.text('Lucía aún no lo ve'), findsOneWidget);
      await scrollTo(tester, find.byKey(const Key('proposal-note')), const Key('proposal'));
      await tester.enterText(find.byKey(const Key('proposal-note')), 'Baja hasta donde no duela, Lucía.');
      await tester.tap(find.byKey(const Key('proposal-approve')));
      await settle(tester);
      expect(find.byKey(const Key('proposal-approved')), findsOneWidget);
      expect(find.text('Aprobado por ti'), findsOneWidget);
      expect(find.text('Baja hasta donde no duela, Lucía.'), findsOneWidget);
      expect(find.text('Lucía ya lo ve'), findsOneWidget);
      expect(find.byKey(const Key('proposal-discard')), findsNothing);
    });

    testWidgets('descartar una propuesta: dice por qué y vuelve al inicio', (tester) async {
      await pumpApp(tester, proApi());
      await scrollTo(tester, find.byKey(const Key('deck-open')), const Key('pro-home'));
      await tester.tap(find.byKey(const Key('deck-open')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('proposal-discard')));
      await settle(tester);
      expect(find.text('¿Por qué la descartas?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('discard-ya_lo_hice')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('discard-confirm')));
      await settle(tester);
      expect(find.text('Descartada: Lucía no la verá.'), findsOneWidget);
      expect(find.byKey(const Key('pro-home')), findsOneWidget);
      await settle(tester, 100);
    });

    testWidgets('de la idea al cliente: ficha, pregunta, borrador, cambio conversando, deshacer, tocar fila y asignar', (tester) async {
      await withClock(Clock.fixed(DateTime(2026, 12, 10, 10, 24)), () async {
        await pumpApp(tester, proApi());
        await tapIn(tester, find.byKey(const Key('idea-sofia')));
        await settle(tester);
        expect(find.text('Rutina para Sofía'), findsOneWidget);
        expect(find.text('34 años'), findsOneWidget);
        expect(find.text('Me falta una cosa: ¿tiene lesiones o molestias?'), findsOneWidget);
        expect(find.byKey(const Key('to-assign')), findsNothing, reason: 'sin borrador no hay qué asignar');

        await tapIn(tester, find.byKey(const Key('answer-Ninguna')));
        await settle(tester);
        expect(find.byKey(const Key('draft')), findsOneWidget);
        expect(find.text('Sofía aún no lo ve'), findsOneWidget);
        expect(find.byKey(const Key('to-assign')), findsOneWidget);

        await reveal(tester, find.byKey(const Key('composer')));
        await tester.enterText(find.byKey(const Key('composer')), 'cambia la sentadilla por prensa');
        await tester.pump();
        await tapIn(tester, find.byKey(const Key('composer-action')));
        await settle(tester);
        expect(find.textContaining('Hecho en el Día A', findRichText: true), findsOneWidget);
        await reveal(tester, find.byKey(const Key('changed-a1')));
        expect(find.byKey(const Key('changed-a1')), findsOneWidget);
        expect(find.text('1 fila cambiada'), findsOneWidget);
        expect(find.text('Versión 2 del borrador'), findsOneWidget);
        expect(find.byKey(const Key('row-b1')), findsNothing, reason: 'conversando, solo el día cambiado');
        await scrollTo(tester, find.byKey(const Key('draft-show-all')), const Key('thread'));
        await tapIn(tester, find.byKey(const Key('draft-show-all')));
        await settle(tester);
        expect(find.byKey(const Key('draft-show-all')), findsNothing);
        await scrollTo(tester, find.byKey(const Key('row-b1')), const Key('thread'));

        await tapIn(tester, find.byKey(const Key('undo')));
        await settle(tester);
        expect(find.byKey(const Key('changed-a1')), findsNothing);
        expect(find.byKey(const Key('change-bar')), findsNothing);

        await scrollTo(tester, find.byKey(const Key('row-a2')), const Key('thread'));
        await tapIn(tester, find.byKey(const Key('row-a2')));
        await settle(tester);
        expect(find.text('Editando en el sitio'), findsOneWidget);
        await tapIn(tester, find.bySemanticsLabel('Más Reps'));
        await tester.pump();
        await tapIn(tester, find.byKey(const Key('editor-close')));
        await settle(tester);
        await reveal(tester, find.byKey(const Key('changed-a2')));
        expect(find.byKey(const Key('changed-a2')), findsOneWidget);

        await tapIn(tester, find.byKey(const Key('to-assign')));
        await settle(tester);
        expect(find.text('Asignar a Sofía'), findsOneWidget);
        expect(find.text('Lunes 14'), findsOneWidget, reason: 'el próximo lunes');
        expect(find.textContaining('Sofía, empezamos con 3 días'), findsOneWidget);
        await tester.drag(find.byKey(const Key('swipe-knob')), const Offset(400, 0));
        await settle(tester);
        // De vuelta en el hilo: la tarjeta de asignado y lo que la IA vigila desde ahora.
        expect(find.text('Rutina para Sofía'), findsOneWidget);
        expect(find.text('Asignado'), findsWidgets);
        await reveal(tester, find.byKey(const Key('assigned')));
        expect(find.byKey(const Key('assigned')), findsOneWidget);
        expect(find.text('Asignada a Sofía'), findsOneWidget);
        expect(find.textContaining('empieza el lunes 14'), findsOneWidget);
        await reveal(tester, find.text('Te aviso si no completa una sesión o si algo le molesta.'));
        expect(find.text('Te aviso si no completa una sesión o si algo le molesta.'), findsOneWidget);
        expect(find.byKey(const Key('to-assign')), findsNothing, reason: 'ya asignado');
        expect(find.byKey(const Key('change-bar')), findsNothing);
        await scrollTo(tester, find.byKey(const Key('seen')), const Key('thread'));
        expect(find.text('Sofía ya lo ve'), findsOneWidget, reason: 'el borrador pasa a asignado');
        await tapIn(tester, find.byKey(const Key('pro-back')));
        await settle(tester);
        expect(find.byKey(const Key('pro-home')), findsOneWidget);
      });
    });

    testWidgets('dieta: sin lácteos baja de 1565 a 1529 kcal y marca los dos alimentos', (tester) async {
      await pumpApp(tester, proApi());
      await tapIn(tester, find.byKey(const Key('idea-milagros')));
      await settle(tester);
      await tapIn(tester, find.byKey(const Key('answer-4')));
      await settle(tester);
      expect(find.text('Déficit 1565 kcal'), findsOneWidget);
      await reveal(tester, find.byKey(const Key('composer')));
      await tester.enterText(find.byKey(const Key('composer')), 'sin lácteos');
      await tester.pump();
      await tapIn(tester, find.byKey(const Key('composer-action')));
      await settle(tester);
      await reveal(tester, find.text('Déficit 1529 kcal'));
      expect(find.text('Déficit 1529 kcal'), findsOneWidget);
      expect(find.text('2 filas cambiadas'), findsOneWidget);
    });

    testWidgets('pedido dictado: la voz llena el pedido y abre el hilo', (tester) async {
      await pumpApp(tester, proApi());
      await tapIn(tester, find.byKey(const Key('pro-request-action')));
      await settle(tester);
      await tapIn(tester, find.byKey(const Key('dictation-use')));
      await settle(tester);
      await reveal(tester, find.textContaining('Rutina para sofía, 3 días'));
      expect(find.textContaining('Rutina para sofía, 3 días'), findsOneWidget);
      expect(find.text('34 años'), findsOneWidget);
    });

    testWidgets('mensajes: la respuesta sugerida aparece sola, no se envía sola y queda marcada', (tester) async {
      await pumpApp(tester, proApi());
      await tapIn(tester, find.text('Mensajes'));
      await settle(tester);
      await tapIn(tester, find.byKey(const Key('conversation-lucia')));
      await settle(tester);
      expect(find.byKey(const Key('suggestion')), findsOneWidget, reason: 'lo último es de Lucía');
      await reveal(tester, find.text('RESPUESTA SUGERIDA · NO SE ENVÍA SOLA'));
      expect(find.text('RESPUESTA SUGERIDA · NO SE ENVÍA SOLA'), findsOneWidget);
      expect(find.textContaining('habla de dolor'), findsOneWidget);
      await tapIn(tester, find.byKey(const Key('suggestion-edit')));
      await settle(tester);
      expect(find.byKey(const Key('suggestion')), findsNothing);
      await reveal(tester, find.byKey(const Key('pro-chat-input')));
      await tester.enterText(find.byKey(const Key('pro-chat-input')), 'Mejor no corras por ahora. El lunes vemos.');
      await tapIn(tester, find.byKey(const Key('pro-chat-send')));
      await settle(tester);
      const sent = 'Mejor no corras por ahora. El lunes vemos.';
      expect(find.descendant(of: find.byType(MyBubble), matching: find.text(sent)), findsOneWidget, reason: 'va como mío');
      expect(find.text('Enviado ahora · sugerido por la IA, aprobado por ti'), findsOneWidget);
    });

    testWidgets('clientes por estado y biblioteca con buscador sin tildes', (tester) async {
      await pumpApp(tester, proApi());
      await tester.tap(find.text('Clientes'));
      await settle(tester);
      expect(find.text('9 activos'), findsOneWidget);
      expect(find.text('SIN PLAN'), findsOneWidget);
      await tester.tap(find.text('Biblioteca'));
      await settle(tester);
      await tester.enterText(find.byKey(const Key('library-search')), 'cuadriceps');
      await settle(tester, 4);
      expect(find.text('Prensa de piernas'), findsOneWidget);
      expect(find.text('Hip thrust en máquina'), findsNothing);
    });
  });

  group('Invitar cliente (API real)', () {
    testWidgets('nombre y WhatsApp, el mensaje que le llega y copiar el enlace: se crea una sola vez', (tester) async {
      final api = proApi()
        ..on('POST', '/api/invitations', (r) => FakeResponse(201, {
          'invitation': {'id': 'inv-1', 'code': 'k8F2q', 'role': 'client', 'name': r.json['name'], 'expiresAt': '2026-12-17T12:00:00Z'},
          'link': 'https://rutinaclub.com/i/k8F2q',
          'whatsappText': 'Hola Daniel, soy Karla de Gym Titan. Te armé un espacio en Rutina Club para tus rutinas y tu dieta. '
              'Entra aquí y responde 7 preguntas cortas: https://rutinaclub.com/i/k8F2q',
        }));
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
        return null;
      });
      await pumpApp(tester, api);
      await tapIn(tester, find.text('Clientes'));
      await settle(tester);
      await tapIn(tester, find.byKey(const Key('invite-client')));
      await settle(tester);
      expect(find.text('Invitar cliente'), findsOneWidget);

      // Sin nombre no se crea nada.
      await tapIn(tester, find.byKey(const Key('invite-copy')));
      await settle(tester);
      expect(find.text('Escribe su nombre.'), findsOneWidget);
      expect(api.calls('POST', '/api/invitations'), isEmpty);

      await reveal(tester, find.byKey(const Key('invite-name')));
      await tester.enterText(find.byKey(const Key('invite-name')), 'Daniel Ríos');
      await reveal(tester, find.byKey(const Key('invite-phone')));
      await tester.enterText(find.byKey(const Key('invite-phone')), '912 448 207');
      await tester.pump();
      expect(find.textContaining('Hola Daniel, soy Karla de Gym Titan', findRichText: true), findsOneWidget,
          reason: 'el mensaje se arma mientras escribe');

      await tapIn(tester, find.byKey(const Key('invite-copy')));
      await settle(tester);
      expect(api.calls('POST', '/api/invitations').single.json, {
        'channel': 'link',
        'role': 'client',
        'name': 'Daniel Ríos',
        'phone': '912 448 207',
      });
      expect(copied, 'https://rutinaclub.com/i/k8F2q');
      expect(find.textContaining('rutinaclub.com/i/k8F2q', findRichText: true), findsOneWidget);

      await tapIn(tester, find.byKey(const Key('invite-copy')));
      await settle(tester);
      expect(api.calls('POST', '/api/invitations'), hasLength(1), reason: 'mismos datos: la misma invitación');
      await tester.pump(const Duration(seconds: 5)); // el aviso de "Enlace copiado" se va
    });

    test('número de WhatsApp: con el código del país', () {
      expect(whatsappNumber('912 448 207'), '51912448207');
      expect(whatsappNumber('+51 912-448-207'), '51912448207');
      expect(whatsappNumber('+34 612 345 678'), '34612345678');
      expect(whatsappNumber(''), isNull);
    });
  });

  group('Entrada por caminos (API real)', () {
    Map<String, dynamic> orgOf(String name, String kind) => {
      ...((_me()['memberships'] as List)[1]['org'] as Map<String, dynamic>),
      'id': 'o-$kind',
      'name': name,
      'kind': kind,
    };

    // Preguntas como las de la API: el último paso del directo es el filtro de salud.
    List<Map<String, Object?>> questions(String context) => [
      {
        'key': 'objetivo', 'index': 1, 'total': 3, 'title': '¿Qué quieres lograr?', 'hint': 'Con esto arma tu primer plan.',
        'fields': [
          {'key': 'goal', 'kind': 'single', 'label': 'Objetivo', 'optional': false, 'options': [
            {'value': 'bajar_grasa', 'label': 'Bajar grasa'}, {'value': 'ganar_musculo', 'label': 'Ganar músculo'},
          ]},
        ],
      },
      {
        'key': 'lesiones', 'index': 2, 'total': 3, 'title': '¿Te duele algo?', 'hint': null,
        'fields': [
          {'key': 'injuries', 'kind': 'multi', 'label': 'Lesiones o molestias', 'optional': false, 'options': [
            {'value': 'ninguna', 'label': 'Ninguna'}, {'value': 'rodilla', 'label': 'Rodilla'}, {'value': 'hombro', 'label': 'Hombro'},
          ]},
          {'key': 'injuriesNote', 'kind': 'text', 'label': '¿Algo más?', 'optional': true},
        ],
      },
      if (context == 'direct')
        {
          'key': 'salud', 'index': 3, 'total': 3, 'title': 'Antes de empezar, tu salud', 'hint': null,
          'fields': [
            for (final (k, label) in const [('heart', '¿Un médico te dijo que tienes algo en el corazón?'), ('joints', '¿Tienes un problema en huesos o articulaciones?')])
              {'key': 'parq.$k', 'kind': 'single', 'label': label, 'optional': false, 'options': [
                {'value': 'si', 'label': 'Sí'}, {'value': 'no', 'label': 'No'},
              ]},
          ],
        }
      else
        {
          'key': 'alergias', 'index': 3, 'total': 3, 'title': '¿Alguna alergia?', 'hint': null,
          'fields': [
            {'key': 'allergies', 'kind': 'multi', 'label': 'Alergias', 'optional': false, 'options': [
              {'value': 'ninguna', 'label': 'Ninguna'}, {'value': 'lactosa', 'label': 'Lactosa'},
            ]},
          ],
        },
    ];

    /// Una API que recuerda lo creado: /me devuelve los espacios según lo que se hizo.
    FakeApi newApi() {
      final api = demoApi();
      final memberships = <Map<String, Object?>>[];
      Map<String, Object?>? clearance;
      var pending = false;
      api
        ..on('POST', '/api/auth/sign-up/email', (_) => const FakeResponse(200, {'token': 't'}, {'set-auth-token': 't'}))
        ..on('POST', '/api/auth/sign-in/email', (_) => const FakeResponse(200, {'token': 't'}, {'set-auth-token': 't'}))
        ..on('POST', '/api/onboarding/professional', (r) {
          final o = orgOf(r.json['spaceName'] as String, 'trainer');
          memberships.add({'org': o, 'role': 'owner', 'clientStatus': null, 'disciplines': r.json['disciplines']});
          return FakeResponse(201, {'org': o});
        })
        ..on('POST', '/api/onboarding/gym', (r) {
          final o = orgOf(r.json['name'] as String, 'gym');
          memberships.add({'org': o, 'role': 'owner', 'clientStatus': null, 'disciplines': ['training', 'nutrition']});
          return FakeResponse(201, {'org': o});
        })
        ..on('GET', '/api/me/profile/questions', (r) => questions(r.query['context'] ?? 'invited'))
        ..on('PUT', '/api/me/profile/answers', (_) => {'profile': {}, 'next': null})
        ..on('POST', '/api/onboarding/direct', (r) {
          final parq = (r.json['parq'] as Map).cast<String, bool>();
          final flags = [for (final e in parq.entries) if (e.value) e.key];
          clearance = {'status': flags.isEmpty ? 'clear' : 'needs_clearance', 'flags': flags, 'attestedAt': null};
          memberships.add({'org': orgOf('Karla Mendoza', 'personal'), 'role': 'client', 'clientStatus': 'active'});
          return FakeResponse(201, {'org': orgOf('Karla Mendoza', 'personal'), 'profile': {}, 'clearance': clearance});
        })
        ..on('POST', '/api/me/clearance/attest', (_) {
          clearance = {'status': 'self_attested', 'flags': clearance?['flags'] ?? [], 'attestedAt': '2026-12-10T12:00:00Z'};
          return clearance;
        })
        ..on('GET', '/api/public/invitations/by-code/nnKRwiEx', (_) => {
          'id': 'inv-link', 'email': null, 'name': 'Rosa Díaz', 'role': 'client', 'status': 'pending',
          'expiresAt': '2026-12-17T12:00:00Z',
          'org': {'name': 'Coach Karla', 'kind': 'trainer', 'brand': {'color': '#ff5a1f'}},
          'invitedBy': {'name': 'Karla Mendoza', 'image': null},
        })
        ..on('POST', '/api/invitations/by-code/nnKRwiEx/accept', (_) {
          pending = true;
          memberships.add({'org': orgOf('Coach Karla', 'trainer'), 'role': 'client', 'clientStatus': 'active'});
          return {'org': orgOf('Coach Karla', 'trainer'), 'profileQuestions': true};
        })
        ..on('GET', '/api/me', (_) => {
          'user': {'id': 'u-k', 'name': 'Karla Mendoza', 'email': 'k@x.pe', 'phone': null, 'image': null},
          'memberships': memberships,
          'profileComplete': 0,
          'clearance': clearance,
          'pendingProfileQuestions': pending,
        });
      return api;
    }

    Future<void> fill(WidgetTester tester) async {
      await reveal(tester, find.byKey(const Key('signup-name')));
      await tester.enterText(find.byKey(const Key('signup-name')), 'Karla Mendoza');
      await reveal(tester, find.byKey(const Key('signup-email')));
      await tester.enterText(find.byKey(const Key('signup-email')), 'k@x.pe');
      await reveal(tester, find.byKey(const Key('signup-password')));
      await tester.enterText(find.byKey(const Key('signup-password')), 'Pesas2026!x!');
    }

    Future<void> choose(WidgetTester tester, String path) async {
      await tapIn(tester, find.byKey(const Key('go-start')));
      await settle(tester);
      expect(find.text('¿Cómo vas a usar Rutina Club?'), findsOneWidget);
      // Los caminos se desplazan: el del gym va al final.
      await tester.ensureVisible(find.byKey(Key(path)));
      await settle(tester, 4);
      await tapIn(tester, find.byKey(Key(path)));
      await settle(tester);
    }

    Future<void> submit(WidgetTester tester) async {
      await scrollTo(tester, find.byKey(const Key('signup-submit')), const Key('entry-sheet'));
      await tapIn(tester, find.byKey(const Key('signup-submit')));
      await settle(tester, 40);
    }

    Future<void> tapKey(WidgetTester tester, String key) async {
      await tapIn(tester, find.byKey(Key(key)));
      await settle(tester);
    }

    Future<void> createSpace(WidgetTester tester) async {
      await scrollTo(tester, find.byKey(const Key('space-submit')), const Key('entry-sheet'));
      await tapIn(tester, find.byKey(const Key('space-submit')));
      await settle(tester, 40);
    }

    testWidgets('soy entrenadora: su espacio (nombre, qué arma y color) y la API lo crea', (tester) async {
      final api = newApi();
      await pumpApp(tester, api, signedIn: false);
      await choose(tester, 'go-pro');
      await fill(tester);
      await submit(tester);
      expect(find.byKey(const Key('space-form')), findsOneWidget, reason: 'antes de crear la cuenta, su espacio');
      expect(api.calls('POST', '/api/onboarding/professional'), isEmpty);
      expect(find.text('Así verán tus clientes la app'), findsOneWidget);
      await tapKey(tester, 'discipline-both');
      await tapKey(tester, 'space-color-#2563eb');
      await createSpace(tester);
      expect(api.calls('POST', '/api/onboarding/professional').single.json, {
        'spaceName': 'Coach Karla',
        'disciplines': ['training', 'nutrition'],
        'brandColor': '#2563eb',
      });
      expect(find.byKey(const Key('pro-home')), findsOneWidget);
    });

    Map<String, Object?> gymAndes() => {
      'id': 'inv-andes',
      'email': 'k@x.pe',
      'name': null,
      'role': 'trainer',
      'status': 'pending',
      'expiresAt': '2026-12-19T12:00:00Z',
      'org': {'name': 'Gym Andes', 'kind': 'gym', 'brand': {'color': '#0e7490'}},
      'invitedBy': {'name': 'Andrea Salas', 'image': null},
    };

    testWidgets('ya la invitaron a su correo: primero la invitación, y su espacio queda como alternativa', (tester) async {
      final api = newApi()..on('GET', '/api/me/invitations', (_) => [gymAndes()]);
      await pumpApp(tester, api, signedIn: false);
      await choose(tester, 'go-pro');
      await fill(tester);
      await submit(tester);
      await tapKey(tester, 'space-color-#2563eb');
      await createSpace(tester);
      // La cuenta existe, pero su espacio espera: antes, la invitación.
      expect(api.calls('POST', '/api/auth/sign-up/email'), hasLength(1));
      expect(api.calls('POST', '/api/onboarding/professional'), isEmpty);
      expect(find.text('Ya te invitaron con este correo. Únete, o crea tu propio espacio.'), findsOneWidget);
      expect(find.text('Andrea Salas te invitó como entrenador'), findsOneWidget);
      expect(find.byKey(const Key('pending-invitation-inv-andes')), findsOneWidget);
      expect(find.byKey(const Key('noorg-invite')), findsNothing, reason: 'ya tiene la invitación a la vista');
      // Prefiere lo suyo: se crea con lo que ya eligió (nombre y color).
      await scrollTo(tester, find.byKey(const Key('noorg-held')), const Key('noorg-list'));
      expect(find.text('Crear mi propio espacio'), findsOneWidget);
      await tapIn(tester, find.byKey(const Key('noorg-held')));
      await settle(tester, 40);
      expect(api.calls('POST', '/api/onboarding/professional').single.json, {
        'spaceName': 'Coach Karla',
        'disciplines': ['training'],
        'brandColor': '#2563eb',
      });
      expect(find.byKey(const Key('pro-home')), findsOneWidget);
    });

    testWidgets('el gym también: con una invitación esperando, «Crear Gym Titan» queda de alternativa', (tester) async {
      final api = newApi()..on('GET', '/api/me/invitations', (_) => [gymAndes()]);
      await pumpApp(tester, api, signedIn: false);
      await choose(tester, 'go-gym');
      await fill(tester);
      await submit(tester);
      await reveal(tester, find.byKey(const Key('signup-space')));
      await tester.enterText(find.byKey(const Key('signup-space')), 'Gym Titan');
      await reveal(tester, find.byKey(const Key('signup-district')));
      await tester.enterText(find.byKey(const Key('signup-district')), 'Miraflores');
      await scrollTo(tester, find.byKey(const Key('gym-submit')), const Key('entry-sheet'));
      await tapIn(tester, find.byKey(const Key('gym-submit')));
      await settle(tester, 40);
      expect(api.calls('POST', '/api/onboarding/gym'), isEmpty);
      expect(find.text('Ya te invitaron con este correo. Únete, o crea tu gym.'), findsOneWidget);
      await scrollTo(tester, find.byKey(const Key('noorg-held')), const Key('noorg-list'));
      expect(find.text('Crear Gym Titan'), findsOneWidget);
    });

    testWidgets('nutricionista: la app propone "Nutri"; si escribe otro nombre, se respeta', (tester) async {
      final api = newApi();
      await pumpApp(tester, api, signedIn: false);
      await choose(tester, 'go-pro');
      await fill(tester);
      await submit(tester);
      await tapKey(tester, 'discipline-nutrition');
      expect(find.text('Nutri Karla'), findsWidgets);
      await createSpace(tester);
      expect(api.calls('POST', '/api/onboarding/professional').single.json, {
        'spaceName': 'Nutri Karla',
        'disciplines': ['nutrition'],
      }, reason: 'con el naranja de fábrica no manda color');
    });

    testWidgets('su espacio: nombre propio, sin nombre no sigue, y atrás vuelve a la cuenta', (tester) async {
      final api = newApi();
      await pumpApp(tester, api, signedIn: false);
      await choose(tester, 'go-pro');
      await fill(tester);
      await submit(tester);
      await tester.enterText(find.byKey(const Key('space-name')), '');
      await createSpace(tester);
      expect(find.text('Escribe el nombre de tu espacio.'), findsOneWidget);
      expect(api.calls('POST', '/api/onboarding/professional'), isEmpty);
      await tester.enterText(find.byKey(const Key('space-name')), 'Karla Fit');
      await tapKey(tester, 'discipline-both');
      expect(find.text('Karla Fit'), findsWidgets, reason: 'lo que escribió no se pisa');
      await tester.tap(find.byKey(const Key('entry-back')));
      await settle(tester);
      expect(find.byKey(const Key('signup-submit')), findsOneWidget);
      await submit(tester);
      await createSpace(tester);
      expect(api.calls('POST', '/api/onboarding/professional').single.json['spaceName'], 'Karla Fit');
    });

    testWidgets('tengo un gym: nombre y distrito (sin preguntar el tamaño del equipo)', (tester) async {
      final api = newApi();
      await pumpApp(tester, api, signedIn: false);
      await choose(tester, 'go-gym');
      await fill(tester);
      await submit(tester);
      expect(find.byKey(const Key('gym-form')), findsOneWidget, reason: 'después de la cuenta, su gym');
      Future<void> createGym() async {
        await scrollTo(tester, find.byKey(const Key('gym-submit')), const Key('entry-sheet'));
        await tester.tap(find.byKey(const Key('gym-submit')));
        await settle(tester, 40);
      }
      await createGym();
      expect(find.text('Escribe el nombre de tu gym.'), findsOneWidget);
      expect(find.text('Escribe el distrito.'), findsOneWidget);
      expect(find.text('¿Cuántos entrenadores y nutricionistas?'), findsNothing);
      expect(api.calls('POST', '/api/onboarding/gym'), isEmpty);

      await tester.enterText(find.byKey(const Key('signup-space')), 'Gym Titan');
      await tester.enterText(find.byKey(const Key('signup-district')), 'Miraflores');
      await createGym();
      expect(api.calls('POST', '/api/onboarding/gym').single.json, {
        'name': 'Gym Titan',
        'district': 'Miraflores',
      });
      expect(find.byKey(const Key('pro-home')), findsOneWidget);
    });

    testWidgets('atrás desde el formulario vuelve a los caminos', (tester) async {
      await pumpApp(tester, newApi(), signedIn: false);
      await choose(tester, 'go-gym');
      await tester.tap(find.byKey(const Key('entry-back')));
      await settle(tester);
      expect(find.byKey(const Key('go-pro')), findsOneWidget);
    });

    testWidgets('por mi cuenta: ficha guiada, filtro de salud con un «Sí», visto bueno y a su inicio', (tester) async {
      final api = newApi();
      await pumpApp(tester, api, signedIn: false);
      await choose(tester, 'go-signup');
      await fill(tester);
      await submit(tester);
      expect(find.byKey(const Key('ficha-objetivo')), findsOneWidget, reason: 'sin espacio aún: primero su ficha');
      expect(api.calls('GET', '/api/me/profile/questions').single.query['context'], 'direct');
      expect(find.text('1 de 3'), findsOneWidget);

      // Sin responder no avanza.
      await tapKey(tester, 'ficha-next');
      expect(find.byKey(const Key('ficha-missing-goal')), findsOneWidget);
      await tapKey(tester, 'opt-goal-bajar_grasa');
      await tapKey(tester, 'ficha-next');
      expect(api.calls('PUT', '/api/me/profile/answers').single.json, {'stepKey': 'objetivo', 'answers': {'goal': 'bajar_grasa'}});

      // «Ninguna» excluye al resto.
      await tapKey(tester, 'opt-injuries-rodilla');
      await tapKey(tester, 'opt-injuries-ninguna');
      await tapKey(tester, 'ficha-next');
      expect(api.calls('PUT', '/api/me/profile/answers').last.json, {'stepKey': 'lesiones', 'answers': {'injuries': ['ninguna']}});

      // La salud no va a la ficha: crea su espacio con el PAR-Q.
      await tapKey(tester, 'opt-parq.heart-no');
      await tapKey(tester, 'opt-parq.joints-si');
      await tapKey(tester, 'ficha-next');
      expect(api.calls('PUT', '/api/me/profile/answers').length, 2);
      expect(api.calls('POST', '/api/onboarding/direct').single.json, {
        'profile': <String, Object>{},
        'parq': {'heart': false, 'joints': true},
      });
      expect(find.byKey(const Key('ficha-clearance')), findsOneWidget);
      expect(find.text('¿Tienes un problema en huesos o articulaciones?'), findsOneWidget);

      await tapKey(tester, 'clearance-attest');
      expect(api.calls('POST', '/api/me/clearance/attest').single.json, {'confirm': true});
      // Con su espacio y el visto bueno, su app: Hoy con sus pestañas (sin Mensajes, con su
      // progreso y su entrenador IA; el catálogo se abre desde Hoy y Mi cuenta).
      await settle(tester);
      expect(find.byKey(const Key('today-list')), findsOneWidget);
      expect(find.byKey(const Key('tab-/progreso')), findsOneWidget);
      expect(find.byKey(const Key('tab-/entrenador')), findsOneWidget);
      expect(find.text('Mensajes'), findsNothing);
    });

    testWidgets('sin espacio no es un callejón: por su cuenta abre la ficha; como profesional elige qué arma', (tester) async {
      final api = newApi();
      await pumpApp(tester, api);
      await scrollTo(tester, find.byKey(const Key('noorg-direct')), const Key('noorg-list'));
      await tester.tap(find.byKey(const Key('noorg-direct')));
      await settle(tester, 30);
      expect(find.byKey(const Key('ficha-objetivo')), findsOneWidget);
    });

    testWidgets('sin espacio, como profesional: hoja con qué arma y crea su espacio', (tester) async {
      final api = newApi();
      await pumpApp(tester, api);
      await scrollTo(tester, find.byKey(const Key('noorg-pro')), const Key('noorg-list'));
      await tester.tap(find.byKey(const Key('noorg-pro')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('noorg-pro-create')));
      await settle(tester, 30);
      expect(api.calls('POST', '/api/onboarding/professional').single.json, {
        'spaceName': 'Coach Karla',
        'disciplines': ['training'],
      });
      expect(find.byKey(const Key('pro-home')), findsOneWidget);
    });

    testWidgets('invitación por enlace: código, su propio correo, se une y responde su ficha', (tester) async {
      final api = newApi();
      await pumpApp(tester, api, signedIn: false);
      await choose(tester, 'go-invitation');
      await tester.enterText(find.byKey(const Key('invitation-code')), 'Mira: https://rutinaclub.com/i/nnKRwiEx');
      await tester.tap(find.byKey(const Key('invitation-search')));
      await settle(tester, 30);
      expect(find.text('Para Rosa Díaz'), findsOneWidget);
      await tester.tap(find.byKey(const Key('invitation-accept')));
      await settle(tester);
      expect(tester.widget<EditableText>(find.descendant(of: find.byKey(const Key('signup-name')), matching: find.byType(EditableText))).controller.text, 'Rosa Díaz');
      await tester.enterText(find.byKey(const Key('signup-email')), 'rosa@x.pe');
      await tester.enterText(find.byKey(const Key('signup-password')), 'Pesas2026!x!');
      await tester.tap(find.byKey(const Key('signup-submit')));
      await settle(tester, 60);
      expect(api.calls('POST', '/api/auth/sign-up/email').single.json['email'], 'rosa@x.pe');
      expect(api.calls('POST', '/api/invitations/by-code/nnKRwiEx/accept'), hasLength(1));
      expect(find.byKey(const Key('ficha-objetivo')), findsOneWidget, reason: 'el cliente responde su ficha al entrar');
      expect(api.calls('GET', '/api/me/profile/questions').single.query['context'], 'invited');

      await tapKey(tester, 'opt-goal-ganar_musculo');
      await tapKey(tester, 'ficha-next');
      await tapKey(tester, 'opt-injuries-hombro');
      await tester.enterText(find.byKey(const Key('input-injuriesNote')), 'Me lo disloqué en 2023');
      await tapKey(tester, 'ficha-next');
      expect(api.calls('PUT', '/api/me/profile/answers').last.json, {
        'stepKey': 'lesiones',
        'answers': {'injuries': ['hombro'], 'injuriesNote': 'Me lo disloqué en 2023'},
      });
      await tapKey(tester, 'opt-allergies-lactosa');
      await tapKey(tester, 'ficha-next');
      expect(find.byKey(const Key('ficha-done')), findsOneWidget);
      await tapKey(tester, 'ficha-finish');
      await settle(tester, 30);
      expect(find.byKey(const Key('ficha-done')), findsNothing, reason: 'termina en Hoy y no vuelve a abrirla');
      expect(GoRouter.of(tester.element(find.byType(Scaffold).first)).routerDelegate.currentConfiguration.uri.path, '/hoy');
    });
  });
}

/// Espera a que [done] se cumpla (lo que llega del hilo es asíncrono).
Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 3000 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  expect(done(), isTrue, reason: 'no llegó a tiempo');
}
