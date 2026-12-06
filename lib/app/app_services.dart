import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:intellispendiq/bootstrap.dart';
import 'package:intellispendiq/data/db/app_database.dart';
import 'package:intellispendiq/data/db/connection.dart';
import 'package:intellispendiq/data/repositories/account_repository.dart';
import 'package:intellispendiq/data/repositories/app_lock_repository.dart';
import 'package:intellispendiq/data/repositories/budget_period_repository.dart';
import 'package:intellispendiq/data/repositories/category_repository.dart';
import 'package:intellispendiq/data/repositories/custom_sender_repository.dart';
import 'package:intellispendiq/data/repositories/fee_schedule_repository.dart';
import 'package:intellispendiq/data/repositories/held_fund_repository.dart';
import 'package:intellispendiq/data/repositories/identity_repository.dart';
import 'package:intellispendiq/data/repositories/label_repository.dart';
import 'package:intellispendiq/data/repositories/license_repository.dart';
import 'package:intellispendiq/data/repositories/merchant_category_rule_repository.dart';
import 'package:intellispendiq/data/repositories/nudge_settings_repository.dart';
import 'package:intellispendiq/data/repositories/overall_budget_repository.dart';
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
import 'package:intellispendiq/domain/ai/ai_provider.dart';
import 'package:intellispendiq/domain/ai/anthropic_chat_provider.dart';
import 'package:intellispendiq/domain/ai/anthropic_claude_provider.dart';
import 'package:intellispendiq/domain/ai/chat_provider.dart';
import 'package:intellispendiq/domain/parsers/parser_registry.dart';
import 'package:intellispendiq/domain/services/backup_service.dart';
import 'package:intellispendiq/domain/services/budget_import_service.dart';
import 'package:intellispendiq/domain/services/capture_core.dart';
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
import 'package:intellispendiq/platform/biometric_authenticator.dart';
import 'package:intellispendiq/platform/capture_bridge.dart';
import 'package:intellispendiq/platform/deep_link_source.dart';
import 'package:intellispendiq/platform/flutter_nudge_notifier.dart';
import 'package:intellispendiq/platform/overlay_nudge_notifier.dart';

/// Composition root: builds the encrypted database and every repository
/// and service the app needs, wired together once at startup.
class AppServices {
  AppServices._({
    required this.db,
    required this.userId,
    required this.flavor,
    required this.secureStore,
    required this.accounts,
    required this.categories,
    required this.transactions,
    required this.transfers,
    required this.rawCaptures,
    required this.overallBudgets,
    required this.budgetPeriods,
    required this.payees,
    required this.labels,
    required this.settings,
    required this.reminderSettings,
    required this.reminderScheduler,
    required this.nudgeSettings,
    required this.captureNudger,
    required this.nudgePermission,
    required this.customSenders,
    required this.merchantCategoryRules,
    required this.savingsGoals,
    required this.heldFunds,
    required this.wishlist,
    required this.shoppingTrips,
    required this.categoryEnvelopes,
    required this.appLock,
    required this.identity,
    required this.license,
    required this.fees,
    required this.registry,
    required this.merchantCategorizer,
    required this.captureService,
    required this.smsSync,
    required this.voicePipeline,
    required this.aiProvider,
    required this.chatProvider,
    required this.financeChat,
    required this.backupService,
    required this.budgetImportService,
    required this.dataResetService,
    required this.captureBridge,
    required this.deepLinkSource,
  });

  /// Opens the SQLCipher-encrypted database, seeds first-run data, and
  /// wires the services. The passphrase and user id come from
  /// Keystore-backed storage and are generated on first launch.
  static Future<AppServices> bootstrap({
    required AppFlavor flavor,
    SecureStore? secureStore,
  }) async {
    final store = secureStore ?? SecureStore();
    final passphrase = await store.dbPassphrase();
    final userId = await store.userId();

    final db = AppDatabase(openEncryptedConnection(passphrase: passphrase));
    return _wire(
      db: db,
      userId: userId,
      store: store,
      flavor: flavor,
      identity: FirebaseIdentityRepository(),
      license: FirestoreLicenseRepository(secureStore: store),
      fees: FirestoreFeeScheduleRepository(secureStore: store),
      nudgeNotifier: CompositeNudgeNotifier([
        FlutterNudgeNotifier(),
        OverlayNudgeNotifier(
          channel: const MethodChannel(CaptureBridge.methodChannelName),
          // The app is already in front of the user; a card over it
          // would only get in the way.
          isSuppressed: () =>
              WidgetsBinding.instance.lifecycleState ==
              AppLifecycleState.resumed,
        ),
      ]),
    );
  }

