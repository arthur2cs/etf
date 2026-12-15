import 'package:flutter_test/flutter_test.dart';

import 'package:etf_reminder/models/etf.dart';
import 'package:etf_reminder/services/allocation_calculator.dart';

const us = Etf(isin: 'US', name: 'S&P 500', category: 'US', region: AcwiRegion.us, acwiWeightPct: 62.7);
const eu = Etf(isin: 'EU', name: 'Europe', category: 'Europe', region: AcwiRegion.europe, acwiWeightPct: 14.9);
const em = Etf(isin: 'EM', name: 'Émergents', category: 'Émergents', region: AcwiRegion.emerging, acwiWeightPct: 11.3);

EtfHolding h(Etf etf, double shares, double price, double target) => EtfHolding(
      etf: etf,
      sharesHeld: shares,
      investedEur: shares * price,
      currentPrice: price,
      targetPct: target,
    );

MonthlyPlan plan(List<EtfHolding> holdings, {double budget = 300}) =>
    AllocationCalculator().computeMonthlyPlan(
      holdings: holdings,
      availableBudget: budget,
      minOrderAmount: 200,
      commissionRatePct: 0.5,
    );

void main() {
  test('buys the ETF with the largest shortfall, on market value', () {
    // Values: US 1000, EU 500, EM 100 → total 1600, +300 = 1900.
    // Shortfalls: US 0.52×1900−1000 = −12, EU 0.25×1900−500 = −25,
    // EM 0.23×1900−100 = 337 → EM.
    final p = plan([h(us, 10, 100, 52), h(eu, 20, 25, 25), h(em, 4, 25, 23)]);
    expect(p.purchases, hasLength(1));
    expect(p.purchases.single.etf.isin, 'EM');
    expect(p.shortfallByIsin['US'], closeTo(-12, 1e-9));
    expect(p.shortfallByIsin['EM'], closeTo(337, 1e-9));
    final sum = p.shortfallByIsin.values.fold<double>(0, (s, v) => s + v);
    expect(sum, closeTo(300, 1e-9));
  });

  test('order is about the budget in whole shares', () {
    final p = plan([h(us, 0, 21.03, 52), h(eu, 0, 18.46, 25), h(em, 0, 35.6, 23)]);
    final buy = p.purchases.single;
    expect(buy.etf.isin, 'US');
    expect(buy.shares, 14); // 300 / 21.03 = 14.27
    expect(buy.amountEur, closeTo(294.42, 0.01));
    expect((buy.amountEur - 300).abs(), lessThanOrEqualTo(15));
    expect(buy.commissionEur, closeTo(1.47, 0.001));
  });

  test('market value, not cost basis, decides', () {
    // Same cost basis everywhere, but Europe's price doubled.
    final holdings = [
      EtfHolding(etf: us, sharesHeld: 10, investedEur: 500, currentPrice: 50, targetPct: 34),
      EtfHolding(etf: eu, sharesHeld: 10, investedEur: 500, currentPrice: 100, targetPct: 33),
      EtfHolding(etf: em, sharesHeld: 10, investedEur: 500, currentPrice: 49, targetPct: 33),
    ];
    final p = plan(holdings);
    expect(p.purchases.single.etf.isin, isNot('EU'));
  });

  test('never below the minimum order', () {
    final p = plan([h(us, 0, 150, 100)], budget: 210);
    expect(p.purchases.single.shares, 2); // round(1.4)=1 → 150 < 200
  });

  test('budget under the minimum order: nothing to buy', () {
    final p = plan([h(us, 0, 20, 100)], budget: 150);
    expect(p.purchases, isEmpty);
  });

  test('missing price on a held line is an error', () {
    final holdings = [
      EtfHolding(etf: us, sharesHeld: 3, investedEur: 60, currentPrice: null, targetPct: 50),
      h(eu, 0, 20, 50),
    ];
    expect(() => plan(holdings), throwsA(isA<AllocationError>()));
  });

  test('over months, buying only steers the portfolio towards the target', () {
    const prices = {'US': 21.0, 'EU': 18.5, 'EM': 35.6};
    const targets = {'US': 52.0, 'EU': 25.0, 'EM': 23.0};
    final shares = {'US': 0.0, 'EU': 20.0, 'EM': 0.0}; // starts all-Europe
    for (var month = 0; month < 36; month++) {
      final p = plan([
        for (final e in [us, eu, em]) h(e, shares[e.isin]!, prices[e.isin]!, targets[e.isin]!),
      ]);
      final buy = p.purchases.single;
      shares[buy.etf.isin] = shares[buy.etf.isin]! + buy.shares;
    }
    final values = {for (final k in shares.keys) k: shares[k]! * prices[k]!};
    final total = values.values.fold<double>(0, (s, v) => s + v);
    for (final k in targets.keys) {
      expect(values[k]! / total * 100, closeTo(targets[k]!, 3), reason: k);
    }
  });
}
