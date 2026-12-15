import '../models/etf.dart';

class EtfHolding {
  final Etf etf;

  /// Shares held, summed over every recorded transaction.
  final double sharesHeld;

  /// Cost basis (sum of gross purchase amounts).
  final double investedEur;
  final double? currentPrice;

  /// This month's target, in % — see TargetAllocation.
  final double targetPct;

  const EtfHolding({
    required this.etf,
    required this.sharesHeld,
    required this.investedEur,
    required this.currentPrice,
    required this.targetPct,
  });

  /// Market value of the line at [currentPrice]. Null if the line holds
  /// shares but no price is known.
  double? get marketValue {
    if (sharesHeld <= 0) return 0;
    final price = currentPrice;
    return price == null ? null : sharesHeld * price;
  }
}

/// One order to place this month, on one ETF.
class PlannedPurchase {
  final Etf etf;
  final double unitPrice;
  final int shares;

  /// Gross share cost (shares × unitPrice).
  final double amountEur;

  /// Estimated BoursoBank commission on top of [amountEur], from the
  /// commission rate setting.
  final double commissionEur;

  /// What to actually transfer to the PEA for this order: amountEur +
  /// commissionEur.
  double get totalToTransfer => amountEur + commissionEur;

  const PlannedPurchase({
    required this.etf,
    required this.unitPrice,
    required this.shares,
    required this.amountEur,
    required this.commissionEur,
  });
}

/// The month's order (a single ETF, per the rule) and the shortfall figures
/// that picked it.
class MonthlyPlan {
  final List<PlannedPurchase> purchases;

  /// Budget left over after rounding to whole shares.
  final double unallocatedEur;

  /// `target × (portfolio value + budget) − line value`, per ISIN.
  final Map<String, double> shortfallByIsin;

  const MonthlyPlan({
    required this.purchases,
    required this.unallocatedEur,
    this.shortfallByIsin = const {},
  });

  double get totalToTransfer =>
      purchases.fold(0, (sum, p) => sum + p.totalToTransfer);
}

class AllocationError implements Exception {
  final String message;
  AllocationError(this.message);

  @override
  String toString() => message;
}

/// Monthly step of the "mi-chemin + tendance" rule:
///
/// 1. Shortfall of each ETF = this month's target × (portfolio market value
///    + monthly budget) − the line's market value.
/// 2. Buy the ETF with the largest shortfall, for about the monthly budget,
///    in whole shares (never below BoursoBank's minimum order).
///
/// Never sells: only purchases steer the allocation. Since the targets sum
/// to 100 %, the shortfalls sum to the budget, so there is always at least
/// one ETF with a positive shortfall to buy.
class AllocationCalculator {
  MonthlyPlan computeMonthlyPlan({
    required List<EtfHolding> holdings,
    required double availableBudget,
    required double minOrderAmount,
    required double commissionRatePct,
  }) {
    final eligible = holdings.where((h) => h.targetPct > 0).toList();
    if (eligible.isEmpty) {
      throw AllocationError(
        'Aucune répartition cible calculée. Renseigne le poids MSCI ACWI de chaque ETF dans les réglages.',
      );
    }

    if (availableBudget < minOrderAmount) {
      return MonthlyPlan(
        purchases: const [],
        unallocatedEur: availableBudget < 0 ? 0 : availableBudget,
      );
    }

    final missingPrice = holdings.where(
      (h) =>
          h.marketValue == null ||
          ((h.currentPrice ?? 0) <= 0 && h.targetPct > 0),
    );
    if (missingPrice.isNotEmpty) {
      throw AllocationError(
        'Prix indisponible pour ${missingPrice.first.etf.name} : impossible de calculer le plan du mois. Réessaie plus tard.',
      );
    }

    final totalValue = holdings.fold<double>(0, (s, h) => s + h.marketValue!);
    final shortfalls = <String, double>{
      for (final h in holdings)
        h.etf.isin:
            h.targetPct / 100 * (totalValue + availableBudget) - h.marketValue!,
    };

    var best = eligible.first;
    for (final h in eligible.skip(1)) {
      if (shortfalls[h.etf.isin]! > shortfalls[best.etf.isin]! + 1e-9) best = h;
    }

    final price = best.currentPrice!;
    final minShares = (minOrderAmount / price).ceil();
    var shares = (availableBudget / price).round();
    if (shares < minShares) shares = minShares;
    if (shares < 1) shares = 1;
    final amount = shares * price;

    final unallocated = availableBudget - amount;
    return MonthlyPlan(
      purchases: [
        PlannedPurchase(
          etf: best.etf,
          unitPrice: price,
          shares: shares,
          amountEur: amount,
          commissionEur: _roundCents(amount * commissionRatePct / 100),
        ),
      ],
      unallocatedEur: unallocated < 0 ? 0 : unallocated,
      shortfallByIsin: shortfalls,
    );
  }

  double _roundCents(double value) => (value * 100).round() / 100;
}
