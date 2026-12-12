import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../models/org.dart';
import '../state/mode.dart';
import '../state/notifications.dart';
import '../state/services.dart';
import '../state/session.dart';
import 'auth/entry.dart' show markFlight, orgMarkTag;
import 'brand/rc_logo.dart';
import 'common.dart';
import 'fx/brand_fx.dart';
import 'food/nutrition.dart' show EmptyPlate;
import 'fx/glass_sheet.dart';
import 'fx/kit.dart';
import 'fx/motion.dart';
import 'pro/discipline_picker.dart';
import 'team/invitations.dart';

/// Una pestaña de la barra inferior.
typedef NavTab = ({String path, String label, IconData icon, IconData selected});

const tabs = <NavTab>[
  (path: '/hoy', label: 'Hoy', icon: Icons.home_outlined, selected: Icons.home_rounded),
  (path: '/entreno', label: 'Entreno', icon: Icons.fitness_center_outlined, selected: Icons.fitness_center_rounded),
  (path: '/comer', label: 'Comer', icon: Icons.restaurant_outlined, selected: Icons.restaurant_rounded),
  (path: '/progreso', label: 'Progreso', icon: Icons.insights_outlined, selected: Icons.insights_rounded),
  (path: '/mensajes', label: 'Mensajes', icon: Icons.chat_bubble_outline_rounded, selected: Icons.chat_bubble_rounded),
];

/// Las del usuario directo: sin Mensajes (no tiene un profesional), con su progreso y su
/// entrenador IA. "Coach IA" abre el chat a pantalla completa. El catálogo de profesionales se
/// abre desde Hoy y Mi cuenta (lo busca una vez; su progreso lo mira cada semana).
const directTabs = <NavTab>[
  (path: '/hoy', label: 'Hoy', icon: Icons.home_outlined, selected: Icons.home_rounded),
  (path: '/entreno', label: 'Entreno', icon: Icons.fitness_center_outlined, selected: Icons.fitness_center_rounded),
  (path: '/comer', label: 'Comer', icon: Icons.restaurant_outlined, selected: Icons.restaurant_rounded),
  (path: '/progreso', label: 'Progreso', icon: Icons.insights_outlined, selected: Icons.insights_rounded),
  (path: '/entrenador', label: 'Coach IA', icon: Icons.auto_awesome_outlined, selected: Icons.auto_awesome_rounded),
];

class HomeShell extends ConsumerWidget {
  const HomeShell({super.key, required this.location, required this.child});
  final String location;
  final Widget child;

  /// Pestañas ya rediseñadas: el contenido corre por detrás de la barra flotante.
  static const _behindBar = ['/hoy', '/comer', '/progreso', '/pro', '/pro/clientes', '/pro/mensajes', '/pro/biblioteca'];

  /// Pintan su fondo bajo la barra de estado pero terminan sobre la barra inferior (Mensajes:
  /// su compositor va pegado encima).
  static const _underStatusBar = ['/mensajes'];

  /// Los márgenes de cada pestaña van con ella, no con el armazón: al cambiar de pestaña la que
  /// sale queda quieta debajo de la que entra (si los cambiara el armazón, saltaría un cuadro).
  static Widget frame(String path, Widget child) {
    final behind = _behindBar.contains(path);
    return SafeArea(top: !(behind || _underStatusBar.contains(path)), bottom: !behind, child: child);
  }

  /// Pintan su fondo de marca ([BrandBackdrop]); Entreno usa el del armazón.
  static const _ownBackdrop = ['/hoy', '/comer', '/progreso', '/mensajes', '/pro', '/pro/clientes', '/pro/mensajes', '/pro/biblioteca'];

