import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api/api_client.dart';
import '../../core/brand/rutina_club_marca.dart' show RcColor;
import '../../core/theme/app_theme.dart' show BrandColors, RcFont;
import '../../models/org.dart';
import '../../models/profile.dart';
import '../../state/services.dart';
import '../../state/mode.dart';
import '../../state/session.dart';
import '../brand/rc_logo.dart';
import '../common.dart';
import '../fx/brand_fx.dart';
import '../fx/confetti.dart';
import '../fx/kit.dart';
import '../fx/motion.dart';
import '../pro/discipline_picker.dart';
import '../shell.dart' show OrgAvatar;
import 'auth_screens.dart';
import 'welcome.dart';

// ── El logo que vuela ─────────────────────────────────────────────────────

/// Un solo logo recorre la entrada: respira en la carga, encabeza Entrar o la invitación y, al
/// entrar, vuela hasta la organización en la cabecera de Hoy.
const orgMarkTag = 'org-mark';

/// En vuelo, una forma se funde en la otra (el logo de la app en el avatar del gym, o al revés).
Widget markFlight(
  BuildContext flightContext,
  Animation<double> animation,
  HeroFlightDirection direction,
  BuildContext fromContext,
  BuildContext toContext,
) {
  final from = (fromContext.widget as Hero).child;
  final to = (toContext.widget as Hero).child;
  return Material(
    type: MaterialType.transparency,
    child: AnimatedBuilder(
      animation: animation,
      builder: (_, _) {
        // En un "pop" la animación va de 1 a 0: se mide siempre hacia el destino.
        final t = direction == HeroFlightDirection.push ? animation.value : 1 - animation.value;
        return Stack(
          fit: StackFit.expand,
          children: [
            Opacity(
              opacity: (1 - t * 1.6).clamp(0.0, 1.0),
              child: FittedBox(child: from),
            ),
            Opacity(
              opacity: ((t - 0.3) / 0.7).clamp(0.0, 1.0),
              child: FittedBox(child: to),
            ),
          ],
        );
      },
    ),
  );
}

/// El logo de Rutina Club sobre la malla. Con la marca de la plataforma va el símbolo solo, en su
/// versión sobre naranja (R grafito, check blanco); sobre el color de un gym, en blanco dentro de
/// un vidrio. [size] es el lado de su caja.
class EntryMark extends StatelessWidget {
  const EntryMark({super.key, this.size = 84, this.hero = true, this.canvas = false});
  final double size;
  final bool hero;

  /// Sobre el lienzo (blanco o grafito) en vez de sobre el color de la marca.
  final bool canvas;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    final Widget mark;
    if (canvas && b.platform) {
      mark = SizedBox(
        width: size,
        height: size,
        child: Center(child: RcSymbol(width: size * 0.92, ink: b.dark ? RcInk.dark : RcInk.light)),
      );
    } else if (canvas) {
      // El color del gym en un cuadro, con el símbolo en su tinta.
      mark = Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: b.fill, borderRadius: BorderRadius.circular(size * 0.3)),
        child: RcSymbol(width: size * 0.56, ink: b.darkInk ? RcInk.light : RcInk.white),
      );
    } else if (b.platform) {
      mark = SizedBox(
        width: size,
        height: size,
        child: Center(
          child: RcSymbol(width: size * 0.92, ink: RcInk.onOrange),
        ),
      );
    } else {
      mark = Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.17),
          borderRadius: BorderRadius.circular(size * 0.31),
          border: Border.all(color: Colors.white.withValues(alpha: 0.38), width: 1.2),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.16),
              blurRadius: size * 0.36,
              offset: Offset(0, size * 0.16),
            ),
          ],
        ),
        child: RcSymbol(width: size * 0.5, ink: RcInk.white),
      );
    }
    final labeled = Semantics(label: 'Rutina Club', image: true, excludeSemantics: true, child: mark);
    if (!hero) return labeled;
    return Hero(tag: orgMarkTag, flightShuttleBuilder: markFlight, child: labeled);
  }
}

