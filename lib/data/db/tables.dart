import 'package:drift/drift.dart';

/// Sync-ready columns shared by every table (plan §6.1). Sync is
/// deferred (D37) but the columns exist from day one so onboarding a
/// backend later needs no schema migration. Timestamps are ISO-8601 UTC
/// strings; `updated_at` becomes the LWW field when sync lands (D35).
abstract class SyncedTable extends Table {
  TextColumn get id => text()();
  TextColumn get userId => text()();
  TextColumn get createdAt => text()();
  TextColumn get updatedAt => text()();
  TextColumn get deletedAt => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('AccountRow')
class Accounts extends SyncedTable {
  TextColumn get name => text()();

  /// `cash` | `bank` | `mobile_money` | `card`
  TextColumn get type => text()();
  TextColumn get currency => text().withDefault(const Constant('ZMW'))();
  BoolColumn get isDefault => boolean().withDefault(const Constant(false))();

  /// Parser provider key this account captures from,
  /// e.g. `airtel_money` | `mtn_momo` | `stan_chart`.
  TextColumn get providerKey => text().nullable()();

  /// A manually-set balance checkpoint, in ngwee. SMS delivery isn't
  /// reliable enough to treat a reported balance as ground truth, so
  /// this only moves when the user explicitly sets it — the app's
  /// displayed balance is this figure plus every transaction/transfer
  /// recorded against the account since [balanceAsOf].
  IntColumn get balanceMinor => integer().nullable()();

  /// When [balanceMinor] was set. Null means no checkpoint has ever
  /// been set, so the displayed balance sums the account's entire
  /// transaction history instead.
  TextColumn get balanceAsOf => text().nullable()();

  /// Set only on the hidden account backing a [SavingsGoals] row's real
  /// balance. Excluded from every normal account list/picker — see
  /// `AccountRepository.getAll`/`watchAll` — so it never appears
  /// alongside the user's own accounts; only `SavingsGoalRepository`
  /// moves money into or out of it, via real [Transfers].
  TextColumn get linkedGoalId => text().nullable()();
}

@DataClassName('CategoryRow')
class Categories extends SyncedTable {
  TextColumn get name => text()();
  TextColumn get icon => text().nullable()();
  TextColumn get color => text().nullable()();
  TextColumn get parentId => text().nullable()();
  BoolColumn get isSystem => boolean().withDefault(const Constant(false))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  /// `expense` | `income`.
  TextColumn get categoryType =>
      text().withDefault(const Constant('expense'))();