  /// Lo que la pestaña de [path] tiene detrás, opaco: va bajo ella mientras entra, para que la que
  /// sale no se vea a través.
  static Widget underlay(String path) => _ownBackdrop.contains(path)
      ? const BrandBackdrop(child: SizedBox.expand())
      : Builder(builder: (context) => ColoredBox(color: Theme.of(context).scaffoldBackgroundColor));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final items = ref.watch(modeProvider) == AppMode.direct ? directTabs : tabs;
    final index = items.indexWhere((t) => location.startsWith(t.path));
    final noOrg = session.memberships.isEmpty;
    // Las pestañas son de fondo claro (u oscuro con el tema oscuro): la hora y la batería se leen
    // aunque se venga de una pantalla naranja (la entrada) que las dejó blancas.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: context.brand.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
      // Siempre detrás de la barra; las pestañas que terminan sobre ella se apartan en [frame]
      // (con el teclado abierto Scaffold lo desactiva solo).
      extendBody: true,
      body: noOrg ? const NoOrgView() : child,
      bottomNavigationBar: noOrg
          ? null
          : GlassNavBar(
              items: items,
              // Una pantalla que no es pestaña (el catálogo del directo): ninguna marcada.
              index: index,
              // El chat con el entrenador va encima de la pestaña en la que estaba.
              onSelect: (i) => items[i].path == '/entrenador' ? context.push('/entrenador') : context.go(items[i].path),
            ),
      ),
    );
  }
}

/// Barra inferior flotante de vidrio: desenfoca lo que pasa por detrás y su indicador se
/// desliza con resorte entre pestañas.
class GlassNavBar extends StatelessWidget {
  const GlassNavBar({super.key, required this.index, required this.onSelect, this.items = tabs});

  /// La pestaña marcada; -1 si la pantalla no es una de ellas.
  final int index;

