import 'package:flutter/material.dart';

import '../models/etf.dart';
import '../services/portfolio_repository.dart';
import '../theme/app_theme.dart';

class SettingsScreen extends StatefulWidget {
  final PortfolioRepository repository;
  const SettingsScreen({super.key, required this.repository});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _budgetController;
  late final TextEditingController _minOrderController;
  late final TextEditingController _commissionRateController;

  @override
  void initState() {
    super.initState();
    final repo = widget.repository;
    _budgetController = TextEditingController(
      text: repo.monthlyBudget.toStringAsFixed(0),
    );
    _minOrderController = TextEditingController(
      text: repo.minOrderAmount.toStringAsFixed(0),
    );
    _commissionRateController = TextEditingController(
      text: repo.commissionRatePct.toStringAsFixed(2),
    );
  }

  @override
  void dispose() {
    _budgetController.dispose();
    _minOrderController.dispose();
    _commissionRateController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.repository,
      builder: (context, _) => _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final repo = widget.repository;
    final target = repo.targetAllocation;
    final missingWeight = repo.etfs
        .where((e) => repo.acwiWeightFor(e) <= 0)
        .toList();
    String pct(double v) => '${v.toStringAsFixed(1).replaceAll('.', ',')} %';

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, bottomSafePadding(context)),
      children: [
        Text('ETF suivis', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        if (missingWeight.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              'Poids MSCI ACWI inconnu pour ${missingWeight.map((e) => e.name).join(', ')} : '
              'exclu de la répartition (réessaie plus tard, ou saisis-le si sa région est « Autre »).',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        for (final etf in repo.etfs)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              child: ListTile(
                title: Text(etf.name.isEmpty ? etf.isin : etf.name),
                subtitle: Text(
                  '${etf.isin} · ${etf.region.label}\n'
                  'Cible ${pct(target.monthPctFor(etf.isin))}',
                ),
                isThreeLine: true,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.edit),
                      onPressed: () => _openEtfDialog(context, existing: etf),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => repo.removeEtf(etf.isin),
                    ),
                  ],
                ),
              ),
            ),
          ),
        OutlinedButton.icon(
          icon: const Icon(Icons.add),
          label: const Text('Ajouter un ETF (par ISIN)'),
          onPressed: () => _openEtfDialog(context),
        ),
        const Divider(height: 32),
        Text(
          'Investissement mensuel',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _budgetController,
          decoration: const InputDecoration(
            labelText: 'Budget mensuel visé (€)',
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (v) {
            final value = double.tryParse(v.replaceAll(',', '.'));
            if (value != null) repo.setMonthlyBudget(value);
          },
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _minOrderController,
          decoration: const InputDecoration(
            labelText: 'Montant minimum par ordre BoursoBank (€)',
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (v) {
            final value = double.tryParse(v.replaceAll(',', '.'));
            if (value != null) repo.setMinOrderAmount(value);
          },
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _commissionRateController,
          decoration: const InputDecoration(
            labelText: 'Taux de commission BoursoBank (%)',
            helperText:
                'Utilisé pour calculer le montant exact à virer (achat + commission).',
            helperMaxLines: 2,
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (v) {
            final value = double.tryParse(v.replaceAll(',', '.'));
            if (value != null) repo.setCommissionRatePct(value);
          },
        ),
        const Divider(height: 32),
        Text('Rappel mensuel', style: Theme.of(context).textTheme.titleMedium),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Activer le rappel'),
          value: repo.reminderEnabled,
          onChanged: (v) => repo.setReminderEnabled(v),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Jour du mois'),
          trailing: DropdownButton<int>(
            value: repo.reminderDay,
            items: [
              for (var d = 1; d <= 28; d++)
                DropdownMenuItem(value: d, child: Text('$d')),
            ],
            onChanged: (d) {
              if (d != null) repo.setReminderDay(d);
            },
          ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Heure du rappel'),
          trailing: TextButton(
            onPressed: () async {
              final picked = await showTimePicker(
                context: context,
                initialTime: TimeOfDay(
                  hour: repo.reminderHour,
                  minute: repo.reminderMinute,
                ),
              );
              if (picked != null) {
                await repo.setReminderTime(
                  hour: picked.hour,
                  minute: picked.minute,
                );
              }
            },
            child: Text(
              TimeOfDay(
                hour: repo.reminderHour,
                minute: repo.reminderMinute,
              ).format(context),
            ),
          ),
        ),
        // Test-notification button removed from the UI —
        // NotificationService.showTestNotification() is kept as-is so it's
        // a re-add of the import below plus this button away from coming
        // back if notifications need debugging again:
        //   import '../notification_service.dart';
        //   OutlinedButton.icon(
        //     icon: const Icon(Icons.notifications_active_outlined),
        //     label: const Text('Envoyer une notification de test'),
        //     onPressed: () => NotificationService.instance.showTestNotification(),
        //   ),
      ],
    );
  }

  Future<void> _openEtfDialog(BuildContext context, {Etf? existing}) async {
    final repo = widget.repository;
    final isinController = TextEditingController(text: existing?.isin ?? '');
    final nameController = TextEditingController(text: existing?.name ?? '');
    final categoryController = TextEditingController(
      text: existing?.category ?? '',
    );
    final weightController = TextEditingController(
      text: existing != null && existing.region == AcwiRegion.manual
          ? existing.acwiWeightPct.toString()
          : '',
    );
    var region = existing?.region ?? AcwiRegion.us;

    final result = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(existing == null ? 'Ajouter un ETF' : 'Modifier un ETF'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: isinController,
                enabled: existing == null,
                decoration: const InputDecoration(labelText: 'ISIN'),
                textCapitalization: TextCapitalization.characters,
              ),
              TextField(
                controller: nameController,
                decoration: const InputDecoration(labelText: 'Nom (libre)'),
              ),
              TextField(
                controller: categoryController,
                decoration: const InputDecoration(
                  labelText: 'Catégorie (ex. Europe, US, Émergents)',
                ),
              ),
              DropdownButtonFormField<AcwiRegion>(
                initialValue: region,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Région MSCI ACWI',
                ),
                items: [
                  for (final r in AcwiRegion.values)
                    DropdownMenuItem(value: r, child: Text(r.label)),
                ],
                onChanged: (r) {
                  if (r != null) setDialogState(() => region = r);
                },
              ),
              if (region == AcwiRegion.manual)
                TextField(
                  controller: weightController,
                  decoration: const InputDecoration(
                    labelText: 'Poids de la région dans le MSCI ACWI (%)',
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );

    if (result == true) {
      final isin = isinController.text.trim().toUpperCase();
      if (isin.isEmpty) return;
      final etf = Etf(
        isin: isin,
        name: nameController.text.trim().isEmpty
            ? isin
            : nameController.text.trim(),
        category: categoryController.text.trim(),
        region: region,
        acwiWeightPct: region == AcwiRegion.manual
            ? double.tryParse(weightController.text.replaceAll(',', '.')) ?? 0
            : existing?.acwiWeightPct ?? 0,
      );
      await repo.addOrUpdateEtf(etf);
    }
  }
}
