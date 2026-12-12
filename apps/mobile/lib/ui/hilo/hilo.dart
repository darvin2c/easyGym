// El lenguaje del hilo con la IA (prototipo B, apps/prototipo-ia en la rama prototipo-ia): lo que
// escribe el profesional va en burbuja oscura a la derecha; lo de la IA, como texto con su marca; el
// borrador queda fijado con borde punteado y "X aún no lo ve" hasta que se asigna.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../pro/models.dart';
import '../common.dart';
import '../fx/brand_fx.dart';
import '../fx/motion.dart';

/// El fondo oscuro del hilo (burbuja propia, mazo, barra de cambios): grafito, no negro.
Color inkOf(BuildContext context) {
  final b = context.brand;
  return b.dark ? const Color(0xff2a2e36) : const Color(0xff1d2026);
}

/// Amarillo suave de las preguntas de la IA.
const _questionTone = Color(0xfffdf1dc);

/// Etiqueta en mayúsculas pequeñas ("BORRADOR", "DÍA A · LUNES").
class Eyebrow extends StatelessWidget {
  const Eyebrow(this.text, {super.key, this.color, this.dot = false, this.trailing});
  final String text;
  final Color? color;

  /// Con el cuadrito naranja delante (lo que es de la IA o un borrador).
  final bool dot;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    final style = TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w800,
      letterSpacing: 1.1,
      color: color ?? b.grays.mutedForeground,
    );
    return Row(
      children: [
        if (dot) ...[
          Container(width: 9, height: 9, decoration: BoxDecoration(color: b.fill, borderRadius: BorderRadius.circular(2))),
          const SizedBox(width: 8),
        ],
        Expanded(child: Text(text.toUpperCase(), style: style, maxLines: 1, overflow: TextOverflow.ellipsis)),
        if (trailing != null) Text(trailing!.toUpperCase(), style: style),
      ],
    );
  }
}

/// Lo que escribe el profesional: burbuja oscura a la derecha.
class MyBubble extends StatelessWidget {
  const MyBubble(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerRight,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 11, 16, 12),
        decoration: BoxDecoration(
          color: inkOf(context),
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(20),
            topRight: Radius.circular(20),
            bottomLeft: Radius.circular(20),
            bottomRight: Radius.circular(6),
          ),
        ),
        child: Text(
          text,
          style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w600, height: 1.35),
        ),
      ),
    ),
  );
}

/// Lo de un cliente en el hilo: burbuja blanca con su avatar.
class OtherBubble extends StatelessWidget {
  const OtherBubble({super.key, required this.name, required this.text, this.time});
  final String name;
  final String text;
  final String? time;

  @override
  Widget build(BuildContext context) {
    final g = context.grays;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        PersonAvatar(name: name, size: 30),
        const SizedBox(width: 8),
        Flexible(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.72),
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              decoration: BoxDecoration(
                color: g.card,
                border: Border.all(color: g.border.withValues(alpha: 0.7)),
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(20),
                  topRight: Radius.circular(20),
                  bottomLeft: Radius.circular(6),
                  bottomRight: Radius.circular(20),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(text, style: const TextStyle(fontSize: 15, height: 1.35)),
                  if (time != null) ...[const SizedBox(height: 4), Muted(time!, size: 11.5)],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Lo que dice la IA: su marca y el texto, sin burbuja.
class AiMessage extends StatelessWidget {
  const AiMessage({super.key, this.text, this.streaming = false, this.children = const []});

  /// El texto (si llega en streaming, lo escrito hasta ahora).
  final String? text;
  final bool streaming;

  /// Lo que va debajo (datos de la ficha, una pregunta…).
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: 'La IA dice',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Eyebrow('IA', dot: true),
        if (text != null) ...[const SizedBox(height: 6), StreamingText(text!, streaming: streaming)],
        for (final c in children) ...[const SizedBox(height: 12), c],
      ],
    ),
  );
}

/// Texto que se va escribiendo: el cursor late mientras llega.
class StreamingText extends StatelessWidget {
  const StreamingText(this.text, {super.key, this.streaming = false});
  final String text;
  final bool streaming;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    final style = TextStyle(fontSize: 15.5, height: 1.45, color: b.grays.foreground);
    return Text.rich(
      TextSpan(
        style: style,
        children: [
          ..._bold(text),
          if (streaming)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: _Caret(color: b.fill),
            ),
        ],
      ),
    );
  }

  /// `**así**` va en negrita (la IA resalta lo que cambió).
  static List<TextSpan> _bold(String text) {
    final parts = text.split('**');
    return [
      for (var i = 0; i < parts.length; i++)
        TextSpan(text: parts[i], style: i.isOdd ? const TextStyle(fontWeight: FontWeight.w800) : null),
    ];
  }
}

