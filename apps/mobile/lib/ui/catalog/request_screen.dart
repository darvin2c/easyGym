import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../catalog/models.dart';
import '../../core/api/api_client.dart';
import '../../core/format.dart';
import '../../core/theme/app_theme.dart';
import '../../state/catalog.dart';
import '../../state/services.dart';
import '../../state/session.dart';
import '../common.dart';
import '../fx/glass_sheet.dart';
import '../fx/kit.dart';
import '../hilo/hilo.dart';
import 'catalog_common.dart';

/// "Solicitud enviada" (prototipo `catalogo.html`): qué pasa ahora y, mientras espera, un hilo
/// corto con el profesional. Al decidirse, lo que pasó y el siguiente paso.
class HireRequestScreen extends ConsumerWidget {
  const HireRequestScreen({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(myHireRequestsProvider);
    final g = context.grays;
    return Scaffold(
      backgroundColor: g.canvas,
      body: SafeArea(
        child: AsyncBody<List<HireRequest>>(
          value: list,
          onRetry: () => ref.invalidate(myHireRequestsProvider),
          loading: const Padding(padding: EdgeInsets.all(20), child: SkeletonRows(rows: 4)),
          builder: (all) {
            final r = all.where((x) => x.id == id).firstOrNull;
            // Recién enviada, la lista se está volviendo a pedir y aún trae la de antes: se espera.
            if (r == null && list.isLoading) {
              return const Padding(padding: EdgeInsets.all(20), child: SkeletonRows(rows: 4));
            }
            if (r == null) {
              return const Center(child: Muted('Esta solicitud ya no está.', size: 16));
            }
            return _Body(request: r);
          },
        ),
      ),
    );
  }
}

class _Body extends ConsumerStatefulWidget {
  const _Body({required this.request});
  final HireRequest request;

  @override
  ConsumerState<_Body> createState() => _BodyState();
}

class _BodyState extends ConsumerState<_Body> {
  var _sending = false;
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  HireRequest get r => widget.request;
  ({String id, bool asPro}) get _key => (id: r.id, asPro: false);

  Future<void> _send(String text) async {
    setState(() => _sending = true);
    try {
      await ref.read(servicesProvider).catalog.sendRequestMessage(r.id, text);
      ref.invalidate(hireMessagesProvider(_key));
      await ref.read(hireMessagesProvider(_key).future);
      // Lo recién escrito queda a la vista.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);
        }
      });
    } catch (e) {
      if (mounted) showToast(context, ApiException.from(e).message, error: true);
      // Ya se decidió mientras escribía: la pantalla cambia a lo que pasó.
      ref.invalidate(myHireRequestsProvider);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _cancel() async {
    final ok = await showConfirmSheet(
      context,
      title: '¿Cancelar la solicitud?',
      message: '${r.toFirst} ya no la verá. Puedes buscar a otra persona cuando quieras.',
      confirm: 'Cancelar solicitud',
      cancel: 'Seguir esperando',
      icon: Icons.close_rounded,
    );
    if (!ok || !mounted) return;
    try {
      await ref.read(servicesProvider).catalog.cancelRequest(r.id);
      ref.invalidate(myHireRequestsProvider);
      if (mounted) showToast(context, 'Cancelaste la solicitud.');
    } catch (e) {
      if (mounted) showToast(context, ApiException.from(e).message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = context.grays;
    final name = r.toFirst;
    final messages = ref.watch(hireMessagesProvider(_key));
    final profile = ref.watch(proProfileProvider(r.toUserId)).value;
    final response = responseText(profile?.card.stats.responseMedianMinutes);
    final (icon, tone, title, subtitle) = switch (r.status) {
      'pending' => (
        Icons.check_rounded,
        context.brand.fill,
        'Solicitud enviada',
        response == null ? '$name te responde pronto.' : '$name suele responder en ${_long(response)}.',
      ),
      'accepted' => (Icons.celebration_rounded, context.brand.success, '$name te aceptó', 'Desde ahora entrenas con $name.'),
      'rejected' => (
        Icons.close_rounded,
        g.mutedForeground,
        '$name no puede tomarte ahora',
        r.rejectReason ?? 'No es por ti: puede que no tenga cupo. Hay más profesionales.',
      ),
      'expired' => (Icons.schedule_rounded, g.mutedForeground, 'La solicitud venció', '$name no respondió en 7 días.'),
      _ => (Icons.block_rounded, g.mutedForeground, 'Cancelaste la solicitud', 'Puedes buscar a otra persona cuando quieras.'),
    };
    return Column(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: 6, top: 4),
            child: IconButton(
              tooltip: 'Atrás',
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () => context.canPop() ? context.pop() : context.go('/hoy'),
            ),
          ),
        ),
        Expanded(
          child: ListView(
            key: const Key('hire-request'),
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
            children: [
              Center(
                child: Container(
                  width: 92,
                  height: 92,
                  decoration: BoxDecoration(color: tone, borderRadius: BorderRadius.circular(28)),
                  child: Icon(icon, color: Colors.white, size: 52),
                ),
              ),
              const SizedBox(height: 22),
              Text(title, textAlign: TextAlign.center, style: RcFont.title(30, color: g.foreground)),
              const SizedBox(height: 6),
              Muted(subtitle, size: 16, align: TextAlign.center),
              const SizedBox(height: 24),
              if (r.pending) ...[
                _Step(
                  n: 1,
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: '$name revisa tu ficha y te acepta. '),
                        WidgetSpan(
                          alignment: PlaceholderAlignment.baseline,
                          baseline: TextBaseline.alphabetic,
                          child: GestureDetector(
                            key: const Key('hire-what-they-see'),
                            onTap: () => _whatTheySee(context, r),
                            child: Text(
                              'Lo que ve',
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: context.brand.primary),
                            ),
                          ),
                        ),
                      ],
                    ),
                    style: const TextStyle(fontSize: 16, height: 1.4),
                  ),
                ),
                _Step(n: 2, child: Text('Te escribe para acordar cómo trabajarán.', style: _stepStyle)),
                _Step(n: 3, child: Text('Desde ahí, $name aprueba tus cambios de plan.', style: _stepStyle)),
                const SizedBox(height: 18),
                Eyebrow('Mientras esperas · a $name'),
                const SizedBox(height: 10),
                _Thread(messages: messages, me: r.fromName),
              ] else if (r.status == 'accepted') ...[
                const Muted(
                  'Tus entrenamientos y tu avance ya están con tu profesional. Tu conversación con el entrenador IA se queda contigo.',
                  size: 15,
                  align: TextAlign.center,
                ),
              ],
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: r.pending
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ThreadComposer(
                        hint: 'Escríbele a $name…',
                        enabled: !_sending,
                        onSend: (t) => _send(t),
                      ),
                      TextButton(key: const Key('hire-cancel'), onPressed: _cancel, child: const Text('Cancelar solicitud')),
                    ],
                  )
                : r.status == 'accepted'
                ? BrandButton(
                    key: const Key('hire-go'),
                    label: 'Ir con $name',
                    onTap: () => enterHiredSpace(ref, hireOrgId: profile?.hireOrgId),
                  )
                : BrandButton(
                    key: const Key('hire-search'),
                    label: 'Buscar otro profesional',
                    secondary: true,
                    onTap: () => context.go('/profesionales'),
                  ),
          ),
        ),
      ],
    );
  }

  static const _stepStyle = TextStyle(fontSize: 16, height: 1.4);

  /// "1 h" → "1 hora".
  static String _long(String s) => s.replaceAll(RegExp(r'^1 h$'), '1 hora').replaceAll(RegExp(r' h$'), ' horas');
}

