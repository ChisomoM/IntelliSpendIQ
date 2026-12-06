/// Direction of money movement relative to the owning account.
enum TxDirection {
  debit,
  credit;

  static TxDirection fromName(String name) =>
      TxDirection.values.firstWhere((e) => e.name == name);
}

/// Where a transaction came from.
enum TxSource {
  manual,
  sms,
  notification,
  voice;

  static TxSource fromName(String name) =>
      TxSource.values.firstWhere((e) => e.name == name);
}

/// Lifecycle status of a transaction.
enum TxStatus {
  confirmed,
  needsReview,
  duplicateSuspect,

  /// Recorded but not yet paid — "mark as paid" left unchecked.
  /// Excluded from spend/income totals until confirmed.
  planned;

  static const Map<TxStatus, String> _names = {
    confirmed: 'confirmed',
    needsReview: 'needs_review',
    duplicateSuspect: 'duplicate_suspect',
    planned: 'planned',
  };

  String get dbName => _names[this]!;

  static TxStatus fromDbName(String name) =>
      _names.entries.firstWhere((e) => e.value == name).key;
}

/// Channel a raw capture arrived through.
enum CaptureChannel {
  smsInbox,
  notification,
  voiceTranscript;

  static const Map<CaptureChannel, String> _names = {
    smsInbox: 'sms_inbox',
    notification: 'notification',
    voiceTranscript: 'voice_transcript',
  };

  String get dbName => _names[this]!;

  static CaptureChannel fromDbName(String name) =>
      _names.entries.firstWhere((e) => e.value == name).key;
}

/// Parse lifecycle of a raw capture.
enum ParseStatus {
  pending,
  parsed,
  failed,
  ignored;

  static ParseStatus fromName(String name) =>
      ParseStatus.values.firstWhere((e) => e.name == name);
}

/// Account types supported by the schema (D07).
enum AccountType {
  cash,
  bank,
  mobileMoney,
  card,

  /// The hidden account type backing a savings goal's real balance —
  /// see `Account.linkedGoalId`. Never offered in a normal account
  /// type picker.
  savingsGoal;

  static const Map<AccountType, String> _names = {
    cash: 'cash',
    bank: 'bank',
    mobileMoney: 'mobile_money',
    card: 'card',
    savingsGoal: 'savings_goal',
  };

  String get dbName => _names[this]!;

  static AccountType fromDbName(String name) =>
      _names.entries.firstWhere((e) => e.value == name).key;
}

/// Whether a category tracks spending or income.
enum CategoryType {
  expense,
  income;

  static const Map<CategoryType, String> _names = {
    expense: 'expense',
    income: 'income',
  };

  String get dbName => _names[this]!;

  static CategoryType fromDbName(String name) =>
      _names.entries.firstWhere((e) => e.value == name).key;
}

/// Whether an income category envelope for a period has actually been
/// received yet.
enum IncomeStatus {
  paid,
  unpaid;

  static const Map<IncomeStatus, String> _names = {
    paid: 'paid',
    unpaid: 'unpaid',
  };

  String get dbName => _names[this]!;

  static IncomeStatus fromDbName(String name) =>
      _names.entries.firstWhere((e) => e.value == name).key;
}

/// Where a period's overall spending plan comes from.
enum BudgetSource {
  /// Set by hand via [BudgetPeriod.overallAmountMinor].
  manual,

  /// Sum of this period's paid income envelopes only.
  incomeActual,

  /// Sum of this period's paid + unpaid income envelopes.
  incomeProvisional;

  static const Map<BudgetSource, String> _names = {
    manual: 'manual',
    incomeActual: 'income_actual',
    incomeProvisional: 'income_provisional',
  };

  String get dbName => _names[this]!;

  static BudgetSource fromDbName(String name) =>
      _names.entries.firstWhere((e) => e.value == name).key;
}

/// Lifecycle of a [SavingsGoal]. A goal stays `active` through every
/// contribution, withdrawal, and partial spend; `completed` and
/// `abandoned` are terminal states the user chooses explicitly — the
/// goal is never flipped into either automatically.
enum GoalStatus {
  active,
  completed,
  abandoned;

  static const Map<GoalStatus, String> _names = {
    active: 'active',
    completed: 'completed',
    abandoned: 'abandoned',
  };

  String get dbName => _names[this]!;

  static GoalStatus fromDbName(String name) =>
      _names.entries.firstWhere((e) => e.value == name).key;
}

/// Which way money moved on a [SavingsGoalEntry]: `contribution` earmarks
/// money from a real account toward a goal; `withdrawal` releases it
/// again, either back to the account (a plain take-back) or against a
/// linked purchase (see [SavingsGoalEntry.linkedTransactionId]).
enum GoalEntryKind {
  contribution,
  withdrawal;

  static const Map<GoalEntryKind, String> _names = {
    contribution: 'contribution',
    withdrawal: 'withdrawal',
  };

  String get dbName => _names[this]!;

  static GoalEntryKind fromDbName(String name) =>
      _names.entries.firstWhere((e) => e.value == name).key;
}

/// Lifecycle of a [HeldFund] — open while any of it is still owed back,
/// settled once it's all been returned.
enum HeldFundStatus {
  open,
  settled;

  static const Map<HeldFundStatus, String> _names = {
    open: 'open',
    settled: 'settled',
  };

  String get dbName => _names[this]!;

  static HeldFundStatus fromDbName(String name) =>
      _names.entries.firstWhere((e) => e.value == name).key;
}

/// Which way money moved on a [HeldFundEntry]: `received` is money
/// arriving that isn't the user's; `returned` is paying it back.
enum HeldFundEntryKind {
  received,
  returned;

  static const Map<HeldFundEntryKind, String> _names = {
    received: 'received',
    returned: 'returned',
  };

  String get dbName => _names[this]!;

  static HeldFundEntryKind fromDbName(String name) =>
      _names.entries.firstWhere((e) => e.value == name).key;
}

/// How successive budget periods are generated for a user.
enum BudgetCadence {
  /// 1st of the month → 1st of next month (default).
  calendarMonth,

  /// Same day each month → same day next month (e.g. payday on the 25th).
  payday,

  weekly,
  biweekly,
  everyFourWeeks,

  /// One-off or irregular ranges; periods are created manually.
  custom;

  static const Map<BudgetCadence, String> _names = {
    calendarMonth: 'calendar_month',
    payday: 'payday',
    weekly: 'weekly',
    biweekly: 'biweekly',
    everyFourWeeks: 'every_four_weeks',
    custom: 'custom',
  };

  String get dbName => _names[this]!;

  static BudgetCadence fromDbName(String name) =>
      _names.entries.firstWhere((e) => e.value == name).key;
}
