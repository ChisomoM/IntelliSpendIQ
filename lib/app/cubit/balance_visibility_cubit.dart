import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:intellispendiq/data/repositories/settings_repository.dart';

/// Whether balance figures are masked, persisted across launches.
///
/// Mirrors [ThemeCubit]'s shape: one bare value, one settings key.
/// Scoped deliberately narrow — only the two or three totals the user
/// actually asked to be able to hide read this, not every [MoneyText]
/// in the app.
class BalanceVisibilityCubit extends Cubit<bool> {
  BalanceVisibilityCubit(this._settings) : super(false);

  final SettingsRepository _settings;

  static const settingsKey = 'balances_hidden';

  /// Reads the stored preference. Defaults to visible.
  Future<void> load() async {
    final stored = await _settings.get(settingsKey);
    emit(stored == 'true');
  }

  Future<void> toggle() async {
    final next = !state;
    emit(next);
    await _settings.set(settingsKey, next.toString());
  }

  void loadUnawaited() => unawaited(load());

  void toggleUnawaited() => unawaited(toggle());
}
