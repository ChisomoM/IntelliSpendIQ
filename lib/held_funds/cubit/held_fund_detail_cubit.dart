import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:intellispendiq/core/money.dart';
import 'package:intellispendiq/data/repositories/held_fund_repository.dart';
import 'package:intellispendiq/domain/models/held_fund.dart';
import 'package:intellispendiq/domain/models/held_fund_entry.dart';

part 'held_fund_detail_state.dart';

/// One held fund's live remaining total, its receive/return history,
/// and the action that pays (some of) it back.
class HeldFundDetailCubit extends Cubit<HeldFundDetailState> {
  HeldFundDetailCubit({
    required HeldFundRepository heldFunds,
    required String heldFundId,
  }) : _heldFunds = heldFunds,
       super(HeldFundDetailState(heldFundId: heldFundId));

  final HeldFundRepository _heldFunds;

  StreamSubscription<List<HeldFund>>? _fundsSubscription;
  StreamSubscription<Map<String, int>>? _remainingSubscription;
  StreamSubscription<List<HeldFundEntry>>? _entriesSubscription;

  void loadUnawaited() => unawaited(load());

  Future<void> load() async {
    emit(state.copyWith(status: HeldFundDetailStatus.loading));
    await _fundsSubscription?.cancel();
    await _remainingSubscription?.cancel();
    await _entriesSubscription?.cancel();

    _fundsSubscription = _heldFunds.watchAll().listen(_onFunds);
    _remainingSubscription = _heldFunds.watchRemaining().listen(
      (remaining) => emit(
        state.copyWith(remainingMinor: remaining[state.heldFundId] ?? 0),
      ),
    );
    _entriesSubscription = _heldFunds
        .watchEntries(state.heldFundId)
        .listen((entries) => emit(state.copyWith(entries: entries)));
  }

  void _onFunds(List<HeldFund> funds) {
    final fund = funds.where((f) => f.id == state.heldFundId).firstOrNull;
    if (fund == null) {
      emit(state.copyWith(status: HeldFundDetailStatus.notFound));
      return;
    }
    emit(state.copyWith(status: HeldFundDetailStatus.loaded, fund: fund));
  }

  Future<void> returnFunds({
    required String amount,
    required DateTime transactedAt,
    String? note,
  }) async {
    final amountMinor = Money.tryParseToMinor(amount);
    if (amountMinor == null || amountMinor <= 0) {
      emit(
        state.copyWith(
          status: HeldFundDetailStatus.invalid,
          errorMessage: 'Enter an amount like 250.00',
        ),
      );
      return;
    }
    if (amountMinor > state.remainingMinor) {
      emit(
        state.copyWith(
          status: HeldFundDetailStatus.invalid,
          errorMessage: 'That is more than what remains held',
        ),
      );
      return;
    }
    await _heldFunds.returnFunds(
      heldFundId: state.heldFundId,
      amountMinor: amountMinor,
      transactedAt: transactedAt,
      note: note,
    );
    emit(state.copyWith(status: HeldFundDetailStatus.loaded));
  }

  @override
  Future<void> close() async {
    await _fundsSubscription?.cancel();
    await _remainingSubscription?.cancel();
    await _entriesSubscription?.cancel();
    return super.close();
  }
}
