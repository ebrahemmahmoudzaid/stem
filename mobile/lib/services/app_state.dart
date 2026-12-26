import 'dart:async';

import 'package:path_provider/path_provider.dart';

import '../data/database.dart';
import '../data/repository.dart';
import '../omr/omr_service.dart';
import '../scan/scan_pipeline.dart';
import 'pi_connection_manager.dart';
import 'settings_service.dart';

import '../papers/store.dart';

/// Device services and durable remote grading queue.
class AppServices {
  AppServices._();
  static final AppServices instance = AppServices._();

  final SettingsService settings = SettingsService();
  final PiConnectionManager pi = PiConnectionManager();
  final OmrProcessor omr = NativeOmrProcessor();
  late LocalRepository repo;
  late ScanPipeline pipeline;
  late PaperStore papers;
  Timer? _syncTimer;
  bool _ready = false;

  Future<void> init() async {
    if (_ready) return;
    await settings.load();
    final db = await LocalDatabase.open();
    repo = LocalRepository(db);
    papers = PaperStore(db);
    unawaited(papers.sync());
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      unawaited(papers.sync());
    });
    pipeline = ScanPipeline(repo: repo, omr: omr, storageDir: getApplicationDocumentsDirectory);
    _ready = true;
    // Optional accessory: never awaited, never blocks the app.
    pi.configure(settings.piConfig);
  }
}

AppServices get services => AppServices.instance;