  /// Standing template for new budget periods (expense limit or income
  /// plan), in ngwee. Live envelopes for a given period live in
  /// [CategoryBudgets]; this column seeds new periods and the Categories
  /// editor.
  IntColumn get budgetedAmountMinor => integer().nullable()();
}

@DataClassName('TransactionRow')
@TableIndex(name: 'idx_tx_user_date', columns: {#userId, #transactedAt})
@TableIndex(name: 'idx_tx_user_status', columns: {#userId, #status})
@TableIndex(
  name: 'idx_tx_fuzzy',
  columns: {#amountMinor, #merchant, #transactedAt},
)
class Transactions extends SyncedTable {
  TextColumn get accountId => text()();
  TextColumn get categoryId => text().nullable()();

  /// Absolute amount in ngwee (D60).
  IntColumn get amountMinor => integer()();
  TextColumn get currency => text().withDefault(const Constant('ZMW'))();

  /// `debit` | `credit`
  TextColumn get direction => text()();
  TextColumn get merchant => text().nullable()();
  TextColumn get description => text().nullable()();
  TextColumn get transactedAt => text()();

  /// `manual` | `sms` | `notification` | `voice`
  TextColumn get source => text()();
  RealColumn get confidence => real().nullable()();

  /// `confirmed` | `needs_review` | `duplicate_suspect`
  TextColumn get status => text()();
  TextColumn get rawCaptureId => text().nullable()();
  TextColumn get idempotencyKey => text().unique()();
  TextColumn get duplicateOfId => text().nullable()();

  /// `cash` | `mobile_money` | `card` | `bank` | …
  TextColumn get paymentMethod => text().nullable()();

  /// Provider TID / bank reference.
  TextColumn get externalRef => text().nullable()();
  TextColumn get metadataJson => text().nullable()();

  /// Path to a receipt photo copied into app-local storage, if attached.
  TextColumn get receiptPath => text().nullable()();

  /// Structured payee, when one was picked rather than left as free
  /// text in [merchant]/[description].
  TextColumn get payeeId => text().nullable()();

  /// Set when the user says "not a transfer" on a suggested transfer
  /// pairing, so the same two legs stop being re-suggested. Never
  /// cleared back to null.
  TextColumn get transferDismissedAt => text().nullable()();

  /// The [BudgetPeriods] row this transaction belongs to, resolved once
  /// at creation time. Explicit rather than inferred from [transactedAt]
  /// falling inside a period's date range, so editing a transaction's
  /// date never silently reassigns it to a different cycle. Nullable
  /// only because rows created before this column existed may not have
  /// been backfilled yet.
  TextColumn get periodId => text().nullable()();

  /// The [HeldFunds] row this transaction belongs to, when it is either
  /// the receipt of money held for someone else or the settlement
  /// paying it back. When set, every total/spend/income query across
  /// the app must exclude it — see `TransactionRepository`'s aggregate
  /// queries — so holding or returning someone else's money never
  /// inflates the user's own income or spend.
  TextColumn get heldFundId => text().nullable()();
}

/// A structured payee, selectable on the expense form as an
/// alternative to the free-text merchant field.
@DataClassName('PayeeRow')
class Payees extends SyncedTable {
  TextColumn get name => text()();
}

/// A tag attachable to any number of transactions, for cross-cutting
/// grouping beyond category (e.g. "Work trip", "Tax deductible").
@DataClassName('LabelRow')
class Labels extends SyncedTable {
  TextColumn get name => text()();
  TextColumn get color => text().nullable()();
}

/// Many-to-many link between transactions and labels. Not a
/// [SyncedTable] — a join row has no lifecycle of its own beyond
/// existing or not.
class TransactionLabels extends Table {
  TextColumn get transactionId => text()();
  TextColumn get labelId => text()();

  @override
  Set<Column<Object>> get primaryKey => {transactionId, labelId};
}

/// Overall monthly spending budget — independent of per-category
/// budget envelopes on [Categories]. Category limits allocate under
/// this total; they do not define it.
///
/// Legacy rows use [period] as `YYYY-MM`. New budget periods store the
/// overall amount on [BudgetPeriods] instead; this table remains for
/// migration and older backups.
@DataClassName('OverallBudgetRow')
class OverallBudgets extends SyncedTable {
  /// Month key `YYYY-MM`.
  TextColumn get period => text()();

  /// Total monthly budget in ngwee.
  IntColumn get amountMinor => integer()();

  /// Whether next month defaults from this budget.
  BoolColumn get carryOver => boolean().withDefault(const Constant(true))();

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {userId, period},
  ];
}

/// How the user generates successive budget periods (calendar month,
/// payday cycle, weekly, …). One active schedule per user for now.
@DataClassName('BudgetScheduleRow')
class BudgetSchedules extends SyncedTable {
  /// See [BudgetCadence.dbName].
  TextColumn get cadence => text()();

  /// Day of month for payday cadence (1–31).
  IntColumn get anchorDay => integer().nullable()();

  /// Local `YYYY-MM-DD` anchor for biweekly / every-four-weeks.
  TextColumn get anchorDate => text().nullable()();

  /// `DateTime` weekday (1=Mon…7=Sun) for weekly cadence.
  IntColumn get startWeekday => integer().nullable()();
}

/// One concrete budget window. Half-open `[startAt, endAt)` UTC ISO.
@DataClassName('BudgetPeriodRow')
@TableIndex(name: 'idx_budget_period_bounds', columns: {#userId, #startAt})
class BudgetPeriods extends SyncedTable {
  TextColumn get scheduleId => text()();
  TextColumn get startAt => text()();
  TextColumn get endAt => text()();

  /// Display label `DD/MM/YYYY – DD/MM/YYYY`.
  TextColumn get label => text()();

  /// Overall spending plan for this period, in ngwee. Manually set unless
  /// [budgetSource] says otherwise, in which case it holds the last
  /// computed value for display/export convenience.
  IntColumn get overallAmountMinor => integer().nullable()();

  BoolColumn get carryOver => boolean().withDefault(const Constant(true))();

  /// `manual` | `income_actual` | `income_provisional`. When not
  /// `manual`, [overallAmountMinor] is derived from this period's income
  /// categories (paid-only, or paid+unpaid) instead of being set by hand.
  TextColumn get budgetSource => text().withDefault(const Constant('manual'))();

  /// True once the user has moved this period's start or end away from
  /// where the schedule's rule put it. Only these periods override the
  /// rule when working out which cycle holds a date; the rest are
  /// regenerated from the rule as before, so changing the rule still
  /// takes effect on periods nobody touched.
  BoolColumn get datesAdjusted =>
      boolean().withDefault(const Constant(false))();

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {userId, startAt, endAt},
  ];
}

/// Per-period category envelope (expense limit or income plan).
@DataClassName('CategoryBudgetRow')
class CategoryBudgets extends SyncedTable {
  TextColumn get periodId => text()();
  TextColumn get categoryId => text()();
  IntColumn get amountMinor => integer()();

  /// `paid` | `unpaid`. Only meaningful for income-type categories — an
  /// income envelope for this period hasn't (or has) actually been
  /// received yet. Null for expense envelopes.
  TextColumn get status => text().nullable()();

  /// The [Transactions] row backing a `paid` income envelope, created
  /// when the user marks it paid. Cleared (not deleted) when the user
  /// marks it unpaid again — the transaction stays in the ledger as
  /// history, just no longer linked to this envelope.
  TextColumn get transactionId => text().nullable()();

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {userId, periodId, categoryId},
  ];
}

/// Money moved between two of the user's own accounts — e.g. a bank
/// withdrawal into mobile money. Recorded as its own entity rather
/// than as a debit + credit transaction pair, so it never counts
/// toward spend or income totals: the two originating transaction
/// legs are soft-deleted once linked into one of these.
@DataClassName('TransferRow')
class Transfers extends SyncedTable {
  TextColumn get fromAccountId => text()();
  TextColumn get toAccountId => text()();

  /// Absolute amount in ngwee (D60).
  IntColumn get amountMinor => integer()();
  TextColumn get transactedAt => text()();
  TextColumn get note => text().nullable()();

  /// The two transaction legs this transfer was linked from, if any —
  /// kept for audit trail (both are soft-deleted, not removed).
  TextColumn get fromTransactionId => text().nullable()();
  TextColumn get toTransactionId => text().nullable()();
}

/// A named savings target (D-goals). Never holds real money itself —
/// see [SavingsGoalEntries] — so it needs no `balanceMinor`/`currency`
/// of its own the way [Accounts] does.
@DataClassName('SavingsGoalRow')
class SavingsGoals extends SyncedTable {
  TextColumn get name => text()();

  /// The amount being saved toward, in ngwee.
  IntColumn get targetMinor => integer()();
  TextColumn get targetDate => text().nullable()();

  /// Account a contribution sheet defaults to picking from.
  TextColumn get defaultAccountId => text().nullable()();

  /// `active` | `completed` | `abandoned`.
  TextColumn get status => text().withDefault(const Constant('active'))();

  /// The hidden [Accounts] row that actually holds this goal's saved
  /// money — see [Accounts.linkedGoalId]. Nullable only for rows
  /// created before this existed; `SavingsGoalRepository` creates one
  /// lazily on first use for those.
  TextColumn get accountId => text().nullable()();
}

/// A contribution into or withdrawal out of a [SavingsGoals] row's
/// earmark. Kept separate from [Transactions] for the same reason
/// [Transfers] is: contributing to a goal is not spend, and a plain
/// withdrawal back out is not income — see [SavingsGoal] doc comment.
@DataClassName('SavingsGoalEntryRow')
@TableIndex(name: 'idx_goal_entry_goal', columns: {#goalId})
class SavingsGoalEntries extends SyncedTable {
  TextColumn get goalId => text()();
  TextColumn get accountId => text()();

  /// Absolute amount in ngwee; [kind] carries the direction.
  IntColumn get amountMinor => integer()();

  /// `contribution` | `withdrawal`.
  TextColumn get kind => text()();
  TextColumn get transactedAt => text()();
  TextColumn get note => text().nullable()();

  /// The [Transactions] row this withdrawal funded, when it's the
  /// goal-funded portion of a real purchase rather than a plain
  /// take-back.
  TextColumn get linkedTransactionId => text().nullable()();

  /// The real [Transfers] row that actually moved this contribution's
  /// (or plain withdrawal's) money between [accountId] and the goal's
  /// hidden account. Null for the goal-funded portion of a purchase —
  /// that leg moves no money of its own, [linkedTransactionId] already
  /// covers it.
  TextColumn get linkedTransferId => text().nullable()();
}

/// Money that arrived in one of the user's own accounts but isn't
/// theirs — someone handed it over to hold or pass on. Unlike
/// [SavingsGoals], no money actually moves: the cash stays exactly
/// where it physically is, so [Accounts] balances stay honest. This is
/// purely a liability ledger — see [HeldFundEntries] and
/// [Transactions.heldFundId] for how a transaction is excluded from
/// the user's own income/spend once it's tagged against one of these.
@DataClassName('HeldFundRow')
class HeldFunds extends SyncedTable {
  /// Free text — who the money belongs to. No contacts integration.
  TextColumn get personLabel => text()();

  /// Which real account the money is physically sitting in (or, once
  /// settled, was paid back out of).
  TextColumn get accountId => text()();
  TextColumn get note => text().nullable()();

  /// `open` | `settled`.
  TextColumn get status => text().withDefault(const Constant('open'))();
}

/// One movement against a [HeldFunds] row — money received on its
/// behalf, or money returned. Kept separate from [Transactions] the
/// same way [SavingsGoalEntries] is: "how much is still held" is
/// always a sum over entries, never a mutable counter that could drift.
@DataClassName('HeldFundEntryRow')
@TableIndex(name: 'idx_held_fund_entry_fund', columns: {#heldFundId})
class HeldFundEntries extends SyncedTable {
  TextColumn get heldFundId => text()();

  /// Absolute amount in ngwee; [kind] carries the direction.
  IntColumn get amountMinor => integer()();

  /// `received` | `returned`.
  TextColumn get kind => text()();
  TextColumn get transactedAt => text()();
  TextColumn get note => text().nullable()();

  /// The real [Transactions] row this entry corresponds to — the
  /// inbound credit for a `received` entry, or the outbound debit for
  /// a `returned` one — when the movement was captured as a real
  /// transaction rather than handed over in cash.
  TextColumn get linkedTransactionId => text().nullable()();
}

/// Something the user wants but hasn't committed to — no budget, no
/// savings goal, no money moved. See [SavingsGoals] for the same
/// "computed, not mutable" philosophy; here it's status that's derived
/// (from [linkedGoalId]/[purchasedAt]) rather than stored, so it can't
/// drift from what actually happened to the item.
@DataClassName('WishlistItemRow')
class WishlistItems extends SyncedTable {
  TextColumn get name => text()();

  /// What the user thinks it costs, in ngwee. Nullable — capturing the
  /// idea shouldn't require knowing the price yet.
  IntColumn get estimatedPriceMinor => integer().nullable()();

  /// What was actually paid, set once [purchasedAt] is set.
  IntColumn get actualPriceMinor => integer().nullable()();

  /// Free text: where the user saw it.
  TextColumn get seenAt => text().nullable()();
  TextColumn get productUrl => text().nullable()();
  TextColumn get note => text().nullable()();

  /// The [SavingsGoals] row this item was converted into, if any.
  TextColumn get linkedGoalId => text().nullable()();

  /// The [Transactions] row this item was bought as, if any.
  TextColumn get linkedTransactionId => text().nullable()();

  /// Non-null once the item has been bought.
  TextColumn get purchasedAt => text().nullable()();
}

/// One photo attached to a [WishlistItems] row. Not a [SyncedTable] —
/// same reasoning as [TransactionLabels]: removing a photo removes it
/// outright, it has no lifecycle of its own beyond existing or not.
@DataClassName('WishlistItemPhotoRow')
@TableIndex(name: 'idx_wishlist_photo_item', columns: {#wishlistItemId})
class WishlistItemPhotos extends Table {
  TextColumn get id => text()();
  TextColumn get wishlistItemId => text()();

  /// App-local file path, same convention as [Transactions.receiptPath].
  TextColumn get path => text()();

  /// Display order; the lowest also serves as the item's cover thumbnail.
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  TextColumn get createdAt => text()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// One shopping trip: a focused session of buying things from the plan.
/// At most one is `active` at a time (enforced by the repository, not
/// the schema). Planned transactions are only ever touched at checkout,
/// so abandoning a trip leaves the ledger exactly as it was.
@DataClassName('ShoppingTripRow')
class ShoppingTrips extends SyncedTable {
  /// The [BudgetPeriods] row the trip's envelopes are measured against,
  /// fixed when the trip starts.
  TextColumn get periodId => text()();

  /// `active` | `completed` | `cancelled`.
  TextColumn get status => text().withDefault(const Constant('active'))();
  TextColumn get startedAt => text()();
  TextColumn get finishedAt => text().nullable()();
}

/// One line on a trip. Quantity and the edited price live here, not on
/// the transaction: checkout writes only the total (and a "3 × K20"
/// note) back to the ledger.
@DataClassName('ShoppingTripItemRow')
@TableIndex(name: 'idx_trip_item_trip', columns: {#tripId})
class ShoppingTripItems extends SyncedTable {
  TextColumn get tripId => text()();

  /// `planned` | `wishlist` | `impulse`. Where the line came from, so
  /// "impulse" means exactly "was not on the list" and cannot drift.
  TextColumn get kind => text()();

  /// The [Transactions] row this line is for. For a planned line it is
  /// the existing planned transaction, set when the trip starts. For
  /// other lines it is set at checkout, as a link back to what was
  /// created.
  TextColumn get transactionId => text().nullable()();
  TextColumn get wishlistItemId => text().nullable()();
  TextColumn get name => text()();
  TextColumn get categoryId => text().nullable()();

  /// What the plan said one unit costs, in ngwee. Null for impulse
  /// lines.
  IntColumn get plannedPriceMinor => integer().nullable()();
  IntColumn get unitPriceMinor => integer()();
  IntColumn get quantity => integer().withDefault(const Constant(1))();
  BoolColumn get inCart => boolean().withDefault(const Constant(false))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

/// A user-added SMS sender ID routed to an existing provider parser —
/// e.g. a bank that sends alerts from a shortcode the built-in parser
/// doesn't already recognize.
@DataClassName('CustomSenderRow')
class CustomSenderIds extends SyncedTable {
  /// Which provider parser this sender's messages should route to,
  /// e.g. `airtel_money` | `mtn_momo` | `stan_chart`.
  TextColumn get providerKey => text()();

  /// Normalized via `Ids.normalizeSender` before storage.
  TextColumn get senderId => text()();

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {userId, senderId},
  ];
}

/// A learned merchant → category mapping. Seeded implicitly the first
/// time a user recategorizes a transaction from a given merchant
/// (`MerchantCategorizer.learnFrom`); every later capture from that
/// same normalized merchant is auto-categorized from this row instead
/// of falling through to the static keyword rules.
@DataClassName('MerchantCategoryRuleRow')
class MerchantCategoryRules extends SyncedTable {
  /// Via `DedupeService.normalizeMerchant` — the same normalization
  /// fuzzy dedupe already uses, so one merchant maps to one key however
  /// its casing/punctuation varies message to message.
  TextColumn get normalizedMerchant => text()();
  TextColumn get categoryId => text()();

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {userId, normalizedMerchant},
  ];
}

@DataClassName('RawCaptureRow')
@TableIndex(name: 'idx_raw_hash', columns: {#contentHash})
@TableIndex(name: 'idx_raw_status', columns: {#userId, #parseStatus})
class RawCaptures extends SyncedTable {
  /// `sms_inbox` | `notification` | `voice_transcript`
  TextColumn get sourceChannel => text()();

  /// SMS address or notification package.
  TextColumn get sender => text().nullable()();

  /// The captured text. Never dropped (D23).
  TextColumn get body => text()();
  TextColumn get receivedAt => text()();

  /// Native SMS `_id`, for backfill dedupe.
  TextColumn get androidSmsId => text().nullable()();
  TextColumn get packageName => text().nullable()();

  /// `pending` | `parsed` | `failed` | `ignored`
  TextColumn get parseStatus => text().withDefault(const Constant('pending'))();
  TextColumn get parserKey => text().nullable()();
  TextColumn get error => text().nullable()();
  TextColumn get parsedTransactionId => text().nullable()();
  TextColumn get contentHash => text()();
}

/// Small local key-value store for non-secret app state (backfill
/// watermark, onboarding flags). Secrets live in the Keystore-backed
/// secure storage, never here.
@DataClassName('SettingRow')
class Settings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}
