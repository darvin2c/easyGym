import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'core/theme/app_theme.dart';
import 'models/notification.dart';
import 'models/org.dart';
import 'state/mode.dart';
import 'state/notifications.dart';
import 'state/session.dart';
import 'ui/ficha/ficha_screen.dart';
import 'ui/boot_screen.dart';
import 'ui/direct/subscription_screen.dart';
import 'ui/direct/direct_home.dart';
import 'ui/auth/auth_screens.dart';
import 'ui/food/food_tab.dart';
import 'ui/food/photo_screen.dart';
import 'ui/fx/motion.dart';
import 'ui/messages/messages_tab.dart';
import 'ui/notifications/notification_banner.dart';
import 'ui/notifications/notifications_screen.dart';
import 'ui/profile/account_screens.dart';
import 'ui/pro/assign_screen.dart';
import 'ui/pro/client_screen.dart';
import 'ui/pro/my_plan_screen.dart';
import 'ui/pro/public_profile_screen.dart';
import 'ui/pro/requests_screen.dart';
import 'ui/catalog/catalog_screen.dart';
import 'ui/catalog/profile_screen.dart';
import 'ui/catalog/request_screen.dart';
import 'ui/catalog/review_screen.dart';
import 'ui/direct/coach_screen.dart';
import 'ui/pro/home.dart';
import 'ui/pro/lists.dart';
import 'ui/pro/library_screen.dart';
import 'ui/pro/open_threads.dart' show OpenThreadsScreen;
import 'ui/pro/pro_shell.dart';
import 'pro/models.dart';
import 'models/diet.dart' show Food;
import 'ui/pro/proposal_screen.dart';
import 'ui/pro/thread_screen.dart';
import 'ui/profile/profile_screen.dart';
import 'ui/progress/progress_tab.dart';
import 'ui/shell.dart';
import 'ui/today/today_screen.dart';
import 'ui/workout/session_screen.dart';
import 'ui/workout/workout_tab.dart';

/// Avisa al router cuando cambia la sesión (entrar, salir) o la app que toca (otro espacio).
class _SessionListenable extends ChangeNotifier {
  _SessionListenable(Ref ref) {
    ref.listen(sessionProvider.select((s) => s.status), (_, _) {
      // Otra cuenta (o ninguna): sus cifras se muestran por primera vez.
      Shown.forget();
      notifyListeners();
    });
    ref.listen(modeProvider, (_, _) => notifyListeners());
    ref.listen(sessionProvider.select((s) => s.askProfile), (_, _) => notifyListeners());
  }
}

/// Pantallas de entrada: la nueva entra deslizándose y aparece SOBRE la anterior, que sigue a la
/// vista y se corre un poco; nunca hay un cuadro vacío entre las dos.
CustomTransitionPage<void> _authPage(GoRouterState s, Widget child) => CustomTransitionPage<void>(
  key: s.pageKey,
  child: child,
  transitionDuration: const Duration(milliseconds: 420),
  reverseTransitionDuration: const Duration(milliseconds: 340),
  transitionsBuilder: (context, animation, secondary, child) {
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduced) return FadeTransition(opacity: animation, child: child);
    final inCurve = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    final outCurve = CurvedAnimation(parent: secondary, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    return SlideTransition(
      position: Tween(begin: Offset.zero, end: const Offset(-0.08, 0)).animate(outCurve),
      child: SlideTransition(
        position: Tween(begin: const Offset(0.14, 0), end: Offset.zero).animate(inCurve),
        child: FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: const Interval(0, 0.45, curve: Curves.easeOut)),
          child: child,
        ),
      ),
    );
  },
);

