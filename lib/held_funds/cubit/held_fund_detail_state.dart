part of 'held_fund_detail_cubit.dart';

enum HeldFundDetailStatus { initial, loading, loaded, invalid, notFound }

class HeldFundDetailState extends Equatable {
  const HeldFundDetailState({
    required this.heldFundId,
    this.status = HeldFundDetailStatus.initial,
    this.fund,
    this.remainingMinor = 0,
    this.entries = const [],
    this.errorMessage,
  });

  final String heldFundId;
  final HeldFundDetailStatus status;
  final HeldFund? fund;
  final int remainingMinor;
  final List<HeldFundEntry> entries;
  final String? errorMessage;

  HeldFundDetailState copyWith({
    HeldFundDetailStatus? status,
    HeldFund? fund,
    int? remainingMinor,
    List<HeldFundEntry>? entries,
    String? errorMessage,
  }) {
    return HeldFundDetailState(
      heldFundId: heldFundId,
      status: status ?? this.status,
      fund: fund ?? this.fund,
      remainingMinor: remainingMinor ?? this.remainingMinor,
      entries: entries ?? this.entries,
      errorMessage: errorMessage,
    );
  }

  @override
  List<Object?> get props => [
    heldFundId,
    status,
    fund,
    remainingMinor,
    entries,
    errorMessage,
  ];
}
