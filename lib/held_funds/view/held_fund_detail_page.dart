import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intellispendiq/core/time.dart';
import 'package:intellispendiq/data/repositories/held_fund_repository.dart';
import 'package:intellispendiq/design/design.dart';
import 'package:intellispendiq/domain/models/enums.dart';
import 'package:intellispendiq/domain/models/held_fund_entry.dart';
import 'package:intellispendiq/held_funds/cubit/cubit.dart';

class HeldFundDetailPage extends StatelessWidget {
  const HeldFundDetailPage({required this.heldFundId, super.key});

  final String heldFundId;

  static Route<void> route({required String heldFundId}) {
    return MaterialPageRoute<void>(
      builder: (_) => HeldFundDetailPage(heldFundId: heldFundId),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (context) => HeldFundDetailCubit(
        heldFunds: context.read<HeldFundRepository>(),
        heldFundId: heldFundId,
      )..loadUnawaited(),
      child: const HeldFundDetailView(),
    );
  }
}

class HeldFundDetailView extends StatelessWidget {
  const HeldFundDetailView({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<HeldFundDetailCubit, HeldFundDetailState>(
      builder: (context, state) {
        if (state.status == HeldFundDetailStatus.notFound) {
          return const Scaffold(body: Center(child: Text('Not found')));
        }
        final fund = state.fund;
        if (fund == null) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        final colors = Theme.of(context).colorScheme;
        final isOpen = fund.status == HeldFundStatus.open;

        return Scaffold(
          appBar: AppBar(title: Text(fund.personLabel)),
          body: ListView(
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
                      isOpen ? 'STILL HELD' : 'SETTLED',
                      style: AppTypography.chipOverline(
                        color: AppColors.nightText2,
                      ),
                    ),
                    const SizedBox(height: Space.x1),
                    MoneyText(
                      state.remainingMinor,
                      size: MoneySize.display,
                      color: AppColors.nightText,
                    ),
                    if (fund.note?.isNotEmpty ?? false) ...[
                      const SizedBox(height: 4),
                      Text(
                        fund.note!,
                        style: AppTypography.metadata(
                          color: AppColors.nightText2,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (isOpen && state.remainingMinor > 0) ...[
                const SizedBox(height: Space.x2),
                AppButton.primary(
                  label: 'Record money returned',
                  onPressed: () => _ReturnFundsSheet.show(context),
                ),
              ],
              const SizedBox(height: Space.sectionGap),
              Text('History', style: AppTypography.sectionHeader()),
              const SizedBox(height: Space.x1),
              for (final entry in state.entries)
                _EntryTile(entry: entry, colors: colors),
            ],
          ),
        );
      },
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({required this.entry, required this.colors});

  final HeldFundEntry entry;
  final ColorScheme colors;

  @override
  Widget build(BuildContext context) {
    final isReceived = entry.kind == HeldFundEntryKind.received;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.cardGap),
      child: AppCard(
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isReceived ? 'Received' : 'Returned',
                    style: AppTypography.rowTitle(color: colors.onSurface),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    Iso.formatDateDdMmYyyy(entry.transactedAt),
                    style: AppTypography.metadata(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  if (entry.note?.isNotEmpty ?? false) ...[
                    const SizedBox(height: 2),
                    Text(
                      entry.note!,
                      style: AppTypography.metadata(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            MoneyText.signed(entry.amountMinor, isInflow: isReceived),
          ],
        ),
      ),
    );
  }
}

class _ReturnFundsSheet extends StatefulWidget {
  const _ReturnFundsSheet();

  static Future<void> show(BuildContext context) {
    final cubit = context.read<HeldFundDetailCubit>();
    return AppSheet.show<void>(
      context,
      builder: (_) => BlocProvider.value(
        value: cubit,
        child: const _ReturnFundsSheet(),
      ),
    );
  }

  @override
  State<_ReturnFundsSheet> createState() => _ReturnFundsSheetState();
}

class _ReturnFundsSheetState extends State<_ReturnFundsSheet> {
  final _amountController = TextEditingController();
  final _noteController = TextEditingController();

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    final cubit = context.read<HeldFundDetailCubit>();
    final navigator = Navigator.of(context);
    await cubit.returnFunds(
      amount: _amountController.text,
      transactedAt: DateTime.now(),
      note: _noteController.text.trim().isEmpty
          ? null
          : _noteController.text.trim(),
    );
    if (!mounted) return;
    if (cubit.state.status == HeldFundDetailStatus.invalid) return;
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<HeldFundDetailCubit>().state;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Record money returned', style: AppTypography.sectionHeader()),
        const SizedBox(height: Space.x1),
        AmountField(
          controller: _amountController,
          autofocus: true,
          errorText: state.status == HeldFundDetailStatus.invalid
              ? state.errorMessage
              : null,
        ),
        const SizedBox(height: Space.x2),
        AppTextField(controller: _noteController, label: 'Note (optional)'),
        const SizedBox(height: Space.x2),
        AppButton.primary(label: 'Save', onPressed: _confirm),
      ],
    );
  }
}
