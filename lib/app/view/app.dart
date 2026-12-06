import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intellispendiq/app/app_services.dart';
import 'package:intellispendiq/app/cubit/cubit.dart';
import 'package:intellispendiq/auth/auth.dart';
import 'package:intellispendiq/data/repositories/account_repository.dart';
import 'package:intellispendiq/data/repositories/app_lock_repository.dart';
import 'package:intellispendiq/data/repositories/budget_period_repository.dart';
import 'package:intellispendiq/data/repositories/category_repository.dart';
import 'package:intellispendiq/data/repositories/custom_sender_repository.dart';
import 'package:intellispendiq/data/repositories/identity_repository.dart';
import 'package:intellispendiq/data/repositories/label_repository.dart';
import 'package:intellispendiq/data/repositories/license_repository.dart';
import 'package:intellispendiq/data/repositories/fee_schedule_repository.dart';
import 'package:intellispendiq/data/repositories/held_fund_repository.dart';
import 'package:intellispendiq/data/repositories/overall_budget_repository.dart';
import 'package:intellispendiq/data/repositories/nudge_settings_repository.dart';
import 'package:intellispendiq/data/repositories/payee_repository.dart';
import 'package:intellispendiq/data/repositories/raw_capture_repository.dart';
import 'package:intellispendiq/data/repositories/reminder_settings_repository.dart';
import 'package:intellispendiq/data/repositories/savings_goal_repository.dart';
import 'package:intellispendiq/data/repositories/settings_repository.dart';
import 'package:intellispendiq/data/repositories/shopping_trip_repository.dart';
import 'package:intellispendiq/data/repositories/transaction_repository.dart';
import 'package:intellispendiq/data/repositories/transfer_repository.dart';
import 'package:intellispendiq/data/repositories/wishlist_repository.dart';
import 'package:intellispendiq/data/secure/secure_store.dart';
import 'package:intellispendiq/design/theme/app_theme.dart';
import 'package:intellispendiq/domain/parsers/parser_registry.dart';
import 'package:intellispendiq/domain/services/backup_service.dart';
import 'package:intellispendiq/domain/services/budget_import_service.dart';
import 'package:intellispendiq/domain/services/capture_nudger.dart';
import 'package:intellispendiq/domain/services/capture_service.dart';
import 'package:intellispendiq/domain/services/category_envelope_service.dart';
import 'package:intellispendiq/domain/services/data_reset_service.dart';
import 'package:intellispendiq/domain/services/finance_chat_service.dart';
import 'package:intellispendiq/domain/services/merchant_categorizer.dart';
import 'package:intellispendiq/domain/services/nudge_permission.dart';
import 'package:intellispendiq/domain/services/reminder_scheduler.dart';
import 'package:intellispendiq/domain/services/sms_sync_service.dart';
import 'package:intellispendiq/domain/voice/voice_pipeline.dart';
import 'package:intellispendiq/home/home.dart';
import 'package:intellispendiq/licensing/licensing.dart';
import 'package:intellispendiq/platform/capture_bridge.dart';

/// Root widget. Repositories and services are exposed with
/// [RepositoryProvider] so cubits resolve them from the tree rather
/// than being handed a god object.
class App extends StatelessWidget {
  const App({required this.services, super.key});

  final AppServices services;

