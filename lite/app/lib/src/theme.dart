import 'package:material_ui/material_ui.dart';
import 'package:monitor_core/monitor_core.dart';

/// The panel-art kit's palette. Quiet text uses grey.10 for small-text contrast.
class C {
  static const bg = Color(0xFF14161A);
  static const surface = Color(0xFF262A30);
  static const raised = Color(0xFF31363D);
  static const line = Color(0xFF0B0C0E);
  static const edge = Color(0xFF4B525B);
  static const text = Color(0xFFC3C9CF);
  static const muted = Color(0xFFA3ABB4);
  static const ok = Color(0xFF5FD67D);
  static const warn = Color(0xFFF5C542);
  static const fault = Color(0xFFF47B7F);
  static const inactive = Color(0xFF707983);
  static const flow = Color(0xFF6FD6DC);
  static const focus = Color(0xFF74A8EF);

  static Color of(Level l) => switch (l) {
    Level.ok => ok,
    Level.warn => warn,
    Level.fault => fault,
    Level.inactive => inactive,
  };
}

const _square = RoundedRectangleBorder();
const panelBorder = Border(
  top: BorderSide(color: C.raised),
  left: BorderSide(color: C.raised),
  right: BorderSide(color: C.line),
  bottom: BorderSide(color: C.line),
);
const pixelTitle = TextStyle(
  fontFamily: 'MonitorPixel5x7',
  fontFamilyFallback: ['Inter'],
  fontSize: 16,
  fontWeight: FontWeight.w400,
  letterSpacing: 0,
);
const pixelLabel = TextStyle(
  fontFamily: 'MonitorPixel3x5',
  fontFamilyFallback: ['Inter'],
  fontSize: 12,
  fontWeight: FontWeight.w400,
  letterSpacing: 0,
);

ThemeData buildTheme() {
  final base = ThemeData(
    brightness: Brightness.dark,
    fontFamily: 'Inter',
    scaffoldBackgroundColor: C.bg,
    colorScheme: const ColorScheme.dark(
      surface: C.surface,
      primary: C.flow,
      onPrimary: C.line,
      secondary: C.flow,
      onSurface: C.text,
      onSurfaceVariant: C.muted,
      surfaceContainerHigh: C.raised,
      outline: C.edge,
      error: C.fault,
      onError: C.line,
    ),
    dividerColor: C.line,
    useMaterial3: true,
  );
  final text = base.textTheme.apply(bodyColor: C.text, displayColor: C.text);
  const fieldBorder = OutlineInputBorder(
    borderRadius: BorderRadius.zero,
    borderSide: BorderSide(color: C.edge),
  );
  final controls = ButtonStyle(
    shape: const WidgetStatePropertyAll(_square),
    textStyle: const WidgetStatePropertyAll(pixelLabel),
    elevation: const WidgetStatePropertyAll(0),
    splashFactory: NoSplash.splashFactory,
    overlayColor: const WidgetStatePropertyAll(Colors.transparent),
    side: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.focused)) {
        return const BorderSide(color: C.focus, width: 2);
      }
      if (states.contains(WidgetState.pressed)) {
        return const BorderSide(color: C.line, width: 2);
      }
      if (states.contains(WidgetState.hovered)) {
        return const BorderSide(color: C.muted);
      }
      return const BorderSide(color: C.edge);
    }),
  );
  return base.copyWith(
    appBarTheme: AppBarTheme(
      backgroundColor: C.bg,
      foregroundColor: C.text,
      titleTextStyle: pixelTitle.copyWith(color: C.text),
      elevation: 0,
      scrolledUnderElevation: 0,
      shape: const Border(bottom: BorderSide(color: C.edge)),
    ),
    cardTheme: const CardThemeData(
      color: C.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: panelBorder,
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: C.surface,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      shape: panelBorder,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: C.surface,
      surfaceTintColor: Colors.transparent,
      shape: panelBorder,
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: C.flow,
      foregroundColor: C.line,
      extendedTextStyle: pixelLabel,
      shape: _square,
      elevation: 0,
      focusElevation: 0,
      hoverElevation: 0,
      highlightElevation: 0,
    ),
    filledButtonTheme: FilledButtonThemeData(style: controls),
    elevatedButtonTheme: ElevatedButtonThemeData(style: controls),
    outlinedButtonTheme: OutlinedButtonThemeData(style: controls),
    textButtonTheme: TextButtonThemeData(
      style: controls.copyWith(
        side: WidgetStateProperty.resolveWith(
          (states) =>
              states.any(
                (state) =>
                    state == WidgetState.focused ||
                    state == WidgetState.hovered ||
                    state == WidgetState.pressed,
              )
              ? controls.side!.resolve(states)
              : BorderSide.none,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: C.bg,
      border: fieldBorder,
      enabledBorder: fieldBorder,
      focusedBorder: fieldBorder.copyWith(
        borderSide: const BorderSide(color: C.focus, width: 2),
      ),
    ),
    textTheme: text.copyWith(
      titleLarge: text.titleLarge?.merge(pixelTitle),
      labelLarge: text.labelLarge?.merge(pixelLabel),
    ),
  );
}

String fmtBytes(num? b) {
  if (b == null) return '-';
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = b.toDouble();
  var i = 0;
  while (v >= 1000 && i < u.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v >= 100 || i == 0 ? v.round() : v.toStringAsFixed(1)} ${u[i]}';
}

String fmtRate(num? bps) => bps == null ? '-' : '${fmtBytes(bps)}/s';

double? pct(int? used, int? total) =>
    used == null || total == null || total == 0 ? null : 100 * used / total;
