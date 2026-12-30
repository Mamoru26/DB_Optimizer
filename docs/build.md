# Сборка DB Optimizer

[Обзор проекта](../README.md) · [Руководство пользователя](usage.md)

## Требования

Используйте [Flutter 3.50.4 stable](https://docs.flutter.dev/install/archive) с Dart 3.14.4. Версия SDK для FVM указана в [`.fvmrc`](../.fvmrc). При использовании FVM сначала выполните `fvm install` в корне проекта, затем запускайте команды Flutter и Dart через `fvm flutter` и `fvm dart`.

Собирайте приложение на целевой ОС. Для проверки инструментов используйте `flutter doctor -v`.

| Платформа | Инструменты | Команда релизной сборки |
| --- | --- | --- |
| macOS | Xcode и инструменты командной строки | `flutter build macos --release --no-pub` |
| Windows | Visual Studio с компонентами «Разработка классических приложений на C++» и Windows SDK | `flutter build windows --release --no-pub` |
| Linux | Clang, CMake, Ninja, pkg-config, заголовки GTK 3 и стандартной библиотеки C++ | `flutter build linux --release --no-pub` |

Для непрозрачных панелей добавьте к команде сборки `--dart-define=SOLID_PANELS=true`. При повышенном контрасте или отключённых анимациях панель также становится непрозрачной.

## Проверки перед сборкой

Выполните из корня репозитория.

```sh
flutter pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed lib test
flutter analyze --no-pub
flutter test --no-pub
```

Зависимости приложения зафиксированы в [pubspec.lock](../pubspec.lock). Тесты используют временные файлы и локальные HTTP-соединения. Проверка запуска тестовой утилиты `pgpro_tune` рассчитана на POSIX и пропускается на Windows.

## Результат сборки

- **macOS.** Пакет `build/macos/Build/Products/Release/db_optimize.app`.
- **Windows.** Полный каталог `build/windows/<архитектура>/runner/Release/`, включая DLL и каталог `data`.
- **Linux.** Полный каталог `build/linux/<архитектура>/release/bundle/`, включая библиотеки и ресурсы.

Для проверки новой сборки запустите её без подключения к БД. Переключите PostgreSQL и MySQL, измените профиль и сохраните фрагмент конфигурации. Для проверки записи и перезапуска используйте отдельный тестовый сервер с доступом к журналам.

## Проверка локальной подписи macOS

При локальной повторной сборке macOS Xcode может оставить подпись внешнего пакета от предыдущей сборки. Если `codesign --verify --deep --strict` сообщает об изменённом `App.framework`, проверьте подписи вложенных фреймворков. Для собственной локальной сборки с подписью ad hoc можно обновить подпись пакета после проверки фреймворков.

```sh
app=build/macos/Build/Products/Release/db_optimize.app
codesign --verify --strict "$app/Contents/Frameworks/App.framework"
codesign --verify --strict "$app/Contents/Frameworks/FlutterMacOS.framework"
codesign --force --sign - --entitlements macos/Runner/Release.entitlements "$app"
codesign --verify --deep --strict "$app"
```

Такая подпись предназначена для локального запуска. Для распространения macOS-сборки отдельно проверьте подпись издателя и нотариальное заверение.