class _Step extends StatelessWidget {
  const _Step({required this.n, required this.child});
  final int n;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 30,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: inkOf(context), shape: BoxShape.circle),
          child: Text('$n', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
        ),
        const SizedBox(width: 14),
        Expanded(child: Padding(padding: const EdgeInsets.only(top: 3), child: child)),
      ],
    ),
  );
}

/// El hilo corto de la solicitud: lo mío a la derecha, lo del otro con su avatar.
class _Thread extends StatelessWidget {
  const _Thread({required this.messages, required this.me});
  final AsyncValue<List<HireMessage>> messages;
  final String me;

  @override
  Widget build(BuildContext context) => AsyncBody<List<HireMessage>>(
    value: messages,
    loading: const SkeletonRows(rows: 1),
    builder: (list) => list.isEmpty
        ? const Muted('Si quieres contarle algo más, escríbele aquí.', size: 14.5)
        : HireThread(messages: list, mine: (m) => m.mine ?? m.authorName == me),
  );
}

/// Los mensajes de una solicitud, para las dos partes.
class HireThread extends StatelessWidget {
  const HireThread({super.key, required this.messages, required this.mine});
  final List<HireMessage> messages;
  final bool Function(HireMessage) mine;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final m in messages) ...[
        if (mine(m)) MyBubble(m.body) else OtherBubble(name: m.authorName, text: m.body, time: timeOf(m.at)),
        const SizedBox(height: 10),
      ],
    ],
  );
}

/// Lo que ve el profesional de quien pide: su ficha en frases, sus señales y su avance.
Future<void> _whatTheySee(BuildContext context, HireRequest r) => showGlassSheet<void>(
  context,
  builder: (context) {
    final s = r.snapshot;
    return Padding(
      padding: sheetPadding,
      child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Lo que ve ${r.toFirst}', style: RcFont.title(24, color: context.grays.foreground)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final f in s.facts) Tag(f),
            if (r.shareHistory && s.sessions > 0)
              Tag('${s.sessions} sesiones${s.compliancePct == null ? '' : ' · ${s.compliancePct} %'}'),
          ],
        ),
        for (final risk in s.risks) ...[const SizedBox(height: 10), Notice(text: risk.detail)],
        const SizedBox(height: 12),
        Muted(
          r.shareHistory
              ? 'También ve tu plan actual. Tu conversación con el entrenador IA no se comparte.'
              : 'No compartiste tu historial: solo ve tu ficha.',
          size: 14,
        ),
      ],
      ),
    );
  },
);

/// Ya es cliente del espacio del profesional: recarga sus espacios y entra a ese (su espacio
/// personal quedó en pausa). La app cambia sola de modo.
Future<void> enterHiredSpace(WidgetRef ref, {String? hireOrgId}) async {
  final session = ref.read(sessionProvider.notifier);
  await session.refresh();
  final orgs = ref.read(sessionProvider).memberships;
  final target =
      orgs.where((m) => m.org.id == hireOrgId && !m.inactive).firstOrNull ??
      orgs.where((m) => m.org.kind != 'personal' && !m.inactive).firstOrNull;
  if (target != null) await session.selectOrg(target.org.id);
}
