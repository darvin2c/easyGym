import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/api_client.dart';
import '../../core/theme/app_theme.dart';
import '../../pro/models.dart';
import '../../state/notifications.dart';
import '../../state/services.dart';
import '../../state/session.dart';
import '../common.dart';
import '../fx/brand_fx.dart';
import '../fx/kit.dart';
import '../fx/motion.dart';
import '../hilo/hilo.dart';
import '../shell.dart' show TopBar;
import 'invite_sheet.dart';
import 'lists.dart' show proClientsProvider;
import 'open_threads.dart' show OpenThreadsStrip;
import 'pro_common.dart';

final proHomeProvider = FutureProvider<ProHome>((ref) {
  ref.watch(activeOrgIdProvider);
  // En vivo: una propuesta nueva, alguien que empezó a entrenar, un check-in. Y al reconectar.
  final live = ref.watch(notificationsLiveProvider);
  if (live != null) {
    final subs = [live.inbox.listen((_) => ref.invalidateSelf()), live.reconnected.listen((_) => ref.invalidateSelf())];
    ref.onDispose(() {
      for (final s in subs) {
        s.cancel();
      }
    });
  }
  return ref.read(servicesProvider).pro.home();
});

/// Inicio del profesional: el pedido libre (escrito o dictado), lo que espera su visto bueno,
/// quién pidió entrenar con él y quién necesita atención.
class ProHomeScreen extends ConsumerWidget {
  const ProHomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final home = ref.watch(proHomeProvider);
    final bottom = MediaQuery.paddingOf(context).bottom + 16;
    return BrandBackdrop(
      child: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () => ref.refresh(proHomeProvider.future),
          child: ListView(
            key: const Key('pro-home'),
            padding: EdgeInsets.only(bottom: bottom),
            children: [
              const TopBar(),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: switch (home) {
                  AsyncData(:final value) => _Body(home: value),
                  AsyncError() => Column(
                    children: [
                      const Notice(icon: Icons.cloud_off_rounded, text: 'No pudimos cargar tu inicio.'),
                      TextButton(onPressed: () => ref.invalidate(proHomeProvider), child: const Text('Reintentar')),
                    ],
                  ),
                  _ => const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator())),
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.home});
  final ProHome home;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = ref.watch(meProvider)?.firstName ?? home.firstName;
    final p = home.proposals;
    // Sin clientes no hay nada «al día»: se dice que faltan y cómo llegan. Mientras no se sabe, nada.
    final clients = ref.watch(proClientsProvider).value;
    final noClients = clients != null && clients.isEmpty;
    final calm = p.isEmpty && home.requests.isEmpty && home.attention.isEmpty;
    final items = <Widget>[
      _Composer(name: name, ideas: home.ideas, summary: noClients ? null : home.summary),
      const OpenThreadsStrip(),
      if (p.isNotEmpty) ...[
        SectionLabel('Por aprobar', trailing: '1 de ${home.proposalsTotal ?? p.length}'),
        _Deck(key: ValueKey(p.first.id), proposal: p.first, position: '1 de ${home.proposalsTotal ?? p.length}'),
      ],
      if (home.requests.isNotEmpty) ...[
        SectionLabel(home.requests.length == 1 ? 'Solicitud del catálogo' : 'Solicitudes del catálogo · ${home.requests.length}'),
        for (final r in home.requests.take(2)) ...[_RequestCard(request: r), const SizedBox(height: 10)],
        if (home.requests.length > 2)
          Center(
            child: TextButton(onPressed: () => context.push('/pro/solicitudes'), child: const Text('Ver todas')),
          ),
      ],
      if (home.attention.isNotEmpty) ...[
        SectionLabel('Necesitan atención · ${home.attention.length}'),
        _AttentionList(items: home.attention),
      ],
      if (calm && noClients) const _NoClients(),
      if (calm && clients != null && clients.isNotEmpty) const _AllCaughtUp(),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [for (var i = 0; i < items.length; i++) Entrance(index: i < 6 ? i : 6, child: items[i])],
    );
  }
}

