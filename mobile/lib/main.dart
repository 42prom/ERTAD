import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart'
    hide ChangeNotifierProvider, Consumer, Provider;
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'package:go_router/go_router.dart';

import 'core/feedback/ertad_feedback.dart';
import 'core/router/app_router.dart';
import 'core/state/shell_providers.dart';
import 'config/app_config.dart';
import 'core/theme/ertad_theme.dart';
import 'services/storage_service.dart';
import 'services/notification_service.dart';
import 'services/localization_service.dart';
import 'services/service_locator.dart';
import 'services/api_request_exception.dart';
import 'screens/enrollment/intro_screen.dart';
import 'screens/dashboard/dashboard_screen.dart';

/// ERTAD Mobile App
///
/// Entry point for the Flutter application.
/// Initializes core services:
/// - Localization (i18n)
/// - Notifications (Firebase)
/// - Storage (Secure Storage)
/// - Enrollment checks
Future<void> main() async {
  if (kReleaseMode &&
      (!AppConfig.allowRelease ||
          AppConfig.devWorkspace ||
          !AppConfig.apiBaseUrl.startsWith('https://'))) {
    throw StateError(
      'ERTAD release requires HTTPS API_BASE_URL, ERTAD_ALLOW_RELEASE=true, and ERTAD_DEV_WORKSPACE=false.',
    );
  }
  WidgetsFlutterBinding.ensureInitialized();
  ErrorWidget.builder = (FlutterErrorDetails details) =>
      ErtadCrashBoundaryCard(message: details.exceptionAsString());

  // Initialize localization service first so runApp renders immediately.
  final localizationService = LocalizationService();
  await localizationService.initialize();

  // Setup logging & non-blocking background startup tasks.
  Logger.root.level = Level.ALL;
  Logger.root.onRecord.listen((record) {
    debugPrint('${record.level.name}: ${record.time}: ${record.message}');
  });

  // Set preferred orientations & edge-to-edge immediately.
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  runApp(ProviderScope(child: MyApp(localizationService: localizationService)));

  // Run legacy secret purge and optional Firebase init without delaying first frame.
  Future<void>(() async {
    await StorageService().purgeLegacyVotingSecrets();
    try {
      await Firebase.initializeApp();
      await NotificationService().initialize();
    } catch (_) {
      // Optional in local/dev builds without Firebase config.
    }
  });
}

class MyApp extends ConsumerStatefulWidget {
  final LocalizationService localizationService;

  const MyApp({super.key, required this.localizationService});

  @override
  ConsumerState<MyApp> createState() => _MyAppState();
}

class _MyAppState extends ConsumerState<MyApp> {
  final ValueNotifier<bool> _authListenable = ValueNotifier<bool>(false);
  late final GoRouter _router;
  ProviderSubscription<ShellSessionState>? _sessionSub;
  String? _pendingNotificationRoute;

  String _routeForNotification(Map<String, dynamic> data) {
    final topic =
        (data['topic'] ?? data['type'] ?? data['route'] ?? '')
            .toString()
            .toLowerCase();
    if (topic.contains('channel') || topic.contains('message') || topic.contains('chat')) {
      return '/messages';
    }
    if (topic.contains('work') || topic.contains('task') || topic.contains('event')) {
      return '/tasks';
    }
    if (topic.contains('decision') || topic.contains('poll')) {
      return '/polls';
    }
    return '/home';
  }

  void _handleNotificationTap(Map<String, dynamic> data) {
    final route = _routeForNotification(data);
    if (ref.read(shellSessionProvider).isAuthenticated) {
      _router.go(route);
    } else {
      _pendingNotificationRoute = route;
    }
  }

