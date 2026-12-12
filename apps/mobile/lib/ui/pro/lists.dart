import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../pro/models.dart';
import '../../state/services.dart';
import '../../state/session.dart';
import '../common.dart';
import '../fx/brand_fx.dart';
import '../fx/kit.dart';
import '../hilo/hilo.dart';
import 'pro_common.dart';
import 'invite_sheet.dart';

final proClientsProvider = FutureProvider<List<ClientRow>>((ref) {
  ref.watch(activeOrgIdProvider);
  return ref.read(servicesProvider).pro.clients();
});

final proConversationsProvider = FutureProvider<List<Conversation>>((ref) {
  ref.watch(activeOrgIdProvider);
  return ref.read(servicesProvider).pro.conversations();
});

/// Una pestaña del profesional: título grande y su lista.
class _TabPage extends StatelessWidget {
  const _TabPage({required this.listKey, required this.title, this.subtitle, this.action, required this.children});
  final Key listKey;
  final String title;

  /// A la derecha del título (por ejemplo, "Invitar").
  final Widget? action;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => BrandBackdrop(
    child: SafeArea(
      bottom: false,
      child: ListView(
        key: listKey,
        padding: EdgeInsets.fromLTRB(16, 18, 16, MediaQuery.paddingOf(context).bottom + 16),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(header: true, child: Text(title, style: RcFont.title(32, color: context.grays.foreground))),
                ),
                ?action,
              ],
            ),
          ),
          if (subtitle != null) Padding(padding: const EdgeInsets.fromLTRB(4, 0, 4, 8), child: Muted(subtitle!, size: 15)),
          ...children,
        ],
      ),
    ),
  );
}

Widget _async<T>(AsyncValue<T> v, Widget Function(T) data) => switch (v) {
  AsyncData(:final value) => data(value),
  AsyncError() => const Notice(icon: Icons.cloud_off_rounded, text: 'No pudimos cargar esto. Desliza hacia abajo para reintentar.'),
  _ => const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator())),
};

