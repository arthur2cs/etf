import 'package:flutter/material.dart';

import '../models/etf.dart';
import '../services/portfolio_repository.dart';
import '../theme/app_theme.dart';

/// Opens the "how the app decides" sheet (tap on the fox in the app bar).
Future<void> showRulesSheet(BuildContext context, PortfolioRepository repo) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => _RulesSheet(repo: repo),
  );
}

/// The allocation rules, one numbered step each, with today's figures as a
/// small chip line under the steps that have some.
class _RulesSheet extends StatelessWidget {
  final PortfolioRepository repo;
  const _RulesSheet({required this.repo});

  static String _pct(double v) =>
      '${v.toStringAsFixed(1).replaceAll('.', ',')} %';

  static String _date(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  static String _short(Etf e) => switch (e.region) {
    AcwiRegion.us => 'US',
    AcwiRegion.europe => 'Europe',
    AcwiRegion.emerging => 'Émergents',
    AcwiRegion.manual => e.name,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final target = repo.targetAllocation;
    final etfs = repo.etfs.where(
      (e) =>
          target.byIsin[e.isin]?.basePct != null &&
          target.byIsin[e.isin]!.basePct > 0,
    );
    final budget = '${repo.monthlyBudget.toStringAsFixed(0)} €';
    final asOf = repo.acwiWeights?.asOf ?? repo.acwiWeights?.fetchedAt;
    final weightsDate = asOf == null ? null : 'Poids ACWI au ${_date(asOf)}.';

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        8,
        8,
        MediaQuery.of(context).padding.bottom + 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Règles de calcul',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: 'Fermer',
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _Step(
                    number: 1,
                    title: 'Cible de base',
                    body:
                        'Poids de chaque région dans le MSCI ACWI, ramenés à 100 %, '
                        'puis moyennés avec une part égale.',
                    chips: [
                      for (final e in etfs)
                        '${_short(e)} ${_pct(target.byIsin[e.isin]!.acwiWeightPct)} '
                            '→ ${_pct(target.byIsin[e.isin]!.basePct)}',
                    ],
                    note: weightsDate,
                    noteIsError: false,
                  ),
                  _Step(
                    number: 2,
                    title: 'Tendance du mois',
                    body:
                        'Sur 6 mois, le meilleur ETF gagne +10 pts de cible, le moins bon en perd 10.',
                    chips: [
                      for (final e in etfs)
                        () {
                          final t = target.byIsin[e.isin]!;
                          final perf = t.perf6mPct;
                          final perfText = perf == null
                              ? '?'
                              : '${perf >= 0 ? '+' : '−'}${perf.abs().toStringAsFixed(1).replaceAll('.', ',')} %';
                          return '${_short(e)} $perfText → ${_pct(t.monthPct)}';
                        }(),
                    ],
                    noteIsError: true,
                    note: target.trendApplied
                        ? null
                        : 'Perf. manquante : pas d\'ajustement ce mois-ci.',
                  ),
                  _Step(
                    number: 3,
                    title: 'Achat',
                    body:
                        'L\'ETF le plus en retard sur sa cible, pour environ $budget, en actions entières.',
                    formula:
                        'retard = cible × (portefeuille + $budget) − ligne',
                  ),
                  const _Step(
                    number: 4,
                    title: 'Jamais de vente',
                    body: 'Seuls les achats rééquilibrent le portefeuille.',
                    last: true,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Cours et perf. : Yahoo Finance · Poids ACWI : SPDR MSCI ACWI. '
                    'Recalculé à chaque ouverture.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  final int number;
  final String title;
  final String body;
  final List<String> chips;
  final String? formula;
  final String? note;
  final bool noteIsError;
  final bool last;

  const _Step({
    required this.number,
    required this.title,
    required this.body,
    this.chips = const [],
    this.formula,
    this.note,
    this.noteIsError = true,
    this.last = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Numbered dot, joined to the next step by a thin line.
          Column(
            children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: AppColors.orange,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  '$number',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: AppColors.ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (!last)
                Expanded(
                  child: Container(
                    width: 2,
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    color: AppColors.orange.withValues(alpha: 0.3),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(top: 3, bottom: last ? 0 : 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(body, style: theme.textTheme.bodyMedium),
                  if (formula != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.cream,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        formula!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                  if (chips.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final c in chips)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.cream,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Text(c, style: theme.textTheme.bodySmall),
                          ),
                      ],
                    ),
                  ],
                  if (note != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      note!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: noteIsError
                            ? theme.colorScheme.error
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
