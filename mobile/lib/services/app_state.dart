import 'api_service.dart';
import 'hardware_service.dart';
import 'settings_service.dart';

/// Simple service locator for the MVP.
class AppServices {
  AppServices._();
  static final AppServices instance = AppServices._();

  final SettingsService settings = SettingsService();
  late final ApiService api = ApiService(() => settings.backendUrl);
  late final HardwareService hardware = HardwareService(() => settings.backendUrl);
}

AppServices get services => AppServices.instance;