  /// Las del cliente por omisión; el profesional tiene las suyas.
  final List<NavTab> items;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    final g = b.grays;
    final bottom = MediaQuery.paddingOf(context).bottom;
    // El contenido que corre por detrás se desvanece hacia el fondo antes de llegar a la barra:
    // nada se ve cortado en seco bajo el vidrio.
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [g.canvas.withValues(alpha: 0), g.canvas.withValues(alpha: 0.9), g.canvas, g.canvas],
          stops: const [0, 0.4, 0.6, 1],
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(14, 28, 14, 10 + bottom),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(30),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: b.dark ? 0.5 : 0.08),
                blurRadius: 24,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(30),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
              child: Container(
                height: 70,
                decoration: BoxDecoration(
                  color: g.card.withValues(alpha: b.dark ? 0.62 : 0.74),
                  borderRadius: BorderRadius.circular(30),
                  border: Border.all(color: (b.dark ? Colors.white : Colors.black).withValues(alpha: 0.07)),
                ),
                child: LayoutBuilder(
                  builder: (context, box) {
                    final w = box.maxWidth / items.length;
                    return Stack(
                      children: [
                        // El indicador: una pastilla del alto del contenido de la pestaña, centrada
                        // en ella (no más alta que el resto ni corrida).
                        AnimatedPositioned(
                          duration: Motion.reduced(context) ? Duration.zero : const Duration(milliseconds: 420),
                          curve: Curves.easeOutCubic,
                          left: (index < 0 ? 0 : index) * w + 4,
                          width: w - 8,
                          top: 8,
                          bottom: 8,
                          // Plana y sin sombra: contenida en la barra, no flota por encima.
                          child: AnimatedOpacity(
                            opacity: index < 0 ? 0 : 1,
                            duration: const Duration(milliseconds: 200),
                            child: DecoratedBox(
                              decoration: BoxDecoration(color: b.fill, borderRadius: BorderRadius.circular(22)),
                            ),
                          ),
                        ),
                        Row(
                          children: [
                            for (var i = 0; i < items.length; i++)
                              Expanded(
                                child: _NavItem(
                                  key: Key('tab-${items[i].path}'),
                                  label: items[i].label,
                                  icon: i == index ? items[i].selected : items[i].icon,
                                  selected: i == index,
                                  onTap: () {
                                    if (i != index) HapticFeedback.selectionClick();
                                    onSelect(i);
                                  },
                                ),
                              ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({super.key, required this.label, required this.icon, required this.selected, required this.onTap});
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    // Sobre el naranja, blanco en negrita; el resto, gris legible.
    final color = selected ? Colors.white : b.grays.mutedForeground;
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 22, color: color),
            const SizedBox(height: 4),
            // Con la letra del sistema grande, la etiqueta se achica dentro de su pestaña en vez
            // de cortarse; a tamaño normal entra entera.
            MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.15,
              // 10 a cada lado: la etiqueta queda dentro de la pastilla (que tiene 4 de margen).
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(fontFamily: 'Manrope', fontSize: 12, fontWeight: selected ? FontWeight.w800 : FontWeight.w600, color: color),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Cabecera de cada pestaña: el selector de organización y el perfil.
class TopBar extends ConsumerWidget {
  const TopBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final active = session.active;
    final me = session.me?.user;
    final g = context.grays;
    // Por su cuenta, sin otro espacio: su espacio personal no es "una organización", es la app.
    final personal = active?.org.kind == 'personal';
    final soloPersonal = personal && session.memberships.length == 1;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          if (soloPersonal)
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  key: const Key('app-logo'),
                  padding: const EdgeInsets.only(left: 6),
                  // Con el sobre de una invitación, a 360 dp con letra grande el logo se achica.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: RcLogo(capHeight: 21, ink: RcInk.of(context)),
                  ),
                ),
              ),
            )
          else
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: Material(
                color: g.card.withValues(alpha: context.brand.dark ? 0.55 : 0.8),
                shape: StadiumBorder(side: BorderSide(color: (context.brand.dark ? Colors.white : Colors.black).withValues(alpha: 0.07))),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const Key('org-chip'),
                  onTap: () => showOrgPicker(context, ref),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(6, 6, 12, 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Aquí aterriza el logo al entrar (desde la carga, Entrar o la invitación).
                        if (active != null)
                          Hero(tag: orgMarkTag, flightShuttleBuilder: markFlight, child: OrgAvatar(org: active.org, size: 36)),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                personal ? 'Por mi cuenta' : active?.org.name ?? 'Sin organización',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                              ),
                              // Con un solo espacio no hay a dónde cambiar: solo el nombre.
                              if (session.memberships.length > 1)
                                Muted('${session.memberships.length} espacios', size: 11, maxLines: 1),
                            ],
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Icon(Icons.expand_more_rounded, size: 18),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          if (session.offline)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Tooltip(
                message: 'Sin conexión',
                child: Icon(Icons.cloud_off_rounded, color: g.mutedForeground),
              ),
            ),
          const InvitationsButton(),
          const BellButton(),
          const SizedBox(width: 8),
          Material(
            color: g.card.withValues(alpha: context.brand.dark ? 0.55 : 0.8),
            shape: CircleBorder(side: BorderSide(color: (context.brand.dark ? Colors.white : Colors.black).withValues(alpha: 0.07))),
            child: InkWell(
              key: const Key('profile-button'),
              customBorder: const CircleBorder(),
              onTap: () => context.push('/perfil'),
              child: Padding(
                padding: const EdgeInsets.all(3),
                child: Semantics(
                  label: 'Mi cuenta',
                  button: true,
                  excludeSemantics: true,
                  child: Hero(
                    tag: 'me-avatar',
                    child: PersonAvatar(name: me?.name ?? '', image: me?.image, size: 42),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class OrgAvatar extends ConsumerWidget {
  const OrgAvatar({super.key, required this.org, this.size = 36});
  final Org org;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = BrandColors.of(org.brand);
    final logo = org.brand.logoUrl;
    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: logo != null
            ? Image.network(ref.read(servicesProvider).api.resolve(logo), fit: BoxFit.cover, errorBuilder: (_, _, _) => _initials(colors))
            : _initials(colors),
      ),
    );
  }

  Widget _initials(BrandColors colors) => ColoredBox(
    color: colors.fill,
    child: Center(
      child: Text(
        org.initials,
        style: TextStyle(color: colors.fillForeground, fontWeight: FontWeight.w800, fontSize: size * 0.36),
      ),
    ),
  );
}

Future<void> showOrgPicker(BuildContext context, WidgetRef ref) async {
  final session = ref.read(sessionProvider);
  final unread = ref.read(unreadProvider);
  final pending = ref.read(pendingInvitationsProvider).value ?? const <PublicInvitation>[];
  final picked = await showGlassSheet<String>(
    context,
    builder: (context) => Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(6, 0, 6, 12),
            child: Text('Tus espacios', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
          ),
          // Las que esperan van primero: al aceptarla, ese espacio aparece en la lista de abajo.
          for (final inv in pending)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: InvitationCard(invitation: inv, onTap: () => Navigator.pop(context, '__inv__${inv.id}')),
            ),
          for (var i = 0; i < session.memberships.length; i++)
            Entrance(
              index: i,
              dy: 18,
              child: _OrgOption(
                membership: session.memberships[i],
                selected: session.memberships[i].org.id == session.activeOrgId,
                unread: unread.of(session.memberships[i].org.id),
              ),
            ),
          Entrance(
            index: session.memberships.length,
            dy: 18,
            child: Pressable(
              scale: 0.97,
              onTap: () => Navigator.pop(context, '__invite__'),
              child: Container(
                height: 56,
                margin: const EdgeInsets.only(top: 4),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Icon(Icons.add_link_rounded, color: context.brand.primary),
                    const SizedBox(width: 14),
                    Flexible(
                      child: Text(
                        'Aceptar otra invitación',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: context.brand.primary),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
  if (picked == null || !context.mounted) return;
  if (picked == '__invite__') {
    context.push('/invitacion');
  } else if (picked.startsWith('__inv__')) {
    context.push('/invitacion/${Uri.encodeComponent(picked.substring(7))}');
  } else if (picked != session.activeOrgId) {
    HapticFeedback.mediumImpact();
    await ref.read(sessionProvider.notifier).selectOrg(picked);
  }
}

/// Una organización en el selector: se ve con su propia marca (degradado y fondo claro u oscuro),
/// para anticipar cómo cambiará la app.
class _OrgOption extends StatelessWidget {
  const _OrgOption({required this.membership, required this.selected, this.unread = 0});
  final Membership membership;
  final bool selected;

  /// Avisos sin leer de esta organización.
  final int unread;

  @override
  Widget build(BuildContext context) {
    final m = membership;
    final own = BrandColors.of(m.org.brand);
    final g = context.grays;
    final kind = m.org.kind == 'trainer' ? 'Entrenador' : 'Gym';
    return Semantics(
      button: true,
      selected: selected,
      child: Pressable(
        scale: 0.97,
        onTap: () => Navigator.pop(context, m.org.id),
        child: Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: selected ? context.brand.soft.withValues(alpha: 0.6) : g.secondary.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: selected ? context.brand.fill.withValues(alpha: 0.5) : Colors.transparent, width: 1.5),
          ),
          child: Row(
            children: [
              // Muestra de la marca: el degradado de la organización con su avatar encima.
              Container(
                width: 58,
                height: 58,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  gradient: own.heroGradient,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: own.lift,
                ),
                child: Center(child: OrgAvatar(org: m.org, size: 44)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(m.org.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        _Tag(text: kind),
                        _Tag(
                          text: own.dark ? 'Fondo oscuro' : 'Fondo claro',
                          icon: own.dark ? Icons.dark_mode_rounded : Icons.light_mode_rounded,
                        ),
                        if (m.inactive) const _Tag(text: 'Inactivo'),
                        if (unread > 0)
                          _Tag(
                            text: unread == 1 ? '1 aviso nuevo' : '$unread avisos nuevos',
                            icon: Icons.notifications_rounded,
                            color: own.fill,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              AnimatedScale(
                scale: selected ? 1 : 0,
                duration: const Duration(milliseconds: 520),
                curve: Motion.bouncyCurve,
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(gradient: own.heroGradient, shape: BoxShape.circle),
                  child: Icon(Icons.check_rounded, size: 20, color: own.fillForeground),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text, this.icon, this.color});
  final String text;
  final IconData? icon;

  /// Resalta la etiqueta con el color de esa organización.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final g = context.grays;
    final fg = color ?? g.mutedForeground;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color == null ? g.card : Color.alphaBlend(color!.withValues(alpha: 0.14), g.card),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 12, color: fg), const SizedBox(width: 4)],
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, fontWeight: color == null ? FontWeight.w700 : FontWeight.w800, color: fg),
            ),
          ),
        ],
      ),
    );
  }
}

/// La cuenta no es cliente de ninguna organización todavía: qué falta y cómo seguir.
class NoOrgView extends ConsumerStatefulWidget {
  const NoOrgView({super.key});

  @override
  ConsumerState<NoOrgView> createState() => _NoOrgViewState();
}

class _NoOrgViewState extends ConsumerState<NoOrgView> {
  bool _busy = false;

  Future<void> _refresh() async {
    setState(() => _busy = true);
    try {
      await ref.read(sessionProvider.notifier).refresh();
      ref.invalidate(pendingInvitationsProvider);
      final pending = await ref.read(pendingInvitationsProvider.future);
      if (mounted && ref.read(sessionProvider).memberships.isEmpty && pending.isEmpty) {
        showToast(context, 'Todavía no estás en ningún gym.');
      }
    } catch (_) {
      if (mounted) showToast(context, 'Sin conexión. Intenta de nuevo.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _begin(Start start) async {
    try {
      await ref.read(sessionProvider.notifier).begin(start);
    } catch (_) {
      if (mounted) showToast(context, 'No se pudo. Revisa tu conexión e intenta de nuevo.', error: true);
    }
  }

  Future<void> _beginHeld(Start start) async {
    setState(() => _busy = true);
    await _begin(start);
    if (mounted) setState(() => _busy = false);
  }

  /// Profesional: solo falta qué arma (rutinas, dietas o las dos); el nombre del espacio sale del suyo.
  Future<void> _beginPro() async {
    var disciplines = const ['training'];
    final go = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, set) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('¿Qué armas para tus clientes?', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                const SizedBox(height: 14),
                DisciplinePicker(selected: disciplines, onChanged: (v) => set(() => disciplines = v)),
                const SizedBox(height: 20),
                BrandButton(
                  key: const Key('noorg-pro-create'),
                  label: 'Crear mi espacio',
                  onTap: () => Navigator.of(context).pop(true),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (go != true || !mounted) return;
    final name = ref.read(meProvider)?.name ?? '';
    await _begin(StartProfessional(spaceName: spaceNameFor(name, disciplines: disciplines), disciplines: disciplines));
  }

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    final g = b.grays;
    final session = ref.watch(sessionProvider);
    final me = ref.watch(meProvider);
    final email = session.me?.user.email ?? '';
    final pending = ref.watch(pendingInvitationsProvider).value ?? const <PublicInvitation>[];
    // Creó la cuenta por un camino (su espacio, su gym, por su cuenta) pero ya lo invitaron: primero
    // las invitaciones, y su camino como alternativa, con lo que ya eligió.
    final held = ref.watch(heldStartProvider);
    final items = <Widget>[
      Center(
        child: EmptyPlate(
          color: b.fill,
          track: b.soft,
          icon: Icons.mark_email_unread_rounded,
        ),
      ),
      const SizedBox(height: 22),
      Text(
        'Hola, ${me?.firstName ?? ''}',
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800, letterSpacing: -1.2, height: 1.12),
      ),
      const SizedBox(height: 8),
      Text(
        held != null && pending.isNotEmpty
            ? 'Ya te invitaron con este correo. Únete, o ${switch (held) {
                StartProfessional() => 'crea tu propio espacio',
                StartGym() => 'crea tu gym',
                StartDirect() => 'entrena por tu cuenta',
              }}.'
            : pending.isEmpty
            ? 'Tu cuenta está lista. Falta que tu gym o tu entrenador te invite para ver tu plan.'
            : 'Tu cuenta está lista y ya te invitaron: únete y entras.',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 15.5, height: 1.4, fontWeight: FontWeight.w500, color: g.mutedForeground),
      ),
      const SizedBox(height: 26),
      // Ya lo invitaron a este correo: la invitación está aquí, sin buscar el enlace.
      if (pending.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
          child: Text(
            pending.length == 1 ? 'Te están esperando' : 'Te invitaron a ${pending.length} espacios',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
        ),
        for (final inv in pending)
          Padding(padding: const EdgeInsets.only(bottom: 10), child: InvitationCard(invitation: inv)),
        const SizedBox(height: 16),
      ],
      if (held != null)
        BrandButton(
          key: const Key('noorg-held'),
          label: switch (held) {
            StartProfessional() => 'Crear mi propio espacio',
            StartGym(:final name) => 'Crear $name',
            StartDirect() => 'Entrenar por mi cuenta',
          },
          secondary: true,
          busy: _busy,
          onTap: () => _beginHeld(held),
        )
      else ...[
        Surface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Step(n: 1, text: 'Pide que te inviten con tu correo', extra: email),
              const SizedBox(height: 14),
              const _Step(n: 2, text: 'Abre el enlace que te llega, o pégalo aquí'),
              const SizedBox(height: 14),
              const _Step(n: 3, text: 'Listo: tu rutina, tu dieta y tu equipo en la app'),
            ],
          ),
        ),
        const SizedBox(height: 22),
        BrandButton(
          key: const Key('noorg-invite'),
          label: 'Tengo una invitación',
          icon: Icons.mark_email_unread_rounded,
          onTap: () => context.push('/invitacion'),
        ),
        const SizedBox(height: 10),
        BrandButton(key: const Key('noorg-refresh'), label: 'Actualizar', secondary: true, busy: _busy, onTap: _refresh),
        const SizedBox(height: 18),
        // Sin invitación también se puede empezar: como profesional o por su cuenta.
        _OtherPath(
          key: const Key('noorg-pro'),
          text: 'Soy entrenador o nutricionista',
          onTap: _beginPro,
        ),
        _OtherPath(
          key: const Key('noorg-direct'),
          text: 'Quiero entrenar por mi cuenta',
          onTap: () => _begin(const StartDirect()),
        ),
      ],
      const SizedBox(height: 10),
      Center(
        child: TextButton(
          onPressed: () => ref.read(sessionProvider.notifier).signOut(),
          child: Text(
            'Salir',
            style: TextStyle(fontWeight: FontWeight.w800, color: g.mutedForeground),
          ),
        ),
      ),
    ];
    return BrandBackdrop(
      child: SafeArea(
        child: ListView(
          key: const Key('noorg-list'),
          padding: const EdgeInsets.fromLTRB(22, 40, 22, 24),
          children: [for (var i = 0; i < items.length; i++) Entrance(index: i < 8 ? i : 8, child: items[i])],
        ),
      ),
    );
  }
}

