import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:intellispendiq/core/time.dart';
import 'package:intellispendiq/data/repositories/account_repository.dart';
import 'package:intellispendiq/data/repositories/budget_period_repository.dart';
import 'package:intellispendiq/data/repositories/category_repository.dart';
import 'package:intellispendiq/data/repositories/held_fund_repository.dart';
import 'package:intellispendiq/data/repositories/raw_capture_repository.dart';
import 'package:intellispendiq/data/repositories/savings_goal_repository.dart';
import 'package:intellispendiq/data/repositories/transaction_repository.dart';
import 'package:intellispendiq/data/repositories/wishlist_repository.dart';
import 'package:intellispendiq/domain/models/account.dart';
import 'package:intellispendiq/domain/models/budget_period.dart';
import 'package:intellispendiq/domain/models/category.dart';
import 'package:intellispendiq/domain/models/category_budget.dart';
import 'package:intellispendiq/domain/models/enums.dart';
import 'package:intellispendiq/domain/models/held_fund.dart';
import 'package:intellispendiq/domain/models/savings_goal.dart';
import 'package:intellispendiq/domain/models/transaction.dart';
import 'package:intellispendiq/domain/models/wishlist_item.dart';
import 'package:intl/intl.dart';

part 'dashboard_state.dart';

/// At-a-glance numbers for the Home tab: what every account holds,
/// this budget period's spend against its plan, the biggest
/// categories, the most recent activity, and how much is waiting in
/// the Review Inbox.
class DashboardCubit extends Cubit<DashboardState> {
  DashboardCubit({
    required TransactionRepository transactions,
    required CategoryRepository categories,
    required BudgetPeriodRepository budgetPeriods,
    required RawCaptureRepository rawCaptures,
    required AccountRepository accounts,
    required SavingsGoalRepository savingsGoals,
    required WishlistRepository wishlist,
    required HeldFundRepository heldFunds,
    BudgetPeriod? initialPeriod,
  }) : _transactions = transactions,
       _categories = categories,
       _budgetPeriods = budgetPeriods,
       _rawCaptures = rawCaptures,
       _accounts = accounts,
       _savingsGoals = savingsGoals,
       _wishlist = wishlist,
       _heldFunds = heldFunds,
       super(DashboardState(budgetPeriod: initialPeriod));

  final TransactionRepository _transactions;
  final CategoryRepository _categories;
  final BudgetPeriodRepository _budgetPeriods;
  final RawCaptureRepository _rawCaptures;
  final AccountRepository _accounts;
  final SavingsGoalRepository _savingsGoals;
  final WishlistRepository _wishlist;
  final HeldFundRepository _heldFunds;
  StreamSubscription<List<Category>>? _categoriesSubscription;
  StreamSubscription<List<CategoryBudget>>? _categoryBudgetSubscription;
  StreamSubscription<List<CategorySpend>>? _categorySpendSubscription;
  StreamSubscription<List<Transaction>>? _recentSubscription;
  StreamSubscription<int>? _reviewSubscription;
  StreamSubscription<int>? _failedSubscription;
  StreamSubscription<BudgetPeriod?>? _periodSubscription;
  StreamSubscription<List<Account>>? _accountsSubscription;
  StreamSubscription<Map<String, int>>? _balanceSubscription;
  StreamSubscription<List<SavingsGoal>>? _savingsGoalsSubscription;
  StreamSubscription<Map<String, int>>? _savingsGoalsSavedSubscription;
  StreamSubscription<List<WishlistItem>>? _wishlistSubscription;
  StreamSubscription<List<HeldFund>>? _heldFundsSubscription;
  StreamSubscription<Map<String, int>>? _heldFundsRemainingSubscription;

  /// How many categories the Top categories card shows.
  static const _topCategoryLimit = 4;

