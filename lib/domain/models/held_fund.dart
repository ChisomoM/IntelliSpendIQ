import 'package:equatable/equatable.dart';
import 'package:intellispendiq/domain/models/enums.dart';

/// Money sitting in one of the user's own accounts that isn't theirs —
/// someone handed it over to hold or pass on. Unlike a [SavingsGoal],
/// no money moves: the cash stays exactly where it physically is, so
/// [Account] balances stay honest. This is a liability ledger only —
/// see [HeldFundEntry] for the movements, and [HeldFundRepository] for
/// how much is still owed.
class HeldFund extends Equatable {
  const HeldFund({
    required this.id,
    required this.personLabel,
    required this.accountId,
    required this.status,
    this.note,
  });

  final String id;

  /// Free text — who the money belongs to. No contacts integration.
  final String personLabel;

  /// The real account this money is physically sitting in.
  final String accountId;
  final String? note;
  final HeldFundStatus status;

  @override
  List<Object?> get props => [id, personLabel, accountId, status, note];
}