  @override
  Widget build(BuildContext context) {
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider<AccountRepository>.value(value: services.accounts),
        RepositoryProvider<CategoryRepository>.value(
          value: services.categories,
        ),
        RepositoryProvider<TransactionRepository>.value(
          value: services.transactions,
        ),
        RepositoryProvider<TransferRepository>.value(
          value: services.transfers,
        ),
        RepositoryProvider<RawCaptureRepository>.value(
          value: services.rawCaptures,
        ),
        RepositoryProvider<OverallBudgetRepository>.value(
          value: services.overallBudgets,
        ),
        RepositoryProvider<BudgetPeriodRepository>.value(
          value: services.budgetPeriods,
        ),
        RepositoryProvider<PayeeRepository>.value(value: services.payees),
        RepositoryProvider<LabelRepository>.value(value: services.labels),
        RepositoryProvider<SavingsGoalRepository>.value(
          value: services.savingsGoals,
        ),
        RepositoryProvider<HeldFundRepository>.value(
          value: services.heldFunds,
        ),
        RepositoryProvider<WishlistRepository>.value(
          value: services.wishlist,
        ),
        RepositoryProvider<ShoppingTripRepository>.value(
          value: services.shoppingTrips,
        ),
        RepositoryProvider<CategoryEnvelopeService>.value(
          value: services.categoryEnvelopes,
        ),
        RepositoryProvider<CustomSenderRepository>.value(
          value: services.customSenders,
        ),
        RepositoryProvider<ParserRegistry>.value(value: services.registry),
        RepositoryProvider<SettingsRepository>.value(value: services.settings),
        RepositoryProvider<ReminderSettingsRepository>.value(
          value: services.reminderSettings,
        ),
        RepositoryProvider<ReminderService>.value(
          value: services.reminderScheduler,
        ),
        RepositoryProvider<NudgeSettingsRepository>.value(
          value: services.nudgeSettings,
        ),
        RepositoryProvider<CaptureNudger>.value(value: services.captureNudger),
        RepositoryProvider<NudgePermission>.value(
          value: services.nudgePermission,
        ),
        RepositoryProvider<CaptureService>.value(
          value: services.captureService,
        ),
        RepositoryProvider<MerchantCategorizer>.value(
          value: services.merchantCategorizer,
        ),
        RepositoryProvider<SmsSyncService>.value(value: services.smsSync),
        RepositoryProvider<CaptureBridge>.value(value: services.captureBridge),
        RepositoryProvider<VoicePipeline>.value(value: services.voicePipeline),
        RepositoryProvider<FinanceChatService>.value(
          value: services.financeChat,
        ),
        RepositoryProvider<BackupService>.value(value: services.backupService),
        RepositoryProvider<BudgetImportService>.value(
          value: services.budgetImportService,
        ),
        RepositoryProvider<DataResetService>.value(
          value: services.dataResetService,
        ),
        RepositoryProvider<AppLockRepository>.value(value: services.appLock),
        RepositoryProvider<IdentityRepository>.value(value: services.identity),
        RepositoryProvider<LicenseRepository>.value(value: services.license),
        RepositoryProvider<FeeScheduleRepository>.value(value: services.fees),
        RepositoryProvider<SecureStore>.value(value: services.secureStore),
      ],
      // Theme, auth and deep links are app-wide, so they sit above the
      // MaterialApp rather than inside any one screen.
      child: MultiBlocProvider(
        providers: [
          BlocProvider(
            create: (_) => ThemeCubit(services.settings)..loadUnawaited(),
          ),
          BlocProvider(
            create: (_) =>
                BalanceVisibilityCubit(services.settings)..loadUnawaited(),
          ),
          BlocProvider(
            create: (_) => IdentityCubit(
              identity: services.identity,
              license: services.license,
              fees: services.fees,
            )..loadUnawaited(),
          ),
          BlocProvider(
            create: (_) => EntitlementCubit(
              identity: services.identity,
              license: services.license,
              fees: services.fees,
            ),
          ),
          BlocProvider(create: (_) => AuthCubit(services.appLock)),
          BlocProvider(
            create: (_) =>
                DeepLinkCubit(services.deepLinkSource)..startUnawaited(),
          ),
        ],
        child: _ReminderRescheduler(
          onResumed: services.db.refreshAfterExternalWrites,
          onPaused: () => unawaited(services.smsSync.publishKnownSenders()),
          child: BlocBuilder<ThemeCubit, ThemeMode>(
            builder: (context, themeMode) {
              return MaterialApp(
                title: services.flavor.displayName,
                theme: AppTheme.light,
                darkTheme: AppTheme.dark,
                themeMode: themeMode,
                home: const IdentityGate(
                  child: EntitlementGate(
                    child: AuthGate(child: HomePage()),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Reapplies the reminder schedule whenever the app returns to the
/// foreground, so a device timezone or clock change is picked up
/// promptly rather than only the next time settings are edited.
class _ReminderRescheduler extends StatefulWidget {
  const _ReminderRescheduler({
    required this.child,
    this.onResumed,
    this.onPaused,
  });

  final Widget child;

  /// Also run on every return to the foreground, e.g. to refresh data a
  /// background engine wrote while the app was closed.
  final VoidCallback? onResumed;

  /// Run when the app leaves the foreground, e.g. to republish anything
  /// the background engine needs to know about.
  final VoidCallback? onPaused;

  @override
  State<_ReminderRescheduler> createState() => _ReminderReschedulerState();
}

class _ReminderReschedulerState extends State<_ReminderRescheduler>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) widget.onPaused?.call();
    if (state != AppLifecycleState.resumed) return;
    widget.onResumed?.call();
    unawaited(_reschedule());
  }

  Future<void> _reschedule() async {
    final settings = await context.read<ReminderSettingsRepository>().load();
    if (!mounted) return;
    await context.read<ReminderService>().reschedule(settings);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Shown when the encrypted database cannot be opened. Failing loudly
/// beats falling back to an unencrypted store.
class StartupFailure extends StatelessWidget {
  const StartupFailure({required this.error, super.key});

  final String error;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock_outline, size: 48),
                const SizedBox(height: 16),
                const Text(
                  'Could not open the encrypted database',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(error, textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