class _PersonTile extends StatelessWidget {
  const _PersonTile({super.key, required this.name, required this.detail, this.trailing, this.onTap, this.badge = 0});
  final String name;
  final String detail;
  final String? trailing;
  final VoidCallback? onTap;
  final int badge;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
        child: Row(
          children: [
            PersonAvatar(name: name, size: 42),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 1),
                  Muted(detail, size: 14, maxLines: 1),
                ],
              ),
            ),
            if (trailing != null || badge > 0) const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (trailing != null) Muted(trailing!, size: 12.5),
                if (badge > 0)
                  Container(
                    margin: const EdgeInsets.only(top: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(color: b.fill, borderRadius: BorderRadius.circular(10)),
                    child: Text(
                      '$badge',
                      style: TextStyle(color: b.fillForeground, fontSize: 12, fontWeight: FontWeight.w800),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

Widget _group(BuildContext context, List<Widget> tiles) {
  final g = context.grays;
  return Surface(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Column(
      children: [
        for (var i = 0; i < tiles.length; i++) ...[
          if (i > 0) Divider(height: 1, indent: 70, color: g.border.withValues(alpha: 0.7)),
          tiles[i],
        ],
      ],
    ),
  );
}

/// Clientes, ordenados por lo que piden: propuestas, atención, sin plan y al día.
class ProClientsScreen extends ConsumerWidget {
  const ProClientsScreen({super.key});

  static const _groups = {
    ClientState.proposal: 'Por aprobar',
    ClientState.attention: 'Necesitan atención',
    ClientState.noPlan: 'Sin plan',
    ClientState.onTrack: 'Al día',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(proClientsProvider);
    return _TabPage(
      listKey: const Key('pro-clients'),
      title: 'Clientes',
      subtitle: list.whenOrNull(data: (l) => l.isEmpty ? null : '${l.length} activos'),
      action: FilledButton.icon(
        key: const Key('invite-client'),
        onPressed: () => showInviteClient(context),
        style: FilledButton.styleFrom(
          backgroundColor: context.grays.foreground,
          foregroundColor: context.grays.card,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          textStyle: TextStyle(fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily, fontSize: 16, fontWeight: FontWeight.w800),
        ),
        icon: const Icon(Icons.person_add_alt_1_rounded, size: 20),
        label: const Text('Invitar'),
      ),
      children: [
        _async(list, (clients) {
          if (clients.isEmpty) {
            return const Padding(
              padding: EdgeInsets.only(top: 8),
              child: ProEmpty(
                key: Key('clients-empty'),
                icon: Icons.groups_rounded,
                title: 'Aún no tienes clientes',
                text: 'Con «Invitar» le llega un enlace. Al entrar, aparece aquí con su ficha y lo que le falta.',
              ),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final e in _groups.entries)
                if (clients.any((c) => c.state == e.key)) ...[
                  SectionLabel(e.value, trailing: '${clients.where((c) => c.state == e.key).length}'),
                  _group(context, [
                    for (final c in clients.where((c) => c.state == e.key))
                      _PersonTile(
                        key: Key('client-${c.id}'),
                        name: c.name,
                        detail: c.detail,
                        // Siempre la ficha: ahí está armar lo que falta, su plan y sus check-ins.
                        onTap: () => context.push('/pro/cliente/${c.id}?nombre=${Uri.encodeComponent(c.name)}'),
                      ),
                  ]),
                ],
            ],
          );
        }),
      ],
    );
  }
}

class ProMessagesScreen extends ConsumerWidget {
  const ProMessagesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(proConversationsProvider);
    return _TabPage(
      listKey: const Key('pro-messages'),
      title: 'Mensajes',
      children: [
        const SizedBox(height: 8),
        _async(
          list,
          (cs) => cs.isEmpty
              ? const ProEmpty(
                  key: Key('messages-empty'),
                  icon: Icons.chat_bubble_outline_rounded,
                  title: 'Sin conversaciones',
                  text: 'Cuando un cliente te escriba, o le escribas desde su ficha, la conversación aparece aquí.',
                )
              : _group(context, [
            for (final c in cs)
              _PersonTile(
                key: Key('conversation-${c.clientId}'),
                name: c.name,
                detail: c.last,
                trailing: c.when,
                badge: c.unread,
                onTap: () => context.push('/pro/mensajes/${c.clientId}'),
              ),
          ]),
        ),
      ],
    );
  }
}

/// El chat con un cliente. "Sugerir respuesta" pide a la IA un borrador que nunca se envía solo:
/// se envía tal cual, se edita o se descarta.
class ProChatScreen extends ConsumerStatefulWidget {
  const ProChatScreen({super.key, required this.clientId});
  final String clientId;

  @override
  ConsumerState<ProChatScreen> createState() => _ProChatScreenState();
}

class _ProChatScreenState extends ConsumerState<ProChatScreen> {
  List<ChatLine>? _lines;
  String _name = '';
  ReplySuggestion? _suggestion;

  /// Lo que se editó de la sugerencia: al enviar se dice que salió de ella y si se cambió.
  ReplySuggestion? _editing;
  final _text = TextEditingController();
  final _scroll = ScrollController();

  /// Lo nuevo entra por abajo: la lista lo sigue.
  void _follow() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
  });

  @override
  void initState() {
    super.initState();
    final pro = ref.read(servicesProvider).pro;
    pro.chat(widget.clientId).then((l) {
      if (mounted) setState(() => _lines = l);
      _follow();
      // Si lo último es del cliente y nadie le respondió, la IA sugiere (no se envía sola).
      if (l.isNotEmpty && !l.last.mine) unawaited(_suggest());
    });
    pro.clients().then((cs) {
      final c = cs.where((c) => c.id == widget.clientId).firstOrNull;
      if (mounted && c != null) setState(() => _name = c.name);
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _suggest() async {
    try {
      final s = await ref.read(servicesProvider).ai.suggestion(widget.clientId);
      if (!mounted || s == null) return;
      setState(() => _suggestion = s);
      _follow();
    } catch (_) {
      // Sin sugerencia: se responde a mano, como siempre.
    }
  }

  void _send(String text, {ReplySuggestion? from}) {
    if (text.trim().isEmpty) return;
    final body = text.trim();
    final source = from ?? _editing;
    ref
        .read(servicesProvider)
        .pro
        .sendMessage(widget.clientId, body, suggestionId: source?.id, suggestionEdited: source != null && body != source.body)
        .catchError((Object _) {
          if (mounted) showToast(context, 'No se pudo enviar. Revisa tu conexión.', error: true);
        });
    setState(() {
      _lines = [...?_lines, ChatLine(mine: true, text: body, time: 'ahora', suggested: source != null)];
      _suggestion = null;
      _editing = null;
      _text.clear();
    });
    _follow();
  }

  @override
  Widget build(BuildContext context) {
    final g = context.grays;
    final first = _name.split(' ').first;
    return Scaffold(
      backgroundColor: g.canvas,
      appBar: ProAppBar(title: _name.isEmpty ? 'Mensajes' : _name, subtitle: 'Lo que sugiere la IA no se envía sin ti'),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              key: const Key('pro-chat'),
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
              children: [
                for (final l in _lines ?? const <ChatLine>[]) ...[
                  l.mine ? MyBubble(l.text) : OtherBubble(name: _name, text: l.text, time: l.time),
                  if (l.mine && l.suggested)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: Muted('Enviado ${l.time} · sugerido por la IA, aprobado por ti', size: 12.5),
                      ),
                    ),
                  const SizedBox(height: 14),
                ],
                if (_suggestion case final sug?) ...[
                  Eyebrow('Respuesta sugerida · no se envía sola', dot: true),
                  if (sug.risk != 'none') ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          size: 17,
                          color: sug.risk == 'alarm' ? context.brand.danger : context.brand.warning,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Muted(
                            sug.risk == 'alarm'
                                ? 'Señal de alarma: va el mensaje de atención médica'
                                : '$first habla de dolor: la IA pide prudencia, sin diagnosticar',
                            size: 13.5,
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 10),
                  DashedBorder(
                    child: ColoredBox(
                      color: g.card,
                      child: Padding(
                        key: const Key('suggestion'),
                        padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
                        child: Text(sug.body, style: const TextStyle(fontSize: 15.5, height: 1.45)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ActionChip(
                        key: const Key('suggestion-edit'),
                        avatar: const Icon(Icons.edit_outlined, size: 18),
                        label: const Text('Editar'),
                        onPressed: () => setState(() {
                          _text.text = sug.body;
                          _editing = sug;
                          _suggestion = null;
                        }),
                      ),
                      ActionChip(
                        key: const Key('suggestion-discard'),
                        label: const Text('Descartar'),
                        onPressed: () => setState(() => _suggestion = null),
                      ),
                    ],
                  ),
                ],
              ],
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
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const Key('pro-chat-input'),
                            controller: _text,
                            minLines: 1,
                            maxLines: 4,
                            decoration: InputDecoration(
                              hintText: 'Escribe a $first…',
                              filled: true,
                              fillColor: g.secondary,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide.none),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        RoundIconButton(
                          key: const Key('pro-chat-send'),
                          icon: Icons.arrow_upward_rounded,
                          tooltip: 'Enviar',
                          filled: true,
                          // Con el campo vacío y una sugerencia a la vista, enviar es enviarla.
                          onTap: () => _text.text.trim().isEmpty && _suggestion != null
                              ? _send(_suggestion!.body, from: _suggestion)
                              : _send(_text.text),
                        ),
                      ],
                    ),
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