  /// Wires services around an already-open database — used by tests with
  /// an in-memory executor.
  static Future<AppServices> forDatabase({
    required AppDatabase db,
    required String userId,
    required SecureStore secureStore,
    CaptureBridge? captureBridge,
    AiProvider? aiProvider,
    ChatProvider? chatProvider,
    BiometricAuthenticator? biometrics,
    DeepLinkSource? deepLinkSource,
    IdentityRepository? identity,
    LicenseRepository? license,
    FeeScheduleRepository? fees,
    ReminderService? reminderScheduler,
    NudgeNotifier? nudgeNotifier,
    AppFlavor flavor = AppFlavor.development,
  }) => _wire(
    db: db,
    userId: userId,
    store: secureStore,
    captureBridge: captureBridge,
    aiProvider: aiProvider,
    chatProvider: chatProvider,
    biometrics: biometrics,
    deepLinkSource: deepLinkSource,
    identity: identity,
    license: license,
    fees: fees,
    reminderScheduler: reminderScheduler,
    nudgeNotifier: nudgeNotifier,
    flavor: flavor,
  );

  static Future<AppServices> _wire({
    required AppDatabase db,
    required String userId,
    required SecureStore store,
    required AppFlavor flavor,
    CaptureBridge? captureBridge,
    AiProvider? aiProvider,
    ChatProvider? chatProvider,
    BiometricAuthenticator? biometrics,
    DeepLinkSource? deepLinkSource,
    IdentityRepository? identity,
    LicenseRepository? license,
    FeeScheduleRepository? fees,
    ReminderService? reminderScheduler,
    NudgeNotifier? nudgeNotifier,
  }) async {
    // The capture pipeline is built by `CaptureCore`, the same wiring
    // the background entrypoint uses, so the two cannot drift apart.
    final feeRepo = fees ?? MemoryFeeScheduleRepository();
    final core = await CaptureCore.create(
      db: db,
      userId: userId,
      fees: feeRepo,
      nudgeNotifier: nudgeNotifier,
    );
    final accounts = core.accounts;
    final categories = core.categories;
    final transactions = core.transactions;
    final rawCaptures = core.rawCaptures;
    final budgetPeriods = core.budgetPeriods;
    final overallBudgets = OverallBudgetRepository(db, userId: userId);
    final transfers = TransferRepository(
      db,
      userId: userId,
      budgetPeriods: budgetPeriods,
    );
    final payees = PayeeRepository(db, userId: userId);
    final labels = LabelRepository(db, userId: userId);
    final settings = core.settings;
    final reminderSettings = ReminderSettingsRepository(settings);
    final reminders =
        reminderScheduler ??
        ReminderScheduler(
          settingsRepository: reminderSettings,
          hasLoggedToday: transactions.hasLoggedToday,
        );
    await reminders.init();
    transactions.onTransactionLogged = () {
      unawaited(reminders.onActivityLogged());
    };
    unawaited(reminders.reschedule(await reminderSettings.load()));
    final nudgeSettings = core.nudgeSettings;
    final captureNudger = core.captureNudger;
    final customSenders = core.customSenders;
    final merchantCategoryRules = core.merchantCategoryRules;
    final savingsGoals = SavingsGoalRepository(
      db,
      userId: userId,
      transactions: transactions,
      transfers: transfers,
      accounts: accounts,
      budgetPeriods: budgetPeriods,
    );
    final heldFunds = HeldFundRepository(
      db,
      userId: userId,
      transactions: transactions,
    );
    final wishlist = WishlistRepository(
      db,
      userId: userId,
      transactions: transactions,
      savingsGoals: savingsGoals,
      budgetPeriods: budgetPeriods,
    );
    final shoppingTrips = ShoppingTripRepository(
      db,
      userId: userId,
      transactions: transactions,
      wishlist: wishlist,
      budgetPeriods: budgetPeriods,
    );
    final categoryEnvelopes = CategoryEnvelopeService(
      categories: categories,
      budgetPeriods: budgetPeriods,
      transactions: transactions,
    );

    // Day-one seeds (plan §6.2): categories and the default Airtel Money
    // account. Both are no-ops after the first launch.
    await categories.ensureSeeds();
    await accounts.ensureDefaultAccount();
    await budgetPeriods.ensureSchedule();
    await budgetPeriods.ensurePeriodContaining(DateTime.now());

    final registry = core.registry;
    final merchantCategorizer = core.merchantCategorizer;
    final identityRepo = identity ?? FirebaseIdentityRepository();
    final licenseRepo =
        license ?? FirestoreLicenseRepository(secureStore: store);
    final captureService = core.captureService;
    final bridge = captureBridge ?? CaptureBridge();
    final ai = aiProvider ?? AnthropicClaudeProvider(secureStore: store);
    final chat = chatProvider ?? AnthropicChatProvider(secureStore: store);
    final financeChatService = FinanceChatService(
      provider: chat,
      transactions: transactions,
      accounts: accounts,
      categories: categories,
      budgetPeriods: budgetPeriods,
    );
    final backupService = BackupService(
      transactions: transactions,
      accounts: accounts,
      categories: categories,
      overallBudgets: overallBudgets,
      payees: payees,
      labels: labels,
      transfers: transfers,
      savingsGoals: savingsGoals,
      wishlist: wishlist,
      budgetPeriods: budgetPeriods,
    );
    final budgetImportService = BudgetImportService(
      db: db,
      transactions: transactions,
      categories: categories,
      accounts: accounts,
      budgetPeriods: budgetPeriods,
    );
    final dataResetService = DataResetService(
      db: db,
      settings: settings,
      categories: categories,
      accounts: accounts,
      budgetPeriods: budgetPeriods,
    );

    return AppServices._(
      db: db,
      userId: userId,
      flavor: flavor,
      secureStore: store,
      accounts: accounts,
      categories: categories,
      transactions: transactions,
      transfers: transfers,
      rawCaptures: rawCaptures,
      overallBudgets: overallBudgets,
      budgetPeriods: budgetPeriods,
      payees: payees,
      labels: labels,
      settings: settings,
      reminderSettings: reminderSettings,
      reminderScheduler: reminders,
      nudgeSettings: nudgeSettings,
      captureNudger: captureNudger,
      nudgePermission: NudgePermission(
        settings: settings,
        nudgeSettings: nudgeSettings,
        reminders: reminders,
      ),
      customSenders: customSenders,
      merchantCategoryRules: merchantCategoryRules,
      savingsGoals: savingsGoals,
      heldFunds: heldFunds,
      wishlist: wishlist,
      shoppingTrips: shoppingTrips,
      categoryEnvelopes: categoryEnvelopes,
      appLock: AppLockRepository(
        secureStore: store,
        settings: settings,
        biometrics: biometrics ?? LocalAuthBiometrics(),
      ),
      identity: identityRepo,
      license: licenseRepo,
      fees: feeRepo,
      registry: registry,
      merchantCategorizer: merchantCategorizer,
      captureService: captureService,
      smsSync: SmsSyncService(
        bridge: bridge,
        captureService: captureService,
        registry: registry,
        settings: settings,
      ),
      voicePipeline: VoicePipeline(
        aiProvider: ai,
        rawCaptures: rawCaptures,
        transactions: transactions,
        accounts: accounts,
        categories: categories,
        budgetPeriods: budgetPeriods,
      ),
      aiProvider: ai,
      chatProvider: chat,
      financeChat: financeChatService,
      backupService: backupService,
      budgetImportService: budgetImportService,
      dataResetService: dataResetService,
      captureBridge: bridge,
      deepLinkSource: CompositeDeepLinkSource([
        deepLinkSource ?? AppLinksSource(),
        reminders,
      ]),
    );
  }