class _Caret extends StatefulWidget {
  const _Caret({required this.color});
  final Color color;

  @override
  State<_Caret> createState() => _CaretState();
}

class _CaretState extends State<_Caret> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Sin animaciones (y en pruebas) queda fijo.
    if (Motion.reduced(context)) {
      _c.value = 1;
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _c,
    child: Container(
      key: const Key('ai-caret'),
      margin: const EdgeInsets.only(left: 2),
      width: 8,
      height: 17,
      decoration: BoxDecoration(color: widget.color, borderRadius: BorderRadius.circular(2)),
    ),
  );
}

/// Los datos de la ficha que la IA va a usar.
class FactChips extends StatelessWidget {
  const FactChips(this.facts, {super.key});
  final List<String> facts;

  @override
  Widget build(BuildContext context) {
    final g = context.grays;
    return Wrap(
      spacing: 7,
      runSpacing: 7,
      children: [
        for (final f in facts)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
            decoration: BoxDecoration(
              color: g.card,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: g.border),
            ),
            child: Text(f, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          ),
      ],
    );
  }
}

/// Una pregunta de la IA con respuestas para tocar. Respondida, deja marcada la elegida.
class QuestionCard extends StatelessWidget {
  const QuestionCard({super.key, required this.question, required this.onAnswer, this.answer});
  final AiQuestion question;
  final ValueChanged<String> onAnswer;
  final String? answer;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    final g = b.grays;
    final choices = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final o in question.options)
          _Choice(
            key: Key('answer-$o'),
            label: o,
            selected: answer == o,
            dimmed: answer != null && answer != o,
            onTap: answer == null ? () => onAnswer(o) : null,
            background: g.card,
          ),
      ],
    );
    // Sin pregunta propia (la dijo el mensaje de arriba): solo las opciones, sin la tarjeta vacía.
    if (question.text.isEmpty) return Padding(padding: const EdgeInsets.only(top: 2), child: choices);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 15, 16, 16),
      decoration: BoxDecoration(
        color: b.dark ? const Color(0xff3a3122) : _questionTone,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(question.text, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, height: 1.3)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final o in question.options)
                _Choice(
                  key: Key('answer-$o'),
                  label: o,
                  selected: answer == o,
                  dimmed: answer != null && answer != o,
                  onTap: answer == null ? () => onAnswer(o) : null,
                  background: g.card,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({super.key, required this.label, required this.selected, required this.dimmed, this.onTap, required this.background});
  final String label;
  final bool selected;
  final bool dimmed;
  final VoidCallback? onTap;
  final Color background;

  @override
  Widget build(BuildContext context) {
    final g = context.grays;
    final ink = inkOf(context);
    return Semantics(
      button: true,
      // Ya contestada: se lee como opción elegida (o no), no como botón muerto.
      enabled: onTap != null,
      selected: selected,
      child: Pressable(
        onTap: onTap,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: dimmed ? 0.45 : 1,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: selected ? ink : background,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: selected ? ink : g.border),
            ),
            child: Text(
              label,
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: selected ? Colors.white : g.foreground),
            ),
          ),
        ),
      ),
    );
  }
}

/// Qué está haciendo la IA mientras arma: girador y una línea.
class WorkingStatus extends StatelessWidget {
  const WorkingStatus(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    return Semantics(
      liveRegion: true,
      child: Row(
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: Motion.reduced(context)
                ? Icon(Icons.autorenew_rounded, size: 16, color: b.fill)
                : CircularProgressIndicator(strokeWidth: 2.4, color: b.fill),
          ),
          const SizedBox(width: 10),
          Expanded(child: Muted(text, size: 14)),
        ],
      ),
    );
  }
}

/// Filas que aún no llegan: barras grises que laten.
class SkeletonRows extends StatelessWidget {
  const SkeletonRows({super.key, this.rows = 4});
  final int rows;

