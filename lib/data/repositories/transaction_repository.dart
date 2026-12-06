import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:equatable/equatable.dart';
import 'package:intellispendiq/core/ids.dart';
import 'package:intellispendiq/core/money.dart';
import 'package:intellispendiq/core/time.dart';
import 'package:intellispendiq/data/db/app_database.dart';
import 'package:intellispendiq/domain/models/enums.dart';
import 'package:intellispendiq/domain/models/transaction.dart';
import 'package:intellispendiq/domain/models/transaction_draft.dart';

/// A category's spend within one period, for reports and budgets.
///
/// Equatable so cubit states holding these compare by value and do not
/// emit spurious rebuilds.
/// One cell of a cycle's category breakdown: the total of the
/// confirmed or planned transactions of one direction in one category.
class CategoryPeriodTotal extends Equatable {
  const CategoryPeriodTotal({
    required this.categoryId,
    required this.direction,
    required this.status,
    required this.totalMinor,
  });

  /// Null for transactions with no category.
  final String? categoryId;
  final TxDirection direction;
  final TxStatus status;
  final int totalMinor;

  @override
  List<Object?> get props => [categoryId, direction, status, totalMinor];
}

class CategorySpend extends Equatable {
  const CategorySpend({
    required this.categoryId,
    required this.categoryName,
    required this.spentMinor,
  });

  final String? categoryId;
  final String categoryName;
  final int spentMinor;

  @override
  List<Object?> get props => [categoryId, categoryName, spentMinor];
}

/// Confirmed debit spend for one local calendar day, for the Reports
/// calendar heatmap.
class DailySpend extends Equatable {
  const DailySpend({required this.date, required this.spentMinor});

  /// Local midnight of the day this total covers.
  final DateTime date;
  final int spentMinor;

  @override
  List<Object?> get props => [date, spentMinor];
}

/// Confirmed debit spend for one month, for the Reports trend chart.
class MonthSpend extends Equatable {
  const MonthSpend({required this.period, required this.spentMinor});

  /// Month key, `YYYY-MM`.
  final String period;
  final int spentMinor;

  @override
  List<Object?> get props => [period, spentMinor];
}

/// Confirmed income and expense totals for one month, for the Reports
/// income-vs-expenses trend chart.
class MonthIncomeExpense extends Equatable {
  const MonthIncomeExpense({
    required this.period,
    required this.incomeMinor,
    required this.expenseMinor,
  });

  /// Month key, `YYYY-MM`.
  final String period;
  final int incomeMinor;
  final int expenseMinor;

  @override
  List<Object?> get props => [period, incomeMinor, expenseMinor];
}

/// A debit and a credit that look like the two legs of the user
/// moving money between their own accounts — same amount, different
/// accounts, close together in time.
class TransferCandidate extends Equatable {
  const TransferCandidate({required this.debit, required this.credit});

  final Transaction debit;
  final Transaction credit;

  @override
  List<Object?> get props => [debit, credit];
}

/// An account's spend within one period, for the Reports account
/// breakdown.
class AccountSpend extends Equatable {
  const AccountSpend({
    required this.accountId,
    required this.accountName,
    required this.spentMinor,
  });

  final String accountId;
  final String accountName;
  final int spentMinor;

  @override
  List<Object?> get props => [accountId, accountName, spentMinor];
}

class TransactionRepository {
  TransactionRepository(this._db, {required this.userId});

  final AppDatabase _db;
  final String userId;

  /// Fired after [insertDraft] actually adds a new transaction — not on
  /// [restoreTransaction], which replays old dated records rather than
  /// reflecting something the user just did.
  ///
  /// Set once, after construction, by the composition root
  /// (`AppServices`): `ReminderScheduler` needs to react to inserts, but
  /// also feeds this repository's data back into its own scheduling, so
  /// a constructor-injected callback would be circular. A mutable field
  /// is the simplest way to break that cycle.
  void Function()? onTransactionLogged;

  /// Decodes a stored row into the model the rest of the app uses —
  /// ISO strings become [DateTime], status/direction/source codes
  /// become enums, and the metadata blob is parsed once here instead of
  /// by every screen that touches a transaction.
  static Transaction _fromRow(TransactionRow row) => Transaction(
    id: row.id,
    accountId: row.accountId,
    categoryId: row.categoryId,
    amountMinor: row.amountMinor,
    currency: row.currency,
    direction: TxDirection.fromName(row.direction),
    merchant: row.merchant,
    description: row.description,
    transactedAt: Iso.toDateTime(row.transactedAt),
    source: TxSource.fromName(row.source),
    confidence: row.confidence,
    status: TxStatus.fromDbName(row.status),
    rawCaptureId: row.rawCaptureId,
    idempotencyKey: row.idempotencyKey,
    duplicateOfId: row.duplicateOfId,
    paymentMethod: row.paymentMethod,
    externalRef: row.externalRef,
    metadata: row.metadataJson == null
        ? const {}
        : jsonDecode(row.metadataJson!) as Map<String, Object?>,
    receiptPath: row.receiptPath,
    payeeId: row.payeeId,
    periodId: row.periodId,
    heldFundId: row.heldFundId,
  );