  @override
  void initState() {
    super.initState();
    _authListenable.value = ref.read(shellSessionProvider).isAuthenticated;
    _router = createErtadRouter(
      initialLocation: '/sign-in',
      requireAuth: true,
      refreshListenable: _authListenable,
      isAuthenticated: () => ref.read(shellSessionProvider).isAuthenticated,
    );
    NotificationService().onNotificationTap = _handleNotificationTap;
    _sessionSub = ref.listenManual<ShellSessionState>(shellSessionProvider, (
      prev,
      next,
    ) {
      if (_authListenable.value != next.isAuthenticated) {
        _authListenable.value = next.isAuthenticated;
      }
      if (next.isAuthenticated && _pendingNotificationRoute != null) {
        final target = _pendingNotificationRoute!;
        _pendingNotificationRoute = null;
        Future<void>.microtask(() {
          if (mounted) _router.go(target);
        });
      }
      if ((prev?.isAuthenticated ?? false) &&
          !next.isAuthenticated &&
          next.hasHydratedSession &&
          !next.isOffline) {
        final isKa =
            Provider.of<LocalizationService>(
              context,
              listen: false,
            ).locale.languageCode ==
            'ka';
        ref
            .read(ertadFeedbackProvider.notifier)
            .showWarning(
              isKa
                  ? 'სესია დასრულდა — გთხოვთ ხელახლა შეხვიდეთ.'
                  : 'Session ended — please sign in.',
            );
      }
    });
    Future<void>.microtask(() {
      if (mounted) {
        ref.read(shellSessionProvider.notifier).hydrateSession();
      }
    });
  }

  @override
  void dispose() {
    if (NotificationService().onNotificationTap == _handleNotificationTap) {
      NotificationService().onNotificationTap = null;
    }
    _sessionSub?.close();
    _router.dispose();
    _authListenable.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider);

    return ChangeNotifierProvider<LocalizationService>.value(
      value: widget.localizationService,
      child: Consumer<LocalizationService>(
        builder: (context, locService, child) {
          return MaterialApp.router(
            title: 'ERTAD',
            theme: ErtadTheme.lightTheme,
            darkTheme: ErtadTheme.darkTheme,
            themeMode: themeMode,
            debugShowCheckedModeBanner: false,
            locale: locService.locale,
            supportedLocales: const [
              Locale('en'), // English
              Locale('ka'), // Georgian
            ],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            builder: (context, child) => ErtadFeedbackOverlay(
              child: child ?? const SizedBox.shrink(),
            ),
            routerConfig: _router,
          );
        },
      ),
    );
  }
}

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  final StorageService _storageService = StorageService();
  bool _checking = false;
  bool _unavailable = false;

  @override
  void initState() {
    super.initState();
    _checkEnrollment();
  }

  Future<void> _checkEnrollment() async {
    if (_checking || !mounted) return;
    setState(() {
      _checking = true;
      _unavailable = false;
    });
    try {
      final isEnrolled = await _storageService.isEnrolled();
      final credential = await _storageService.getCredential();
      if (!mounted) return;
      if (isEnrolled && credential != null) {
        final api = ServiceLocator.apiService;
        api.setCredential(credential);
        try {
          // Retained authenticated read probe, not a revocation or membership check.
          await api.getPolls();
        } on ApiRequestException catch (error) {
          if (error.statusCode != 401) rethrow;
          if (!mounted) return;
          await _storageService.clearAll();
          if (!mounted) return;
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (context) => const IntroScreen()),
          );
          return;
        }
        if (!mounted) return;
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (context) => const DashboardScreen()),
        );
      } else {
        if (isEnrolled) await _storageService.setEnrolled(false);
        if (!mounted) return;
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (context) => const IntroScreen()),
        );
      }
    } catch (_) {
      // Offline, forbidden, server and local storage failures never open a session.
      // Preserve credentials on uncertain outcomes; do not log response bodies.
      if (mounted) setState(() => _unavailable = true);
    } finally {
      if (mounted) {
        setState(() => _checking = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final locService = Provider.of<LocalizationService>(context);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Image.asset(
                    'assets/images/ertad-mark.png',
                    width: 150,
                    height: 150,
                  ),
                  const SizedBox(height: 24),
                  Text(
                    locService.translate('app_name'),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32.0),
                    child: Text(
                      locService.translate('app_subtitle'),
                      textAlign: TextAlign.center,
                      style: Theme.of(
                        context,
                      ).textTheme.bodyLarge?.copyWith(color: Colors.grey),
                    ),
                  ),
                  const SizedBox(height: 40),
                  if (_unavailable) ...[
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        locService.translate('session_check_unavailable'),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                      onPressed: _checking ? null : _checkEnrollment,
                      child: Text(locService.translate('retry')),
                    ),
                  ] else
                    const CircularProgressIndicator(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
