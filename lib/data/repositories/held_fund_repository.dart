import 'package:drift/drift.dart';
import 'package:intellispendiq/core/ids.dart';
import 'package:intellispendiq/core/time.dart';
import 'package:intellispendiq/data/db/app_database.dart';
import 'package:intellispendiq/data/repositories/transaction_repository.dart';
import 'package:intellispendiq/domain/models/enums.dart';
import 'package:intellispendiq/domain/models/held_fund.dart';
import 'package:intellispendiq/domain/models/held_fund_entry.dart';

/// Money sitting in one of the user's own accounts that isn't theirs.
/// Unlike [SavingsGoalRepository], no money actually moves — the cash
/// stays exactly where it physically is, so [Account] balances stay
/// honest — this is purely a liability ledger. "How much is still
/// held" is always a sum over [HeldFundEntries], never a mutable
/// counter that could drift, matching every other ledger in this app.
class HeldFundRepository {
  HeldFundRepository(
    this._db, {
    required this.userId,
    required TransactionRepository transactions,
  }) : _transactions = transactions;

  final AppDatabase _db;
  final String userId;
  final TransactionRepository _transactions;

  static HeldFund _fromRow(HeldFundRow row) => HeldFund(
    id: row.id,
    personLabel: row.personLabel,
    accountId: row.accountId,
    status: HeldFundStatus.fromDbName(row.status),
    note: row.note,
  );

  static HeldFundEntry _entryFromRow(HeldFundEntryRow row) => HeldFundEntry(
    id: row.id,
    heldFundId: row.heldFundId,
    amountMinor: row.amountMinor,
    kind: HeldFundEntryKind.fromDbName(row.kind),
    transactedAt: Iso.toDateTime(row.transactedAt),
    note: row.note,
    linkedTransactionId: row.linkedTransactionId,
  );

  Stream<List<HeldFund>> watchAll() {
    final query = _db.select(_db.heldFunds)
      ..where((f) => f.userId.equals(userId) & f.deletedAt.isNull())
      ..orderBy([(f) => OrderingTerm.asc(f.createdAt)]);
    return query.watch().map((rows) => rows.map(_fromRow).toList());
  }

  Stream<List<HeldFundEntry>> watchEntries(String heldFundId) {
    final query = _db.select(_db.heldFundEntries)
      ..where(
        (e) =>
            e.userId.equals(userId) &
            e.heldFundId.equals(heldFundId) &
            e.deletedAt.isNull(),
      )
      ..orderBy([(e) => OrderingTerm.desc(e.transactedAt)]);
    return query.watch().map((rows) => rows.map(_entryFromRow).toList());
  }

  /// Every open fund's live remaining total: received minus returned,
  /// summed straight from [HeldFundEntries] — same computed approach
  /// `SavingsGoalRepository.watchSaved()` uses.
  Stream<Map<String, int>> watchRemaining() {
    return _db
        .customSelect(
          _remainingByFundSql,
          variables: [Variable.withString(userId)],
          readsFrom: {_db.heldFundEntries},
        )
        .watch()
        .map(
          (rows) => {
            for (final row in rows)
              row.read<String>('held_fund_id'): row.read<int>('remaining'),
          },
        );
  }

  static const _remainingByFundSql = '''
SELECT held_fund_id,
  COALESCE(SUM(CASE WHEN kind = 'received' THEN amount_minor ELSE -amount_minor END), 0) AS remaining
FROM held_fund_entries
WHERE user_id = ? AND deleted_at IS NULL
GROUP BY held_fund_id
''';

  /// Every account's currently-held total — what each open fund's
  /// remaining balance adds up to, grouped by the real account it sits
  /// in. The reminder compares this against the account's actual
  /// computed balance. One query across both tables rather than
  /// combining [watchAll] and [watchRemaining] separately, so a
  /// partial return (which only touches [HeldFundEntries], not
  /// [HeldFunds] itself) still triggers a refresh.
  Stream<Map<String, int>> watchRemainingByAccount() {
    return _db
        .customSelect(
          _remainingByAccountSql,
          variables: [Variable.withString(userId)],
          readsFrom: {_db.heldFunds, _db.heldFundEntries},
        )
        .watch()
        .map(
          (rows) => {
            for (final row in rows)
              row.read<String>('account_id'): row.read<int>('remaining'),
          },
        );
  }

  static const _remainingByAccountSql = '''
SELECT hf.account_id AS account_id,
  COALESCE(SUM(CASE WHEN e.kind = 'received' THEN e.amount_minor ELSE -e.amount_minor END), 0) AS remaining
FROM held_funds hf
LEFT JOIN held_fund_entries e ON e.held_fund_id = hf.id AND e.deleted_at IS NULL
WHERE hf.user_id = ? AND hf.deleted_at IS NULL AND hf.status = 'open'
GROUP BY hf.account_id
''';

