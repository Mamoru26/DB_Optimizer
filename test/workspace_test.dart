import 'package:db_optimize/main.dart';
import 'package:db_optimize/domain/server.dart';
import 'package:db_optimize/presentation/optimizer_cubit.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

void main() {
  Future<OptimizerCubit> mount(WidgetTester tester, FakeSession session) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    final cubit = session.cubit();
    addTearDown(cubit.close);
    await tester.pumpWidget(
      BlocProvider.value(value: cubit, child: const OptimizerApp()),
    );
    await tester.pumpAndSettle();
    return cubit;
  }

  testWidgets(
    'configurator changes engine, detects hardware and previews config',
    (tester) async {
      await mount(tester, FakeSession());
      expect(find.text('shared_buffers'), findsOneWidget);
      await tester.tap(find.text('MySQL'));
      await tester.pumpAndSettle();
      expect(find.text('innodb_buffer_pool_size'), findsOneWidget);
      await tester.tap(find.text('Авто'));
      await tester.pumpAndSettle();
      expect(find.text('12 vCPU'), findsOneWidget);
      await tester.tap(find.text('Конфиг'));
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is SelectableText &&
              w.data!.contains('innodb_buffer_pool_size = 16384M'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Тёмная тема'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Светлая тема'), findsOneWidget);
    },
  );

  testWidgets(
    'connect, inspect, search and cancel write leave database unchanged',
    (tester) async {
      final session = FakeSession();
      await mount(tester, session);
      await tester.tap(find.text('Подключить БД'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Подключиться'));
      await tester.pumpAndSettle();
      expect(find.text('pg_settings'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'work_mem');
      await tester.pumpAndSettle();
      expect(find.text('work_mem'), findsNWidgets(2));
      expect(find.text('shared_buffers'), findsNothing);
      expect(find.textContaining('sensitive'), findsNothing);
      await tester.tap(find.text('Настройка'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SQL'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Применить на сервере'));
      await tester.tap(find.text('Применить на сервере'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();
      expect(session.written, isEmpty);
      await tester.tap(find.text('Отключиться'));
      await tester.pumpAndSettle();
      expect(session.closed, isTrue);
    },
  );

  testWidgets('responsive layout covers narrow windows and both engines', (
    tester,
  ) async {
    final cubit = await mount(tester, FakeSession());
    for (final engine in Engine.values) {
      cubit.engine(engine);
      for (final width in [390.0, 580.0, 920.0, 1000.0, 1100.0, 1440.0]) {
        tester.view.physicalSize = Size(width, 800);
        for (final section in Section.values) {
          cubit.section(section);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      }
    }
  });
}