/// El avatar de la organización que invita, en un aro blanco (vuela hasta la cabecera de Hoy).
class _OrgBadge extends StatelessWidget {
  const _OrgBadge({required this.org, required this.size, this.joined = false});
  final Org org;
  final double size;
  final bool joined;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Hero(
          tag: orgMarkTag,
          flightShuttleBuilder: markFlight,
          child: Container(
            width: size,
            height: size,
            padding: EdgeInsets.all(size * 0.05),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.22),
                  blurRadius: size * 0.3,
                  offset: Offset(0, size * 0.12),
                ),
              ],
            ),
            child: OrgAvatar(org: org, size: size * 0.9),
          ),
        ),
        // Al unirse, un ✓ salta en el borde.
        Positioned(
          right: -size * 0.02,
          bottom: -size * 0.02,
          child: AnimatedScale(
            scale: joined ? 1 : 0,
            duration: const Duration(milliseconds: 520),
            curve: Motion.bouncyCurve,
            child: Container(
              width: size * 0.34,
              height: size * 0.34,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xff10b981),
                border: Border.all(color: Colors.white, width: size * 0.035),
                boxShadow: [BoxShadow(color: b.glow, blurRadius: 12)],
              ),
              child: FittedBox(
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(Icons.check_rounded, color: Colors.white, semanticLabel: joined ? 'Unida' : null),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ── El marco: lienzo, cabecera compacta, botón fijo abajo ─────────────────

/// Lo que dice la cabecera: el logo (de cualquier tamaño), título y lo demás.
class EntryHeader {
  const EntryHeader({
    required this.id,
    required this.mark,
    required this.title,
    this.eyebrow,
    this.subtitle,
    this.extra,
    this.centered = false,
    this.compact = false,
    this.compactExtra,
  });

  /// Cambia cuando cambia la cabecera (para fundir una en otra).
  final String id;
  final Widget Function(double size) mark;
  final String title;
  final String? eyebrow;
  final String? subtitle;
  final Widget? extra;

  /// La franja de color de quien invita, con su avatar grande; si no, título sobre el lienzo.
  final bool centered;

  /// La franja en una fila (avatar chico, nombre y [compactExtra]): en los formularios, para dejar
  /// lugar a los campos.
  final bool compact;

  /// Una línea bajo el título cuando la franja va compacta (p. ej. quién invita).
  final Widget? compactExtra;
}

/// La entrada entera: el lienzo de la app con la cabecera arriba (o la franja de color de quien
/// invita), el contenido que se desplaza y el botón principal fijo abajo, siempre sobre el teclado.
class EntryFrame extends StatelessWidget {
  const EntryFrame({
    super.key,
    required this.header,
    required this.sheet,
    required this.sheetKey,
    this.footer,
    this.onBack,
  });

  final EntryHeader header;
  final Widget sheet;

  /// El botón principal y su enlace: fijos abajo, sobre el teclado.
  final Widget? footer;

  /// Cambia con el contenido: lo nuevo entra deslizándose.
  final Object sheetKey;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    final g = b.grays;
    final pad = MediaQuery.paddingOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final reduced = Motion.reduced(context);
    final band = header.centered;
    final duration = Duration(milliseconds: reduced ? 0 : 320);

    Widget swap(Object key, Widget child, {bool heroes = false}) => AnimatedSwitcher(
      duration: duration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topCenter,
        // Lo que llega ocupa todo el ancho (si no, un título corto quedaría centrado).
        fit: StackFit.passthrough,
        children: [
          for (final p in previous) Positioned(left: 0, right: 0, top: 0, child: p),
          ?current,
        ],
      ),
      transitionBuilder: (child, a) {
        final moving = FadeTransition(
          opacity: CurvedAnimation(parent: a, curve: const Interval(0.35, 1)),
          child: SlideTransition(
            position: Tween(begin: const Offset(0.04, 0), end: Offset.zero).animate(a),
            child: child,
          ),
        );
        // Solo la que llega lleva el logo que vuela (dos con la misma etiqueta romperían el vuelo).
        if (!heroes) return moving;
        return AnimatedBuilder(
          animation: a,
          builder: (_, child) => HeroMode(
            enabled: a.status != AnimationStatus.reverse && a.status != AnimationStatus.dismissed,
            child: child!,
          ),
          child: moving,
        );
      },
      child: KeyedSubtree(key: ValueKey(key), child: child),
    );

    final back = onBack == null
        ? null
        : IconButton(
            key: const Key('entry-back'),
            tooltip: 'Volver',
            onPressed: onBack,
            icon: Icon(Icons.arrow_back_rounded, color: band ? b.fillForeground : g.foreground),
          );

    final scroll = GestureDetector(
      behavior: HitTestBehavior.opaque,
      // Solo para cerrar el teclado: TalkBack no debe leer el contenido como botón.
      excludeFromSemantics: true,
      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
      child: Container(
        decoration: BoxDecoration(color: g.canvas),
        child: SingleChildScrollView(
          key: const Key('entry-sheet'),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.only(bottom: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              swap(
                header.id,
                band ? _Band(header: header, top: pad.top) : _TitleBlock(header: header),
                heroes: band,
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(24, band ? 24 : 0, 24, 0),
                child: AnimatedSize(
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: swap(sheetKey, sheet),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (band ? (b.darkInk ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light)
              : (b.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark))
          .copyWith(
            systemNavigationBarColor: g.canvas,
            systemNavigationBarIconBrightness: b.dark ? Brightness.light : Brightness.dark,
          ),
      child: Scaffold(
        backgroundColor: g.canvas,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!band)
              Padding(
                padding: EdgeInsets.fromLTRB(4, pad.top + 4, 20, 0),
                child: SizedBox(
                  height: 52,
                  child: Row(
                    children: [
                      back ?? const SizedBox(width: 48),
                      const Spacer(),
                      header.mark(34),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: band
                  // Con la franja: la flecha y una tira del color quedan fijas arriba mientras el
                  // contenido se desplaza (los íconos de la barra de estado siguen sobre su color).
                  ? Stack(
                      children: [
                        Positioned.fill(child: scroll),
                        Positioned(left: 0, right: 0, top: 0, height: pad.top, child: ColoredBox(color: b.fill)),
                        if (back != null)
                          Positioned(
                            left: 6,
                            top: pad.top + 4,
                            child: DecoratedBox(
                              decoration: BoxDecoration(color: b.fill, shape: BoxShape.circle),
                              child: back,
                            ),
                          ),
                      ],
                    )
                  : scroll,
            ),
            if (footer != null)
              DecoratedBox(
                decoration: BoxDecoration(
                  color: g.canvas,
                  border: Border(top: BorderSide(color: b.dark ? Colors.white.withValues(alpha: 0.08) : g.border)),
                ),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(24, 12, 24, 12 + (keyboard ? 0 : pad.bottom)),
                  child: AnimatedSize(
                    duration: duration,
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.bottomCenter,
                    child: swap(sheetKey, footer!),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// El título de cada paso sobre el lienzo: grande, a la izquierda, con una línea debajo.
class _TitleBlock extends StatelessWidget {
  const _TitleBlock({required this.header});
  final EntryHeader header;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    final g = b.grays;
    final h = header;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      child: LayoutBuilder(
        builder: (context, box) {
          // En un teléfono angosto el título baja un poco.
          final size = box.maxWidth < 340 ? 28.0 : 32.0;
          return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (h.eyebrow != null) ...[
            Text(
              h.eyebrow!.toUpperCase(),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.3, color: b.primary),
            ),
            const SizedBox(height: 8),
          ],
          Semantics(
            header: true,
            child: Text(
              h.title.replaceAll('\n', ' '),
              style: b.platform
                  ? RcFont.title(size, color: g.foreground, height: 1.08)
                  : TextStyle(fontSize: size, fontWeight: FontWeight.w800, letterSpacing: -1.1, height: 1.08, color: g.foreground),
            ),
          ),
          if (h.subtitle != null) ...[
            const SizedBox(height: 10),
            Text(
              h.subtitle!,
              style: TextStyle(fontSize: 16, height: 1.4, fontWeight: FontWeight.w500, color: g.mutedForeground),
            ),
          ],
          if (h.extra != null) ...[const SizedBox(height: 16), h.extra!],
        ],
          );
        },
      ),
    );
  }
}

/// La franja de quien invita: su color plano, su avatar grande, su nombre y quién te invita.
class _Band extends StatelessWidget {
  const _Band({required this.header, required this.top});
  final EntryHeader header;
  final double top;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    final ink = b.fillForeground;
    final h = header;
    if (h.compact) {
      return Container(
        decoration: BoxDecoration(
          color: b.fill,
          borderRadius: const BorderRadius.vertical(bottom: Radius.circular(28)),
        ),
        padding: EdgeInsets.fromLTRB(24, top + 60, 24, 22),
        child: Row(
          children: [
            h.mark(60),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      h.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: b.platform
                          ? RcFont.title(24, color: ink, height: 1.1)
                          : TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -0.7, height: 1.1, color: ink),
                    ),
                  ),
                  if (h.compactExtra != null) ...[const SizedBox(height: 6), h.compactExtra!],
                ],
              ),
            ),
          ],
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: b.fill,
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(32)),
      ),
      padding: EdgeInsets.fromLTRB(4, top + 52, 4, 30),
      child: Column(
        children: [
          h.mark(96),
          const SizedBox(height: 16),
          if (h.eyebrow != null) ...[
            Text(
              h.eyebrow!.toUpperCase(),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.4, color: ink.withValues(alpha: 0.8)),
            ),
            const SizedBox(height: 6),
          ],
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Semantics(
              header: true,
              child: Text(
                h.title,
                textAlign: TextAlign.center,
                style: b.platform
                    ? RcFont.title(32, color: ink, height: 1.08)
                    : TextStyle(fontSize: 32, fontWeight: FontWeight.w800, letterSpacing: -1.1, height: 1.08, color: ink),
              ),
            ),
          ),
          if (h.subtitle != null) ...[
            const SizedBox(height: 8),
            Text(
              h.subtitle!,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15.5, height: 1.4, fontWeight: FontWeight.w600, color: ink.withValues(alpha: 0.86)),
            ),
          ],
          if (h.extra != null) ...[const SizedBox(height: 16), h.extra!],
        ],
      ),
    );
  }
}

// ── Piezas de la hoja ─────────────────────────────────────────────────────

/// Título de la hoja con una línea opcional.
class _SheetTitle extends StatelessWidget {
  const _SheetTitle(this.title, [this.subtitle]);
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: context.brand.platform
                ? RcFont.title(25, height: 1.15)
                : const TextStyle(fontSize: 25, fontWeight: FontWeight.w800, letterSpacing: -0.8, height: 1.15),
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 6),
          Text(
            subtitle!,
            style: TextStyle(
              fontSize: 15,
              height: 1.4,
              fontWeight: FontWeight.w600,
              color: context.brand.grays.mutedForeground,
            ),
          ),
        ],
      ],
    ),
  );
}

/// "¿Primera vez? Crear cuenta": una pregunta y la acción en el color de la marca.
class _SheetLink extends StatelessWidget {
  const _SheetLink({super.key, required this.lead, required this.action, required this.onTap});
  final String lead;
  final String action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    return Center(
      child: TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 14),
        ),
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: lead,
                style: TextStyle(color: b.grays.mutedForeground),
              ),
              TextSpan(
                text: action,
                style: TextStyle(color: b.primary, fontWeight: FontWeight.w800),
              ),
            ],
          ),
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

/// El color del ícono de cada camino: naranja lleno, naranja suave, grafito o amarillo.
enum PathTone { brand, soft, ink, sun }

/// Un camino de entrada: un ícono con su color, qué es y para quién; toda la tarjeta se toca.
class PathCard extends StatelessWidget {
  const PathCard({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    required this.onTap,
    this.tone = PathTone.soft,
    this.tag,
  });
  final IconData icon;
  final String title;
  final String text;
  final VoidCallback onTap;
  final PathTone tone;