/// Pestañas: la nueva pone su fondo opaco desde el primer cuadro (tapa entera a la anterior: nunca
/// hay dos textos encimados) y solo su contenido aparece, ya armado y desde un 35 % (nunca un
/// cuadro vacío). Vale igual desde la barra que desde un aviso. Lo que nace mientras entra no hace
/// su cascada; la cascada queda para la primera vez que se abre la app.
CustomTransitionPage<void> _tabPage(GoRouterState s, Widget child) => CustomTransitionPage<void>(
  key: s.pageKey,
  child: HomeShell.frame(s.matchedLocation, child),
  transitionDuration: const Duration(milliseconds: 300),
  reverseTransitionDuration: const Duration(milliseconds: 300),
  transitionsBuilder: (context, animation, secondary, page) {
    // Lo que nace mientras entra no hace su cascada (ver [RouteEntering]). Cuenta también el armado
    // fuera de escena que hace el Navigator para los Hero: ahí la animación figura completa.
    final entering = !animation.isCompleted || (ModalRoute.of(context)?.offstage ?? false);
    final content = RouteEntering(entering: entering, child: page);
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final fade = Tween<double>(begin: 0.35, end: 1).animate(
      CurvedAnimation(parent: animation, curve: const Interval(0, 0.7, curve: Curves.easeOut)),
    );
    return Stack(
      children: [
        // El mismo fondo que pinta la pestaña (las que no tienen el suyo muestran el del armazón).
        Positioned.fill(child: HomeShell.underlay(s.matchedLocation)),
        if (reduced)
          content
        else
          FadeTransition(
            opacity: fade,
            child: SlideTransition(
              position: Tween(begin: const Offset(0, 0.02), end: Offset.zero).animate(
                CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
              ),
              child: content,
            ),
          ),
      ],
    );
  },
);

