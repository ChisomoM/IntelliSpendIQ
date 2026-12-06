part of 'held_funds_cubit.dart';

enum HeldFundsStatus { initial, loading, loaded }

class HeldFundsState extends Equatable {
  const HeldFundsState({
    this.status = HeldFundsStatus.initial,
    this.funds = const [],
    this.remaining = const {},
  });

  final HeldFundsStatus status;
  final List<HeldFund> funds;

  /// Each fund's live remaining total — see
  /// `HeldFundRepository.watchRemaining`. A fund missing here (before
  /// the first emission arrives) reads as zero via [remainingFor].
  final Map<String, int> remaining;

  bool get isEmpty => status == HeldFundsStatus.loaded && funds.isEmpty;

  int remainingFor(String fundId) => remaining[fundId] ?? 0;

  List<HeldFund> get open =>
      funds.where((f) => f.status == HeldFundStatus.open).toList();

  HeldFundsState copyWith({
    HeldFundsStatus? status,
    List<HeldFund>? funds,
    Map<String, int>? remaining,
  }) {
    return HeldFundsState(
      status: status ?? this.status,
      funds: funds ?? this.funds,
      remaining: remaining ?? this.remaining,
    );
  }

  @override
  List<Object?> get props => [status, funds, remaining];
}