  /// Una etiqueta junto al título (p. ej. "Panel web").
  final String? tag;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    final g = b.grays;
    final (bg, fg) = switch (tone) {
      PathTone.brand => (b.fill, b.fillForeground),
      PathTone.soft => (b.soft, b.softForeground),
      PathTone.ink => (b.dark ? Colors.white : RcColor.grafito, b.dark ? RcColor.grafito : Colors.white),
      PathTone.sun => (RcColor.amarillo, RcColor.grafito),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Semantics(
        button: true,
        label: tag == null ? '$title. $text' : '$title ($tag). $text',
        onTap: onTap, // excludeSemantics se lleva el del Pressable
        excludeSemantics: true,
        child: Pressable(
          onTap: onTap,
          scale: 0.98,
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
            decoration: BoxDecoration(
              color: g.card,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: b.dark ? Colors.white.withValues(alpha: 0.08) : g.border),
            ),
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(16)),
                  child: Icon(icon, size: 27, color: fg),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(title, style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, height: 1.2, color: g.foreground)),
                          if (tag != null)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(color: g.secondary, borderRadius: BorderRadius.circular(6)),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.desktop_windows_rounded, size: 11, color: g.mutedForeground),
                                  const SizedBox(width: 4),
                                  Text(tag!, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: g.mutedForeground)),
                                ],
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(text, style: TextStyle(fontSize: 14, height: 1.35, color: g.mutedForeground)),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Icon(Icons.arrow_forward_rounded, size: 20, color: g.mutedForeground),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TonalButton extends StatelessWidget {
  const _TonalButton({super.key, required this.label, required this.onTap, this.icon});
  final String label;
  final IconData? icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    final fg = b.dark ? b.primary : b.softForeground;
    return Semantics(
      button: true,
      label: label,
      onTap: onTap, // excludeSemantics se lleva el del Pressable
      excludeSemantics: true,
      child: Pressable(
        onTap: onTap,
        child: Container(
          height: 56,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: b.soft.withValues(alpha: b.dark ? 0.32 : 0.9),
            borderRadius: BorderRadius.circular(19),
            border: Border.all(color: b.fill.withValues(alpha: b.dark ? 0.45 : 0.3), width: 1.4),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, color: fg, size: 21), const SizedBox(width: 9)],
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: fg, letterSpacing: -0.1),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Una línea de estado (invitación vencida, ya aceptada…).
class _Notice extends StatelessWidget {
  const _Notice({super.key, required this.icon, required this.text, this.detail});
  final IconData icon;
  final String text;

  /// Una segunda línea, más suave.
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    final g = b.grays;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: g.secondary.withValues(alpha: 0.75), borderRadius: BorderRadius.circular(16)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: b.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  style: TextStyle(fontSize: 14.5, height: 1.4, fontWeight: FontWeight.w600, color: g.foreground),
                ),
                if (detail != null)
                  Text(
                    detail!,
                    style: TextStyle(fontSize: 14, height: 1.4, fontWeight: FontWeight.w500, color: g.mutedForeground),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Error del servidor que entra y sale sin saltos.
Widget _errorSlot(String? error, {String? action, VoidCallback? onAction}) => AnimatedSize(
  duration: const Duration(milliseconds: 260),
  curve: Curves.easeOutCubic,
  child: error != null
      ? FormError(text: error, action: action, onAction: onAction)
      : const SizedBox(width: double.infinity),
);

String? _emailProblem(String email) =>
    email.isEmpty ? 'Escribe tu correo.' : (emailRe.hasMatch(email) ? null : 'Ese correo no parece válido.');

// ── Entrar, crear cuenta, olvidé mi contraseña ────────────────────────────

enum EntryMode { welcome, paths, login, signup, space, gym, forgot, sent, farewell }

/// Los colores para el espacio de un profesional (el primero, el naranja de Rutina Club).
const spaceColors = {
  '#ff5a1f': 'Naranja',
  '#db2777': 'Rosa',
  '#15803d': 'Verde',
  '#2563eb': 'Azul',
  '#7c3aed': 'Morado',
  '#1f2128': 'Grafito',
};

/// Cómo abrir Entrar: en qué paso y con qué correo ya escrito.
class EntryArgs {
  const EntryArgs({this.mode = EntryMode.login, this.email});
  final EntryMode mode;
  final String? email;
}

/// La puerta de la app sin sesión. Una sola pantalla: la malla y el logo se quedan, la hoja
/// cambia de contenido (bienvenida → entrar, crear cuenta, recuperar la contraseña). Atrás
/// vuelve al paso anterior.
class EntryScreen extends ConsumerStatefulWidget {
  const EntryScreen({super.key, this.mode = EntryMode.welcome, this.email});
  final EntryMode mode;
  final String? email;

  @override
  ConsumerState<EntryScreen> createState() => _EntryScreenState();
}

class _EntryScreenState extends ConsumerState<EntryScreen> {
  late EntryMode _mode = ref.read(farewellProvider) ? EntryMode.farewell : widget.mode;
  late final _email = TextEditingController(text: widget.email);
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  final _name = TextEditingController();
  final _space = TextEditingController();
  final _district = TextEditingController();
  final _newPassword = TextEditingController();

  /// El camino elegido antes de crear la cuenta (entrenador, gym o por su cuenta).
  StartPath? _start;
  String? _spaceError;
  String? _districtError;

  /// Profesional: qué arma. Gym: cuántos son en el equipo.
  List<String> _disciplines = const ['training'];
  String _spaceColor = spaceColors.keys.first;

  /// El nombre del espacio que propuso la app ("Coach Rosa"); si no lo cambió, sigue a lo que arma.
  String _autoSpace = '';
  bool _busy = false;
  String? _nameError;
  String? _emailError;
  String? _passwordError;
  String? _error;
  bool _taken = false;
  int _shake = 0;
  String _sentTo = '';
  int _resendIn = 0;
  Timer? _resendTimer;

  @override
  void initState() {
    super.initState();
    if (_mode == EntryMode.farewell) {
      // Se muestra una vez: la próxima visita ya es la bienvenida.
      Future.microtask(() => ref.read(farewellProvider.notifier).set(false));
    }
  }

  @override
  void didUpdateWidget(EntryScreen old) {
    super.didUpdateWidget(old);
    final email = widget.email;
    if (widget.mode != old.mode || (email != null && email != old.email)) {
      if (email != null) _email.text = email;
      _go(widget.mode);
    }
  }

  @override
  void dispose() {
    _email.dispose();
    _passwordFocus.dispose();
    _password.dispose();
    _name.dispose();
    _space.dispose();
    _district.dispose();
    _newPassword.dispose();
    _resendTimer?.cancel();
    super.dispose();
  }

  void _go(EntryMode mode) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _mode = mode;
      _error = null;
      _taken = false;
      _nameError = _emailError = _passwordError = _spaceError = _districtError = null;
    });
  }

  void _choose(StartPath path) {
    _start = path;
    _go(EntryMode.signup);
  }

  /// Atrás: al paso anterior; desde la bienvenida (o si se llegó directo aquí) cierra.
  EntryMode? get _previous => switch (_mode) {
    EntryMode.space || EntryMode.gym => EntryMode.signup,
    EntryMode.signup when _start != null => EntryMode.paths,
    EntryMode.paths || EntryMode.login || EntryMode.signup || EntryMode.farewell => EntryMode.welcome,
    EntryMode.forgot || EntryMode.sent => EntryMode.login,
    EntryMode.welcome => null,
  };

  bool get _closes => _mode == EntryMode.welcome || (_mode == widget.mode && GoRouter.of(context).canPop());

  void _back() {
    if (_closes) {
      if (GoRouter.of(context).canPop()) context.pop();
      return;
    }
    _go(_previous!);
  }

  void _fail() {
    HapticFeedback.heavyImpact();
    setState(() => _shake++);
  }

  Future<void> _run(Future<void> Function() action, {VoidCallback? onError}) async {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _busy = true);
    try {
      await action();
      HapticFeedback.mediumImpact();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = authMessage(e);
        _taken = accountTaken(e);
      });
      _fail();
      onError?.call();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _login() async {
    final email = _email.text.trim();
    setState(() {
      _error = null;
      _emailError = _emailProblem(email);
      _passwordError = _password.text.isEmpty ? 'Escribe tu contraseña.' : null;
    });
    if (_emailError != null || _passwordError != null) return _fail();
    await _run(() => ref.read(sessionProvider.notifier).signIn(email, _password.text), onError: _retypePassword);
  }

  /// Tras un rechazo, la contraseña queda seleccionada y con el teclado: se reescribe sin tocar nada.
  void _retypePassword() {
    _password.selection = TextSelection(baseOffset: 0, extentOffset: _password.text.length);
    _passwordFocus.requestFocus();
  }

  Future<void> _signUp() async {
    final email = _email.text.trim();
    setState(() {
      _error = null;
      _taken = false;
      _nameError = _name.text.trim().length < 2 ? 'Escribe tu nombre.' : null;
      _emailError = _emailProblem(email);
      _passwordError = _newPassword.text.length < 8 ? 'Usa al menos 8 caracteres.' : null;
    });
    if ([_nameError, _emailError, _passwordError].any((e) => e != null)) {
      return _fail();
    }
    final name = _name.text.trim();
    if (_start == StartPath.professional) {
      // Antes de crear la cuenta, su espacio: nombre, qué arma y color.
      _proposeSpace();
      return _go(EntryMode.space);
    }
    // El gym también: nombre, distrito y equipo, antes de crear la cuenta.
    if (_start == StartPath.gym) return _go(EntryMode.gym);
    final Start? start = _start == StartPath.direct ? const StartDirect() : null;
    await _run(() => ref.read(sessionProvider.notifier).signUp(name, email, _newPassword.text, start: start));
  }

  /// Propone "Coach Rosa" (o "Nutri Rosa") mientras no haya escrito otro nombre.
  void _proposeSpace() {
    final proposed = spaceNameFor(_name.text.trim(), disciplines: _disciplines);
    if (_space.text.trim().isEmpty || _space.text == _autoSpace) _space.text = proposed;
    _autoSpace = proposed;
  }

  Future<void> _createGym() async {
    setState(() {
      _error = null;
      _taken = false;
      _spaceError = _space.text.trim().isEmpty ? 'Escribe el nombre de tu gym.' : null;
      _districtError = _district.text.trim().isEmpty ? 'Escribe el distrito.' : null;
    });
    if ([_spaceError, _districtError].any((e) => e != null)) return _fail();
    final start = StartGym(name: _space.text.trim(), district: _district.text.trim());
    await _run(
      () => ref.read(sessionProvider.notifier).signUp(_name.text.trim(), _email.text.trim(), _newPassword.text, start: start),
    );
  }

  Future<void> _createSpace() async {
    setState(() {
      _error = null;
      _taken = false;
      _spaceError = _space.text.trim().isEmpty ? 'Escribe el nombre de tu espacio.' : null;
    });
    if (_spaceError != null) return _fail();
    final start = StartProfessional(
      spaceName: _space.text.trim(),
      disciplines: _disciplines,
      brandColor: _spaceColor == spaceColors.keys.first ? null : _spaceColor,
    );
    await _run(
      () => ref.read(sessionProvider.notifier).signUp(_name.text.trim(), _email.text.trim(), _newPassword.text, start: start),
    );
  }

  Future<void> _forgot() async {
    final email = _email.text.trim();
    setState(() {
      _error = null;
      _emailError = _emailProblem(email);
    });
    if (_emailError != null) return _fail();
    await _run(() async {
      await ref.read(servicesProvider).auth.requestPasswordReset(email);
      if (!mounted) return;
      _sentTo = email;
      _go(EntryMode.sent);
      _countdown();
    });
  }

  /// Reenviar se habilita a los 30 s (la API también limita).
  void _countdown() {
    _resendTimer?.cancel();
    setState(() => _resendIn = 30);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _resendIn--);
      if (_resendIn <= 0) t.cancel();
    });
  }

  Future<void> _resend() async {
    await _run(() async {
      await ref.read(servicesProvider).auth.requestPasswordReset(_sentTo);
      if (!mounted) return;
      showToast(context, 'Te lo enviamos de nuevo.');
      _countdown();
    });
  }

  EntryHeader get _header {
    Widget mark(double s) => EntryMark(size: s, canvas: true);
    return switch (_mode) {
      // La bienvenida tiene su propia pantalla (EntryWelcome); los caminos comparten cabecera.
      EntryMode.welcome || EntryMode.paths => EntryHeader(
        id: 'paths',
        mark: mark,
        title: '¿Cómo vas a usar Rutina Club?',
        subtitle: 'Elige por dónde empiezas.',
      ),
      EntryMode.farewell => EntryHeader(id: 'farewell', mark: mark, title: 'Hasta pronto.'),
      EntryMode.login => EntryHeader(
        id: 'login',
        mark: mark,
        title: 'Hola de nuevo.',
        subtitle: 'Entra con tu correo y tu contraseña.',
      ),
      EntryMode.signup => EntryHeader(
        id: 'signup',
        mark: mark,
        title: 'Crea tu cuenta.',
        subtitle: switch (_start) {
          StartPath.professional => 'Y arma tu primer plan con la IA.',
          StartPath.gym => 'Luego invitas a tu equipo.',
          StartPath.direct => 'La IA arma tu rutina y tu dieta.',
          null => 'Luego tu gym o tu entrenador te invita.',
        },
      ),
      EntryMode.space => EntryHeader(
        id: 'space',
        mark: mark,
        title: 'Tu espacio.',
        subtitle: 'Tus clientes verán la app con tu nombre y tu color.',
      ),
      EntryMode.gym => EntryHeader(
        id: 'gym',
        mark: mark,
        title: 'Tu gym.',
        subtitle: 'Tu equipo arma los planes en la app; tú ves los reportes en el panel web.',
      ),
      EntryMode.forgot => EntryHeader(
        id: 'forgot',
        mark: mark,
        title: '¿Olvidaste tu contraseña?',
        subtitle: 'Te enviamos un enlace para crear una nueva.',
      ),
      EntryMode.sent => EntryHeader(id: 'sent', mark: mark, title: 'Revisa tu correo.'),
    };
  }

  @override
  Widget build(BuildContext context) {
    final closes = _closes;
    return PopScope(
      canPop: closes,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !closes) _go(_previous!);
      },
      // De la portada a los pasos (y de vuelta) se funden; solo la que llega lleva el logo que vuela.
      child: AnimatedSwitcher(
        duration: Duration(milliseconds: Motion.reduced(context) ? 0 : 280),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, a) => AnimatedBuilder(
          animation: a,
          builder: (_, child) => HeroMode(
            enabled: a.status != AnimationStatus.reverse && a.status != AnimationStatus.dismissed,
            child: child!,
          ),
          child: FadeTransition(opacity: a, child: child),
        ),
        child: _mode == EntryMode.welcome
          ? EntryWelcome(
              key: const ValueKey('welcome'),
              onBack: GoRouter.of(context).canPop() ? _back : null,
              onStart: () => _go(EntryMode.paths),
              onLogin: () => _go(EntryMode.login),
            )
          : Builder(
              key: const ValueKey('steps'),
              builder: (context) {
                final (body, footer) = switch (_mode) {
                  EntryMode.welcome || EntryMode.paths => _paths(),
                  EntryMode.farewell => _farewell(),
                  EntryMode.login => _loginForm(),
                  EntryMode.signup => _signUpForm(),
                  EntryMode.space => _spaceForm(),
                  EntryMode.gym => _gymForm(),
                  EntryMode.forgot => _forgotForm(),
                  EntryMode.sent => _sent(),
                };
                return EntryFrame(
                  header: _header,
                  sheetKey: _mode,
                  onBack: _mode == EntryMode.farewell ? (GoRouter.of(context).canPop() ? _back : null) : _back,
                  sheet: body,
                  footer: footer,
                );
              },
            ),
      ),
    );
  }

  /// Los cuatro caminos: invitación, profesional, gym o por su cuenta.
  (Widget, Widget?) _paths() => (
    Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      PathCard(
        key: const Key('go-signup'),
        icon: Icons.directions_run_rounded,
        tone: PathTone.brand,
        title: 'Quiero entrenar por mi cuenta',
        text: 'La IA arma tu rutina y tu dieta, y las ajusta contigo.',
        onTap: () => _choose(StartPath.direct),
      ),
      PathCard(
        key: const Key('go-invitation'),
        icon: Icons.mark_email_unread_rounded,
        tone: PathTone.soft,
        title: 'Tengo una invitación',
        text: 'De mi entrenador, mi nutricionista o mi gym.',
        onTap: () => context.push('/invitacion'),
      ),
      PathCard(
        key: const Key('go-pro'),
        icon: Icons.sports_rounded,
        tone: PathTone.ink,
        title: 'Soy entrenador o nutricionista',
        text: 'Armo los planes de mis clientes con IA y los apruebo.',
        onTap: () => _choose(StartPath.professional),
      ),
      PathCard(
        key: const Key('go-gym'),
        icon: Icons.storefront_rounded,
        tone: PathTone.sun,
        title: 'Tengo un gym',
        text: 'Mi equipo arma los planes en la app. Yo veo reportes en el panel web.',
        tag: 'Panel web',
        onTap: () => _choose(StartPath.gym),
      ),
    ],
    ),
    _SheetLink(
      key: const Key('paths-to-login'),
      lead: '¿Ya tienes cuenta? ',
      action: 'Entrar',
      onTap: () => _go(EntryMode.login),
    ),
  );

  (Widget, Widget?) _farewell() => (
    const _Notice(
      key: Key('farewell'),
      icon: Icons.check_circle_rounded,
      text: 'Tu cuenta se eliminó',
      detail: 'Borramos tus datos personales. Gracias por entrenar con nosotros.',
    ),
    BrandButton(key: const Key('farewell-ok'), label: 'Entendido', onTap: () => _go(EntryMode.welcome)),
  );

  (Widget, Widget?) _loginForm() => (
    Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Shake(
        trigger: _shake,
        child: AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AuthField(
                fieldKey: const Key('login-email'),
                autofocus: _email.text.isEmpty,
                controller: _email,
                label: 'Correo',
                icon: Icons.alternate_email_rounded,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email, AutofillHints.username],
                error: _emailError,
                onChanged: (_) => setState(() => _emailError = null),
              ),
              const SizedBox(height: 12),
              AuthField(
                fieldKey: const Key('login-password'),
                focusNode: _passwordFocus,
                autofocus: _email.text.isNotEmpty,
                controller: _password,
                label: 'Contraseña',
                icon: Icons.lock_outline_rounded,
                password: true,
                textInputAction: TextInputAction.done,
                autofillHints: const [AutofillHints.password],
                error: _passwordError,
                onChanged: (_) => setState(() => _passwordError = null),
                onSubmitted: (_) => _login(),
              ),
            ],
          ),
        ),
      ),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton(
          key: const Key('go-forgot'),
          onPressed: () => _go(EntryMode.forgot),
          style: TextButton.styleFrom(minimumSize: const Size(48, 44)),
          child: Text(
            'Olvidé mi contraseña',
            style: TextStyle(fontWeight: FontWeight.w800, color: context.brand.primary),
          ),
        ),
      ),
      _errorSlot(_error),
    ],
    ),
    _Cta(
      button: BrandButton(key: const Key('login-submit'), label: 'Entrar', busy: _busy, onTap: _login),
      link: _SheetLink(
        key: const Key('login-to-signup'),
        lead: '¿Primera vez? ',
        action: 'Crear cuenta',
        onTap: () => _go(EntryMode.signup),
      ),
    ),
  );

  (Widget, Widget?) _signUpForm() => (
    Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Shake(
        trigger: _shake,
        child: AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AuthField(
                fieldKey: const Key('signup-name'),
                autofocus: true,
                controller: _name,
                label: 'Nombre y apellido',
                icon: Icons.person_outline_rounded,
                textCapitalization: TextCapitalization.words,
                autofillHints: const [AutofillHints.name],
                error: _nameError,
                onChanged: (_) => setState(() => _nameError = null),
              ),
              const SizedBox(height: 12),
              AuthField(
                fieldKey: const Key('signup-email'),
                controller: _email,
                label: 'Correo',
                icon: Icons.alternate_email_rounded,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email, AutofillHints.username],
                error: _emailError,
                onChanged: (_) => setState(() => _emailError = null),
              ),
              const SizedBox(height: 12),
              AuthField(
                fieldKey: const Key('signup-password'),
                controller: _newPassword,
                label: 'Crea una contraseña',
                icon: Icons.lock_outline_rounded,
                password: true,
                textInputAction: TextInputAction.done,
                autofillHints: const [AutofillHints.newPassword],
                error: _passwordError,
                below: PasswordStrength(password: _newPassword.text),
                onChanged: (_) => setState(() => _passwordError = null),
                onSubmitted: (_) => _signUp(),
              ),
            ],
          ),
        ),
      ),
      _errorSlot(
        _error,
        action: _taken ? 'Entrar' : null,
        onAction: () {
          _password.clear();
          _go(EntryMode.login);
        },
      ),
    ],
    ),
    _Cta(
      button: BrandButton(
        key: const Key('signup-submit'),
        label: _start == StartPath.professional || _start == StartPath.gym ? 'Seguir' : 'Crear cuenta',
        busy: _busy,
        onTap: _signUp,
      ),
      link: _SheetLink(
        key: const Key('signup-to-login'),
        lead: '¿Ya tienes cuenta? ',
        action: 'Entrar',
        onTap: () => _go(EntryMode.login),
      ),
    ),
  );

  /// El gym: nombre, distrito y cuántos son; qué hace cada uno en la app y en el panel.
  (Widget, Widget?) _gymForm() {
    final b = context.brand;
    Widget where(IconData icon, String title, String text) => Expanded(
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: b.grays.card,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: b.grays.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: b.primary, size: 24),
            const SizedBox(height: 10),
            Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: b.grays.foreground)),
            const SizedBox(height: 2),
            Text(text, style: TextStyle(fontSize: 13.5, height: 1.35, fontWeight: FontWeight.w600, color: b.grays.mutedForeground)),
          ],
        ),
      ),
    );
    return (
      Column(
      key: const Key('gym-form'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Shake(
          trigger: _shake,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AuthField(
                fieldKey: const Key('signup-space'),
                controller: _space,
                label: 'Nombre del gym',
                icon: Icons.apartment_rounded,
                textCapitalization: TextCapitalization.words,
                error: _spaceError,
                onChanged: (_) => setState(() => _spaceError = null),
              ),
              const SizedBox(height: 12),
              AuthField(
                fieldKey: const Key('signup-district'),
                controller: _district,
                label: 'Distrito',
                icon: Icons.place_outlined,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.done,
                error: _districtError,
                onChanged: (_) => setState(() => _districtError = null),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              where(Icons.fitness_center_rounded, 'En la app', 'Tu equipo arma con IA y aprueba los planes.'),
              const SizedBox(width: 10),
              where(Icons.bar_chart_rounded, 'En el panel web', 'Reportes, equipo e invitaciones.'),
            ],
          ),
        ),
        _errorSlot(
          _error,
          action: _taken ? 'Entrar' : null,
          onAction: () {
            _password.clear();
            _go(EntryMode.login);
          },
        ),
      ],
      ),
      BrandButton(key: const Key('gym-submit'), label: 'Crear el gym', busy: _busy, onTap: _createGym),
    );
  }

  /// El espacio del profesional: así lo verán sus clientes.
  (Widget, Widget?) _spaceForm() {
    final b = context.brand;
    final preview = Org(
      id: '',
      name: _space.text.trim().isEmpty ? _autoSpace : _space.text.trim(),
      kind: 'trainer',
      timezone: 'America/Lima',
      dailyPhotoLimit: 0,
      brand: Brand(color: _spaceColor, appTheme: 'light'),
    );
    return (
      Column(
      key: const Key('space-form'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Shake(
          trigger: _shake,
          child: AuthField(
            fieldKey: const Key('space-name'),
            controller: _space,
            label: 'Nombre del espacio',
            icon: Icons.storefront_outlined,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            error: _spaceError,
            onChanged: (_) => setState(() => _spaceError = null),
          ),
        ),
        const SizedBox(height: 16),
        const _PickLabel('¿Qué armas para tus clientes?'),
        DisciplinePicker(
          key: const Key('signup-disciplines'),
          selected: _disciplines,
          onChanged: (v) => setState(() {
            _disciplines = v;
            _proposeSpace();
          }),
        ),
        const SizedBox(height: 18),
        const _PickLabel('Color'),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final MapEntry(key: c, value: name) in spaceColors.entries)
              _Swatch(
                key: Key('space-color-$c'),
                color: c,
                name: name,
                selected: c == _spaceColor,
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _spaceColor = c);
                },
              ),
          ],
        ),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: b.grays.card,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: b.grays.border),
          ),
          child: Row(
            children: [
              OrgAvatar(org: preview, size: 52),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      preview.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: b.grays.foreground),
                    ),
                    Text(
                      'Así verán tus clientes la app',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: b.grays.mutedForeground),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'Tu primera prueba es gratis. Luego pagas por cada cliente que usa la app.',
            style: TextStyle(fontSize: 14, height: 1.4, fontWeight: FontWeight.w600, color: b.grays.mutedForeground),
          ),
        ),
        _errorSlot(
          _error,
          action: _taken ? 'Entrar' : null,
          onAction: () {
            _password.clear();
            _go(EntryMode.login);
          },
        ),
      ],
      ),
      BrandButton(key: const Key('space-submit'), label: 'Crear mi espacio', busy: _busy, onTap: _createSpace),
    );
  }

  (Widget, Widget?) _forgotForm() => (
    Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Shake(
        trigger: _shake,
        child: AuthField(
          fieldKey: const Key('forgot-email'),
          autofocus: _email.text.isEmpty,
          controller: _email,
          label: 'Correo',
          icon: Icons.alternate_email_rounded,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.send,
          autofillHints: const [AutofillHints.email],
          error: _emailError,
          onChanged: (_) => setState(() => _emailError = null),
          onSubmitted: (_) => _forgot(),
        ),
      ),
      _errorSlot(_error),
    ],
    ),
    _Cta(
      button: BrandButton(
        key: const Key('forgot-submit'),
        label: 'Enviarme el enlace',
        icon: Icons.send_rounded,
        busy: _busy,
        onTap: _forgot,
      ),
      link: _SheetLink(lead: '¿La recordaste? ', action: 'Entrar', onTap: () => _go(EntryMode.login)),
    ),
  );

  (Widget, Widget?) _sent() {
    final b = context.brand;
    final m = (_resendIn ~/ 60).toString();
    final s = (_resendIn % 60).toString().padLeft(2, '0');
    return (
      Column(
      key: const Key('forgot-sent'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 700),
              curve: Motion.bouncyCurve,
              builder: (_, v, child) => Transform.scale(scale: v, child: child),
              child: Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(gradient: b.heroGradient, borderRadius: BorderRadius.circular(17)),
                child: Icon(Icons.mark_email_read_rounded, color: b.fillForeground, size: 26),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(text: 'Si hay una cuenta con '),
                      TextSpan(
                        text: _sentTo,
                        style: TextStyle(fontWeight: FontWeight.w800, color: b.grays.foreground),
                      ),
                      const TextSpan(text: ', te llegó un enlace para crear una contraseña nueva. Vence en una hora.'),
                    ],
                  ),
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.45,
                    fontWeight: FontWeight.w600,
                    color: b.grays.mutedForeground,
                  ),
                ),
              ),
            ),
          ],
        ),
        _errorSlot(_error),
      ],
      ),
      _Cta(
        button: BrandButton(
          key: const Key('forgot-back'),
          label: 'Volver a entrar',
          onTap: () {
            _password.clear();
            _go(EntryMode.login);
          },
        ),
        link: Center(
          child: TextButton(
            key: const Key('forgot-resend'),
            onPressed: _resendIn > 0 || _busy ? null : _resend,
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            child: Text(
              _resendIn > 0 ? '¿No llegó? Reenviar en $m:$s' : '¿No llegó? Reenviar',
              style: TextStyle(fontWeight: FontWeight.w800, color: _resendIn > 0 ? b.grays.mutedForeground : b.primary),
            ),
          ),
        ),
      ),
    );
  }
}