  Future<Transaction?> byId(String id) async {
    final row = await (_db.select(
      _db.transactions,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    return row == null ? null : _fromRow(row);
  }

  Future<Transaction?> byIdempotencyKey(String key) async {
    final query = _db.select(_db.transactions)
      ..where((t) => t.userId.equals(userId) & t.idempotencyKey.equals(key))
      ..limit(1);
    final row = await query.getSingleOrNull();
    return row == null ? null : _fromRow(row);
  }

  /// Fuzzy duplicate candidates: same amount + direction, transacted
  /// within [window] of [transactedAt] (plan §10.2). Merchant similarity
  /// is checked by the caller (DedupeService).
  Future<List<Transaction>> fuzzyCandidates({
    required int amountMinor,
    required TxDirection direction,
    required DateTime transactedAt,
    Duration window = const Duration(minutes: 30),
  }) async {
    final from = Iso.fromDateTime(transactedAt.subtract(window));
    final to = Iso.fromDateTime(transactedAt.add(window));
    final query = _db.select(_db.transactions)
      ..where(
        (t) =>
            t.userId.equals(userId) &
            t.amountMinor.equals(amountMinor) &
            t.direction.equals(direction.name) &
            t.transactedAt.isBetweenValues(from, to) &
            t.deletedAt.isNull(),
      );
    return (await query.get()).map(_fromRow).toList();
  }

  /// Inserts a draft as a transaction row. The caller has already run
  /// dedupe and decided [status]/[duplicateOfId].
  Future<Transaction> insertDraft(
    TransactionDraft draft, {
    required String accountId,
    required String idempotencyKey,
    required TxStatus status,
    String? rawCaptureId,
    String? duplicateOfId,
    String? periodId,
  }) async {
    final now = Iso.nowUtc();
    final id = Ids.newId();
    await _db
        .into(_db.transactions)
        .insert(
          TransactionsCompanion.insert(
            id: id,
            userId: userId,
            createdAt: now,
            updatedAt: now,
            accountId: accountId,
            categoryId: Value(draft.categoryId),
            amountMinor: draft.amountMinor,
            currency: Value(draft.currency),
            direction: draft.direction.name,
            merchant: Value(draft.merchant),
            description: Value(draft.description),
            transactedAt: Iso.fromDateTime(draft.transactedAt),
            source: draft.source.name,
            confidence: Value(draft.confidence),
            status: status.dbName,
            rawCaptureId: Value(rawCaptureId),
            idempotencyKey: idempotencyKey,
            duplicateOfId: Value(duplicateOfId),
            paymentMethod: Value(draft.paymentMethod),
            externalRef: Value(draft.externalRef),
            metadataJson: Value(
              draft.metadata.isEmpty ? null : jsonEncode(draft.metadata),
            ),
            receiptPath: Value(draft.receiptPath),
            payeeId: Value(draft.payeeId),
            periodId: Value(periodId),
          ),
        );
    final row = await (_db.select(
      _db.transactions,
    )..where((t) => t.id.equals(id))).getSingle();
    onTransactionLogged?.call();
    return _fromRow(row);
  }

  /// Whether any transaction was logged for the local calendar day
  /// [when] falls on (today, by default) — the signal the expense
  /// reminder uses to skip a day the user has already tracked.
  Future<bool> hasLoggedOn(DateTime when) async {
    final dayStart = DateTime(when.year, when.month, when.day);
    final dayEnd = dayStart.add(const Duration(days: 1));
    final query = _db.select(_db.transactions)
      ..where(
        (t) =>
            t.userId.equals(userId) &
            t.deletedAt.isNull() &
            t.transactedAt.isBetweenValues(
              Iso.fromDateTime(dayStart),
              Iso.fromDateTime(dayEnd),
            ),
      )
      ..limit(1);
    return (await query.get()).isNotEmpty;
  }

  Future<bool> hasLoggedToday() => hasLoggedOn(DateTime.now());

  Stream<List<Transaction>> watchRecent({int limit = 100}) {
    final query = _db.select(_db.transactions)
      ..where((t) => t.userId.equals(userId) & t.deletedAt.isNull())
      ..orderBy([(t) => OrderingTerm.desc(t.transactedAt)])
      ..limit(limit);
    return query.watch().map((rows) => rows.map(_fromRow).toList());
  }

  /// Every transaction, unbounded — for CSV export and backups, where
  /// truncating at a display-friendly limit would silently drop rows.
  ///
  /// [from] (inclusive) and [toExclusive] narrow it to one window, both
  /// optional; leave both null for everything.
  Future<List<Transaction>> getAllForExport({
    DateTime? from,
    DateTime? toExclusive,
  }) async {
    final query = _db.select(_db.transactions)
      ..where((t) {
        var filter = t.userId.equals(userId) & t.deletedAt.isNull();
        if (from != null) {
          filter &= t.transactedAt.isBiggerOrEqualValue(Iso.fromDateTime(from));
        }
        if (toExclusive != null) {
          filter &= t.transactedAt.isSmallerThanValue(
            Iso.fromDateTime(toExclusive),
          );
        }
        return filter;
      })
      ..orderBy([(t) => OrderingTerm.desc(t.transactedAt)]);
    return (await query.get()).map(_fromRow).toList();
  }

  /// When the oldest live transaction happened, or null if there are
  /// none — bounds how far back the export's cycle list needs to go.
  Future<DateTime?> earliestTransactionAt() async {
    final query = _db.select(_db.transactions)
      ..where((t) => t.userId.equals(userId) & t.deletedAt.isNull())
      ..orderBy([(t) => OrderingTerm.asc(t.transactedAt)])
      ..limit(1);
    final row = await query.getSingleOrNull();
    return row == null ? null : Iso.toDateTime(row.transactedAt).toLocal();
  }

  /// Re-inserts a transaction from a backup, preserving its original id
  /// so importing the same backup twice does not duplicate anything.
  /// Returns false without writing if a transaction with this id
  /// already exists, or if `idempotencyKey` collides with a different
  /// row (its unique constraint) — the caller decides whether either
  /// counts as a real failure.
  Future<bool> restoreTransaction(Transaction tx) async {
    final existing = await (_db.select(
      _db.transactions,
    )..where((t) => t.id.equals(tx.id))).getSingleOrNull();
    if (existing != null) return false;

    final now = Iso.nowUtc();
    try {
      await _db
          .into(_db.transactions)
          .insert(
            TransactionsCompanion.insert(
              id: tx.id,
              userId: userId,
              createdAt: now,
              updatedAt: now,
              accountId: tx.accountId,
              categoryId: Value(tx.categoryId),
              amountMinor: tx.amountMinor,
              currency: Value(tx.currency),
              direction: tx.direction.name,
              merchant: Value(tx.merchant),
              description: Value(tx.description),
              transactedAt: Iso.fromDateTime(tx.transactedAt),
              source: tx.source.name,
              confidence: Value(tx.confidence),
              status: tx.status.dbName,
              rawCaptureId: Value(tx.rawCaptureId),
              idempotencyKey: tx.idempotencyKey,
              duplicateOfId: Value(tx.duplicateOfId),
              paymentMethod: Value(tx.paymentMethod),
              externalRef: Value(tx.externalRef),
              metadataJson: Value(
                tx.metadata.isEmpty ? null : jsonEncode(tx.metadata),
              ),
              receiptPath: Value(tx.receiptPath),
              payeeId: Value(tx.payeeId),
              periodId: Value(tx.periodId),
            ),
          );
      return true;
    } on Exception {
      return false;
    }
  }

  /// Recent transactions matching every non-null filter — a merchant or
  /// description substring, a category, an account, and/or a date
  /// range. Each filter is independent: pass only the ones the user
  /// has actually set.
  Stream<List<Transaction>> watchFiltered({
    String? query,
    String? categoryId,
    String? accountId,
    DateTime? from,
    DateTime? to,
    int limit = 200,
    bool includePlanned = false,
  }) {
    final t = _db.transactions;
    var predicate = t.userId.equals(userId) & t.deletedAt.isNull();

    if (!includePlanned) {
      predicate = predicate & t.status.equals(TxStatus.planned.dbName).not();
    }

    final trimmedQuery = query?.trim();
    if (trimmedQuery != null && trimmedQuery.isNotEmpty) {
      final pattern = '%${trimmedQuery.toLowerCase()}%';
      final amountMinor = Money.tryParseToMinor(trimmedQuery);
      // Pure amount queries (e.g. "50", "50.00", "K50") match the
      // stored minor units exactly. Mixed text still ORs amount in so
      // "50" also finds a merchant named "50 Cent Cafe".
      if (amountMinor != null) {
        predicate =
            predicate &
            (t.merchant.lower().like(pattern) |
                t.description.lower().like(pattern) |
                t.amountMinor.equals(amountMinor));
      } else {
        predicate =
            predicate &
            (t.merchant.lower().like(pattern) |
                t.description.lower().like(pattern));
      }
    }
    if (categoryId != null) {
      predicate = predicate & t.categoryId.equals(categoryId);
    }
    if (accountId != null) {
      predicate = predicate & t.accountId.equals(accountId);
    }
    if (from != null) {
      predicate =
          predicate &
          t.transactedAt.isBiggerOrEqualValue(Iso.fromDateTime(from));
    }
    if (to != null) {
      predicate =
          predicate & t.transactedAt.isSmallerThanValue(Iso.fromDateTime(to));
    }

    final selectQuery = _db.select(t)
      ..where((_) => predicate)
      ..orderBy([(t) => OrderingTerm.desc(t.transactedAt)])
      ..limit(limit);
    return selectQuery.watch().map((rows) => rows.map(_fromRow).toList());
  }

  Stream<List<Transaction>> watchByStatus(TxStatus status) {
    final query = _db.select(_db.transactions)
      ..where(
        (t) =>
            t.userId.equals(userId) &
            t.status.equals(status.dbName) &
            t.deletedAt.isNull(),
      )
      ..orderBy([(t) => OrderingTerm.desc(t.transactedAt)]);
    return query.watch().map((rows) => rows.map(_fromRow).toList());
  }

  /// Count of items needing human attention, for the inbox badge —
  /// needs-review, duplicate suspects, and confirmed entries that still
  /// lack a category (auto-saved SMS with an unrecognized merchant).
  Stream<int> watchReviewCount() {
    final count = countAll();
    final query = _db.selectOnly(_db.transactions)
      ..addColumns([count])
      ..where(
        _db.transactions.userId.equals(userId) &
            _db.transactions.deletedAt.isNull() &
            (_db.transactions.status.isIn([
                  TxStatus.needsReview.dbName,
                  TxStatus.duplicateSuspect.dbName,
                ]) |
                (_db.transactions.status.equals(TxStatus.confirmed.dbName) &
                    _db.transactions.categoryId.isNull())),
      );
    return query.watchSingle().map((row) => row.read(count) ?? 0);
  }

  /// Confirmed transactions with no category — typically SMS that
  /// auto-saved before the merchant was known. Still count toward
  /// balances; they only need a tag.
  Stream<List<Transaction>> watchUncategorized() {
    final query = _db.select(_db.transactions)
      ..where(
        (t) =>
            t.userId.equals(userId) &
            t.deletedAt.isNull() &
            t.status.equals(TxStatus.confirmed.dbName) &
            t.categoryId.isNull(),
      )
      ..orderBy([(t) => OrderingTerm.desc(t.transactedAt)]);
    return query.watch().map((rows) => rows.map(_fromRow).toList());
  }

  /// Category ids the user has spent in most since [since], most-used
  /// first. Counts confirmed, categorized debits only, so it reflects
  /// choices the user (or a rule they taught) actually made.
  Future<List<String>> mostUsedExpenseCategoryIds({
    required DateTime since,
    int limit = 6,
  }) async {
    final t = _db.transactions;
    final uses = t.id.count();
    final query = _db.selectOnly(t)
      ..addColumns([t.categoryId, uses])
      ..where(
        t.userId.equals(userId) &
            t.deletedAt.isNull() &
            t.status.equals(TxStatus.confirmed.dbName) &
            t.direction.equals(TxDirection.debit.name) &
            t.categoryId.isNotNull() &
            t.transactedAt.isBiggerOrEqualValue(Iso.fromDateTime(since)),
      )
      ..groupBy([t.categoryId])
      ..orderBy([OrderingTerm.desc(uses)])
      ..limit(limit);
    final rows = await query.get();
    return [for (final row in rows) row.read(t.categoryId)!];
  }

  Future<void> updateFields(
    String id, {
    String? categoryId,
    String? merchant,
    String? description,
    int? amountMinor,
    DateTime? transactedAt,
    TxStatus? status,
    String? duplicateOfId,
    String? payeeId,
    bool clearPayee = false,
    String? accountId,
    TxDirection? direction,
    String? periodId,
  }) async {
    await (_db.update(_db.transactions)..where((t) => t.id.equals(id))).write(
      TransactionsCompanion(
        categoryId: categoryId == null
            ? const Value.absent()
            : Value(categoryId),
        merchant: merchant == null ? const Value.absent() : Value(merchant),
        description: description == null
            ? const Value.absent()
            : Value(description),
        amountMinor: amountMinor == null
            ? const Value.absent()
            : Value(amountMinor),
        transactedAt: transactedAt == null
            ? const Value.absent()
            : Value(Iso.fromDateTime(transactedAt)),
        status: status == null ? const Value.absent() : Value(status.dbName),
        duplicateOfId: duplicateOfId == null
            ? const Value.absent()
            : Value(duplicateOfId),
        payeeId: clearPayee
            ? const Value(null)
            : (payeeId == null ? const Value.absent() : Value(payeeId)),
        accountId: accountId == null ? const Value.absent() : Value(accountId),
        direction: direction == null
            ? const Value.absent()
            : Value(direction.name),
        periodId: periodId == null ? const Value.absent() : Value(periodId),
        updatedAt: Value(Iso.nowUtc()),
      ),
    );
  }

  /// Sets or clears the receipt photo path. A dedicated method rather
  /// than another optional [updateFields] argument, since "clear it"
  /// and "leave it alone" both need to be expressible and a bare
  /// nullable parameter can't distinguish them.
  Future<void> setReceiptPath(String id, String? receiptPath) async {
    await (_db.update(_db.transactions)..where((t) => t.id.equals(id))).write(
      TransactionsCompanion(
        receiptPath: Value(receiptPath),
        updatedAt: Value(Iso.nowUtc()),
      ),
    );
  }

  Future<void> confirm(String id) =>
      updateFields(id, status: TxStatus.confirmed);

  /// Tags or untags this transaction against a [HeldFund] — see
  /// [Transaction.heldFundId]. A dedicated method rather than another
  /// [updateFields] argument, for the same reason [setReceiptPath] is:
  /// "clear it" and "leave it alone" both need to be expressible.
  Future<void> setHeldFund(String id, String? heldFundId) async {
    await (_db.update(_db.transactions)..where((t) => t.id.equals(id))).write(
      TransactionsCompanion(
        heldFundId: Value(heldFundId),
        updatedAt: Value(Iso.nowUtc()),
      ),
    );
  }

  /// Confirmed, undismissed debit/credit pairs that look like a
  /// transfer between two of the user's own accounts — same amount, a
  /// different account on each side, transacted within [window] of
  /// each other. Recomputed reactively as transactions change; a
  /// transaction is matched to at most one candidate.
  ///
  /// [lookback] bounds the query to a recent window rather than the
  /// user's whole history — comparing every past transaction against
  /// every other is unnecessary work once a transaction is more than a
  /// few months old.
  Stream<List<TransferCandidate>> watchTransferCandidates({
    Duration window = const Duration(minutes: 30),
    Duration lookback = const Duration(days: 90),
  }) {
    final since = Iso.fromDateTime(DateTime.now().toUtc().subtract(lookback));
    final query = _db.select(_db.transactions)
      ..where(
        (t) =>
            t.userId.equals(userId) &
            t.deletedAt.isNull() &
            t.status.equals(TxStatus.confirmed.dbName) &
            t.transferDismissedAt.isNull() &
            t.transactedAt.isBiggerOrEqualValue(since),
      )
      ..orderBy([(t) => OrderingTerm.asc(t.transactedAt)]);
    return query.watch().map((rows) {
      final transactions = rows.map(_fromRow).toList();
      final debits = transactions.where(
        (tx) => tx.direction == TxDirection.debit,
      );
      final credits = transactions.where(
        (tx) => tx.direction == TxDirection.credit,
      );

      final usedCreditIds = <String>{};
      final candidates = <TransferCandidate>[];
      for (final debit in debits) {
        for (final credit in credits) {
          if (usedCreditIds.contains(credit.id)) continue;
          if (credit.accountId == debit.accountId) continue;
          if (credit.amountMinor != debit.amountMinor) continue;
          final apart = credit.transactedAt
              .difference(debit.transactedAt)
              .abs();
          if (apart > window) continue;

          candidates.add(TransferCandidate(debit: debit, credit: credit));
          usedCreditIds.add(credit.id);
          break;
        }
      }
      return candidates;
    });
  }

  /// The transfer candidate that involves [transactionId], if the inbox
  /// would currently suggest one — used by Edit entry to offer linking
  /// instead of a one-sided convert when a matching opposite leg exists.
  Future<TransferCandidate?> findTransferCandidateFor(
    String transactionId,
  ) async {
    final candidates = await watchTransferCandidates().first;
    for (final candidate in candidates) {
      if (candidate.debit.id == transactionId ||
          candidate.credit.id == transactionId) {
        return candidate;
      }
    }
    return null;
  }

  /// Marks both legs of a suggested transfer pairing as "not a
  /// transfer" so they stop being re-suggested on future reloads.
  Future<void> dismissTransferCandidate({
    required String debitId,
    required String creditId,
  }) async {
    final now = Iso.nowUtc();
    await _db.transaction(() async {
      for (final id in [debitId, creditId]) {
        await (_db.update(
          _db.transactions,
        )..where((t) => t.id.equals(id))).write(
          TransactionsCompanion(
            transferDismissedAt: Value(now),
            updatedAt: Value(now),
          ),
        );
      }
    });
  }

  Future<void> softDelete(String id) async {
    final now = Iso.nowUtc();
    await (_db.update(_db.transactions)..where((t) => t.id.equals(id))).write(
      TransactionsCompanion(deletedAt: Value(now), updatedAt: Value(now)),
    );
  }

  /// Clears [deletedAt] so a soft-deleted transaction reappears. Used
  /// by the undo snackbar within [Motion.undoHold].
  Future<void> undelete(String id) async {
    await (_db.update(_db.transactions)..where((t) => t.id.equals(id))).write(
      TransactionsCompanion(
        deletedAt: const Value(null),
        updatedAt: Value(Iso.nowUtc()),
      ),
    );
  }

  /// Confirmed debit spend per category for a month, computed locally
  /// (deterministic SQL — no LLM anywhere near the math).
  Stream<List<CategorySpend>> watchSpendByCategory(String period) {
    final (from, to) = Iso.monthBoundsUtc(period);
    return watchSpendByCategoryInRange(from: from, to: to);
  }

  /// Confirmed debit spend per category for one cycle, keyed by the
  /// transaction's own [Transaction.periodId] rather than a date range —
  /// so this reflects exactly what a transaction was assigned to, even
  /// if its date was later edited.
  Stream<List<CategorySpend>> watchSpendByCategoryForPeriod(String periodId) {
    final t = _db.transactions;
    final c = _db.categories;
    final total = t.amountMinor.sum();
    final query = _db.selectOnly(t)
      ..addColumns([t.categoryId, c.name, total])
      ..join([leftOuterJoin(c, c.id.equalsExp(t.categoryId))])
      ..where(
        t.userId.equals(userId) &
            t.deletedAt.isNull() &
            t.periodId.equals(periodId) &
            t.direction.equals(TxDirection.debit.name) &
            t.status.equals(TxStatus.confirmed.dbName) &
            t.heldFundId.isNull(),
      )
      ..groupBy([t.categoryId])
      ..orderBy([OrderingTerm.desc(total)]);
    return query.watch().map(
      (rows) => rows
          .map(
            (row) => CategorySpend(
              categoryId: row.read(t.categoryId),
              categoryName: row.read(c.name) ?? 'Uncategorized',
              spentMinor: row.read(total) ?? 0,
            ),
          )
          .toList(),
    );
  }

  /// Confirmed debit spend per category in a half-open UTC range.
  Stream<List<CategorySpend>> watchSpendByCategoryInRange({
    required String from,
    required String to,
  }) {
    final t = _db.transactions;
    final c = _db.categories;
    final total = t.amountMinor.sum();
    final query = _db.selectOnly(t)
      ..addColumns([t.categoryId, c.name, total])
      ..join([leftOuterJoin(c, c.id.equalsExp(t.categoryId))])
      ..where(
        t.userId.equals(userId) &
            t.deletedAt.isNull() &
            t.direction.equals(TxDirection.debit.name) &
            t.status.equals(TxStatus.confirmed.dbName) &
            t.heldFundId.isNull() &
            t.transactedAt.isBiggerOrEqualValue(from) &
            t.transactedAt.isSmallerThanValue(to),
      )
      ..groupBy([t.categoryId])
      ..orderBy([OrderingTerm.desc(total)]);
    return query.watch().map(
      (rows) => rows
          .map(
            (row) => CategorySpend(
              categoryId: row.read(t.categoryId),
              categoryName: row.read(c.name) ?? 'Uncategorized',
              spentMinor: row.read(total) ?? 0,
            ),
          )
          .toList(),
    );
  }

  /// Confirmed debit total for one category in a calendar month.
  Future<int> spentForCategory(String categoryId, String period) {
    final (from, to) = Iso.monthBoundsUtc(period);
    return spentForCategoryInRange(categoryId, from: from, to: to);
  }

  /// Confirmed debit total for one category in a half-open UTC range.
  ///
  /// [includePlanned] also counts [TxStatus.planned] debits — future or
  /// unpaid entries a user recorded ahead of time — for the Budgets
  /// screen's "planned" view. Every other caller leaves it off, so
  /// spend everywhere else stays confirmed-only.
  Future<int> spentForCategoryInRange(
    String categoryId, {
    required String from,
    required String to,
    bool includePlanned = false,
  }) async {
    final t = _db.transactions;
    final total = t.amountMinor.sum();
    final query = _db.selectOnly(t)
      ..addColumns([total])
      ..where(
        t.userId.equals(userId) &
            t.deletedAt.isNull() &
            t.categoryId.equals(categoryId) &
            t.direction.equals(TxDirection.debit.name) &
            _statusFilter(t, includePlanned: includePlanned) &
            t.transactedAt.isBiggerOrEqualValue(from) &
            t.transactedAt.isSmallerThanValue(to),
      );
    final row = await query.getSingle();
    return row.read(total) ?? 0;
  }

  /// `confirmed`, or `confirmed` + `planned` when [includePlanned] —
  /// and never money held for someone else, which must never count
  /// toward the user's own spend or income.
  Expression<bool> _statusFilter(
    $TransactionsTable t, {
    required bool includePlanned,
  }) {
    final status = includePlanned
        ? t.status.isIn([TxStatus.confirmed.dbName, TxStatus.planned.dbName])
        : t.status.equals(TxStatus.confirmed.dbName);
    return status & t.heldFundId.isNull();
  }

  /// Confirmed debit transactions posted directly against one category
  /// — not any of its subcategories — in a half-open UTC range. Same
  /// filter (and [includePlanned]) as [spentForCategoryInRange], as a
  /// list rather than a sum, for the "Direct transactions" section of
  /// a category's detail page.
  Future<List<Transaction>> directTransactionsForCategoryInRange(
    String categoryId, {
    required String from,
    required String to,
    bool includePlanned = false,
  }) async {
    final t = _db.transactions;
    final query = _db.select(t)
      ..where(
        (t) =>
            t.userId.equals(userId) &
            t.deletedAt.isNull() &
            t.categoryId.equals(categoryId) &
            t.direction.equals(TxDirection.debit.name) &
            _statusFilter(t, includePlanned: includePlanned) &
            t.transactedAt.isBiggerOrEqualValue(from) &
            t.transactedAt.isSmallerThanValue(to),
      )
      ..orderBy([(t) => OrderingTerm.desc(t.transactedAt)]);
    return (await query.get()).map(_fromRow).toList();
  }

  /// Confirmed credit total for one income category in a month — the
  /// credit-side mirror of [spentForCategory], for tracking actual
  /// income received against an income category's planned figure.
  Future<int> receivedForCategory(String categoryId, String period) async {
    final (from, to) = Iso.monthBoundsUtc(period);
    final t = _db.transactions;
    final total = t.amountMinor.sum();
    final query = _db.selectOnly(t)
      ..addColumns([total])
      ..where(
        t.userId.equals(userId) &
            t.deletedAt.isNull() &
            t.categoryId.equals(categoryId) &
            t.direction.equals(TxDirection.credit.name) &
            t.status.equals(TxStatus.confirmed.dbName) &
            t.heldFundId.isNull() &
            t.transactedAt.isBiggerOrEqualValue(from) &
            t.transactedAt.isSmallerThanValue(to),
      );
    final row = await query.getSingle();
    return row.read(total) ?? 0;
  }

  /// Confirmed credits in the half-open UTC range `[from, to)`, summed per
  /// category. Money with no category is left out: it cannot be told apart
  /// from a refund or a transfer leg, so it never counts as income.
  Future<Map<String, int>> receivedByCategoryInRange({
    required String from,
    required String to,
  }) async {
    final t = _db.transactions;
    final total = t.amountMinor.sum();
    final query = _db.selectOnly(t)
      ..addColumns([t.categoryId, total])
      ..where(
        t.userId.equals(userId) &
            t.deletedAt.isNull() &
            t.categoryId.isNotNull() &
            t.direction.equals(TxDirection.credit.name) &
            t.status.equals(TxStatus.confirmed.dbName) &
            t.heldFundId.isNull() &
            t.transactedAt.isBiggerOrEqualValue(from) &
            t.transactedAt.isSmallerThanValue(to),
      )
      ..groupBy([t.categoryId]);
    return {
      for (final row in await query.get())
        row.read(t.categoryId)!: row.read(total) ?? 0,
    };
  }

  /// Fires after any change to the transactions table, whatever wrote it:
  /// the entry form, an SMS capture, voice, chat or an import. For screens
  /// whose totals are derived from transactions and must stay current.
  Stream<void> watchChanges() =>
      _db.tableUpdates(TableUpdateQuery.onTable(_db.transactions));

  /// Confirmed debit total across every category for a calendar month.
  Future<int> totalSpent(String period) {
    final (from, to) = Iso.monthBoundsUtc(period);
    return totalSpentInRange(from: from, to: to);
  }

  /// Confirmed debit total in a half-open UTC range (budget periods).
  /// See [spentForCategoryInRange] for [includePlanned].
  Future<int> totalSpentInRange({
    required String from,
    required String to,
    bool includePlanned = false,
  }) async {
    final t = _db.transactions;
    final total = t.amountMinor.sum();
    final query = _db.selectOnly(t)
      ..addColumns([total])
      ..where(
        t.userId.equals(userId) &
            t.deletedAt.isNull() &
            t.direction.equals(TxDirection.debit.name) &
            _statusFilter(t, includePlanned: includePlanned) &
            t.transactedAt.isBiggerOrEqualValue(from) &
            t.transactedAt.isSmallerThanValue(to),
      );
    final row = await query.getSingle();
    return row.read(total) ?? 0;
  }

  /// Confirmed credit total across every category for a calendar month —
  /// the credit-side mirror of [totalSpent], for the income-vs-expenses
  /// trend chart.
  Future<int> totalIncome(String period) async {
    final (from, to) = Iso.monthBoundsUtc(period);
    final t = _db.transactions;
    final total = t.amountMinor.sum();
    final query = _db.selectOnly(t)
      ..addColumns([total])
      ..where(
        t.userId.equals(userId) &
            t.deletedAt.isNull() &
            t.direction.equals(TxDirection.credit.name) &
            t.status.equals(TxStatus.confirmed.dbName) &
            t.heldFundId.isNull() &
            t.transactedAt.isBiggerOrEqualValue(from) &
            t.transactedAt.isSmallerThanValue(to),
      );
    final row = await query.getSingle();
    return row.read(total) ?? 0;
  }

  /// Confirmed and planned totals for one cycle by category and
  /// direction, keyed by [Transaction.periodId] like the Budgets screen.
  /// Anything else (duplicates, rejected, awaiting review) is left out.
  Future<List<CategoryPeriodTotal>> categoryTotalsForPeriod(
    String periodId,
  ) async {
    final t = _db.transactions;
    final total = t.amountMinor.sum();
    final query = _db.selectOnly(t)
      ..addColumns([t.categoryId, t.direction, t.status, total])
      ..where(
        t.userId.equals(userId) &
            t.deletedAt.isNull() &
            t.periodId.equals(periodId) &
            t.status.isIn([
              TxStatus.confirmed.dbName,
              TxStatus.planned.dbName,
            ]) &
            t.heldFundId.isNull(),
      )
      ..groupBy([t.categoryId, t.direction, t.status]);
    return (await query.get())
        .map(
          (row) => CategoryPeriodTotal(
            categoryId: row.read(t.categoryId),
            direction: TxDirection.fromName(row.read(t.direction)!),
            status: TxStatus.fromDbName(row.read(t.status)!),
            totalMinor: row.read(total) ?? 0,
          ),
        )
        .toList();
  }

  /// Confirmed debit total for one cycle, keyed by [Transaction.periodId].
  Future<int> totalSpentForPeriod(String periodId) async {
    final t = _db.transactions;
    final total = t.amountMinor.sum();
    final query = _db.selectOnly(t)
      ..addColumns([total])
      ..where(
        t.userId.equals(userId) &
            t.deletedAt.isNull() &
            t.periodId.equals(periodId) &
            t.direction.equals(TxDirection.debit.name) &
            t.status.equals(TxStatus.confirmed.dbName) &
            t.heldFundId.isNull(),
      );
    final row = await query.getSingle();
    return row.read(total) ?? 0;
  }

  /// Confirmed debit spend per local calendar day within a month, for
  /// the Reports calendar heatmap. Bucketing happens in Dart rather
  /// than SQL because `transactedAt` is stored in UTC — grouping by a
  /// raw date substring would occasionally put a transaction on the
  /// wrong side of midnight for the user's actual timezone.
  Stream<List<DailySpend>> watchDailySpend(String period) {
    final (from, to) = Iso.monthBoundsUtc(period);
    final query = _db.select(_db.transactions)
      ..where(
        (t) =>
            t.userId.equals(userId) &
            t.deletedAt.isNull() &
            t.direction.equals(TxDirection.debit.name) &
            t.status.equals(TxStatus.confirmed.dbName) &
            t.heldFundId.isNull() &
            t.transactedAt.isBiggerOrEqualValue(from) &
            t.transactedAt.isSmallerThanValue(to),
      );
    return query.watch().map((rows) {
      final byDay = <DateTime, int>{};
      for (final row in rows) {
        final local = Iso.toDateTime(row.transactedAt).toLocal();
        final day = DateTime(local.year, local.month, local.day);
        byDay[day] = (byDay[day] ?? 0) + row.amountMinor;
      }
      return byDay.entries
          .map((entry) => DailySpend(date: entry.key, spentMinor: entry.value))
          .toList()
        ..sort((a, b) => a.date.compareTo(b.date));
    });
  }

  /// [watchDailySpend], keyed by [Transaction.periodId] instead of a
  /// calendar month.
  Stream<List<DailySpend>> watchDailySpendForPeriod(String periodId) {
    final query = _db.select(_db.transactions)
      ..where(
        (t) =>
            t.userId.equals(userId) &
            t.deletedAt.isNull() &
            t.periodId.equals(periodId) &
            t.direction.equals(TxDirection.debit.name) &
            t.status.equals(TxStatus.confirmed.dbName) &
            t.heldFundId.isNull(),
      );
    return query.watch().map((rows) {
      final byDay = <DateTime, int>{};
      for (final row in rows) {
        final local = Iso.toDateTime(row.transactedAt).toLocal();
        final day = DateTime(local.year, local.month, local.day);
        byDay[day] = (byDay[day] ?? 0) + row.amountMinor;
      }
      return byDay.entries
          .map((entry) => DailySpend(date: entry.key, spentMinor: entry.value))
          .toList()
        ..sort((a, b) => a.date.compareTo(b.date));
    });
  }

  /// Confirmed transactions on one local calendar day, for the
  /// calendar heatmap's day drill-down. The SQL bound is widened by a
  /// day on each side to safely cover any timezone offset, then
  /// narrowed to the exact local day here.
  Future<List<Transaction>> transactionsOnDate(DateTime day) async {
    final start = DateTime(day.year, day.month, day.day);
    final end = start.add(const Duration(days: 1));
    final sqlFrom = Iso.fromDateTime(start.subtract(const Duration(days: 1)));
    final sqlTo = Iso.fromDateTime(end.add(const Duration(days: 1)));

    final query = _db.select(_db.transactions)
      ..where(
        (t) =>
            t.userId.equals(userId) &
            t.deletedAt.isNull() &
            t.transactedAt.isBiggerOrEqualValue(sqlFrom) &
            t.transactedAt.isSmallerThanValue(sqlTo),
      )
      ..orderBy([(t) => OrderingTerm.desc(t.transactedAt)]);

    final rows = await query.get();
    return rows.map(_fromRow).where((tx) {
      final local = tx.transactedAt.toLocal();
      return !local.isBefore(start) && local.isBefore(end);
    }).toList();
  }

  /// Confirmed debit total for each of the [months] ending with
  /// [endPeriod], oldest first, for the Reports trend chart. A Future
  /// rather than a Stream — same pattern as `countBySource` — since a
  /// trend chart is fine recomputing on each Reports load or month
  /// shift rather than staying live to the millisecond.
  Future<List<MonthSpend>> spendTrend(
    String endPeriod, {
    int months = 6,
  }) async {
    final periods = [endPeriod];
    for (var i = 1; i < months; i++) {
      periods.add(Iso.previousMonthKey(periods.last));
    }

    final result = <MonthSpend>[];
    for (final period in periods.reversed) {
      result.add(
        MonthSpend(period: period, spentMinor: await totalSpent(period)),
      );
    }
    return result;
  }

  /// Confirmed income and expense totals for each of the [months] ending
  /// with [endPeriod], oldest first, for the Reports income-vs-expenses
  /// trend chart.
  Future<List<MonthIncomeExpense>> incomeExpenseTrend(
    String endPeriod, {
    int months = 6,
  }) async {
    final periods = [endPeriod];
    for (var i = 1; i < months; i++) {
      periods.add(Iso.previousMonthKey(periods.last));
    }

    final result = <MonthIncomeExpense>[];
    for (final period in periods.reversed) {
      result.add(
        MonthIncomeExpense(
          period: period,
          incomeMinor: await totalIncome(period),
          expenseMinor: await totalSpent(period),
        ),
      );
    }
    return result;
  }

  /// Confirmed debit spend per account for a month, for the Reports
  /// account breakdown.
  Stream<List<AccountSpend>> watchSpendByAccount(String period) {
    final (from, to) = Iso.monthBoundsUtc(period);
    final t = _db.transactions;
    final a = _db.accounts;
    final total = t.amountMinor.sum();
    final query = _db.selectOnly(t)
      ..addColumns([t.accountId, a.name, total])
      ..join([innerJoin(a, a.id.equalsExp(t.accountId))])
      ..where(
        t.userId.equals(userId) &
            t.deletedAt.isNull() &
            t.direction.equals(TxDirection.debit.name) &
            t.status.equals(TxStatus.confirmed.dbName) &
            t.heldFundId.isNull() &
            t.transactedAt.isBiggerOrEqualValue(from) &
            t.transactedAt.isSmallerThanValue(to),
      )
      ..groupBy([t.accountId])
      ..orderBy([OrderingTerm.desc(total)]);
    return query.watch().map(
      (rows) => rows
          .map(
            (row) => AccountSpend(
              accountId: row.read(t.accountId)!,
              accountName: row.read(a.name) ?? 'Unknown',
              spentMinor: row.read(total) ?? 0,
            ),
          )
          .toList(),
    );
  }

  /// [watchSpendByAccount], keyed by [Transaction.periodId] instead of a
  /// calendar month.
  Stream<List<AccountSpend>> watchSpendByAccountForPeriod(String periodId) {
    final t = _db.transactions;
    final a = _db.accounts;
    final total = t.amountMinor.sum();
    final query = _db.selectOnly(t)
      ..addColumns([t.accountId, a.name, total])
      ..join([innerJoin(a, a.id.equalsExp(t.accountId))])
      ..where(
        t.userId.equals(userId) &
            t.deletedAt.isNull() &
            t.periodId.equals(periodId) &
            t.direction.equals(TxDirection.debit.name) &
            t.status.equals(TxStatus.confirmed.dbName) &
            t.heldFundId.isNull(),
      )
      ..groupBy([t.accountId])
      ..orderBy([OrderingTerm.desc(total)]);
    return query.watch().map(
      (rows) => rows
          .map(
            (row) => AccountSpend(
              accountId: row.read(t.accountId)!,
              accountName: row.read(a.name) ?? 'Unknown',
              spentMinor: row.read(total) ?? 0,
            ),
          )
          .toList(),
    );
  }

  /// Capture health metric: how many of this month's captured
  /// transactions came in per source (plan §Phase 1f).
  Future<Map<String, int>> countBySource(String period) async {
    final (from, to) = Iso.monthBoundsUtc(period);
    final t = _db.transactions;
    final count = countAll();
    final query = _db.selectOnly(t)
      ..addColumns([t.source, count])
      ..where(
        t.userId.equals(userId) &
            t.deletedAt.isNull() &
            t.transactedAt.isBiggerOrEqualValue(from) &
            t.transactedAt.isSmallerThanValue(to),
      )
      ..groupBy([t.source]);
    final rows = await query.get();
    return {
      for (final row in rows)
        row.read(t.source) ?? 'unknown': row.read(count) ?? 0,
    };
  }

  /// Label ids attached to one transaction.
  Future<List<String>> labelIdsFor(String transactionId) async {
    final query = _db.select(_db.transactionLabels)
      ..where((tl) => tl.transactionId.equals(transactionId));
    return (await query.get()).map((row) => row.labelId).toList();
  }

  /// Watches label ids attached to one transaction.
  Stream<List<String>> watchLabelIdsFor(String transactionId) {
    final query = _db.select(_db.transactionLabels)
      ..where((tl) => tl.transactionId.equals(transactionId));
    return query.watch().map(
      (rows) => rows.map((row) => row.labelId).toList(),
    );
  }

  /// Replaces every label attached to [transactionId] with [labelIds].
  Future<void> setLabels(String transactionId, List<String> labelIds) async {
    await _db.transaction(() async {
      await (_db.delete(
        _db.transactionLabels,
      )..where((tl) => tl.transactionId.equals(transactionId))).go();
      for (final labelId in labelIds) {
        await _db
            .into(_db.transactionLabels)
            .insert(
              TransactionLabelsCompanion.insert(
                transactionId: transactionId,
                labelId: labelId,
              ),
            );
      }
    });
  }

  /// Every transaction-label link, unbounded — for backups.
  Future<List<(String, String)>> getAllLabelLinksForExport() async {
    final rows = await _db.select(_db.transactionLabels).get();
    return rows.map((row) => (row.transactionId, row.labelId)).toList();
  }

  /// Re-links a transaction to a label from a backup. Returns false
  /// without writing if the link already exists.
  Future<bool> restoreLabelLink(String transactionId, String labelId) async {
    final existing =
        await (_db.select(_db.transactionLabels)..where(
              (tl) =>
                  tl.transactionId.equals(transactionId) &
                  tl.labelId.equals(labelId),
            ))
            .getSingleOrNull();
    if (existing != null) return false;

    await _db
        .into(_db.transactionLabels)
        .insert(
          TransactionLabelsCompanion.insert(
            transactionId: transactionId,
            labelId: labelId,
          ),
        );
    return true;
  }
}
