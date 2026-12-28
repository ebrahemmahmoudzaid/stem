import 'dart:async';

import 'package:path_provider/path_provider.dart';

import '../data/database.dart';
import '../data/repository.dart';
import '../papers/store.dart';
import 'pi_connection_manager.dart';
import 'settings_service.dart';

/// Device services: offline SQLite roster & MCQ grading, durable remote AI
/// essay grading queue, and optional Raspberry Pi controller link.
class AppServices {
  AppServices._();
  static final AppServices instance = AppServices._();

  final SettingsService settings = SettingsService();
  final PiConnectionManager pi = PiConnectionManager();
  late LocalRepository repo;
  late PaperStore papers;
  Timer? _syncTimer;
  bool _ready = false;

  Future<void> init() async {
    if (_ready) {
      return;
    }
    await settings.load();
    final db = await LocalDatabase.open();
    repo = LocalRepository(db);
    papers = PaperStore(db, storageDir: getApplicationDocumentsDirectory);
    unawaited(papers.sync());
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      unawaited(papers.sync());
    });
    _ready = true;
    // Optional accessory: never awaited, never blocks the app.
    pi.configure(settings.piConfig);
  }
}

AppServices get services => AppServices.instance;
