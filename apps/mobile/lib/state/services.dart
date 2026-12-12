import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api/api_client.dart';
import '../core/push.dart';
import '../core/storage/stores.dart';
import '../data/repositories.dart';
import '../catalog/fake.dart';
import '../catalog/repository.dart';
import '../data/workout_sync.dart';
import '../pro/fake.dart';
import '../pro/insights.dart';
import '../pro/repository.dart';

/// Todo lo que toca afuera (API y almacenamiento). En pruebas se reemplaza con `overrides`.
class Services {
  Services({
    required this.api,
    required this.secure,
    required this.local,
    this.push = const NoPush(),
    ProRepository? pro,
    AiRepository? ai,
    Dictation? dictation,
    InsightsRepository? insights,
    CatalogRepository? catalog,
    BillingRepository? billing,
    CoachRepository? coach,
  })  : pro = pro ?? FakeProRepository(),
        ai = ai ?? FakeAiRepository(),
        dictation = dictation ?? FakeDictation(),
        insights = insights ?? FakeInsightsRepository(),
        catalog = catalog ?? FakeCatalogRepository(pace: Duration.zero),
        billing = billing ?? FakeBillingRepository(pace: Duration.zero),
        coach = coach ?? FakeCoachRepository(pace: Duration.zero),
        auth = AuthRepository(api),
        account = AccountRepository(api),
        training = TrainingRepository(api),
        food = FoodRepository(api),
        tracking = TrackingRepository(api),
        notifications = NotificationsRepository(api) {
    // De muestra: la plantilla que guarda la IA aparece en la biblioteca, como en la API.
    final p = this.pro, a = this.ai;
    if (p is FakeProRepository && a is FakeAiRepository) p.shelf = a.saved;
  }

  final ApiClient api;

  /// El token.
  final KeyValueStore secure;

  /// Caché y sesiones de entrenamiento sin sincronizar.
  final KeyValueStore local;
  final AuthRepository auth;
  final AccountRepository account;
  final TrainingRepository training;
  final FoodRepository food;
  final TrackingRepository tracking;
  final NotificationsRepository notifications;

  /// Avisos push del sistema ([NoPush] sin Firebase y en pruebas).
  final PushService push;

  /// Lo del profesional y la IA: la app pasa las reales (`ApiProRepository`, `ApiAiRepository`);
  /// sin ellas, las de muestra (pruebas).
  final ProRepository pro;
  final AiRepository ai;
  final Dictation dictation;

  /// Resúmenes de la IA para el equipo (§11.2 y §11.3).
  final InsightsRepository insights;

  /// Catálogo de profesionales, contratar y puntuar (§9).
  final CatalogRepository catalog;

  /// Mi plan: conteo de usuarios, sin montos (§10).
  final BillingRepository billing;

  /// El entrenador IA del usuario directo (§8).
  final CoachRepository coach;

  late final WorkoutStore workouts = WorkoutStore(training, local);
}

final servicesProvider = Provider<Services>((ref) => throw UnimplementedError('servicesProvider sin configurar'));
