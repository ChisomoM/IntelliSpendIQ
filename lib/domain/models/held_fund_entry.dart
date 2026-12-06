import 'package:equatable/equatable.dart';
import 'package:intellispendiq/domain/models/enums.dart';

/// One movement against a [HeldFund] — money received on its behalf,
/// or money returned. Never a [Transaction] itself for the same reason
/// a [SavingsGoalEntry] isn't: "how much is still held" must always be
/// a sum over entries, never a mutable counter that could drift. When
/// the movement was captured as a real transaction (an SMS credit, or
/// an outbound payment settling it), [linkedTransactionId] points at
/// it — that transaction's own `heldFundId` is set too, so it never
/// counts toward the user's own income or spend.
class HeldFundEntry extends Equatable {
  const HeldFundEntry({
    required this.id,
    required this.heldFundId,
    required this.amountMinor,
    required this.kind,
    required this.transactedAt,
    this.note,
    this.linkedTransactionId,
  });

  final String id;
  final String heldFundId;

  /// Always positive; [kind] carries the direction.
  final int amountMinor;
  final HeldFundEntryKind kind;
  final DateTime transactedAt;
  final String? note;

  /// The real [Transaction] this entry corresponds to, when the money
  /// moved as a tracked transaction rather than being handed over
  /// untracked (e.g. in cash).
  final String? linkedTransactionId;

  @override
  List<Object?> get props => [
    id,
    heldFundId,
    amountMinor,
    kind,
    transactedAt,
    note,
    linkedTransactionId,
  ];
}