/// "¿Qué armamos hoy?": se escribe o se dicta lo que se quiere, y abre el hilo con la IA.
class _Composer extends ConsumerStatefulWidget {
  const _Composer({required this.name, required this.ideas, this.summary});

  /// El día en una línea, de la API («Hoy entrenan 3 de tus 9 clientes…»).
  final String? summary;
  final String name;
  final List<Idea> ideas;

  @override
  ConsumerState<_Composer> createState() => _ComposerState();
}

class _ComposerState extends ConsumerState<_Composer> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _open(String request) {
    if (request.trim().isEmpty) return;
    FocusScope.of(context).unfocus();
    _text.clear();
    setState(() {});
    context.push('/pro/hilo', extra: request.trim());
  }

  Future<void> _dictate() async {
    final said = await dictate(context, ref.read(servicesProvider).dictation);
    if (said != null && mounted) _open(said);
  }

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    final g = b.grays;
    final typing = _text.text.trim().isNotEmpty;
    return Surface(
      padding: const EdgeInsets.fromLTRB(18, 22, 18, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text('¿Qué armamos hoy,\n${widget.name}?', style: RcFont.title(31, color: g.foreground, height: 1.08)),
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.fromLTRB(18, 6, 8, 8),
            decoration: BoxDecoration(color: g.secondary, borderRadius: BorderRadius.circular(22)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('pro-request'),
                    controller: _text,
                    minLines: 2,
                    maxLines: 5,
                    textInputAction: TextInputAction.send,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: _open,
                    style: const TextStyle(fontSize: 16.5, height: 1.4),
                    decoration: InputDecoration(
                      hintText: 'Rutina para Sofía, 3 días, empieza de cero…',
                      hintStyle: TextStyle(color: g.mutedForeground),
                      // Sin el borde ni el relleno del tema: el campo es la píldora gris.
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      isCollapsed: true,
                      contentPadding: const EdgeInsets.only(top: 12, bottom: 12),
                    ),
                  ),
                ),
                Semantics(
                  button: true,
                  label: typing ? 'Pedir a la IA' : 'Dictar el pedido',
                  onTap: typing ? () => _open(_text.text) : _dictate,
                  excludeSemantics: true,
                  child: Pressable(
                    onTap: typing ? () => _open(_text.text) : _dictate,
                    child: Container(
                      key: const Key('pro-request-action'),
                      width: 50,
                      height: 50,
                      decoration: BoxDecoration(color: typing ? b.fill : inkOf(context), shape: BoxShape.circle),
                      child: Icon(
                        typing ? Icons.arrow_upward_rounded : Icons.mic_none_rounded,
                        color: typing ? b.fillForeground : Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          // El día en una línea, bajo el pedido: con letra grande el campo no baja de la pantalla.
          if (widget.summary case final s? when s.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 4),
              child: Muted(s.trim(), key: const Key('pro-day-summary'), size: 15),
            ),
          const SizedBox(height: 6),
          for (var i = 0; i < widget.ideas.length; i++) ...[
            if (i > 0) Divider(height: 1, color: g.border.withValues(alpha: 0.7)),
            _IdeaRow(
              idea: widget.ideas[i],
              onTap: () => widget.ideas[i].checkin
                  ? context.push(
                      Uri(
                        path: '/pro/cliente/${widget.ideas[i].clientId}',
                        queryParameters: {'nombre': widget.ideas[i].name ?? ''},
                      ).toString(),
                    )
                  : _open(widget.ideas[i].request),
            ),
          ],
        ],
      ),
    );
  }
}

