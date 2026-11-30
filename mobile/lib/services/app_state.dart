import 'package:path_provider/path_provider.dart';

import '../data/database.dart';
import '../data/repository.dart';
import '../omr/omr_service.dart';
import '../scan/scan_pipeline.dart';
import 'pi_connection_manager.dart';
import 'settings_service.dart';

/// Service locator. Everything here runs on the phone; the only optional
/// network peer is the Raspberry Pi accessory.
class AppServices {
  AppServices._();
  static final AppServices instance = AppServices._();

  final SettingsService settings = SettingsService();
  final PiConnectionManager pi = PiConnectionManager();
  final OmrProcessor omr = NativeOmrProcessor();
  late LocalRepository repo;
  late ScanPipeline pipeline;
  bool _ready = false;

  Future<void> init() async {
    if (_ready) return;
    await settings.load();
    final db = await LocalDatabase.open();
    repo = LocalRepository(db);
    pipeline = ScanPipeline(repo: repo, omr: omr, storageDir: getApplicationDocumentsDirectory);
    _ready = true;
    // Optional accessory: never awaited, never blocks the app.
    pi.configure(settings.piConfig);
  }
}

AppServices get services => AppServices.instance;
