/// Which MSCI ACWI region an ETF stands for — its base target is derived
/// from that region's weight in the index, fetched automatically.
enum AcwiRegion {
  us('us', 'États-Unis'),
  europe('europe', 'Europe développée'),
  emerging('emergents', 'Émergents'),

  /// Not one of the 3 regions: the ACWI weight is entered by hand.
  manual('manuel', 'Autre (poids saisi à la main)');

  final String code;
  final String label;
  const AcwiRegion(this.code, this.label);

  static AcwiRegion? fromCode(String code) {
    for (final r in values) {
      if (r.code == code.trim().toLowerCase()) return r;
    }
    return null;
  }

  /// Best guess from a free-text category ("US", "Europe", "Émergents"…).
  static AcwiRegion guessFromCategory(String category) {
    final c = category.toLowerCase();
    if (c.contains('merg')) return AcwiRegion.emerging;
    if (c.contains('europe')) return AcwiRegion.europe;
    if (c.contains('s&p') || c.contains('tats-unis') || c.contains('usa') || RegExp(r'\bus\b').hasMatch(c)) {
      return AcwiRegion.us;
    }
    return AcwiRegion.manual;
  }
}

class Etf {
  final String isin;
  final String name;
  final String category;
  final AcwiRegion region;

  /// Weight of the ETF's region in the MSCI ACWI, in %. Only entered by
  /// hand for [AcwiRegion.manual]; for the 3 standard regions it's the last
  /// fetched value written back to the sheet, used as a fallback when the
  /// fetch fails (e.g. first launch offline after a reinstall).
  final double acwiWeightPct;

  const Etf({
    required this.isin,
    required this.name,
    required this.category,
    required this.region,
    required this.acwiWeightPct,
  });

  Etf copyWith({
    String? name,
    String? category,
    AcwiRegion? region,
    double? acwiWeightPct,
  }) {
    return Etf(
      isin: isin,
      name: name ?? this.name,
      category: category ?? this.category,
      region: region ?? this.region,
      acwiWeightPct: acwiWeightPct ?? this.acwiWeightPct,
    );
  }

  /// Reads a row of the `config` tab: `isin | nom | categorie | region |
  /// poids_acwi_pct | …`. Older sheets had a number in the 4th column (a
  /// manual target %, then a manual ACWI weight) and no region: the region
  /// is then guessed from the category.
  factory Etf.fromRow(List<Object?> row) {
    final category = (row.elementAtOrNull(2) ?? '').toString();
    final col3 = (row.elementAtOrNull(3) ?? '').toString();
    final legacyWeight = double.tryParse(col3);
    if (legacyWeight != null) {
      return Etf(
        isin: (row.elementAtOrNull(0) ?? '').toString(),
        name: (row.elementAtOrNull(1) ?? '').toString(),
        category: category,
        region: AcwiRegion.guessFromCategory(category),
        acwiWeightPct: legacyWeight,
      );
    }
    return Etf(
      isin: (row.elementAtOrNull(0) ?? '').toString(),
      name: (row.elementAtOrNull(1) ?? '').toString(),
      category: category,
      region: AcwiRegion.fromCode(col3) ?? AcwiRegion.guessFromCategory(category),
      acwiWeightPct: double.tryParse((row.elementAtOrNull(4) ?? '0').toString()) ?? 0,
    );
  }

  factory Etf.fromJson(Map<String, dynamic> json) {
    final category = json['category'] as String;
    return Etf(
      isin: json['isin'] as String,
      name: json['name'] as String,
      category: category,
      region: AcwiRegion.fromCode((json['region'] ?? '') as String) ??
          AcwiRegion.guessFromCategory(category),
      acwiWeightPct: ((json['acwiWeightPct'] ?? json['targetPct'] ?? 0) as num).toDouble(),
    );
  }

  Map<String, dynamic> toJson() => {
        'isin': isin,
        'name': name,
        'category': category,
        'region': region.code,
        'acwiWeightPct': acwiWeightPct,
      };
}

extension _ListElementAt on List<Object?> {
  Object? elementAtOrNull(int index) => index < length ? this[index] : null;
}
