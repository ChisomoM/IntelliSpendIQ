import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intellispendiq/data/repositories/held_fund_repository.dart';
import 'package:intellispendiq/design/design.dart';
import 'package:intellispendiq/domain/models/enums.dart';
import 'package:intellispendiq/domain/models/held_fund.dart';
import 'package:intellispendiq/held_funds/cubit/cubit.dart';
import 'package:intellispendiq/held_funds/view/held_fund_detail_page.dart';

/// Every fund someone else's money has ever opened — open ones first,
/// settled ones below for the record. There's no "add" here: a fund
/// only ever opens from "Hold for someone" on a real credit
/// transaction, same as a transfer only ever comes from converting one.
class HeldFundsPage extends StatelessWidget {
  const HeldFundsPage({super.key});

  static Route<void> route() {
    return MaterialPageRoute<void>(builder: (_) => const HeldFundsPage());
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (context) =>
          HeldFundsCubit(context.read<HeldFundRepository>())..loadUnawaited(),
      child: const HeldFundsView(),
    );
  }
}

class HeldFundsView extends StatelessWidget {
  const HeldFundsView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Holding for others')),
      body: BlocBuilder<HeldFundsCubit, HeldFundsState>(
        builder: (context, state) {
          if (state.status == HeldFundsStatus.initial ||
              state.status == HeldFundsStatus.loading) {
            return const Center(child: CircularProgressIndicator());
          }
          if (state.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(Space.gutter),
                child: Text(
                  "Nothing held right now. Mark a received transaction as "
                  '"Hold for someone" to track it here.',
                  textAlign: TextAlign.center,
                  style: AppTypography.body(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            );
          }

          final open = state.open;
          final totalRemaining = open.fold<int>(
            0,
            (sum, fund) => sum + state.remainingFor(fund.id),
          );
          final settled = state.funds
              .where((f) => f.status == HeldFundStatus.settled)
              .toList();

          return ListView(
            padding: const EdgeInsets.fromLTRB(
              Space.gutter,
              Space.x1,
              Space.gutter,
              Space.x4,
            ),
            children: [
              HeroCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'HOLDING FOR OTHERS',
                      style: AppTypography.chipOverline(
                        color: AppColors.nightText2,
                      ),
                    ),
                    const SizedBox(height: Space.x1),
                    MoneyText(
                      totalRemaining,
                      size: MoneySize.display,
                      color: AppColors.nightText,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      open.isEmpty
                          ? 'Nothing currently open'
                          : 'across ${open.length} '
                                '${open.length == 1 ? 'person' : 'people'}',
                      style: AppTypography.metadata(
                        color: AppColors.nightText2,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: Space.sectionGap),
              for (final fund in open)
                _HeldFundTile(
                  fund: fund,
                  remainingMinor: state.remainingFor(fund.id),
                  onTap: () => Navigator.of(
                    context,
                  ).push<void>(HeldFundDetailPage.route(heldFundId: fund.id)),
                ),
              if (settled.isNotEmpty) ...[
                const SizedBox(height: Space.sectionGap),
                Text('Settled', style: AppTypography.sectionHeader()),
                const SizedBox(height: Space.x1),
                for (final fund in settled)
                  _HeldFundTile(
                    fund: fund,
                    remainingMinor: 0,
                    onTap: () => Navigator.of(context).push<void>(
                      HeldFundDetailPage.route(heldFundId: fund.id),
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _HeldFundTile extends StatelessWidget {
  const _HeldFundTile({
    required this.fund,
    required this.remainingMinor,
    required this.onTap,
  });

  final HeldFund fund;
  final int remainingMinor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.cardGap),
      child: AppCard(
        onTap: onTap,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    fund.personLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.rowTitle(color: colors.onSurface),
                  ),
                  if (fund.note?.isNotEmpty ?? false) ...[
                    const SizedBox(height: 2),
                    Text(
                      fund.note!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.metadata(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            MoneyText(
              remainingMinor,
              size: MoneySize.row,
              color: fund.status == HeldFundStatus.settled
                  ? colors.onSurfaceVariant
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}
