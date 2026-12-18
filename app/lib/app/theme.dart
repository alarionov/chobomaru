// The one app theme: Material 3 from a single seed colour, light and dark (the app follows the system).
import 'package:material_ui/material_ui.dart';

const _seed = Color(0xFF2E7D6B); // calm green-teal: money and receipts, readable in both modes

ThemeData _theme(Brightness b) {
  final scheme = ColorScheme.fromSeed(seedColor: _seed, brightness: b);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded, // 48 px minimum tap targets
    listTileTheme: const ListTileThemeData(minVerticalPadding: 10),
  );
}

final ThemeData lightTheme = _theme(Brightness.light);
final ThemeData darkTheme = _theme(Brightness.dark);
