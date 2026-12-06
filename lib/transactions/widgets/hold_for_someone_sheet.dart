import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intellispendiq/core/money.dart';
import 'package:intellispendiq/data/repositories/held_fund_repository.dart';
import 'package:intellispendiq/design/design.dart';
import 'package:intellispendiq/domain/models/transaction.dart';

/// Tags an already-saved credit transaction as money held for someone
/// else rather than the user's own income — opens a [HeldFund] for it.
/// Operates on [transaction] as it is persisted, not the edit form's
/// in-progress draft, since the ledger entry must match real money
/// that actually arrived.
class HoldForSomeoneSheet extends StatefulWidget {
  const HoldForSomeoneSheet({required this.transaction, super.key});

  final Transaction transaction;

  static Future<void> show(BuildContext context, Transaction transaction) {
    return AppSheet.show<void>(
      context,
      builder: (_) => HoldForSomeoneSheet(transaction: transaction),
    );
  }

  @override
  State<HoldForSomeoneSheet> createState() => _HoldForSomeoneSheetState();
}

class _HoldForSomeoneSheetState extends State<HoldForSomeoneSheet> {
  final _personController = TextEditingController();
  final _noteController = TextEditingController();
  String? _error;
  var _saving = false;

  @override
  void dispose() {
    _personController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    final person = _personController.text.trim();
    if (person.isEmpty) {
      setState(() => _error = "Whose money is this?");
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final heldFunds = context.read<HeldFundRepository>();
    final transaction = widget.transaction;
    await heldFunds.receive(
      personLabel: person,
      accountId: transaction.accountId,
      amountMinor: transaction.amountMinor,
      transactedAt: transaction.transactedAt,
      note: _noteController.text.trim().isEmpty
          ? null
          : _noteController.text.trim(),
      linkedTransactionId: transaction.id,
    );
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Hold for someone', style: AppTypography.sectionHeader()),
        const SizedBox(height: Space.x1),
        Text(
          '${Money.display(widget.transaction.amountMinor)} stops counting '
          "as your own income, and the app will tell you if you start "
          "spending into it.",
          style: AppTypography.metadata(color: colors.onSurfaceVariant),
        ),
        const SizedBox(height: Space.x2),
        AppTextField(
          controller: _personController,
          label: 'Whose money is this?',
          textCapitalization: TextCapitalization.words,
          errorText: _error,
          autofocus: true,
        ),
        const SizedBox(height: Space.x2),
        AppTextField(controller: _noteController, label: 'Note (optional)'),
        const SizedBox(height: Space.x2),
        AppButton.primary(
          label: 'Hold this money',
          onPressed: _saving ? null : _confirm,
        ),
      ],
    );
  }
}