  /// Opens a new held fund for money just received — [linkedTransactionId]
  /// is the real credit that arrived, and gets tagged with the new
  /// fund's id so it stops counting as the user's own income.
  Future<HeldFund> receive({
    required String personLabel,
    required String accountId,
    required int amountMinor,
    required DateTime transactedAt,
    String? note,
    required String linkedTransactionId,
  }) async {
    if (amountMinor <= 0) {
      throw ArgumentError('Amount must be positive');
    }
    final now = Iso.nowUtc();
    final id = Ids.newId();
    await _db
        .into(_db.heldFunds)
        .insert(
          HeldFundsCompanion.insert(
            id: id,
            userId: userId,
            createdAt: now,
            updatedAt: now,
            personLabel: personLabel,
            accountId: accountId,
            note: Value(note),
          ),
        );
    await _insertEntry(
      heldFundId: id,
      amountMinor: amountMinor,
      kind: HeldFundEntryKind.received,
      transactedAt: transactedAt,
      note: note,
      linkedTransactionId: linkedTransactionId,
    );
    await _transactions.setHeldFund(linkedTransactionId, id);
    return HeldFund(
      id: id,
      personLabel: personLabel,
      accountId: accountId,
      status: HeldFundStatus.open,
      note: note,
    );
  }

  /// Undoes [receive] for a transaction that was tagged by mistake.
  /// Only meant for the common case — a fund with just the one
  /// receiving entry this transaction created — so it drops the whole
  /// fund rather than trying to unwind a partially-settled one.
  Future<void> release(String transactionId) async {
    final transaction = await _transactions.byId(transactionId);
    final heldFundId = transaction?.heldFundId;
    if (heldFundId == null) return;
    final now = Iso.nowUtc();
    await (_db.update(
      _db.heldFundEntries,
    )..where((e) => e.heldFundId.equals(heldFundId))).write(
      HeldFundEntriesCompanion(deletedAt: Value(now), updatedAt: Value(now)),
    );
    await (_db.update(
      _db.heldFunds,
    )..where((f) => f.id.equals(heldFundId))).write(
      HeldFundsCompanion(deletedAt: Value(now), updatedAt: Value(now)),
    );
    await _transactions.setHeldFund(transactionId, null);
  }

  /// Records money paid back toward [heldFundId], up to what remains.
  /// [linkedTransactionId], when given, is the real debit that paid it
  /// — tagged so it never counts as the user's own spend either. Marks
  /// the fund settled once nothing remains.
  Future<void> returnFunds({
    required String heldFundId,
    required int amountMinor,
    required DateTime transactedAt,
    String? note,
    String? linkedTransactionId,
  }) async {
    if (amountMinor <= 0) {
      throw ArgumentError('Amount must be positive');
    }
    final remaining = (await watchRemaining().first)[heldFundId] ?? 0;
    if (amountMinor > remaining) {
      throw ArgumentError('Cannot return more than what remains held');
    }
    await _insertEntry(
      heldFundId: heldFundId,
      amountMinor: amountMinor,
      kind: HeldFundEntryKind.returned,
      transactedAt: transactedAt,
      note: note,
      linkedTransactionId: linkedTransactionId,
    );
    if (linkedTransactionId != null) {
      await _transactions.setHeldFund(linkedTransactionId, heldFundId);
    }
    if (amountMinor == remaining) {
      await (_db.update(
        _db.heldFunds,
      )..where((f) => f.id.equals(heldFundId))).write(
        HeldFundsCompanion(
          status: Value(HeldFundStatus.settled.dbName),
          updatedAt: Value(Iso.nowUtc()),
        ),
      );
    }
  }

  Future<void> _insertEntry({
    required String heldFundId,
    required int amountMinor,
    required HeldFundEntryKind kind,
    required DateTime transactedAt,
    String? note,
    String? linkedTransactionId,
  }) async {
    final now = Iso.nowUtc();
    await _db
        .into(_db.heldFundEntries)
        .insert(
          HeldFundEntriesCompanion.insert(
            id: Ids.newId(),
            userId: userId,
            createdAt: now,
            updatedAt: now,
            heldFundId: heldFundId,
            amountMinor: amountMinor,
            kind: kind.dbName,
            transactedAt: Iso.fromDateTime(transactedAt),
            note: Value(note),
            linkedTransactionId: Value(linkedTransactionId),
          ),
        );
  }
}
