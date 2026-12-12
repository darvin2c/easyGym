import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api/api_client.dart';
import '../models/org.dart';
import '../models/profile.dart';
import 'mode.dart';
import 'services.dart';

enum SessionStatus { loading, signedOut, ready }

class SessionState {
  const SessionState({
    required this.status,
    this.me,
    this.activeOrgId,
    this.offline = false,
    this.direct = false,
    this.askProfile = false,
  });

  final SessionStatus status;
  final Me? me;
  final String? activeOrgId;

  /// Se abrió con lo guardado en el teléfono porque no hubo red.
  final bool offline;

  /// Empezó a entrenar por su cuenta (sin gym ni profesional).
  final bool direct;

  /// Como cliente, le faltan preguntas de su ficha y aún no las dejó para después: la app abre la
  /// ficha guiada antes que Hoy (al unirse por un enlace, o si salió a la mitad).
  final bool askProfile;

  /// Todos sus espacios: donde trabaja (profesional) y donde entrena (cliente).
  List<Membership> get memberships => me?.memberships ?? const [];

  AppMode get mode => modeOf(active, direct: direct);

  Membership? get active {
    for (final m in memberships) {
      if (m.org.id == activeOrgId) return m;
    }
    return memberships.firstOrNull;
  }

  SessionState copyWith({
    SessionStatus? status,
    Me? me,
    String? activeOrgId,
    bool? offline,
    bool? direct,
    bool? askProfile,
  }) => SessionState(
    status: status ?? this.status,
    me: me ?? this.me,
    activeOrgId: activeOrgId ?? this.activeOrgId,
    offline: offline ?? this.offline,
    direct: direct ?? this.direct,
    askProfile: askProfile ?? this.askProfile,
  );
}

const _tokenKey = 'auth.token';
const _meKey = 'cache.me';
const _orgKey = 'session.org';

/// Eligió entrenar por su cuenta. Lo guarda el teléfono hasta que la API lo sepa (ver docs/PRODUCTO.md).
const directKey = 'mode.direct';

/// El token de push registrado en la API con esta sesión (se borra al salir).
const pushTokenKey = 'push.token';

class SessionNotifier extends Notifier<SessionState> {
  Services get _s => ref.read(servicesProvider);

  Timer? _reconnect;

  /// Dejó la ficha para después en esta sesión de la app: no se le vuelve a abrir sola.
  bool _profileLater = false;

  @override
  SessionState build() {
    _s.api.onUnauthorized = () {
      if (state.status == SessionStatus.ready) signOut();
    };
    ref.onDispose(() => _reconnect?.cancel());
    Future.microtask(bootstrap);
    return const SessionState(status: SessionStatus.loading);
  }

  Future<void> bootstrap() async {
    final token = await _s.secure.read(_tokenKey);
    if (token == null || token.isEmpty) {
      state = const SessionState(status: SessionStatus.signedOut);
      return;
    }
    _s.api.token = token;
    await _loadMe();
  }

  Future<void> _loadMe() async {
    final savedOrg = await _s.local.read(_orgKey);
    Me? me;
    var offline = false;
    try {
      me = await _s.account.me();
      await _s.local.writeJson(_meKey, me.toJson());
    } on ApiException catch (e) {
      if (e.code == 'unauthenticated' || e.status == 401) {
        await signOut();
        return;
      }
      final cached = await _s.local.readJson(_meKey);
      if (cached == null) rethrow;
      me = Me.fromJson(cached);
      offline = true;
    }
    final orgs = me.memberships;
    final orgId = orgs.any((m) => m.org.id == savedOrg) ? savedOrg : orgs.firstOrNull?.org.id;
    _s.api.orgId = orgId;
    final direct = await _s.local.read(directKey) == '1';
    state = SessionState(
      status: SessionStatus.ready,
      me: me,
      activeOrgId: orgId,
      offline: offline,
      direct: direct,
      askProfile: me.pendingProfileQuestions && !_profileLater,
    );
    _reconnect?.cancel();
    // Sin red: se reintenta solo; al volver, los datos que miran `offline` se recargan.
    if (offline) _reconnect = Timer(const Duration(seconds: 15), _retryOnline);
  }

  Future<void> _retryOnline() async {
    if (state.status != SessionStatus.ready || !state.offline) return;
    try {
      await _loadMe();
    } catch (_) {
      _reconnect = Timer(const Duration(seconds: 15), _retryOnline);
    }
  }