/// El botón fijo abajo y, debajo, su enlace.
class _Cta extends StatelessWidget {
  const _Cta({required this.button, this.link});
  final Widget button;
  final Widget? link;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [button, ?link],
  );
}

// ── Invitación ────────────────────────────────────────────────────────────

enum _Step { code, loading, card, join, password, joined }

String _expiry(DateTime? at, {DateTime? now}) {
  if (at == null) return '';
  final n = (now ?? DateTime.now()).toLocal();
  final l = at.toLocal(); // llega en la zona del gym; se cuenta en días del teléfono
  final days = DateTime(l.year, l.month, l.day).difference(DateTime(n.year, n.month, n.day)).inDays;
  if (days <= 0) return 'Vence hoy';
  if (days == 1) return 'Vence mañana';
  return 'Vence en $days días';
}

/// La invitación primero. Por enlace (`/invitacion/<id>`) abre directo con la marca de quien
/// invita: su logo, su color, su nombre y quién te invita, con un solo botón para unirte. Después
/// pide solo lo que falta (nombre y contraseña; el correo ya viene). Sin enlace, se pega el
/// enlace o el código.
class InvitationScreen extends ConsumerStatefulWidget {
  const InvitationScreen({super.key, this.id, this.code});

  /// Desde el enlace: se abre directo.
  final String? id;