  final AppDatabase db;
  final String userId;
  final AppFlavor flavor;
  final SecureStore secureStore;
  final AccountRepository accounts;
  final CategoryRepository categories;
  final TransactionRepository transactions;
  final TransferRepository transfers;
  final RawCaptureRepository rawCaptures;
  final OverallBudgetRepository overallBudgets;
  final BudgetPeriodRepository budgetPeriods;
  final PayeeRepository payees;
  final LabelRepository labels;
  final SettingsRepository settings;
  final ReminderSettingsRepository reminderSettings;
  final ReminderService reminderScheduler;
  final NudgeSettingsRepository nudgeSettings;
  final CaptureNudger captureNudger;
  final NudgePermission nudgePermission;
  final CustomSenderRepository customSenders;
  final MerchantCategoryRuleRepository merchantCategoryRules;
  final SavingsGoalRepository savingsGoals;
  final HeldFundRepository heldFunds;
  final WishlistRepository wishlist;
  final ShoppingTripRepository shoppingTrips;
  final CategoryEnvelopeService categoryEnvelopes;
  final AppLockRepository appLock;
  final IdentityRepository identity;
  final LicenseRepository license;
  final FeeScheduleRepository fees;
  final ParserRegistry registry;
  final MerchantCategorizer merchantCategorizer;
  final CaptureService captureService;
  final SmsSyncService smsSync;
  final VoicePipeline voicePipeline;
  final AiProvider aiProvider;
  final ChatProvider chatProvider;
  final FinanceChatService financeChat;
  final BackupService backupService;
  final BudgetImportService budgetImportService;
  final DataResetService dataResetService;
  final CaptureBridge captureBridge;
  final DeepLinkSource deepLinkSource;

  Future<void> dispose() async {
    await smsSync.dispose();
    await appLock.dispose();
    await identity.dispose();
    await reminderScheduler.dispose();
    await captureNudger.dispose();
    await db.close();
  }
}
