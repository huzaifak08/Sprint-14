import 'package:flutter/material.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:digital_munshi/cache/tables/settings_table.dart';
import 'package:digital_munshi/models/app_settings_model.dart';
import 'package:digital_munshi/services/native_info_service.dart';
part 'settings_provider.g.dart';

@Riverpod(keepAlive: true)
class AppSettingsNotifier extends _$AppSettingsNotifier {
  @override
  FutureOr<AppSettingsModel> build() async {
    return await SettingsTable.getSettings();
  }

  Future<void> _save(AppSettingsModel updated) async {
    state = AsyncData(updated);
    await SettingsTable.saveSettings(updated);
  }

  /// Picks light, dark or system (and turns Glass off).
  Future<void> setThemeMode(ThemeMode mode) async {
    final current = state.value ?? const AppSettingsModel();
    if (current.themeMode == mode && !current.glass) return;
    await _save(current.copyWith(themeMode: mode, glass: false));
  }

  /// Turns the premium Glass theme on.
  Future<void> setGlassTheme() async {
    final current = state.value ?? const AppSettingsModel();
    if (current.glass) return;
    await _save(current.copyWith(glass: true));
  }

  /// [businessId] null = open the normal Home screen on launch.
  Future<void> updateLandingPage(String? businessId) async {
    final current = state.value ?? const AppSettingsModel();
    await _save(
      current.copyWith(
        defaultBusinessId: businessId,
        clearDefaultBusiness: businessId == null,
      ),
    );
  }
}

/// App version from the native side, or null when it can't be read.
@riverpod
Future<String?> appVersion(Ref ref) async {
  final version = await NativeInfoService.getAppVersion();
  return version == NativeInfoService.unknownVersion ? null : version;
}