  /// Un código o enlace ya escrito (se busca al abrir).
  final String? code;

  @override
  ConsumerState<InvitationScreen> createState() => _InvitationScreenState();
}

class _InvitationScreenState extends ConsumerState<InvitationScreen> {
  late final _code = TextEditingController(text: widget.code ?? widget.id);
  final _name = TextEditingController();
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  final _invEmail = TextEditingController();
  final _confetti = ConfettiController();
  late _Step _step = widget.id != null ? _Step.loading : _Step.code;
  PublicInvitation? _inv;

  /// Cómo se abrió: por id (correo) o por código (enlace de WhatsApp). Con esto se acepta.
  InviteRef? _ref;
  InvitationBrand? _brand;
  bool _busy = false;

  /// Ya estaba en otros espacios (aceptó desde la app): al terminar se le dice dónde quedan.
  bool _hadSpaces = false;
  String? _codeError;
  String? _emailError;
  String? _nameError;
  String? _passwordError;
  String? _error;
  String? _hint;
  int _shake = 0;

  @override
  void initState() {
    super.initState();
    final first = widget.id ?? widget.code;
    if ((first ?? '').isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    _passwordFocus.dispose();
    _password.dispose();
    _invEmail.dispose();
    _confetti.dispose();
    // Al salir, la app vuelve a su marca (si nadie puso otra). Después del cuadro: no se puede
    // cambiar el estado mientras se desmonta el árbol.
    final brand = _inv?.brand;
    final notifier = _brand;
    if (brand != null && notifier != null) Future.microtask(() => notifier.clear(brand));
    super.dispose();
  }

  void _go(_Step step) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _step = step;
      _error = null;
      _nameError = _passwordError = _emailError = null;
    });
  }

  void _fail() {
    HapticFeedback.heavyImpact();
    setState(() => _shake++);
  }

  Future<void> _paste() async {
    // Primero solo se pregunta si hay texto: leerlo hace que Android avise "pegó del portapapeles".
    final has = await Clipboard.hasStrings();
    final text = has ? (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '' : '';
    if (!mounted) return;
    if (text.isEmpty) {
      setState(() => _codeError = 'No hay nada copiado. Copia el enlace del mensaje o escribe el código.');
      return _fail();
    }
    HapticFeedback.selectionClick();
    _code.text = text;
    await _look();
  }

  Future<void> _look() async {
    final ref0 = inviteRefFrom(_code.text);
    FocusManager.instance.primaryFocus?.unfocus();
    if (ref0 == null) {
      setState(() {
        _step = _Step.code;
        _codeError = _code.text.trim().isEmpty
            ? 'Pega el enlace o el código.'
            : 'Eso no parece un enlace de invitación.';
      });
      return _fail();
    }
    setState(() {
      _busy = true;
      _codeError = null;
      _error = null;
    });
    try {
      final inv = await ref.read(servicesProvider).account.invitationOf(ref0);
      _ref = ref0;
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      // Toda la app pasa a la marca de quien invita (y se queda así al unirse).
      final brand = ref.read(invitationBrandProvider.notifier);
      brand.show(inv.brand);
      _brand = brand;
      _invEmail.text = inv.email;
      // Por enlace, quien invita ya escribió su nombre.
      if (_name.text.isEmpty && inv.name != null) _name.text = inv.name!;
      setState(() {
        _inv = inv;
        _step = _Step.card;
      });
    } catch (e) {
      if (!mounted) return;
      final err = ApiException.from(e);
      setState(() {
        _step = _Step.code;
        _codeError = err.status == 404 ? 'No encontramos esa invitación. Revisa el enlace.' : null;
        _error = err.status == 404 ? null : err.message;
      });
      _fail();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Unirse: con sesión acepta; sin sesión pide lo que falta para crear la cuenta.
  Future<void> _join() async {
    final session = ref.read(sessionProvider);
    final signedIn = session.status == SessionStatus.ready;
    if (!signedIn) return _go(_Step.join);
    _hadSpaces = session.memberships.isNotEmpty;
    await _attempt(() => ref.read(sessionProvider.notifier).acceptInvitation(_ref!));
  }

  Future<void> _signUp() async {
    setState(() {
      _error = null;
      _nameError = _name.text.trim().length < 2 ? 'Escribe tu nombre.' : null;
      _emailError = _emailProblem(_invEmail.text.trim());
      _passwordError = _password.text.length < 8 ? 'Usa al menos 8 caracteres.' : null;
    });
    if (_nameError != null || _emailError != null || _passwordError != null) return _fail();
    final email = _invEmail.text.trim();
    await _attempt(
      () => ref.read(sessionProvider.notifier).signUp(_name.text.trim(), email, _password.text, invite: _ref),
      onTaken: () {
        // Ya tiene cuenta con ese correo: solo falta su contraseña.
        _password.clear();
        _go(_Step.password);
        setState(() => _hint = 'Ya tienes una cuenta con $email. Escribe tu contraseña para unirte.');
      },
    );
  }

  Future<void> _signIn() async {
    setState(() {
      _error = null;
      _emailError = _emailProblem(_invEmail.text.trim());
      _passwordError = _password.text.isEmpty ? 'Escribe tu contraseña.' : null;
    });
    if (_emailError != null || _passwordError != null) return _fail();
    await _attempt(
      () => ref.read(sessionProvider.notifier).signIn(_invEmail.text.trim(), _password.text, invite: _ref),
    );
  }

  /// Corre [action]; si sale bien celebra y abre Hoy (el avatar vuela a su cabecera).
  Future<void> _attempt(Future<void> Function() action, {VoidCallback? onTaken}) async {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      HapticFeedback.heavyImpact();
      _go(_Step.joined);
      _confetti.burst(origin: const Offset(0.5, 0.3), count: 110);
      await Future<void>.delayed(const Duration(milliseconds: 1600));
      // Por enlace, el router abre antes la ficha guiada (ver `askProfile`).
      if (mounted) context.go('/hoy');
    } catch (e) {
      if (!mounted) return;
      if (onTaken != null && accountTaken(e)) return onTaken();
      setState(() => _error = authMessage(e));
      _fail();
      if (_step == _Step.password) {
        _password.selection = TextSelection(baseOffset: 0, extentOffset: _password.text.length);
        _passwordFocus.requestFocus();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _back() {
    if (_step == _Step.join || _step == _Step.password) return _go(_Step.card);
    if (GoRouter.of(context).canPop()) {
      context.pop();
    } else {
      context.go(ref.read(sessionProvider).status == SessionStatus.ready ? '/hoy' : '/entrar');
    }
  }

  EntryHeader _header() {
    final inv = _inv;
    if (inv == null || _step == _Step.code || _step == _Step.loading) {
      return EntryHeader(
        id: 'code',
        mark: (s) => EntryMark(size: s, canvas: true),
        title: _step == _Step.loading ? 'Abriendo tu invitación' : 'Pega tu invitación',
        subtitle: _step == _Step.loading ? null : 'El enlace o el código que te envió tu gym o tu entrenador.',
      );
    }
    final kind = inv.orgKind == 'trainer' ? 'Entrenador' : 'Gym';
    final compact = _step == _Step.join || _step == _Step.password;
    return EntryHeader(
      id: 'org-${inv.id}${compact ? '-compacta' : ''}',
      compact: compact,
      mark: (s) => _OrgBadge(org: inv.org, size: s, joined: _step == _Step.joined),
      eyebrow: kind,
      title: inv.orgName,
      extra: inv.inviterName == null ? null : _Inviter(name: inv.inviterName!, image: inv.inviterImage),
      compactExtra: inv.inviterName == null
          ? null
          : _Inviter(name: inv.inviterName!, image: inv.inviterImage, compact: true),
      centered: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final inBetween = _step == _Step.join || _step == _Step.password;
    return PopScope(
      canPop: !inBetween,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && inBetween) _go(_Step.card);
      },
      child: Builder(
        builder: (context) => Confetti(
          controller: _confetti,
          colors: [...context.brand.ringColors, Colors.white],
          child: Builder(
            builder: (context) {
              final (body, footer) = switch (_step) {
                _Step.code || _Step.loading => _codeForm(),
                _Step.card => _card(),
                _Step.join => _joinForm(),
                _Step.password => _passwordForm(),
                _Step.joined => (_joined(), null),
              };
              // Mientras entra (y en la celebración) ningún campo toma el foco: el formulario que se va
              // sigue montado durante el fundido y el teclado saltaba sobre la celebración e Inicio.
              return ExcludeFocus(
                excluding: _busy || _step == _Step.joined,
                child: EntryFrame(
                  header: _header(),
                  sheetKey: _step,
                  onBack: _step == _Step.joined ? null : _back,
                  sheet: body,
                  footer: footer,
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  (Widget, Widget?) _codeForm() {
    if (_step == _Step.loading) {
      return (
        Padding(
          key: const Key('invitation-loading'),
          padding: const EdgeInsets.symmetric(vertical: 30),
          child: Center(child: PulseDots(color: context.brand.fill, size: 10)),
        ),
        null,
      );
    }
    return (
      Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Shake(
          trigger: _shake,
          child: AuthField(
            fieldKey: const Key('invitation-code'),
            controller: _code,
            label: 'Enlace o código',
            icon: Icons.link_rounded,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.search,
            error: _codeError,
            onChanged: (_) => setState(() => _codeError = null),
            onSubmitted: (_) => _look(),
            trailing: _PasteButton(onTap: _busy ? null : _paste),
          ),
        ),
        _errorSlot(_error),
        const SizedBox(height: 18),
        const _Notice(
          icon: Icons.chat_rounded,
          text: 'Te llegó por WhatsApp o por correo. Si tocas el enlace en el teléfono, se abre aquí solo.',
        ),
      ],
      ),
      BrandButton(
        key: const Key('invitation-search'),
        label: 'Buscar invitación',
        icon: Icons.search_rounded,
        busy: _busy,
        onTap: _look,
      ),
    );
  }

  (Widget, Widget?) _card() {
    Widget? footer;
    final inv = _inv!;
    final session = ref.watch(sessionProvider);
    final signedIn = session.status == SessionStatus.ready;
    final myEmail = session.me?.user.email.toLowerCase();
    final who = inv.inviterName?.split(' ').first;
    final children = <Widget>[];
    if (inv.status != 'pending') {
      children.addAll([
        _SheetTitle(switch (inv.status) {
          'accepted' => 'Esta invitación ya se usó',
          'expired' => 'Esta invitación venció',
          _ => 'Esta invitación se anuló',
        }),
        _Notice(
          key: const Key('invitation-status'),
          icon: switch (inv.status) {
            'accepted' => Icons.check_circle_rounded,
            'expired' => Icons.schedule_rounded,
            _ => Icons.block_rounded,
          },
          text: switch (inv.status) {
            'accepted' => 'Si fuiste tú, entra con tu cuenta y ya verás tu plan.',
            'expired' => 'Esta invitación venció. Pide una nueva a ${inv.orgName}.',
            _ => 'Esta invitación fue anulada. Pide una nueva a ${inv.orgName}.',
          },
        ),
        const SizedBox(height: 18),
        if (inv.status == 'accepted' && !signedIn)
          BrandButton(
            label: 'Entrar',
            onTap: () => context.go('/entrar', extra: EntryArgs(email: inv.isLink ? null : inv.email)),
          )
        else
          _TonalButton(label: 'Volver', onTap: _back),
      ]);
    } else {
      final mismatch = !inv.isLink && signedIn && myEmail != null && myEmail != inv.email.toLowerCase();
      // Al equipo también se entra desde la app: es donde se arman los planes.
      final (title, subtitle) = switch (inv.role) {
        Role.client => (
          'Entrena con ${inv.orgName}',
          'Tu rutina, tu plan de comidas y los mensajes con ${who ?? 'tu equipo'}, en la app.',
        ),
        Role.trainer => (
          'Súmate al equipo de ${inv.orgName}',
          'Como entrenador: armas rutinas con la IA y acompañas a sus clientes, en la app.',
        ),
        Role.nutritionist => (
          'Súmate al equipo de ${inv.orgName}',
          'Como nutricionista: armas dietas con la IA y acompañas a sus clientes, en la app.',
        ),
        Role.owner || Role.admin => (
          'Administra ${inv.orgName}',
          'Su equipo y sus clientes, en la app; los reportes, también en el panel web.',
        ),
      };
      children.addAll([
        _SheetTitle(title, subtitle),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (inv.isLink)
              _Fact(icon: Icons.link_rounded, text: inv.name == null ? 'Enlace personal' : 'Para ${inv.name}')
            else
              _Fact(icon: Icons.alternate_email_rounded, text: inv.email, verified: !mismatch),
            if (inv.expiresAt != null) _Fact(icon: Icons.schedule_rounded, text: _expiry(inv.expiresAt)),
          ],
        ),
        const SizedBox(height: 20),
        if (mismatch) ...[
          _Notice(
            key: const Key('invitation-status'),
            icon: Icons.alternate_email_rounded,
            text: 'Es para ${inv.email} y entraste con $myEmail. Sal de esa cuenta para unirte con este correo.',
          ),
          const SizedBox(height: 14),
          _TonalButton(
            key: const Key('invitation-switch'),
            icon: Icons.logout_rounded,
            label: 'Salir y usar ${inv.email}',
            onTap: () => ref.read(sessionProvider.notifier).signOut(),
          ),
        ] else
          _errorSlot(_error),
      ]);
      if (!mismatch) {
        footer = _Cta(
          button: BrandButton(
            key: const Key('invitation-accept'),
            label: 'Unirme a ${inv.orgName}',
            icon: Icons.group_add_rounded,
            busy: _busy,
            onTap: _join,
          ),
          link: signedIn
              ? null
              : _SheetLink(
                  key: const Key('invitation-login'),
                  lead: '¿Ya tienes cuenta? ',
                  action: 'Entrar',
                  onTap: () {
                    _hint = null;
                    _go(_Step.password);
                  },
                ),
        );
      }
    }
    return (
      Column(
        key: const Key('invitation-card'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
      footer,
    );
  }

  /// Por correo, el de la invitación (fijo). Por enlace, el suyo: la invitación no trae correo.
  Widget _inviteEmailField(Key key) {
    final link = _inv?.isLink ?? false;
    return AuthField(
      fieldKey: key,
      controller: _invEmail,
      label: link ? 'Tu correo' : 'Correo de la invitación',
      icon: Icons.alternate_email_rounded,
      readOnly: !link,
      keyboardType: TextInputType.emailAddress,
      autofillHints: const [AutofillHints.email, AutofillHints.username],
      error: _emailError,
      onChanged: (_) => setState(() => _emailError = null),
    );
  }

  (Widget, Widget?) _joinForm() {
    return (
      Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SheetTitle(
          _inv?.isLink ?? false ? 'Crea tu cuenta' : 'Solo falta tu nombre',
          _inv?.isLink ?? false
              ? 'Tu correo y una contraseña para entrar la próxima vez.'
              : 'Y una contraseña para entrar la próxima vez.',
        ),
        Shake(
          trigger: _shake,
          child: AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _inviteEmailField(const Key('signup-email')),
                const SizedBox(height: 12),
                AuthField(
                  fieldKey: const Key('signup-name'),
                  autofocus: true,
                  controller: _name,
                  label: 'Nombre y apellido',
                  icon: Icons.person_outline_rounded,
                  textCapitalization: TextCapitalization.words,
                  autofillHints: const [AutofillHints.name],
                  error: _nameError,
                  onChanged: (_) => setState(() => _nameError = null),
                ),
                const SizedBox(height: 12),
                AuthField(
                  fieldKey: const Key('signup-password'),
                  controller: _password,
                  label: 'Crea una contraseña',
                  icon: Icons.lock_outline_rounded,
                  password: true,
                  textInputAction: TextInputAction.done,
                  autofillHints: const [AutofillHints.newPassword],
                  error: _passwordError,
                  below: PasswordStrength(password: _password.text),
                  onChanged: (_) => setState(() => _passwordError = null),
                  onSubmitted: (_) => _signUp(),
                ),
              ],
            ),
          ),
        ),
        _errorSlot(_error),
      ],
      ),
      _Cta(
        button: BrandButton(key: const Key('signup-submit'), label: 'Crear cuenta y unirme', busy: _busy, onTap: _signUp),
        link: _SheetLink(
          key: const Key('join-to-login'),
          lead: '¿Ya tienes cuenta? ',
          action: 'Entrar',
          onTap: () {
            _hint = null;
            _go(_Step.password);
          },
        ),
      ),
    );
  }

  (Widget, Widget?) _passwordForm() {
    return (
      Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SheetTitle('Entra para unirte', _hint ?? 'Con tu cuenta de Rutina Club.'),
        Shake(
          trigger: _shake,
          child: AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _inviteEmailField(const Key('login-email')),
                const SizedBox(height: 12),
                AuthField(
                  fieldKey: const Key('login-password'),
                  focusNode: _passwordFocus,
                  autofocus: true,
                  controller: _password,
                  label: 'Contraseña',
                  icon: Icons.lock_outline_rounded,
                  password: true,
                  textInputAction: TextInputAction.done,
                  autofillHints: const [AutofillHints.password],
                  error: _passwordError,
                  onChanged: (_) => setState(() => _passwordError = null),
                  onSubmitted: (_) => _signIn(),
                ),
              ],
            ),
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            key: const Key('go-forgot'),
            onPressed: () => context.push(
              '/entrar',
              extra: EntryArgs(mode: EntryMode.forgot, email: _invEmail.text.trim()),
            ),
            style: TextButton.styleFrom(minimumSize: const Size(48, 44)),
            child: Text(
              'Olvidé mi contraseña',
              style: TextStyle(fontWeight: FontWeight.w800, color: context.brand.primary),
            ),
          ),
        ),
        _errorSlot(_error),
      ],
      ),
      BrandButton(key: const Key('login-submit'), label: 'Entrar y unirme', busy: _busy, onTap: _signIn),
    );
  }

  Widget _joined() {
    final inv = _inv!;
    final b = context.brand;
    return Column(
      key: const Key('invitation-joined'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: _SheetTitle(
            '¡Ya eres parte de ${inv.orgName}!',
            _hadSpaces
                ? 'Entras a ${inv.orgName}. Tus otros espacios siguen arriba, en el selector.'
                : inv.role == Role.client
                ? 'Abriendo tu plan…'
                : 'Abriendo tu inicio…',
          ),
        ),
        Center(child: PulseDots(color: b.fill, size: 9)),
        const SizedBox(height: 12),
      ],
    );
  }
}