  @override
  Widget build(BuildContext context) {
    final g = context.grays;
    Widget bar(double w) => Container(
      height: 13,
      width: w,
      decoration: BoxDecoration(color: g.track, borderRadius: BorderRadius.circular(6)),
    );
    final content = Column(
      key: const Key('skeleton'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < rows; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(children: [bar(150.0 + (i * 37) % 80), const Spacer(), bar(40)]),
          ),
      ],
    );
    if (Motion.reduced(context)) return content;
    return _Pulse(child: content);
  }
}

class _Pulse extends StatefulWidget {
  const _Pulse({required this.child});
  final Widget child;

  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FadeTransition(opacity: Tween(begin: 0.45, end: 1.0).animate(_c), child: widget.child);
}

/// Borde punteado: lo que todavía es borrador.
class DashedBorder extends StatelessWidget {
  const DashedBorder({super.key, required this.child, this.radius = 24, this.color});
  final Widget child;
  final double radius;
  final Color? color;

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: _DashPainter(color ?? context.grays.mutedForeground.withValues(alpha: 0.45), radius),
    child: ClipRRect(borderRadius: BorderRadius.circular(radius), child: child),
  );
}

class _DashPainter extends CustomPainter {
  _DashPainter(this.color, this.radius);
  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)).deflate(0.75));
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 9) {
        canvas.drawPath(m.extractPath(d, math.min(d + 5, m.length)), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.color != color || old.radius != radius;
}

/// Advertencias de seguridad: las que bloquean en rojo, las demás en ámbar.
class SafetyList extends StatelessWidget {
  const SafetyList(this.items, {super.key});
  final List<SafetyNote> items;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final w in items)
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
            decoration: BoxDecoration(
              color: w.block
                  ? (dark ? context.brand.danger.withValues(alpha: 0.22) : context.brand.dangerSoft)
                  : (dark ? context.brand.warning.withValues(alpha: 0.3) : context.brand.warningSoft),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  w.block ? Icons.block_rounded : Icons.warning_amber_rounded,
                  size: 20,
                  color: dark ? Colors.white : (w.block ? context.brand.danger : context.brand.warning),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    w.message,
                    style: TextStyle(
                      fontSize: 14.5,
                      height: 1.35,
                      fontWeight: FontWeight.w600,
                      color: dark ? Colors.white : (w.block ? context.brand.danger : context.brand.warning),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// El borrador fijado en el hilo: título, "X aún no lo ve", por qué, calorías (dietas) y filas.
/// Lo cambiado en la última versión va marcado con lo que había tachado debajo. Tocar una fila la
/// abre para editarla ahí mismo.
class DraftCard extends StatelessWidget {
  const DraftCard({
    super.key,
    required this.draft,
    this.editing,
    this.onTapRow,
    this.onEdit,
    this.alternatives = const [],
    this.showWhy = true,
    this.onlyChanged = false,
    this.onShowAll,
    this.assigned = false,
    this.adjust = false,
    this.template = false,
  });
  final Draft draft;

  /// Una plantilla, sin cliente: nadie la «ve»; al aprobarse queda en la biblioteca.
  final bool template;

  /// Un ajuste del plan que ya tiene: al aprobarse dice "Aprobado".
  final bool adjust;

  /// Ya se asignó: deja de ser borrador (borde entero) y el cliente ya lo ve.
  final bool assigned;

  /// Conversando: solo las secciones con cambios (como en el prototipo), para ver el cambio junto
  /// a la respuesta. [onShowAll] despliega el plan entero.
  final bool onlyChanged;
  final VoidCallback? onShowAll;

  /// La fila abierta.
  final String? editing;
  final ValueChanged<String?>? onTapRow;

  /// Se aplica al cerrar la fila abierta.
  final void Function(String id, DraftEdit edit)? onEdit;

  /// Parecidos del catálogo para la fila abierta.
  final List<Alternative> alternatives;
  final bool showWhy;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    final g = b.grays;
    final v = draft.current;
    final changed = draft.changed;
    final first = draft.clientName.split(' ').first;
    final diet = draft.kind == DraftKind.diet;
    final collapse = onlyChanged && changed.isNotEmpty;
    final sections = [
      for (final s in v.sections)
        if (!collapse || s.rows.any((r) => changed.containsKey(r.id))) s,
    ];
    final body = ColoredBox(
        color: g.card,
        child: Column(
          key: const Key('draft'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Eyebrow(
                    template
                        ? (assigned ? 'Plantilla' : 'Borrador de plantilla')
                        : assigned
                        ? (adjust ? 'Aprobado' : diet ? 'Asignada' : 'Asignado')
                        : 'Borrador',
                    dot: true,
                  ),
                  const SizedBox(height: 8),
                  Text(v.title, style: RcFont.title(26, color: g.foreground)),
                  const SizedBox(height: 4),
                  Row(
                    key: Key(assigned ? 'seen' : 'not-seen'),
                    children: [
                      Icon(
                        template
                            ? (assigned ? Icons.bookmark_rounded : Icons.bookmark_border_rounded)
                            : assigned
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        size: 17,
                        color: g.mutedForeground,
                      ),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          template
                              ? (assigned ? 'En tu biblioteca' : 'Sin cliente · se guarda en tu biblioteca')
                              : '$first ${assigned ? 'ya' : 'aún no'} ${diet ? 'la' : 'lo'} ve',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: g.mutedForeground),
                        ),
                      ),
                    ],
                  ),
                  if (showWhy && !collapse && v.why != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.only(left: 12),
                      decoration: BoxDecoration(border: Border(left: BorderSide(color: b.fill, width: 3))),
                      child: Text(v.why!, style: TextStyle(fontSize: 15, height: 1.45, color: g.foreground)),
                    ),
                  ],
                  if (v.totals != null) ...[const SizedBox(height: 16), DietTotalsView(v.totals!)],
                  if (collapse) const SizedBox(height: 4),
                ],
              ),
            ),
            for (var i = 0; i < sections.length; i++) ...[
              if (i > 0) Divider(height: 1, color: g.border.withValues(alpha: 0.7)),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
                child: Eyebrow(sections[i].title, trailing: sections[i].trailing),
              ),
              for (final r in sections[i].rows)
                editing == r.id
                    ? RowEditor(
                        key: Key('editor-${r.id}'),
                        row: r,
                        diet: diet,
                        alternatives: alternatives,
                        onClose: (edit) {
                          if (!edit.isEmpty) onEdit?.call(r.id, edit);
                          onTapRow?.call(null);
                        },
                      )
                    : DraftRowTile(
                        row: r,
                        before: changed[r.id],
                        diet: diet,
                        onTap: onTapRow == null ? null : () => onTapRow!(r.id),
                      ),
              const SizedBox(height: 8),
            ],
            if (!v.complete)
              const Padding(padding: EdgeInsets.fromLTRB(20, 0, 20, 14), child: SkeletonRows()),
            if (collapse && sections.length < v.sections.length)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: TextButton(
                  key: const Key('draft-show-all'),
                  onPressed: onShowAll,
                  child: Text(
                    diet ? 'Ver la dieta entera' : 'Ver los ${v.sections.length} días',
                    style: TextStyle(fontWeight: FontWeight.w800, color: b.primary),
                  ),
                ),
              ),
          ],
        ),
      );
    if (!assigned) return DashedBorder(child: body);
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: g.border),
      ),
      child: ClipRRect(borderRadius: BorderRadius.circular(24), child: body),
    );
  }
}

