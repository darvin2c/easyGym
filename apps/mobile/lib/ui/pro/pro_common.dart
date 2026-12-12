import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../pro/repository.dart';
import '../common.dart';
import '../fx/brand_fx.dart';
import '../fx/kit.dart';
import '../hilo/hilo.dart';

/// La cabecera de las pantallas del profesional: atrás, título y una línea de estado.
class ProAppBar extends StatelessWidget implements PreferredSizeWidget {
  const ProAppBar({super.key, required this.title, this.subtitle});
  final String title;
  final String? subtitle;

  @override
  Size get preferredSize => const Size.fromHeight(68);

  @override
  Widget build(BuildContext context) {
    final g = context.grays;
    return AppBar(
      toolbarHeight: 68,
      backgroundColor: g.card,
      surfaceTintColor: Colors.transparent,
      shape: Border(bottom: BorderSide(color: g.border.withValues(alpha: 0.7))),
      leading: IconButton(
        key: const Key('pro-back'),
        tooltip: 'Atrás',
        icon: const Icon(Icons.arrow_back_rounded),
        onPressed: () => context.canPop() ? context.pop() : context.go('/pro'),
      ),
      titleSpacing: 0,
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
          if (subtitle != null)
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              child: Muted(subtitle!, key: ValueKey(subtitle), size: 13.5, maxLines: 1),
            ),
        ],
      ),
    );
  }
}

/// Título de sección en mayúsculas con un dato a la derecha ("POR APROBAR · 1 de 3").
/// Una lista o un inicio sin nada todavía: qué falta, dicho como es, y lo que lo resuelve.
class ProEmpty extends StatelessWidget {
  const ProEmpty({super.key, required this.icon, required this.title, required this.text, this.action});
  final IconData icon;
  final String title;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    final g = b.grays;
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: b.soft, borderRadius: BorderRadius.circular(14)),
                child: Icon(icon, color: b.softForeground),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: g.foreground)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(text, style: TextStyle(fontSize: 15, height: 1.4, color: g.mutedForeground)),
          if (action case final a?) ...[const SizedBox(height: 16), a],
        ],
      ),
    );
  }
}

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing});
  final String text;
  final String? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 26, 4, 10),
    child: Semantics(header: true, child: Eyebrow(text, trailing: trailing)),
  );
}

/// Dicta un pedido: abre la hoja de escucha y devuelve lo dicho (o `null` si se cancela).
Future<String?> dictate(BuildContext context, Dictation dictation) => showModalBottomSheet<String>(
  context: context,
  showDragHandle: true,
  // Con la letra grande la explicación de un problema no cabe en 9/16 de la pantalla.
  isScrollControlled: true,
  backgroundColor: context.grays.card,
  builder: (_) => _DictationSheet(dictation),
);

class _DictationSheet extends StatefulWidget {
  const _DictationSheet(this.dictation);
  final Dictation dictation;

  @override
  State<_DictationSheet> createState() => _DictationSheetState();
}

class _DictationSheetState extends State<_DictationSheet> {
  String _text = '';
  bool _done = false;
  DictationProblem? _problem;
  StreamSubscription<String>? _sub;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  void _listen() {
    unawaited(_sub?.cancel());
    setState(() {
      _text = '';
      _done = false;
      _problem = null;
    });
    _sub = widget.dictation.listen().listen(
      (t) => setState(() => _text = t),
      onError: (Object e) => setState(() {
        _done = true;
        _problem = e is DictationException ? e.problem : DictationProblem.other;
      }),
      onDone: () => setState(() => _done = true),
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  String get _sentence => _text.isEmpty ? '' : '${_text[0].toUpperCase()}${_text.substring(1)}';

  /// Qué pasó y qué hacer, sin códigos: (título, explicación, ¿tiene sentido reintentar?).
  static (String, String, bool) _explain(DictationProblem p) => switch (p) {
    DictationProblem.permission => (
      'Necesito el micrófono',
      'Para dictar, permite que Rutina Club use el micrófono. Si ya dijiste que no, actívalo en Ajustes › Apps › Rutina Club › Permisos.',
      true,
    ),
    DictationProblem.unavailable => (
      'Este teléfono no tiene dictado',
      'Escríbelo en el cuadro; lo entiendo igual.',
      false,
    ),
    DictationProblem.noSpeech => ('No te escuché', 'Habla cerca del teléfono y vuelve a intentarlo.', true),
    DictationProblem.network => (
      'Sin conexión para dictar',
      'El dictado de este teléfono necesita internet. Vuelve a intentarlo en un momento.',
      true,
    ),
    DictationProblem.other => ('No pude escucharte', 'Vuelve a intentarlo o escríbelo en el cuadro.', true),
  };

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    final problem = _problem;
    final explained = problem == null ? null : _explain(problem);
    final listening = !_done;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: listening ? b.fill : b.grays.secondary, shape: BoxShape.circle),
                  child: Icon(
                    problem != null ? Icons.mic_off_rounded : Icons.mic_rounded,
                    color: listening ? b.fillForeground : b.grays.foreground,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      explained?.$1 ?? (_done ? 'Listo' : 'Te escucho…'),
                      key: const Key('dictation-status'),
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (explained != null)
              Muted(explained.$2, key: const Key('dictation-problem'))
            else
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 72),
                child: _text.isEmpty && listening
                    ? const Muted('Di tu pedido; cuando hagas una pausa, lo escribo.')
                    : StreamingText(_sentence, streaming: listening),
              ),
            const SizedBox(height: 16),
            if (explained != null && explained.$3)
              BrandButton(
                key: const Key('dictation-retry'),
                label: 'Volver a intentar',
                icon: Icons.mic_rounded,
                onTap: _listen,
              )
            else if (explained != null)
              BrandButton(
                key: const Key('dictation-type'),
                label: 'Escribirlo',
                secondary: true,
                onTap: () => Navigator.of(context).pop(),
              )
            else
              BrandButton(
                key: const Key('dictation-use'),
                label: 'Usar lo dicho',
                onTap: _text.isEmpty ? null : () => Navigator.of(context).pop(_sentence),
              ),
          ],
        ),
      ),
    );
  }
}
