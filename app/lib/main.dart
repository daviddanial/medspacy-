import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/backend/providers.dart';
import 'core/config/app_config.dart';
import 'core/config/branding.dart';
import 'core/navigation/app_router.dart';
import 'core/offline/outbox.dart';
import 'core/offline/sync_service.dart';
import 'core/theme/app_theme.dart';
import 'l10n/app_localizations.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final AppConfig config;
  try {
    config = AppConfig.fromEnvironment();
  } on StateError catch (e) {
    // Fix 12: say what is wrong instead of a blank page (web app opened over http, missing API URL).
    runApp(MaterialApp(home: Scaffold(body: Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(e.message, textAlign: TextAlign.center))))));
    return;
  }
  final outbox = await Outbox.open();
  runApp(ProviderScope(
    overrides: [appConfigProvider.overrideWithValue(config), outboxProvider.overrideWithValue(outbox)],
    child: const MovingOpsApp(),
  ));
}

class MovingOpsApp extends ConsumerStatefulWidget {
  const MovingOpsApp({super.key});
  @override
  ConsumerState<MovingOpsApp> createState() => _MovingOpsAppState();
}

class _MovingOpsAppState extends ConsumerState<MovingOpsApp> {
  SyncService? _sync;

  @override
  void initState() {
    super.initState();
    // Fix 11: queued items remember who saved them; only that user's login sends them.
    ref.listenManual(sessionProvider, (_, s) {
      ref.read(outboxProvider).owner = s == null ? null : (id: s.userId, name: s.fullName);
      unawaited(_sync?.flush());
    }, fireImmediately: true);
    Future.microtask(() async {
      final session = await ref.read(authRepositoryProvider).restore();
      ref.read(sessionProvider.notifier).state = session;
      final deviceId = await ref.read(tokenStorageProvider).deviceId ?? 'unknown';
      final tracking = ref.read(locationTrackingProvider);
      await tracking.resume(); // Fix 11: keep sharing the job's truck after a restart / log-out
      _sync = SyncService(ref.read(outboxProvider), RestSyncTransport(ref.read(apiClientProvider).dio, deviceId),
          tokenFor: tracking.store.tokenFor, onSharingEnded: tracking.ended)
        ..start();
    });
  }

  @override
  void dispose() {
    _sync?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    return MaterialApp.router(
      title: Branding.placeholder.companyName,
      theme: buildTheme(BrandPalette.fromEnvironment()), // Fix 02: company colours (brands/<code>/brand.env)
      routerConfig: ref.watch(routerProvider),
      locale: Locale(session?.locale ?? 'am'),
      supportedLocales: const [Locale('am'), Locale('en')],
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
    );
  }
}
