import 'package:flutter_test/flutter_test.dart';

import 'package:etf_reminder/models/etf.dart';
import 'package:etf_reminder/services/target_allocation.dart';

const us = Etf(isin: 'US', name: 'S&P 500', category: 'US', region: AcwiRegion.us, acwiWeightPct: 62.7);
const eu = Etf(isin: 'EU', name: 'Europe', category: 'Europe', region: AcwiRegion.europe, acwiWeightPct: 14.9);
const em = Etf(isin: 'EM', name: 'Émergents', category: 'Émergents', region: AcwiRegion.emerging, acwiWeightPct: 11.3);

const weights = {'US': 62.7, 'EU': 14.9, 'EM': 11.3};

void main() {
  test('base target is the end-2025 one from the rule: US 52 / Europe 25 / EM 23', () {
    final t = computeTargetAllocation(etfs: [us, eu, em], acwiWeightPctByIsin: weights, perf6mPctByIsin: {});
    expect(t.trendApplied, isFalse);
    expect(t.byIsin['US']!.basePct, closeTo(51.9, 0.1));
    expect(t.byIsin['EU']!.basePct, closeTo(25.0, 0.1));
    expect(t.byIsin['EM']!.basePct, closeTo(23.0, 0.1));
    // Without trend data, the month target is the base.
    expect(t.monthPctFor('US'), t.byIsin['US']!.basePct);
  });

  test('best 6-month performer gets +10 pts, worst −10, middle unchanged', () {
    final t = computeTargetAllocation(
      etfs: [us, eu, em],
      acwiWeightPctByIsin: weights,
      perf6mPctByIsin: {'US': 4.0, 'EU': -2.0, 'EM': 12.0},
    );
    expect(t.trendApplied, isTrue);
    expect(t.byIsin['EM']!.tiltPct, 10);
    expect(t.byIsin['EU']!.tiltPct, -10);
    expect(t.byIsin['US']!.tiltPct, 0);
    expect(t.monthPctFor('EM'), closeTo(33.0, 0.1));
    expect(t.monthPctFor('EU'), closeTo(15.0, 0.1));
    final sum = ['US', 'EU', 'EM'].fold<double>(0, (s, i) => s + t.monthPctFor(i));
    expect(sum, closeTo(100, 1e-9));
  });

  test('trend is skipped if any 6-month performance is missing', () {
    final t = computeTargetAllocation(
      etfs: [us, eu, em],
      acwiWeightPctByIsin: weights,
      perf6mPctByIsin: {'US': 4.0, 'EM': 12.0},
    );
    expect(t.trendApplied, isFalse);
    expect(t.byIsin.values.every((e) => e.tiltPct == 0), isTrue);
  });

  test('ETF with no ACWI weight is excluded', () {
    const other = Etf(isin: 'X', name: 'X', category: '', region: AcwiRegion.manual, acwiWeightPct: 0);
    final t = computeTargetAllocation(etfs: [us, eu, other], acwiWeightPctByIsin: weights, perf6mPctByIsin: {});
    expect(t.monthPctFor('X'), 0);
    expect(t.monthPctFor('US') + t.monthPctFor('EU'), closeTo(100, 1e-9));
  });
}
