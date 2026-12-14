import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'providers/app_providers.dart';
import 'ui/shell/app_lock_gate.dart';
import 'ui/shell/app_shell.dart';
import 'ui/theme/bento_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final container = ProviderContainer();
  await bootstrapPocketLedger(container);
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const PocketLedgerApp(),
    ),
  );
}

class PocketLedgerApp extends ConsumerWidget {
  const PocketLedgerApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);
    return MaterialApp(
      title: 'PocketLedger',
      debugShowCheckedModeBanner: false,
      theme: BentoTheme.light(),
      darkTheme: BentoTheme.dark(),
      themeMode: themeMode,
      builder: (context, child) => AppLockGate(
        child: child ?? const SizedBox.shrink(),
      ),
      home: const AppShell(),
    );
  }
}
