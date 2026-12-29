import 'dart:ui';

import 'package:material_ui/material_ui.dart';

const ink = Color(0xff041e42);
const blue = Color(0xff246fb2);
const orange = Color(0xffff6a13);
const teal = Color(0xff0f9d8f);
const sky = Color(0xff88bedf);
const mint = Color(0xff9ad8d1);
const amber = Color(0xffefcf94);

extension Palette on BuildContext {
  ColorScheme get colors => Theme.of(this).colorScheme;
  bool get dark => colors.brightness == Brightness.dark;
  Color get muted => colors.onSurfaceVariant;
  Color get accent => colors.primary;
  Color get tint => colors.primaryContainer;
  Color get line => colors.outlineVariant;
  Color get panel => colors.surface;
  Color get foreground => colors.onSurface;
  TextStyle get heading => TextStyle(
    fontWeight: FontWeight.w700,
    fontSize: 18,
    color: foreground,
    letterSpacing: -0.5,
  );
  TextStyle get small => TextStyle(fontSize: 13, height: 1.5, color: muted);
}

BorderRadius corners(double size) => BorderRadius.circular(size);
ThemeData appTheme(bool dark) {
  final primary = dark ? const Color(0xff9ed5ff) : blue;
  final surface = dark ? const Color(0xff112e50) : Colors.white;
  final outline = dark ? const Color(0xff537394) : const Color(0xffa8bacb);
  final border = dark ? const Color(0xff294766) : const Color(0xffdbe4ee);
  final text = dark ? const Color(0xfff5f8fb) : ink;
  final muted = dark ? const Color(0xffbed1e5) : const Color(0xff3d4f66);
  final tint = dark ? const Color(0xff1a3e62) : const Color(0xffeaf1f8);
  final scheme =
      ColorScheme.fromSeed(
        seedColor: blue,
        brightness: dark ? Brightness.dark : Brightness.light,
      ).copyWith(
        primary: primary,
        primaryContainer: tint,
        onPrimary: dark ? ink : Colors.white,
        surface: surface,
        onSurface: text,
        onSurfaceVariant: muted,
        outline: outline,
        outlineVariant: border,
        error: dark ? const Color(0xffffb4a9) : const Color(0xffb42318),
      );
  final shape = RoundedRectangleBorder(borderRadius: corners(12));
  final field = OutlineInputBorder(
    borderRadius: corners(12),
    borderSide: BorderSide(color: outline),
  );
  const style = TextStyle(
    fontSize: 14,
    fontFamily: 'Inter',
    fontWeight: FontWeight.w600,
  );
  return ThemeData(
    colorScheme: scheme,
    fontFamily: 'Inter',
    scaffoldBackgroundColor: dark
        ? const Color(0xff071e38)
        : const Color(0xfff5f8fb),
    dividerColor: border,
    splashFactory: NoSplash.splashFactory,
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: surface,
      border: field,
      enabledBorder: field,
      focusedBorder: field.copyWith(
        borderSide: BorderSide(color: primary, width: 2),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: orange,
        foregroundColor: ink,
        textStyle: style,
        shape: shape,
        minimumSize: const Size(44, 48),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        textStyle: style,
        shape: shape,
        minimumSize: const Size(44, 48),
        side: BorderSide(color: outline),
        foregroundColor: primary,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        textStyle: style,
        minimumSize: const Size(44, 44),
        shape: shape,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size.square(44),
        foregroundColor: muted,
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: surface,
      shape: RoundedRectangleBorder(borderRadius: corners(24)),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 350),
      constraints: const BoxConstraints(maxWidth: 340),
      padding: const EdgeInsets.all(12),
      textStyle: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 13,
        height: 1.45,
        color: Colors.white,
      ),
      decoration: BoxDecoration(color: ink, borderRadius: corners(12)),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: primary,
      inactiveTrackColor: tint,
      thumbColor: primary,
      trackHeight: 6,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
      trackShape: const RoundedRectSliderTrackShape(),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
    ),
  );
}

class Environment extends StatelessWidget {
  const Environment({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      for (final (position, color) in [
        (const Alignment(-0.9, -1.2), sky),
        (const Alignment(0.9, -1.1), mint),
        (const Alignment(0.8, 1.5), amber),
      ])
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: position,
                radius: .85,
                colors: [
                  color.withValues(alpha: context.dark ? .12 : .32),
                  color.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ),
      Positioned.fill(child: child),
    ],
  );
}

class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.radius = 24});
  final Widget child;
  final double radius;
  @override
  Widget build(BuildContext context) {
    final solid =
        MediaQuery.highContrastOf(context) ||
        MediaQuery.disableAnimationsOf(context) ||
        const bool.fromEnvironment('SOLID_PANELS');
    final base = context.dark ? ink : Colors.white;
    final shape = corners(radius);
    final content = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        color: base.withValues(
          alpha: solid
              ? 1
              : context.dark
              ? .7
              : .83,
        ),
        border: Border.all(
          color: solid
              ? context.line
              : Colors.white.withValues(alpha: context.dark ? .15 : .65),
        ),
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        boxShadow: const [
          BoxShadow(
            color: Color(0x1f12243d),
            offset: Offset(0, 24),
            blurRadius: 70,
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: shape,
        child: solid
            ? content
            : BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                child: content,
              ),
      ),
    );
  }
}

class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.inset = 24});
  final Widget child;
  final double inset;
  @override
  Widget build(BuildContext context) => Material(
    color: context.panel,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      side: BorderSide(color: context.line),
      borderRadius: corners(16),
    ),
    child: Padding(padding: EdgeInsets.all(inset), child: child),
  );
}