  /// Con [invite] acepta la invitación antes de abrir la sesión: la app entra directo a esa
  /// organización (sin pasar por "sin gym") y, si la invitación no sirve con esta cuenta, el error
  /// sale en la misma pantalla y no queda la sesión a medias.
  Future<void> signIn(String email, String password, {InviteRef? invite}) async {
    final token = await _s.auth.signIn(email: email, password: password);
    if (invite != null) {
      _s.api.token = token;
      try {
        await _accept(invite);
      } catch (_) {
        _s.api.token = null;
        rethrow;
      }
    }
    await _saveToken(token);
    await _loadMe();
  }

  /// Crea la cuenta. Con [invite] entra a ese espacio; con [start], empieza por ese camino.
  /// La cuenta ya quedó creada, así que si aceptar o el camino fallan igual se entra: "sin espacio"
  /// lo ofrece de nuevo.
  Future<void> signUp(String name, String email, String password, {InviteRef? invite, Start? start}) async {
    final token = await _s.auth.signUp(name: name, email: email, password: password);
    await _saveToken(token);
    if (invite != null) {
      try {
        await _accept(invite);
      } catch (_) {}
    }
    if (start != null) {
      // Ya lo invitaron con este correo (un gym, su entrenador): primero eso. Lo que eligió queda
      // en espera y "sin espacio" lo ofrece como «Crear mi propio espacio».
      if (invite == null && await _invited()) {
        ref.read(heldStartProvider.notifier).hold(start);
      } else {
        try {
          await _begin(start);
        } catch (_) {}
      }
    }
    await _loadMe();
  }

