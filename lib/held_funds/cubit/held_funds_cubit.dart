import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:intellispendiq/data/repositories/held_fund_repository.dart';
import 'package:intellispendiq/domain/models/enums.dart';
import 'package:intellispendiq/domain/models/held_fund.dart';

part 'held_funds_state.dart';

/// Every held fund and each one's live remaining total. Funds are only
/// ever opened from the "Hold for someone" action on an existing
/// transaction — there's no "add" here, same as how a transfer only
/// ever comes from converting a real entry.
class HeldFundsCubit extends Cubit<HeldFundsState> {
  HeldFundsCubit(this._heldFunds) : super(const HeldFundsState());

  final HeldFundRepository _heldFunds;

  StreamSubscription<List<HeldFund>>? _fundsSubscription;
  StreamSubscription<Map<String, int>>? _remainingSubscription;

  void loadUnawaited() => unawaited(load());

  Future<void> load() async {
    emit(state.copyWith(status: HeldFundsStatus.loading));
    await _fundsSubscription?.cancel();
    await _remainingSubscription?.cancel();

    _fundsSubscription = _heldFunds.watchAll().listen(
      (funds) =>
          emit(state.copyWith(status: HeldFundsStatus.loaded, funds: funds)),
    );
    _remainingSubscription = _heldFunds.watchRemaining().listen(
      (remaining) => emit(state.copyWith(remaining: remaining)),
    );
  }

  @override
  Future<void> close() async {
    await _fundsSubscription?.cancel();
    await _remainingSubscription?.cancel();
    return super.close();
  }
}