/// Las pestañas que el directo ve recién con su espacio creado.
const _directTabs = ['/hoy', '/entreno', '/comer', '/progreso', '/profesionales'];

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _SessionListenable(ref);
  final router = GoRouter(
    initialLocation: '/hoy',
    refreshListenable: refresh,
    redirect: (context, state) {
      final uri = state.uri;
      // rutinaclub://invitacion/<id>: el "host" es la primera parte de la ruta.
      if (uri.scheme == 'rutinaclub') return '/${uri.host}${uri.path}';
      final status = ref.read(sessionProvider).status;
      final path = state.matchedLocation;
      bool isPublic(String p) =>
          p == '/entrar' || p == '/invitacion' || p.startsWith('/invitacion/') || p.startsWith('/i/');
      if (status == SessionStatus.loading) {
        if (path == '/cargando') return null;
        // Un enlace abierto con la app cerrada (p. ej. una invitación) espera a que cargue la sesión.
        final wanted = '${uri.path}${uri.hasQuery ? '?${uri.query}' : ''}';
        return wanted == '/hoy' || wanted.isEmpty ? '/cargando' : '/cargando?desde=${Uri.encodeComponent(wanted)}';
      }
      final from = path == '/cargando' ? uri.queryParameters['desde'] : null;
      if (status == SessionStatus.signedOut) {
        if (from != null && isPublic(Uri.parse(from).path)) return from;
        return isPublic(path) ? null : '/entrar';
      }
      final mode = ref.read(modeProvider);
      if (from != null && Uri.parse(from).path != '/entrar' && mode.owns(Uri.parse(from).path)) return from;
      if (path == '/cargando' || path == '/entrar') return mode.home;
      // Al unirse por un enlace (o si dejó la ficha a medias), la ficha va antes que Hoy.
      if (path == '/hoy' && mode == AppMode.client && ref.read(sessionProvider).askProfile) return '/ficha';
      // El directo: con su espacio ya creado, su app es la de las pestañas; sin él (ficha a medias),
      // solo su inicio, que es la ficha.
      // Con el visto bueno médico pendiente, también su inicio (ahí lo da).
      if (mode == AppMode.direct) {
        final s = ref.read(sessionProvider);
        final ready = s.active?.org.kind == 'personal' && !(s.me?.clearance?.needsClearance ?? false);
        if (ready && path == '/directo') return '/hoy';
        if (!ready && _directTabs.any((t) => path == t || path.startsWith('$t/'))) return '/directo';
      }
      // Cada modo tiene su app: si la ruta es de otra (p. ej. cambió de espacio), va a su inicio.
      if (!mode.owns(path)) return mode.home;
      return null;
    },
    routes: [
      GoRoute(path: '/cargando', builder: (_, _) => const BootScreen()),
      GoRoute(
        path: '/entrar',
        pageBuilder: (_, s) {
          final args = s.extra is EntryArgs ? s.extra as EntryArgs : null;
          final email = args?.email ?? (s.extra is String ? s.extra as String : null);
          final mode = args?.mode ?? (s.extra is String ? EntryMode.login : EntryMode.welcome);
          return _authPage(s, EntryScreen(mode: mode, email: email));
        },
      ),
      GoRoute(
        path: '/invitacion',
        pageBuilder: (_, s) => _authPage(s, InvitationScreen(code: s.uri.queryParameters['codigo'])),
        routes: [
          GoRoute(
            path: ':id',
            pageBuilder: (_, s) =>
                _authPage(s, InvitationScreen(key: ValueKey(s.pathParameters['id']), id: s.pathParameters['id'])),
          ),
        ],
      ),
      // Por enlace de WhatsApp: /i/<código> (o rutinaclub://i/<código>).
      GoRoute(
        path: '/i/:code',
        pageBuilder: (_, s) => _authPage(
          s,
          InvitationScreen(key: ValueKey(s.pathParameters['code']), id: 'i/${s.pathParameters['code']}'),
        ),
      ),
      // La ficha guiada del cliente invitado (por su cuenta, la ficha está en /directo).
      GoRoute(path: '/ficha', pageBuilder: (_, s) => _authPage(s, const FichaScreen())),
      GoRoute(path: '/avisos', pageBuilder: (_, s) => _authPage(s, const NotificationsScreen())),
      GoRoute(path: '/avisos/ajustes', pageBuilder: (_, s) => _authPage(s, const NotificationPrefsScreen())),
      GoRoute(path: '/perfil', builder: (_, _) => const ProfileScreen()),
      GoRoute(path: '/perfil/contrasena', pageBuilder: (_, s) => _authPage(s, const PasswordScreen())),
      GoRoute(path: '/perfil/sesiones', pageBuilder: (_, s) => _authPage(s, const SessionsScreen())),
      GoRoute(path: '/perfil/eliminar', pageBuilder: (_, s) => _authPage(s, const DeleteAccountScreen())),
      GoRoute(
        path: '/entreno/sesion/:dayId',
        // Fundido: la malla de la tarjeta de Hoy vuela (Hero) hasta la cabecera de la sesión.
        pageBuilder: (_, s) => CustomTransitionPage(
          key: s.pageKey,
          transitionDuration: const Duration(milliseconds: 650),
          reverseTransitionDuration: const Duration(milliseconds: 450),
          // Limpio: primero un fondo liso tapa Hoy (sin fantasmas de las dos pantallas), la malla
          // vuela por encima y recién cuando aterriza entra el contenido de la sesión.
          transitionsBuilder: (context, a, _, child) => Stack(
            children: [
              Positioned.fill(
                child: FadeTransition(
                  opacity: CurvedAnimation(
                    parent: a,
                    curve: const Interval(0, 0.3, curve: Curves.easeOut),
                  ),
                  child: ColoredBox(color: BrandColors.read(context).grays.canvas),
                ),
              ),
              FadeTransition(
                opacity: CurvedAnimation(
                  parent: a,
                  curve: const Interval(0.6, 1, curve: Curves.easeOut),
                ),
                child: SlideTransition(
                  position: Tween(begin: const Offset(0, 0.03), end: Offset.zero).animate(
                    CurvedAnimation(
                      parent: a,
                      curve: const Interval(0.6, 1, curve: Curves.easeOutCubic),
                    ),
                  ),
                  child: child,
                ),
              ),
            ],
          ),
          child: SessionScreen(dayId: s.pathParameters['dayId']!),
        ),
      ),
      // El profesional (docs/PRODUCTO.md): el hilo con la IA, asignar y el chat con un cliente.
      GoRoute(
        path: '/pro/hilo',
        builder: (_, s) => ThreadScreen(
          request: s.extra is String ? s.extra! as String : '',
          threadId: s.uri.queryParameters['id'],
          templateId: s.uri.queryParameters['plantilla'],
          newTemplate: s.uri.queryParameters['nueva'] == 'plantilla',
        ),
      ),
      GoRoute(
        path: '/pro/asignar',
        redirect: (_, s) => s.extra is AssignArgs ? null : '/pro',
        builder: (_, s) => AssignScreen(args: s.extra! as AssignArgs),
      ),
      GoRoute(
        path: '/pro/propuesta/:id',
        builder: (_, s) => ProposalScreen(
          id: s.pathParameters['id']!,
          initial: s.extra is Proposal ? s.extra! as Proposal : null,
          position: s.uri.queryParameters['pos'],
        ),
      ),
      GoRoute(path: '/pro/mensajes/:id', builder: (_, s) => ProChatScreen(clientId: s.pathParameters['id']!)),
      GoRoute(path: '/pro/solicitudes', builder: (_, _) => const ProRequestsScreen()),
      GoRoute(path: '/pro/hilos', builder: (_, _) => const OpenThreadsScreen()),
      GoRoute(path: '/pro/solicitud/:id', builder: (_, s) => ProRequestScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/pro/perfil-publico', builder: (_, _) => const PublicProfileScreen()),
      GoRoute(path: '/pro/plan', builder: (_, _) => const MyPlanScreen()),
      GoRoute(
        path: '/pro/biblioteca/alimento',
        redirect: (_, s) => s.extra is Food ? null : '/pro/biblioteca',
        builder: (_, s) => FoodScreen(food: s.extra! as Food),
      ),
      GoRoute(path: '/pro/biblioteca/plantilla/:id', builder: (_, s) => TemplateScreen(id: s.pathParameters['id']!)),
      GoRoute(
        path: '/pro/cliente/:id',
        builder: (_, s) => ClientProgressScreen(
          clientId: s.pathParameters['id']!,
          name: s.uri.queryParameters['nombre'] ?? '',
        ),
      ),
      ShellRoute(
        builder: (context, state, child) => ProShell(location: state.matchedLocation, child: child),
        routes: [
          GoRoute(path: '/pro', pageBuilder: (_, s) => _tabPage(s, const ProHomeScreen())),
          GoRoute(path: '/pro/clientes', pageBuilder: (_, s) => _tabPage(s, const ProClientsScreen())),
          GoRoute(path: '/pro/mensajes', pageBuilder: (_, s) => _tabPage(s, const ProMessagesScreen())),
          GoRoute(
            path: '/pro/biblioteca',
            pageBuilder: (_, s) => _tabPage(
              s,
              ProLibraryScreen(section: s.uri.queryParameters['seccion'] == 'plantillas' ? LibrarySection.templates : null, ask: s.uri.queryParameters['v']),
            ),
          ),
        ],
      ),
      GoRoute(path: '/directo', builder: (_, _) => const DirectHomeScreen()),
      GoRoute(path: '/suscripcion', builder: (_, _) => const SubscriptionScreen()),
      GoRoute(
        path: '/entrenador',
        builder: (_, s) => CoachScreen(initial: s.uri.queryParameters['pregunta']),
      ),
      // El catálogo (§9): el perfil de un profesional, la solicitud y puntuar.
      GoRoute(path: '/profesional/:id', builder: (_, s) => ProProfileScreen(userId: s.pathParameters['id']!)),
      GoRoute(path: '/solicitud/:id', builder: (_, s) => HireRequestScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/puntuar/:id', builder: (_, s) => ReviewScreen(userId: s.pathParameters['id']!)),
      GoRoute(path: '/comer/foto', builder: (_, _) => const PhotoScreen()),
      GoRoute(path: '/progreso/checkin', builder: (_, _) => const CheckinScreen()),
      ShellRoute(
        // Al llegar desde la entrada (o la carga) Hoy aparece mientras el logo vuela a su cabecera.
        pageBuilder: (context, state, child) => CustomTransitionPage<void>(
          key: const ValueKey('home-shell'),
          transitionDuration: const Duration(milliseconds: 700),
          reverseTransitionDuration: const Duration(milliseconds: 300),
          transitionsBuilder: (context, a, _, child) => FadeTransition(
            opacity: CurvedAnimation(parent: a, curve: const Interval(0.15, 0.85, curve: Curves.easeOut)),
            child: child,
          ),
          child: HomeShell(location: state.matchedLocation, child: child),
        ),
        routes: [
          GoRoute(
            path: '/hoy',
            pageBuilder: (_, s) => _tabPage(s, const TodayScreen()),
          ),
          GoRoute(
            path: '/entreno',
            pageBuilder: (_, s) => _tabPage(s, const WorkoutTab()),
          ),
          GoRoute(
            path: '/comer',
            pageBuilder: (_, s) => _tabPage(s, const FoodTab()),
          ),
          GoRoute(
            path: '/progreso',
            pageBuilder: (_, s) => _tabPage(s, const ProgressTab()),
          ),
          GoRoute(
            path: '/mensajes',
            pageBuilder: (_, s) => _tabPage(s, const MessagesTab()),
          ),
          GoRoute(
            path: '/profesionales',
            pageBuilder: (_, s) => _tabPage(
              s,
              CatalogScreen(joint: s.uri.queryParameters['joint'], goal: s.uri.queryParameters['goal']),
            ),
          ),
        ],
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});

/// La marca de la organización activa. Mientras se ve una invitación, la de quien invita; sin
/// gym (carga, entrada, cuenta sin organización) o en su espacio personal (entrena por su cuenta:
/// es Rutina Club, no una marca propia), la de Rutina Club.
final brandProvider = Provider<Brand>((ref) {
  final invitation = ref.watch(invitationBrandProvider);
  if (invitation != null) return invitation;
  final org = ref.watch(activeMembershipProvider)?.org;
  if (org == null || org.kind == 'personal') return Brand.rutinaClub;
  return org.brand;
});

class EasyGymApp extends ConsumerWidget {
  const EasyGymApp({super.key});

  /// Abre el aviso tocado en el sistema en cuanto hay sesión (si abrió la app desde cero, espera
  /// a que cargue).
  void _openPending(WidgetRef ref) {
    if (ref.read(sessionProvider).status != SessionStatus.ready) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final r = ref.read(pendingOpenProvider.notifier).take();
      if (r != null) openRequest(ref, ref.read(routerProvider), r);
    });
  }

  /// Un aviso nuevo con la app abierta: tarjeta arriba, salvo que ya se esté viendo lo que avisa.
  void _onLive(WidgetRef ref, AppNotification n) {
    if (n.orgId == null || n.orgId == ref.read(activeOrgIdProvider)) refreshFor(ref, n.kind);
    if (!n.unread) return; // la API ya lo dio por visto (p. ej. con el hilo abierto)
    final router = ref.read(routerProvider);
    final path = router.routerDelegate.currentConfiguration.uri.path;
    if (path == '/avisos') return;
    final here = n.orgId == null || n.orgId == ref.read(activeOrgIdProvider);
    final pro = ref.read(modeProvider) == AppMode.professional;
    if (here && routeForNotification(n.kind, data: n.data, pro: pro) == path) return;
    final overlay = router.routerDelegate.navigatorKey.currentState?.overlay;
    if (overlay == null) return;
    showNotificationBanner(
      overlay,
      BrandColors.of(ref.read(brandProvider)),
      n,
      onOpen: () => openRequest(ref, router, OpenRequest(kind: n.kind, orgId: n.orgId, notificationId: n.id, data: n.data)),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final brand = ref.watch(brandProvider);
    // Avisos: push del sistema (permiso y token), los tocados y los que llegan en vivo.
    ref.listen(pushProvider, (_, _) {});
    ref.listen(pendingOpenProvider, (_, next) {
      if (next != null) _openPending(ref);
    });
    ref.listen(sessionProvider.select((s) => s.status), (_, _) => _openPending(ref));
    ref.listen(liveNotificationsProvider, (_, next) {
      final n = next.value;
      if (n != null) _onLive(ref, n);
    });
    return MaterialApp.router(
      title: 'Rutina Club',
      debugShowCheckedModeBanner: false,
      // Rutina Club sigue el modo del teléfono; cada gym elige el suyo.
      theme: buildTheme(brand.platform ? Brand.rutinaClub : brand),
      darkTheme: brand.platform ? buildTheme(Brand.rutinaClubDark) : null,
      themeMode: brand.platform ? ThemeMode.system : ThemeMode.light,
      builder: (context, child) {
        final dark = brand.platform ? MediaQuery.platformBrightnessOf(context) == Brightness.dark : brand.dark;
        // Barra de estado transparente: el halo y la malla de la marca suben hasta arriba.
        SystemChrome.setSystemUIOverlayStyle(
          SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
            statusBarBrightness: dark ? Brightness.dark : Brightness.light,
          ),
        );
        return child!;
      },
      // El cambio de organización recorre la paleta completa (claro ↔ oscuro incluido).
      themeAnimationDuration: const Duration(milliseconds: 650),
      themeAnimationCurve: Curves.easeInOutCubic,
      locale: const Locale('es', 'PE'),
      supportedLocales: const [Locale('es', 'PE'), Locale('es')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      routerConfig: ref.watch(routerProvider),
    );
  }
}