class _OtherPath extends StatelessWidget {
  const _OtherPath({super.key, required this.text, required this.onTap});
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onTap,
    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: Text(text, style: TextStyle(fontWeight: FontWeight.w800, color: context.brand.primary))),
        Icon(Icons.chevron_right_rounded, size: 20, color: context.brand.primary),
      ],
    ),
  );
}

class _Step extends StatelessWidget {
  const _Step({required this.n, required this.text, this.extra});
  final int n;
  final String text;
  final String? extra;

  @override
  Widget build(BuildContext context) {
    final b = context.brand;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(gradient: b.heroGradient, shape: BoxShape.circle),
          child: Text(
            '$n',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: b.fillForeground),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(text, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, height: 1.3)),
              ),
              if (extra != null && extra!.isNotEmpty) ...[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(color: b.soft, borderRadius: BorderRadius.circular(10)),
                  child: Text(
                    extra!,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: b.softForeground),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// La campana de Avisos con cuántos hay sin leer. El número salta con resorte al llegar uno.
class BellButton extends ConsumerWidget {
  const BellButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final b = context.brand;
    final g = b.grays;
    final unread = ref.watch(unreadProvider).total;
    final label = unread == 0 ? 'Avisos' : (unread == 1 ? 'Avisos, 1 sin leer' : 'Avisos, $unread sin leer');
    void open() => context.push('/avisos');
    return Semantics(
      button: true,
      label: label,
      onTap: open, // excludeSemantics se lleva el del InkWell
      excludeSemantics: true,
      child: Material(
        color: g.card.withValues(alpha: b.dark ? 0.55 : 0.8),
        shape: CircleBorder(side: BorderSide(color: (b.dark ? Colors.white : Colors.black).withValues(alpha: 0.07))),
        child: InkWell(
          key: const Key('bell-button'),
          customBorder: const CircleBorder(),
          onTap: open,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Center(
                  child: Icon(unread > 0 ? Icons.notifications_rounded : Icons.notifications_none_rounded, size: 23, color: g.foreground)
                      .animate(key: ValueKey(unread), target: unread > 0 ? 1 : 0)
                      .shake(hz: 4, rotation: 0.12, duration: 600.ms),
                ),
                Positioned(
                  right: -2,
                  top: -2,
                  child: AnimatedScale(
                    scale: unread > 0 ? 1 : 0,
                    duration: const Duration(milliseconds: 420),
                    curve: Motion.bouncyCurve,
                    child: Container(
                      key: const Key('bell-badge'),
                      constraints: const BoxConstraints(minWidth: 20),
                      height: 20,
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        gradient: b.heroGradient,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: g.canvas, width: 2),
                      ),
                      child: Text(
                        unread > 99 ? '99+' : '$unread',
                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, color: b.fillForeground, height: 1),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