/// En el hilo, al guardar una plantilla: qué y dónde quedó. El mismo lenguaje que [AssignedCard].
class SavedTemplateCard extends StatelessWidget {
  const SavedTemplateCard({super.key, required this.title});
  final String title;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    final g = b.grays;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        key: const Key('template-saved'),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: b.dark ? b.success.withValues(alpha: 0.22) : b.successSoft,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: b.success.withValues(alpha: b.dark ? 0.6 : 0.8), width: 1.5),
        ),
        child: Row(
          children: [
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 650),
              curve: Motion.bouncyCurve,
              builder: (_, t, child) => Transform.scale(scale: t, child: child),
              child: Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(color: b.success, shape: BoxShape.circle),
                child: const Icon(Icons.bookmark_added_rounded, color: Colors.white, size: 24),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Guardada como plantilla',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: g.foreground),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$title · en Biblioteca, Plantillas',
                    style: TextStyle(fontSize: 14.5, height: 1.35, fontWeight: FontWeight.w600, color: g.mutedForeground),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// En el hilo, al asignar: para quién, qué y desde cuándo. El check entra con un rebote.
class AssignedCard extends StatelessWidget {
  const AssignedCard({super.key, required this.clientName, required this.title, required this.start, this.adjust = false});
  final String clientName;
  final String title;

  /// Un ajuste aprobado: el mismo plan, cambiado desde [start].
  final bool adjust;

  /// "lunes 14".
  final String start;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    final g = b.grays;
    final first = clientName.split(' ').first;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        key: const Key('assigned'),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: b.dark ? context.brand.success.withValues(alpha: 0.22) : context.brand.successSoft,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: context.brand.success.withValues(alpha: b.dark ? 0.6 : 0.8), width: 1.5),
        ),
        child: Row(
          children: [
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 650),
              curve: Motion.bouncyCurve,
              builder: (_, t, child) => Transform.scale(scale: t, child: child),
              child: Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(color: context.brand.success, shape: BoxShape.circle),
                child: const Icon(Icons.check_rounded, color: Colors.white, size: 26),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    adjust ? 'Aprobado: $first ya lo ve' : 'Asignada a $first',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: g.foreground),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    adjust ? '$title · desde el $start' : '$title · empieza el $start',
                    style: TextStyle(fontSize: 14.5, height: 1.35, fontWeight: FontWeight.w600, color: g.mutedForeground),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// El anillo de calorías y las barras de macros de una dieta.