class _IdeaRow extends StatelessWidget {
  const _IdeaRow({required this.idea, required this.onTap});
  final Idea idea;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    final words = idea.text.split(' ');
    // El nombre va en negrita: hasta el primer verbo ("no", "necesita", "envió").
    final cut = words.indexWhere((w) => const ['no', 'necesita', 'envió', 'pidió'].contains(w));
    final who = cut <= 0 ? idea.text : words.take(cut).join(' ');
    final rest = cut <= 0 ? '' : ' ${words.skip(cut).join(' ')}';
    return InkWell(
      key: Key('idea-${idea.clientId}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            PersonAvatar(name: idea.name ?? who, size: 38),
            const SizedBox(width: 12),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: who, style: const TextStyle(fontWeight: FontWeight.w800)),
                    TextSpan(text: rest),
                  ],
                ),
                style: const TextStyle(fontSize: 15.5),
              ),
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 120),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(idea.action, maxLines: 1, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: b.primary)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// La propuesta de arriba del mazo: oscura, con lo de ahora tachado y lo propuesto. Aprobar la manda;
/// "Abrir" muestra el detalle y permite descartarla.
class _Deck extends ConsumerStatefulWidget {
  const _Deck({super.key, required this.proposal, this.position});
  final Proposal proposal;

  /// "1 de 3".
  final String? position;

  @override
  ConsumerState<_Deck> createState() => _DeckState();
}

class _DeckState extends ConsumerState<_Deck> {
  bool _busy = false;

  /// Una por pantalla del mazo: repetir el toque no la aplica dos veces.
  late final _key = 'deck-${widget.proposal.id}-${DateTime.now().microsecondsSinceEpoch}';

  Future<void> _approve() async {
    setState(() => _busy = true);
    final p = widget.proposal;
    try {
      await ref.read(servicesProvider).pro.approve(p.id, key: _key);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      showToast(context, 'Aprobado: ${p.firstName} ya lo ve.');
    } on ApiException catch (e) {
      if (!mounted) return;
      // Con un 409 (venció, cambió el plan, la seguridad) se abre para ver qué pasó.
      if (e.status == 409) return _open();
      showToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) showToast(context, 'No se pudo. Intenta de nuevo.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
      ref.invalidate(proHomeProvider);
    }
  }