  // Creating an income category is two separate writes (the category
  // row, then its planned amount for the period), landing via two
  // independent streams with no ordering guarantee between them.
  // Caching each stream's latest value and recomputing from both
  // whenever either fires avoids a one-shot query racing the other
  // write and dropping the new income until something else nudges
  // the categories list again.
  List<Category> _latestCategories = const [];
  Map<String, int> _latestPeriodAmounts = const {};

  void loadUnawaited() => unawaited(load());

  Future<void> load() async {
    emit(state.copyWith(status: DashboardStatus.loading));
    final period =
        state.budgetPeriod ??
        await _budgetPeriods.ensurePeriodContaining(DateTime.now());

    // Accounts and the review counts are not period-scoped, so they
    // subscribe once here rather than being torn down and rebuilt on
    // every period change in [_subscribeToPeriod].
    await _accountsSubscription?.cancel();
    _accountsSubscription = _accounts.watchAll().listen(
      (rows) =>
          emit(state.copyWith(status: DashboardStatus.loaded, accounts: rows)),
    );

    await _balanceSubscription?.cancel();
    _balanceSubscription = _accounts.watchComputedBalances().listen(
      (balances) => emit(state.copyWith(accountBalances: balances)),
    );

    await _savingsGoalsSubscription?.cancel();
    _savingsGoalsSubscription = _savingsGoals.watchAll().listen(
      (rows) => emit(state.copyWith(savingsGoals: rows)),
    );

    await _savingsGoalsSavedSubscription?.cancel();
    _savingsGoalsSavedSubscription = _savingsGoals.watchSaved().listen(
      (saved) => emit(state.copyWith(savingsGoalsSaved: saved)),
    );

    await _wishlistSubscription?.cancel();
    _wishlistSubscription = _wishlist.watchAll().listen(
      (rows) => emit(state.copyWith(wishlistItems: rows)),
    );

    await _heldFundsSubscription?.cancel();
    _heldFundsSubscription = _heldFunds.watchAll().listen(
      (rows) => emit(state.copyWith(heldFunds: rows)),
    );

    await _heldFundsRemainingSubscription?.cancel();
    _heldFundsRemainingSubscription = _heldFunds.watchRemainingByAccount()
        .listen((remaining) => emit(state.copyWith(heldFundsRemaining: remaining)));

    await _reviewSubscription?.cancel();
    _reviewSubscription = _transactions.watchReviewCount().listen(
      (count) => emit(
        state.copyWith(status: DashboardStatus.loaded, needsReviewCount: count),
      ),
    );

    await _failedSubscription?.cancel();
    _failedSubscription = _rawCaptures.watchFailedCount().listen(
      (count) => emit(
        state.copyWith(
          status: DashboardStatus.loaded,
          failedCaptureCount: count,
        ),
      ),
    );

    await _recentSubscription?.cancel();
    _recentSubscription = _transactions
        .watchRecent(limit: 5)
        .listen(
          (rows) => emit(
            state.copyWith(
              status: DashboardStatus.loaded,
              recentTransactions: rows,
            ),
          ),
        );

    await _subscribeToPeriod(period);
  }

  /// Walks to another budget period. Totals are cleared before the new
  /// subscriptions land so the previous period's figures never show
  /// briefly under the new period's label.
  void shiftPeriod(int delta) => unawaited(_shiftPeriod(delta));

  Future<void> _shiftPeriod(int delta) async {
    final current =
        state.budgetPeriod ??
        await _budgetPeriods.ensurePeriodContaining(DateTime.now());
    final next = await _budgetPeriods.shiftPeriod(current, delta);
    if (isClosed) return;
    emit(
      state.copyWith(
        budgetPeriod: next,
        status: DashboardStatus.loading,
        totalSpent: 0,
        topCategories: const [],
        incomeCategories: const [],
      ),
    );
    await _subscribeToPeriod(next);
  }