class DietTotalsView extends StatelessWidget {
  const DietTotalsView(this.totals, {super.key});
  final DietTotals totals;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    Widget macro(String label, int grams, Color color, double share) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(width: 74, child: Text(label, style: const TextStyle(fontSize: 14))),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: share, minHeight: 8, color: color, backgroundColor: b.grays.track),
            ),
          ),
          SizedBox(
            width: 52,
            child: Text('$grams g', textAlign: TextAlign.right, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    final kcal = totals.kcal.toDouble();
    return Row(
      children: [
        CalorieRing(key: const Key('kcal-ring'), value: kcal, target: kcal, size: 96, caption: 'kcal al día', figure: '${totals.kcal}'),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            children: [
              // Cuánto de las calorías pone cada macro (4, 4 y 9 kcal por gramo).
              macro('Proteína', totals.protein, inkOf(context), totals.protein * 4 / kcal),
              macro('Carbos', totals.carbs, b.fill, totals.carbs * 4 / kcal),
              macro('Grasas', totals.fat, const Color(0xfff5b83d), totals.fat * 9 / kcal),
            ],
          ),
        ),
      ],
    );
  }
}

/// Una fila del borrador. Si cambió, va marcada y con lo de antes tachado.
class DraftRowTile extends StatelessWidget {
  const DraftRowTile({super.key, required this.row, this.before, this.diet = false, this.onTap});
  final DraftRow row;
  final DraftRow? before;
  final bool diet;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    final g = b.grays;
    final old = before;
    final changed = old != null;
    final value = diet ? '${row.kcal ?? ''}' : row.amount;
    final sub = diet ? row.amount : null;
    return Semantics(
      button: onTap != null,
      label: changed ? 'Cambiado: ${row.name}, antes ${old.name}' : null,
      onTapHint: 'cambiar',
      child: InkWell(
        key: Key('row-${row.id}'),
        onTap: onTap,
        child: Container(
          padding: EdgeInsets.fromLTRB(changed ? 17 : 20, changed ? 12 : 9, 20, changed ? 12 : 9),
          decoration: changed
              ? BoxDecoration(
                  color: b.soft.withValues(alpha: b.dark ? 0.5 : 0.55),
                  border: Border(left: BorderSide(color: b.fill, width: 3)),
                )
              : null,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (changed)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Text(
                          'CAMBIADO',
                          key: Key('changed-${row.id}'),
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, letterSpacing: 1.1, color: b.primary),
                        ),
                      ),
                    Text(row.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: 1.25)),
                    if (sub != null) ...[const SizedBox(height: 2), Muted(sub, size: 13.5)],
                    if (changed && (old.name != row.name || old.amount != row.amount))
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        // El tachado se dibuja aparte: en el equipo, la decoración del texto no
                        // siempre se pinta (pasaba con los alimentos de la dieta).
                        child: Stack(
                          key: Key('struck-${row.id}'),
                          alignment: Alignment.centerLeft,
                          children: [
                            Text(
                              old.name != row.name ? old.name : old.amount,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 14, color: g.mutedForeground),
                            ),
                            // Al centro del texto, crezca o no la letra del sistema.
                            Positioned.fill(
                              child: Center(child: Container(height: 1.4, color: g.mutedForeground)),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text(value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Una fila abierta: series, repeticiones y descanso (o la porción) con − y +, y parecidos del
/// catálogo para cambiarla. Al cerrar, se aplica solo lo editado.
class RowEditor extends StatefulWidget {
  const RowEditor({super.key, required this.row, required this.onClose, this.diet = false, this.alternatives = const []});
  final DraftRow row;
  final bool diet;
  final List<Alternative> alternatives;
  final ValueChanged<DraftEdit> onClose;

  @override
  State<RowEditor> createState() => _RowEditorState();
}

class _RowEditorState extends State<RowEditor> {
  late final DraftRow _row = widget.row;
  late String _name = _row.name;
  String? _swap;
  late final bool _seconds = _row.durationS != null || _row.amount.trim().endsWith('s');
  late final int _sets0 = _row.sets ?? _parse(0, 3);
  late final int _reps0 = _seconds ? (_row.durationS ?? _parse(1, 30)) : (_row.repsMin ?? _parse(1, 10));
  late final int _rest0 = _row.restS ?? 75;
  late int _sets = _sets0;
  late int _reps = _reps0;
  late int _rest = _rest0;
  double _portion = 1;

  int _parse(int i, int fallback) {
    final parts = _row.amount.split('×');
    if (parts.length != 2) return fallback;
    return int.tryParse(parts[i].split('–').first.replaceAll(RegExp(r'[^0-9]'), '')) ?? fallback;
  }

  DraftEdit get _result {
    if (widget.diet) {
      final base = _row.portionCount ?? 1;
      return DraftEdit(
        diet: true,
        refId: _swap,
        name: _swap == null ? null : _name,
        portionLabel: _row.portionLabel ?? _row.amount,
        portionCount: _portion == 1 ? null : base * _portion,
      );
    }
    final repsChanged = _reps != _reps0;
    // Un rango (10–15) que se toca pasa a un número fijo.
    return DraftEdit(
      refId: _swap,
      name: _swap == null ? null : _name,
      sets: _sets != _sets0 ? _sets : null,
      repsMin: repsChanged && !_seconds ? _reps : null,
      repsMax: repsChanged && !_seconds ? _reps : null,
      durationS: repsChanged && _seconds ? _reps : null,
      restS: _rest != _rest0 ? _rest : null,
    );
  }

  static String _fmt(double v) => v == v.roundToDouble() ? '${v.round()}' : v.toString().replaceAll('.', ',');

  /// "10–15" mientras no se toque; luego el número elegido.
  String get _repsText {
    if (_reps == _reps0 && !_seconds && _row.repsMax != null && _row.repsMin != null && _row.repsMax != _row.repsMin) {
      return '${_row.repsMin}–${_row.repsMax}';
    }
    return '$_reps';
  }

  @override
  Widget build(BuildContext context) {
    final g = context.grays;
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 4, 10, 4),
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 14),
      decoration: BoxDecoration(color: g.secondary, borderRadius: BorderRadius.circular(18)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(_name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
              IconButton(
                key: const Key('editor-close'),
                tooltip: 'Listo',
                icon: const Icon(Icons.close_rounded),
                onPressed: () => widget.onClose(_result),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (widget.diet)
            Row(
              children: [
                Expanded(
                  child: Stepper(
                    key: const Key('step-portion'),
                    label: 'Porción',
                    value: '${_fmt(_portion)} ×',
                    onMinus: _portion > 0.5 ? () => setState(() => _portion -= 0.5) : null,
                    onPlus: _portion < 3 ? () => setState(() => _portion += 0.5) : null,
                  ),
                ),
              ],
            )
          else
            Row(
              children: [
                Expanded(
                  child: Stepper(
                    key: const Key('step-sets'),
                    label: 'Series',
                    value: '$_sets',
                    onMinus: _sets > 1 ? () => setState(() => _sets--) : null,
                    onPlus: _sets < 10 ? () => setState(() => _sets++) : null,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Stepper(
                    key: const Key('step-reps'),
                    label: _seconds ? 'Segundos' : 'Reps',
                    value: _repsText,
                    onMinus: _reps > (_seconds ? 5 : 1) ? () => setState(() => _reps -= _seconds ? 5 : 1) : null,
                    onPlus: _reps < (_seconds ? 600 : 50) ? () => setState(() => _reps += _seconds ? 5 : 1) : null,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Stepper(
                    key: const Key('step-rest'),
                    label: 'Descanso',
                    value: '$_rest s',
                    onMinus: _rest > 15 ? () => setState(() => _rest -= 15) : null,
                    onPlus: _rest < 300 ? () => setState(() => _rest += 15) : null,
                  ),
                ),
              ],
            ),
          // Los parecidos, sin la que ya está.
          if (widget.alternatives.any((a) => a.name != _row.name)) ...[
            const SizedBox(height: 14),
            Muted('Del catálogo, parecidos:', size: 14),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final a in widget.alternatives.where((a) => a.name != _row.name))
                  _Choice(
                    key: Key('swap-${a.name}'),
                    label: '⇄  ${a.name}',
                    selected: _name == a.name,
                    dimmed: false,
                    background: g.card,
                    onTap: () => setState(() {
                      if (_swap == a.id) {
                        _swap = null;
                        _name = _row.name;
                      } else {
                        _swap = a.id;
                        _name = a.name;
                      }
                    }),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// − valor + con su etiqueta encima.
class Stepper extends StatelessWidget {
  const Stepper({super.key, required this.label, required this.value, this.onMinus, this.onPlus});
  final String label;
  final String value;
  final VoidCallback? onMinus;
  final VoidCallback? onPlus;

  @override
  Widget build(BuildContext context) {
    final g = context.grays;
    Widget btn(String s, VoidCallback? on, String tip) => Semantics(
      button: true,
      label: '$tip $label',
      excludeSemantics: true,
      child: InkResponse(
        onTap: on == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                on();
              },
        radius: 20,
        child: SizedBox(
          width: 30,
          height: 36,
          child: Center(
            child: Text(
              s,
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: on == null ? g.border : g.mutedForeground),
            ),
          ),
        ),
      ),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(2, 7, 2, 4),
      decoration: BoxDecoration(
        color: g.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: g.border),
      ),
      child: Column(
        children: [
          Muted(label, size: 12.5),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              btn('−', onMinus, 'Menos'),
              Flexible(
                child: FittedBox(
                  child: Text(value, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                ),
              ),
              btn('+', onPlus, 'Más'),
            ],
          ),
        ],
      ),
    );
  }
}

/// La barra oscura que dice cuánto cambió y permite deshacerlo.
class ChangeBar extends StatelessWidget {
  const ChangeBar({super.key, required this.count, required this.onUndo});
  final int count;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    return Container(
      key: const Key('change-bar'),
      height: 52,
      padding: const EdgeInsets.only(left: 16, right: 4),
      decoration: BoxDecoration(color: inkOf(context), borderRadius: BorderRadius.circular(16)),
      child: Row(
        children: [
          const Icon(Icons.sync_rounded, color: Colors.white, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              count == 1 ? '1 fila cambiada' : '$count filas cambiadas',
              style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w700),
            ),
          ),
          TextButton(
            key: const Key('undo'),
            onPressed: () {
              HapticFeedback.lightImpact();
              onUndo();
            },
            child: Text(
              'Deshacer',
              style: TextStyle(color: Color.lerp(b.fill, Colors.white, 0.55), fontSize: 15.5, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }
}

/// Deslizar para asignar: el plan le llega al cliente solo con un gesto deliberado. Con TalkBack
/// (o si no se puede arrastrar) se activa tocando dos veces.
class SwipeToConfirm extends StatefulWidget {
  const SwipeToConfirm({super.key, required this.label, required this.onConfirm, this.busy = false, this.enabled = true});
  final String label;

  /// Mientras corre, la perilla queda al final con la rueda; al terminar (si la pantalla sigue
  /// abierta, o sea que no se confirmó) vuelve al inicio para reintentar.
  final FutureOr<void> Function() onConfirm;
  final bool busy;

  /// Apagado (falta algo antes de confirmar): no se puede deslizar.
  final bool enabled;

  @override
  State<SwipeToConfirm> createState() => _SwipeToConfirmState();
}

class _SwipeToConfirmState extends State<SwipeToConfirm> {
  double _x = 0;
  bool _done = false;

  bool get _locked => _done || widget.busy || !widget.enabled;

  Future<void> _confirm() async {
    if (_locked) return;
    HapticFeedback.mediumImpact();
    setState(() => _done = true);
    try {
      await widget.onConfirm();
    } finally {
      if (mounted) {
        setState(() {
          _done = false;
          _x = 0;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    const h = 64.0;
    const knob = h - 10;
    return LayoutBuilder(
      builder: (context, box) {
        final max = box.maxWidth - knob - 10;
        final x = _done ? max : _x.clamp(0.0, max);
        return Semantics(
          button: true,
          label: widget.label,
          enabled: widget.enabled,
          onTap: _confirm,
          excludeSemantics: true,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 200),
            opacity: widget.enabled ? 1 : 0.45,
            child: Container(
            key: const Key('swipe-track'),
            height: h,
            decoration: BoxDecoration(
              gradient: b.heroGradient,
              borderRadius: BorderRadius.circular(h / 2),
              boxShadow: b.lift,
            ),
            child: Stack(
              children: [
                Center(
                  child: Opacity(
                    opacity: (1 - x / max * 1.4).clamp(0.0, 1.0),
                    child: Text(
                      widget.label,
                      style: TextStyle(color: b.fillForeground, fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
                AnimatedPositioned(
                  duration: _x == 0 || _done ? const Duration(milliseconds: 260) : Duration.zero,
                  curve: Curves.easeOutCubic,
                  left: 5 + x,
                  top: 5,
                  child: GestureDetector(
                    key: const Key('swipe-knob'),
                    onHorizontalDragUpdate: _locked ? null : (d) => setState(() => _x = (_x + d.delta.dx).clamp(0.0, max)),
                    onHorizontalDragEnd: _locked
                        ? null
                        : (_) {
                            if (_x > max * 0.82) {
                              _confirm();
                            } else {
                              setState(() => _x = 0);
                            }
                          },
                    child: Container(
                      width: knob,
                      height: knob,
                      decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                      child: widget.busy || _done
                          ? Padding(
                              padding: const EdgeInsets.all(16),
                              child: CircularProgressIndicator(strokeWidth: 2.5, color: b.fill),
                            )
                          : Icon(Icons.chevron_right_rounded, size: 30, color: inkOf(context)),
                    ),
                  ),
                ),
              ],
            ),
          ),
          ),
        );
      },
    );
  }
}

/// El campo del hilo: píldora para escribir y el micrófono oscuro al lado.
class ThreadComposer extends StatefulWidget {
  const ThreadComposer({super.key, required this.hint, required this.onSend, this.onMic, this.enabled = true, this.initial});
  final String hint;

  /// Lo que ya viene escrito (p. ej. la pregunta sobre un ajuste).
  final String? initial;
  final ValueChanged<String> onSend;
  final VoidCallback? onMic;
  final bool enabled;

  @override
  State<ThreadComposer> createState() => _ThreadComposerState();
}

class _ThreadComposerState extends State<ThreadComposer> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _send() {
    final t = _text.text.trim();
    if (t.isEmpty || !widget.enabled) return;
    // La respuesta cambia el borrador de arriba: sin el teclado se ve el cambio.
    FocusScope.of(context).unfocus();
    _text.clear();
    setState(() {});
    widget.onSend(t);
  }

  @override
  Widget build(BuildContext context) {
    final g = context.grays;
    final typing = _text.text.trim().isNotEmpty;
    return Row(
      children: [
        Expanded(
          child: TextField(
            key: const Key('composer'),
            controller: _text,
            enabled: widget.enabled,
            minLines: 1,
            maxLines: 4,
            textInputAction: TextInputAction.send,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _send(),
            style: const TextStyle(fontSize: 16),
            decoration: InputDecoration(
              hintText: widget.hint,
              filled: true,
              fillColor: g.secondary,
              contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide(color: g.border)),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(28),
                borderSide: BorderSide(color: g.border),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Semantics(
          button: true,
          label: typing ? 'Enviar' : 'Dictar',
          enabled: typing || widget.onMic != null,
          onTap: typing ? _send : widget.onMic, // excludeSemantics se lleva el del Pressable
          excludeSemantics: true,
          child: Pressable(
            onTap: typing ? _send : widget.onMic,
            child: Container(
              key: const Key('composer-action'),
              width: 54,
              height: 54,
              decoration: BoxDecoration(color: inkOf(context), shape: BoxShape.circle),
              child: Icon(typing ? Icons.arrow_upward_rounded : Icons.mic_none_rounded, color: Colors.white, size: 26),
            ),
          ),
        ),
      ],
    );
  }
}