  Future<void> _open() async {
    final p = widget.proposal;
    await context.push('/pro/propuesta/${p.id}${widget.position == null ? '' : '?pos=${Uri.encodeComponent(widget.position!)}'}', extra: p);
    ref.invalidate(proHomeProvider);
  }

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    final p = widget.proposal;
    const white = Colors.white;
    final soft = Colors.white.withValues(alpha: 0.62);
    return Container(
      key: const Key('deck'),
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
      decoration: BoxDecoration(color: inkOf(context), borderRadius: BorderRadius.circular(30)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Eyebrow('${p.kind} · ${p.age}', dot: true, color: soft),
          const SizedBox(height: 14),
          Row(
            children: [
              PersonAvatar(name: p.clientName, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.clientName, style: const TextStyle(color: white, fontSize: 16, fontWeight: FontWeight.w800)),
                    Text(p.plan, style: TextStyle(color: soft, fontSize: 14.5)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(p.reason, style: RcFont.title(21, color: white, height: 1.22)),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: white.withValues(alpha: 0.07), borderRadius: BorderRadius.circular(18)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Eyebrow('Ahora', color: soft),
                      const SizedBox(height: 4),
                      Text(
                        p.before,
                        style: TextStyle(
                          color: soft,
                          fontSize: 14.5,
                          decoration: TextDecoration.lineThrough,
                          decorationColor: soft,
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 18, 10, 0),
                  child: Icon(Icons.chevron_right_rounded, color: soft, size: 20),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Eyebrow('Propuesta', color: soft),
                      const SizedBox(height: 4),
                      Text(p.after, style: const TextStyle(color: white, fontSize: 15, fontWeight: FontWeight.w800)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const Key('deck-open'),
                  onPressed: _busy ? null : _open,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: white,
                    minimumSize: const Size.fromHeight(52),
                    side: BorderSide(color: white.withValues(alpha: 0.35)),
                    shape: const StadiumBorder(),
                    textStyle: TextStyle(fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily, fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                  child: const Text('Abrir'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  key: const Key('deck-approve'),
                  onPressed: _busy || widget.proposal.blocked ? null : _approve,
                  style: FilledButton.styleFrom(
                    backgroundColor: b.fill,
                    foregroundColor: b.fillForeground,
                    minimumSize: const Size.fromHeight(52),
                    shape: const StadiumBorder(),
                    textStyle: TextStyle(fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily, fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                  child: const Text('Aprobar'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Alguien del catálogo quiere entrenar contigo: se decide viendo su ficha, en la solicitud.
class _RequestCard extends StatelessWidget {
  const _RequestCard({required this.request});
  final JoinRequest request;

  @override
  Widget build(BuildContext context) => Surface(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            PersonAvatar(name: request.name, size: 42),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(request.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  Muted(request.summary, size: 14),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        BrandButton(
          key: Key('request-open-${request.id}'),
          label: 'Ver su ficha y decidir',
          height: 48,
          onTap: () => context.push('/pro/solicitud/${request.id}'),
        ),
      ],
    ),
  );
}

class _AttentionList extends StatelessWidget {
  const _AttentionList({required this.items});
  final List<Attention> items;

  @override
  Widget build(BuildContext context) {
    final g = context.grays;
    return Surface(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) Divider(height: 1, indent: 66, color: g.border.withValues(alpha: 0.7)),
            InkWell(
              key: Key('attention-${items[i].clientId}'),
              onTap: () => context.push('/pro/mensajes/${items[i].clientId}'),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
                child: Row(
                  children: [
                    PersonAvatar(name: items[i].name, size: 38),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(items[i].name, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
                          Muted(
                            items[i].more > 0
                                ? '${items[i].reason} · y ${items[i].more} ${items[i].more == 1 ? 'cosa' : 'cosas'} más'
                                : items[i].reason,
                            size: 14,
                          ),
                        ],
                      ),
                    ),
                    if (items[i].since.isEmpty && items[i].urgent)
                      Icon(Icons.priority_high_rounded, size: 20, color: context.brand.danger),
                    const SizedBox(width: 10),
                    Text(
                      items[i].since,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: items[i].urgent ? context.brand.danger : g.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Recién llegado, sin clientes: lo primero es invitar al primero.
class _NoClients extends StatelessWidget {
  const _NoClients();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 22),
    child: ProEmpty(
      key: const Key('no-clients'),
      icon: Icons.person_add_alt_1_rounded,
      title: 'Aún no tienes clientes',
      text: 'Invita al primero con un enlace. Cuando llene su ficha, aparece aquí y le armas su plan con la IA.',
      action: BrandButton(
        key: const Key('no-clients-invite'),
        label: 'Invitar a un cliente',
        icon: Icons.person_add_alt_1_rounded,
        onTap: () => showInviteClient(context),
      ),
    ),
  );
}

/// Nada por aprobar ni nadie que necesite atención: se dice, y lo siguiente que suma es invitar.
class _AllCaughtUp extends StatelessWidget {
  const _AllCaughtUp();

  @override
  Widget build(BuildContext context) {
    final g = context.grays;
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Surface(
        key: const Key('all-caught-up'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: context.brand.successSoft, borderRadius: BorderRadius.circular(14)),
                  child: Icon(Icons.check_rounded, color: context.brand.success),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text('Todo al día', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: g.foreground)),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              'Tus clientes tienen su plan y nadie lleva una semana sin entrenar. Si alguien necesita algo, aparece aquí.',
              style: TextStyle(fontSize: 15, height: 1.4, color: g.mutedForeground),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              key: const Key('caught-up-invite'),
              onPressed: () => showInviteClient(context),
              icon: const Icon(Icons.person_add_alt_1_rounded),
              label: const Text('Invitar a un cliente', style: TextStyle(fontWeight: FontWeight.w800)),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48), foregroundColor: g.foreground),
            ),
          ],
        ),
      ),
    );
  }
}