  Future<void> _subscribeToPeriod(BudgetPeriod period) async {
    // Cancel before emitting, not after: an in-flight event from the
    // previous period's subscriptions would otherwise land between the
    // emit and the cancel and put the old period back into state.
    await _periodSubscription?.cancel();
    await _categoriesSubscription?.cancel();
    await _categoryBudgetSubscription?.cancel();
    await _categorySpendSubscription?.cancel();

    _latestCategories = const [];
    _latestPeriodAmounts = const {};

    emit(state.copyWith(budgetPeriod: period));

    // The overall budget is what spend is measured against, and it is
    // editable from Budgets — without watching it, a plan set on
    // another tab would not reach this screen until a reload.
    _periodSubscription = _budgetPeriods.watchPeriod(period.id).listen((row) {
      if (row == null) return;
      emit(state.copyWith(budgetPeriod: row));
    });

    _categoriesSubscription = _categories.watchAll().listen(_onCategories);

    _categoryBudgetSubscription = _budgetPeriods
        .watchCategoryBudgets(period.id)
        .listen(_onCategoryBudgets);

    _categorySpendSubscription = _transactions
        .watchSpendByCategoryInRange(from: period.startAt, to: period.endAt)
        .listen(_onCategorySpend);
  }

  /// True when [periodId] is still the period on screen. Both handlers
  /// below await a query before emitting, and a period shift during
  /// that await would otherwise publish the old window's totals under
  /// the new window's label.
  bool _stillCurrent(String periodId) =>
      !isClosed && state.budgetPeriod?.id == periodId;

  Future<void> _onCategories(List<Category> categories) async {
    final period = state.budgetPeriod;
    if (period == null) return;
    _latestCategories = categories;

    final totalSpent = await _transactions.totalSpentInRange(
      from: period.startAt,
      to: period.endAt,
    );
    if (!_stillCurrent(period.id)) return;
    emit(
      state.copyWith(
        status: DashboardStatus.loaded,
        incomeCategories: _computeIncomeCategories(),
        categoriesById: {for (final c in categories) c.id: c},
        totalSpent: totalSpent,
      ),
    );
  }

  void _onCategoryBudgets(List<CategoryBudget> budgets) {
    if (state.budgetPeriod == null || isClosed) return;
    _latestPeriodAmounts = {
      for (final b in budgets) b.categoryId: b.amountMinor,
    };
    emit(state.copyWith(incomeCategories: _computeIncomeCategories()));
  }

  List<Category> _computeIncomeCategories() => _latestCategories
      .where((c) => c.isIncome && c.parentId == null)
      .map(
        (c) => Category(
          id: c.id,
          name: c.name,
          icon: c.icon,
          color: c.color,
          parentId: c.parentId,
          isSystem: c.isSystem,
          sortOrder: c.sortOrder,
          type: c.type,
          budgetedAmountMinor: _latestPeriodAmounts[c.id],
        ),
      )
      .where((c) => c.hasBudget)
      .toList();

  Future<void> _onCategorySpend(List<CategorySpend> rows) async {
    final period = state.budgetPeriod;
    if (period == null) return;
    final totalSpent = await _transactions.totalSpentInRange(
      from: period.startAt,
      to: period.endAt,
    );
    if (!_stillCurrent(period.id)) return;
    emit(
      state.copyWith(
        status: DashboardStatus.loaded,
        topCategories: rows.take(_topCategoryLimit).toList(),
        totalSpent: totalSpent,
      ),
    );
  }

  @override
  Future<void> close() async {
    await _categoriesSubscription?.cancel();
    await _categoryBudgetSubscription?.cancel();
    await _categorySpendSubscription?.cancel();
    await _recentSubscription?.cancel();
    await _reviewSubscription?.cancel();
    await _failedSubscription?.cancel();
    await _periodSubscription?.cancel();
    await _accountsSubscription?.cancel();
    await _balanceSubscription?.cancel();
    await _savingsGoalsSubscription?.cancel();
    await _savingsGoalsSavedSubscription?.cancel();
    await _wishlistSubscription?.cancel();
    await _heldFundsSubscription?.cancel();
    await _heldFundsRemainingSubscription?.cancel();
    return super.close();
  }
}