/// "Te invita Karla Mendoza", con su foto.
class _Inviter extends ConsumerWidget {
  const _Inviter({required this.name, this.image, this.compact = false});
  final String name;
  final String? image;

  /// Sin píldora, en una línea: para la cabecera compacta.
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Sobre la malla del gym: blanca en un color fuerte (el naranja de fábrica incluido), grafito en uno claro.
    final ink = context.brand.onMesh;
    final text = Text.rich(
      TextSpan(
        children: [
          const TextSpan(text: 'Te invita '),
          TextSpan(
            text: name,
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: compact ? 13 : 14.5,
        fontWeight: FontWeight.w600,
        color: context.brand.meshInk(compact ? 0.88 : 1),
      ),
    );
    if (compact) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _face(context, ref, 20),
          const SizedBox(width: 7),
          Flexible(child: text),
        ],
      );
    }
    return Container(
      key: const Key('invitation-inviter'),
      padding: const EdgeInsets.fromLTRB(5, 5, 16, 5),
      decoration: BoxDecoration(
        color: context.brand.meshChip(0.16),
        borderRadius: BorderRadius.circular(40),
        border: Border.all(color: ink.withValues(alpha: 0.24)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _face(context, ref, 34),
          const SizedBox(width: 10),
          Flexible(child: text),
        ],
      ),
    );
  }

  /// La foto es pública (sin sesión): se pide sin el token, así la misma imagen sirve antes y
  /// después de crear la cuenta (con otro encabezado sería otra imagen, y la ruta ya no responde
  /// una vez aceptada la invitación).
  Widget _face(BuildContext context, WidgetRef ref, double size) {
    final initialsFace = PersonAvatar(name: name, size: size);
    final url = image;
    if (url == null || url.isEmpty) return initialsFace;
    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: Image.network(
          ref.read(servicesProvider).api.resolve(url),
          fit: BoxFit.cover,
          // Un solo tamaño de decodificación para las dos variantes: la misma imagen en caché.
          cacheWidth: (34 * MediaQuery.devicePixelRatioOf(context)).round(),
          frameBuilder: (_, child, frame, sync) => sync || frame != null ? child : initialsFace,
          errorBuilder: (_, _, _) => initialsFace,
        ),
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.icon, required this.text, this.verified = false});
  final IconData icon;
  final String text;
  final bool verified;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: b.soft.withValues(alpha: b.dark ? 0.4 : 0.85),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: b.softForeground),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: b.softForeground),
            ),
          ),
          if (verified) ...[const SizedBox(width: 6), Icon(Icons.verified_rounded, size: 16, color: b.softForeground)],
        ],
      ),
    );
  }
}