  Future<bool> _invited() async {
    try {
      return (await _s.account.myInvitations()).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Empieza por [start] ya con sesión (desde "sin espacio").
  Future<void> begin(Start start) async {
    await _begin(start);
    ref.read(heldStartProvider.notifier).hold(null);
    await _loadMe();
  }

  Future<void> _begin(Start start) async {
    switch (start) {
      case StartDirect():
        await _s.local.write(directKey, '1');
      case StartProfessional(:final spaceName, :final disciplines, :final brandColor):
        final org = await _s.account.onboardProfessional(
          spaceName: spaceName,
          disciplines: disciplines,
          brandColor: brandColor,
        );
        await _s.local.write(_orgKey, org.id);
      case StartGym(:final name, :final district):
        final org = await _s.account.onboardGym(name: name, district: district);
        await _s.local.write(_orgKey, org.id);
    }
  }

  Future<void> _accept(InviteRef invite) async {
    final joined = await _s.account.acceptInvitation(invite);
    await _s.local.write(_orgKey, joined.org.id);
  }

  /// Terminó la ficha guiada por su cuenta: la API crea su espacio personal con el filtro de salud.
  /// Si ya lo tenía (un reintento), sigue igual.
  Future<Clearance?> finishDirect(Map<String, bool> parq) async {
    Clearance? clearance;
    try {
      clearance = await _s.account.onboardDirect(parq);
    } on ApiException catch (e) {
      if (e.status != 409) rethrow;
    }
    return clearance;
  }

  /// Entra a su espacio personal ya creado (al salir de la ficha). Hasta entonces la ficha sigue a
  /// la vista, con el resultado del filtro de salud.
  Future<void> enterDirect() async {
    await _s.local.write(directKey, null);
    await _loadMe();
    final personal = state.memberships.where((m) => m.org.kind == 'personal').firstOrNull;
    if (personal != null) await selectOrg(personal.org.id);
  }

  /// Respondió su ficha o la dejó para después: Hoy ya no la abre sola.
  void profileAsked() {
    _profileLater = true;
    state = state.copyWith(askProfile: false);
  }

  /// Confirma el visto bueno del médico (tras responder «Sí» en el filtro de salud).
  Future<void> attestClearance() async {
    await _s.account.attestClearance();
    await _loadMe();
  }

  Future<void> _saveToken(String token) async {
    _s.api.token = token;
    await _s.secure.write(_tokenKey, token);
  }

  /// Acepta una invitación (ya con sesión) y deja activa esa organización.
  Future<void> acceptInvitation(InviteRef invite) async {
    await _accept(invite);
    await _loadMe();
  }

  Future<void> selectOrg(String orgId) async {
    _s.api.orgId = orgId;
    await _s.local.write(_orgKey, orgId);
    state = state.copyWith(activeOrgId: orgId);
  }

  Future<void> refresh() => _loadMe();


  Future<void> updateProfile({String? name, String? phone}) async =>
      _setUser(await _s.account.updateMe(name: name, phone: phone));

  Future<void> setPhoto(UploadImage image) async => _setUser(await _s.account.uploadPhoto(image));

  Future<void> removePhoto() async => _setUser(await _s.account.removePhoto());

  /// La API devuelve la persona sin `emailVerified`: se conserva lo que ya se sabía.
  Future<void> _setUser(Person p) async {
    final before = state.me?.user;
    final user = Person(
      id: p.id,
      name: p.name,
      email: p.email,
      phone: p.phone,
      image: p.image,
      emailVerified: p.emailVerified ?? before?.emailVerified,
    );
    final me = state.me?.copyWith(user: user) ?? Me(user: user, memberships: const []);
    await _s.local.writeJson(_meKey, me.toJson());
    state = state.copyWith(me: me);
  }

  /// Con [signOutOthers] la API cierra las demás sesiones y entrega un token nuevo para esta.
  Future<void> changePassword(String current, String next, {required bool signOutOthers}) async {
    final token = await _s.auth.changePassword(current: current, next: next, signOutOthers: signOutOthers);
    if (token != null) await _saveToken(token);
  }

  /// Elimina la cuenta en la API y olvida la sesión en el teléfono (ya no hay a quién avisar).
  Future<void> deleteAccount(String password) async {
    await _s.auth.deleteAccount(password);
    await _forget();
  }

  Future<void> signOut() async {
    // Primero el teléfono deja de recibir avisos de esta cuenta (hace falta la sesión).
    final push = await _s.local.read(pushTokenKey);
    if (push != null) {
      try {
        await _s.notifications.removeDevice(push);
      } on ApiException {
        // Sin red: la API lo reasigna a quien entre después en este teléfono.
      }
    }
    await _s.auth.signOut();
    await _forget();
  }

  Future<void> _forget() async {
    _s.api.token = null;
    _s.api.orgId = null;
    await _s.secure.write(_tokenKey, null);
    await _s.local.write(_meKey, null);
    await _s.local.write(pushTokenKey, null);
    await _s.local.write(directKey, null);
    _profileLater = false;
    ref.read(heldStartProvider.notifier).hold(null);
    state = const SessionState(status: SessionStatus.signedOut);
  }
}

final sessionProvider = NotifierProvider<SessionNotifier, SessionState>(SessionNotifier.new);

/// El camino que eligió al crear la cuenta (su espacio, su gym, entrenar solo) y que quedó en espera
/// porque ya tenía invitaciones: "sin espacio" las muestra primero y esto como alternativa.
class HeldStart extends Notifier<Start?> {
  @override
  Start? build() => null;

  void hold(Start? start) => state = start;
}

final heldStartProvider = NotifierProvider<HeldStart, Start?>(HeldStart.new);

/// La marca de la invitación que se está viendo. Mientras dura ese flujo toda la app toma sus
/// colores, así que al unirse a la organización Hoy ya nace con su tema (sin pasar por el otro).
class InvitationBrand extends Notifier<Brand?> {
  @override
  Brand? build() => null;

  void show(Brand? brand) => state = brand;

  /// Solo si sigue siendo la misma (otra pantalla pudo poner una nueva).
  void clear(Brand brand) {
    if (ref.mounted && identical(state, brand)) state = null;
  }
}

final invitationBrandProvider = NotifierProvider<InvitationBrand, Brand?>(InvitationBrand.new);

/// La cuenta se acaba de eliminar: la entrada se despide una vez en lugar de dar la bienvenida.
class Farewell extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool value) => state = value;
}

final farewellProvider = NotifierProvider<Farewell, bool>(Farewell.new);

/// La organización activa (cambia la marca y todo lo que se pide con `X-Org-Id`).
final activeMembershipProvider = Provider<Membership?>((ref) => ref.watch(sessionProvider).active);

final activeOrgIdProvider = Provider<String?>((ref) => ref.watch(activeMembershipProvider)?.org.id);

/// Cambia al perder o recuperar la conexión: los datos lo miran para recargarse.
final offlineProvider = Provider<bool>((ref) => ref.watch(sessionProvider.select((s) => s.offline)));

final meProvider = Provider<Person?>((ref) => ref.watch(sessionProvider).me?.user);

/// El nombre del espacio de un profesional independiente: "Coach Karla" (o "Nutri Karla").
String spaceNameFor(String personName, {List<String> disciplines = const ['training']}) {
  final first = personName.trim().split(RegExp(r'\s+')).first;
  if (first.isEmpty) return 'Mi espacio';
  final nutritionOnly = disciplines.length == 1 && disciplines.single == 'nutrition';
  return nutritionOnly ? 'Nutri $first' : 'Coach $first';
}

/// Qué app se ve: profesional, cliente, por su cuenta o sin espacio.
final modeProvider = Provider<AppMode>((ref) => ref.watch(sessionProvider.select((s) => s.mode)));
