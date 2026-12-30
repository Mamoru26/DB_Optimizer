import 'package:db_optimize/main.dart';
import 'package:db_optimize/domain/restart.dart';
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

  Future<void> dockerReview(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<RestartMode>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Docker').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'pg-test');
    await tester.tap(find.text('Проверить план'));
    await tester.pumpAndSettle();
    expect(find.textContaining('pg-test ·'), findsOneWidget);
    final confirm = find.widgetWithText(FilledButton, 'Подтвердить перезапуск');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
  }

  testWidgets('standalone restart can be cancelled on a narrow window', (
    tester,
  ) async {
    final session = FakeSession();
    final cubit = await mount(tester, session);
    await cubit.connect(credentials);
    tester.view.physicalSize = const Size(390, 800);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Перезапустить'));
    await tester.tap(find.text('Перезапустить'));
    await dockerReview(tester);
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(session.restarts, 0);
    expect(session.written, isEmpty);
    expect(session.closed, isFalse);
  });

  testWidgets(
    'combined restart requires consent and surfaces a service failure',
    (tester) async {
      final session = FakeSession()..failRestart = true;
      final cubit = await mount(tester, session);
      await cubit.connect(credentials);
      cubit.section(Section.configurator);
      cubit.preview(Preview.sql);
      await tester.pumpAndSettle();
      final action = find.text('Применить и перезапустить');
      await tester.ensureVisible(action);
      await tester.tap(action);
      await dockerReview(tester);
      expect(session.written, isEmpty);
      final consent = find.byType(CheckboxListTile);
      await tester.ensureVisible(consent);
      await tester.tap(consent);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Подтвердить перезапуск'));
      await tester.pumpAndSettle();
      expect(session.written.length, 2);
      expect(session.restarts, 1);
      expect(find.textContaining('Запись выполнена'), findsOneWidget);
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
