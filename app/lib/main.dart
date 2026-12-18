// Chobo: receipt photo -> on-device OCR + model -> household book. The shell is lib/app/shell.dart,
// the logic lib/app/app_model.dart. Re-exports keep `package:chobomaru/main.dart` usable by the
// integration tests (HomePage, Processed, processPaths).
import 'package:material_ui/material_ui.dart';

import 'app/app_model.dart';
import 'app/shell.dart';
import 'ui/splash.dart';

export 'app/app_model.dart' show Processed, ProcessStage, AppModel, modelFileName, adapterFileName, appVersion, ocrEngine;
export 'app/shell.dart' show ChoboApp, HomePage, HomePageState;

/// Settings (theme, language, last tab, load settings) and the splash picture are read before the first
/// frame (the native launch screen shows meanwhile); the core, book, OCR and the model auto-load start
/// right after, while the splash holds (lib/ui/splash.dart).
Future<void> main() async {
  final start = DateTime.now();
  WidgetsFlutterBinding.ensureInitialized();
  final model = AppModel();
  final picture = loadLaunchMark(); // never throws: null when unreadable
  await model.readSettings();
  final splash = await picture;
  runApp(ChoboApp(model: model, splash: splash));
  WidgetsBinding.instance.addPostFrameCallback((_) => debugPrint('POC first frame ${DateTime.now().difference(start).inMilliseconds} ms (splash ${splash != null})'));
}
