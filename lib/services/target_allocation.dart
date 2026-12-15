import '../models/etf.dart';

/// One ETF's line in the month's target allocation.
class EtfTarget {
  final String isin;

  /// Region weight in the MSCI ACWI the base was computed from.
  final double acwiWeightPct;

  /// Yearly base target: the region's ACWI weight (renormalized across the
  /// tracked ETFs) averaged with an equal split.
  final double basePct;

  /// Price change over the last 6 months, in %. Null when unknown.
  final double? perf6mPct;

  /// +10, 0 or −10 points depending on the 6-month trend ranking.
  final double tiltPct;

  /// Target actually used for this month's recommendation.
  double get monthPct => basePct + tiltPct;

  const EtfTarget({
    required this.isin,
    required this.acwiWeightPct,
    required this.basePct,
    required this.perf6mPct,
    required this.tiltPct,
  });

  factory EtfTarget.fromJson(Map<String, dynamic> json) => EtfTarget(
    isin: json['isin'] as String,
    acwiWeightPct: (json['acwiWeightPct'] as num? ?? 0).toDouble(),
    basePct: (json['basePct'] as num).toDouble(),
    perf6mPct: (json['perf6mPct'] as num?)?.toDouble(),
    tiltPct: (json['tiltPct'] as num).toDouble(),
  );

  Map<String, dynamic> toJson() => {
    'isin': isin,
    'acwiWeightPct': acwiWeightPct,
    'basePct': basePct,
    'perf6mPct': perf6mPct,
    'tiltPct': tiltPct,
  };
}

/// The "mi-chemin + tendance" target allocation, as computed at a given
/// moment (every app launch / refresh).
class TargetAllocation {
  final Map<String, EtfTarget> byIsin;
  final DateTime computedAt;

  /// False when the 6-month performance of at least one ETF couldn't be
  /// fetched: the trend tilt is then skipped and the base target is used
  /// as-is, rather than ranking on partial data.
  final bool trendApplied;

  const TargetAllocation({
    required this.byIsin,
    required this.computedAt,
    required this.trendApplied,
  });

  double monthPctFor(String isin) => byIsin[isin]?.monthPct ?? 0;

  factory TargetAllocation.fromJson(Map<String, dynamic> json) =>
      TargetAllocation(
        byIsin: {
          for (final t in (json['targets'] as List<dynamic>))
            (t as Map<String, dynamic>)['isin'] as String: EtfTarget.fromJson(
              t,
            ),
        },
        computedAt: DateTime.parse(json['computedAt'] as String),
        trendApplied: json['trendApplied'] as bool,
      );

  Map<String, dynamic> toJson() => {
    'targets': byIsin.values.map((t) => t.toJson()).toList(),
    'computedAt': computedAt.toIso8601String(),
    'trendApplied': trendApplied,
  };
}

/// Points added to the best 6-month performer and removed from the worst.
const trendTiltPct = 10.0;

/// Applies the "mi-chemin + tendance" rule:
///
/// 1. Base target (yearly): each ETF's region weight in the MSCI ACWI,
///    renormalized to 100 % across the tracked ETFs, then averaged with an
///    equal split (1/N — 33.3 % with 3 ETFs). E.g. US 62.7 / Europe 14.9 /
///    EM 11.3 → 70.5 / 16.8 / 12.7 → 52 / 25 / 23.
/// 2. Trend (monthly): the ETF with the best 6-month performance gets
///    +10 points, the worst −10, the others keep their base. Skipped
///    entirely if any ETF's performance is unknown.
///
/// [acwiWeightPctByIsin] gives each ETF's region weight (fetched, or
/// entered by hand); ETFs missing from it or at 0 are left out (target 0 %).
TargetAllocation computeTargetAllocation({
  required List<Etf> etfs,
  required Map<String, double> acwiWeightPctByIsin,
  required Map<String, double> perf6mPctByIsin,
  DateTime? now,
}) {
  double weightOf(Etf e) => acwiWeightPctByIsin[e.isin] ?? 0;
  final active = etfs.where((e) => weightOf(e) > 0).toList();
  final n = active.length;
  final weightSum = active.fold<double>(0, (s, e) => s + weightOf(e));

  final base = <String, double>{
    for (final e in active)
      e.isin: (weightOf(e) / weightSum * 100 + 100 / n) / 2,
  };

  final perfs = {for (final e in active) e.isin: perf6mPctByIsin[e.isin]};
  final trendApplied = n >= 2 && perfs.values.every((p) => p != null);

  final tilt = <String, double>{for (final e in active) e.isin: 0};
  if (trendApplied) {
    // Ties broken by list order, so the result is deterministic.
    final ranked = [...active]
      ..sort((a, b) => perfs[b.isin]!.compareTo(perfs[a.isin]!));
    // Never push a line below 0 %: take from the worst only what it has.
    final worst = ranked.last.isin;
    final cut = base[worst]! < trendTiltPct ? base[worst]! : trendTiltPct;
    tilt[worst] = -cut;
    tilt[ranked.first.isin] = cut;
  }

  return TargetAllocation(
    byIsin: {
      for (final e in etfs)
        e.isin: EtfTarget(
          isin: e.isin,
          acwiWeightPct: weightOf(e),
          basePct: base[e.isin] ?? 0,
          perf6mPct: perf6mPctByIsin[e.isin],
          tiltPct: tilt[e.isin] ?? 0,
        ),
    },
    computedAt: now ?? DateTime.now(),
    trendApplied: trendApplied,
  );
}
