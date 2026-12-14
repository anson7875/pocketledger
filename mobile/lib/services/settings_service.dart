import 'package:drift/drift.dart' as drift;
import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import '../domain/fx.dart';

class SettingsService {
  SettingsService(this._db);

  final AppDatabase _db;

  static const String defaultCurrencyKey = 'default_currency';
  static const String themeModeKey = 'theme_mode';
  static const String privacyHideAmountsKey = 'privacy_hide_amounts';
  static const String privacyHideOnLaunchKey = 'privacy_hide_on_launch';

  Future<String?> getSetting(String key) async {
    final row = await (_db.select(_db.appSettings)
          ..where((t) => t.key.equals(key)))
        .getSingleOrNull();
    return row?.value;
  }

  Future<void> setSetting(String key, String value) async {
    await _db.into(_db.appSettings).insertOnConflictUpdate(
          AppSettingsCompanion.insert(
            key: key,
            value: value,
            updatedAt: drift.Value(DateTime.now().toUtc()),
          ),
        );
  }

  Future<String> getDefaultCurrency() async {
    final raw = await getSetting(defaultCurrencyKey);
    if (raw == null || raw.trim().isEmpty) {
      return 'HKD';
    }
    return normalizeCurrency(raw);
  }

  Future<String> setDefaultCurrency(String currency) async {
    final normalized = normalizeCurrency(currency);
    await setSetting(defaultCurrencyKey, normalized);
    return normalized;
  }

  Future<ThemeMode> getThemeMode() async {
    final raw = await getSetting(themeModeKey);
    return switch (raw) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    final raw = switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };
    await setSetting(themeModeKey, raw);
  }

  Future<bool> getPrivacyHideAmounts() async {
    final raw = await getSetting(privacyHideAmountsKey);
    return raw == '1' || raw == 'true';
  }

  Future<void> setPrivacyHideAmounts(bool value) async {
    await setSetting(privacyHideAmountsKey, value ? '1' : '0');
  }

  Future<bool> getPrivacyHideOnLaunch() async {
    final raw = await getSetting(privacyHideOnLaunchKey);
    return raw == '1' || raw == 'true';
  }

  Future<void> setPrivacyHideOnLaunch(bool value) async {
    await setSetting(privacyHideOnLaunchKey, value ? '1' : '0');
  }
}