class _PasteButton extends StatelessWidget {
  const _PasteButton({this.onTap});
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    return Semantics(
      button: true,
      label: 'Pegar enlace copiado',
      onTap: onTap, // excludeSemantics se lleva el del Pressable
      excludeSemantics: true,
      child: Pressable(
        onTap: onTap,
        child: Container(
          key: const Key('invitation-paste'),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(color: b.soft, borderRadius: BorderRadius.circular(12)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.content_paste_rounded, size: 16, color: b.softForeground),
              const SizedBox(width: 5),
              Text(
                'Pegar',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: b.softForeground),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// El título de una elección en el formulario (con su error debajo, si falta).
/// Un color para elegir: el elegido lleva un anillo y un check.
class _Swatch extends StatelessWidget {
  const _Swatch({super.key, required this.color, required this.name, required this.selected, required this.onTap});
  final String color;
  final String name;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = BrandColors.of(Brand(color: color, appTheme: 'light'));
    return Semantics(
      button: true,
      selected: selected,
      label: name,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: 48,
          height: 48,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: selected ? context.brand.grays.foreground : Colors.transparent, width: 2.5),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(color: colors.fill, shape: BoxShape.circle),
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 180),
              opacity: selected ? 1 : 0,
              child: Icon(Icons.check_rounded, color: colors.fillForeground, size: 22),
            ),
          ),
        ),
      ),
    );
  }
}

class _PickLabel extends StatelessWidget {
  const _PickLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 4, bottom: 10),
    child: Text(text, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: context.brand.grays.foreground)),
  );
}
