import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import 'core/theme.dart';
import 'data/cluster_manager.dart';
import 'data/database_connector.dart';
import 'data/hardware.dart';
import 'data/pgpro_tune.dart';
import 'presentation/optimizer_cubit.dart';
import 'presentation/workspace.dart';

void main() {
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Inter',
    ], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
  runApp(
    BlocProvider(
      create: (_) => OptimizerCubit(
        const SqlConnector(),
        const SystemProbe(),
        const PgProTune(),
        const DesktopClusterManager(),
      ),
      child: const OptimizerApp(),
    ),
  );
}

class OptimizerApp extends StatelessWidget {
  const OptimizerApp({super.key});

  @override
  Widget build(BuildContext context) {
    final dark = context.select((OptimizerCubit c) => c.state.dark);
    return MaterialApp(
      title: 'DB Optimizer',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ru'),
      supportedLocales: const [Locale('ru')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: appTheme(dark),
      themeAnimationDuration: Duration.zero,
      home: const Workspace(),
    );
  }
}
