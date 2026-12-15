import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../models/etf.dart';

/// Region weights of the MSCI ACWI, in % of the whole index.
class AcwiWeights {
  final double us;
  final double europe;
  final double emerging;

  /// Date of the holdings file the weights come from.
  final DateTime? asOf;

  /// When the app fetched them.
  final DateTime fetchedAt;

  const AcwiWeights({
    required this.us,
    required this.europe,
    required this.emerging,
    required this.asOf,
    required this.fetchedAt,
  });

  double? forRegion(AcwiRegion region) => switch (region) {
    AcwiRegion.us => us,
    AcwiRegion.europe => europe,
    AcwiRegion.emerging => emerging,
    AcwiRegion.manual => null,
  };

  factory AcwiWeights.fromJson(Map<String, dynamic> json) => AcwiWeights(
    us: (json['us'] as num).toDouble(),
    europe: (json['europe'] as num).toDouble(),
    emerging: (json['emerging'] as num).toDouble(),
    asOf: json['asOf'] == null ? null : DateTime.parse(json['asOf'] as String),
    fetchedAt: DateTime.parse(json['fetchedAt'] as String),
  );

  Map<String, dynamic> toJson() => {
    'us': us,
    'europe': europe,
    'emerging': emerging,
    'asOf': asOf?.toIso8601String(),
    'fetchedAt': fetchedAt.toIso8601String(),
  };
}

class AcwiFetchException implements Exception {
  final String message;
  AcwiFetchException(this.message);

  @override
  String toString() => message;
}

/// MSCI Europe constituent countries (developed Europe).
const _europeDeveloped = {
  'Austria',
  'Belgium',
  'Denmark',
  'Finland',
  'France',
  'Germany',
  'Ireland',
  'Italy',
  'Netherlands',
  'Norway',
  'Portugal',
  'Spain',
  'Sweden',
  'Switzerland',
  'United Kingdom',
};

/// MSCI Emerging Markets constituent countries.
const _emerging = {
  'Brazil',
  'Chile',
  'China',
  'Colombia',
  'Czech Republic',
  'Egypt',
  'Greece',
  'Hungary',
  'India',
  'Indonesia',
  'Korea',
  'South Korea',
  'Kuwait',
  'Malaysia',
  'Mexico',
  'Peru',
  'Philippines',
  'Poland',
  'Qatar',
  'Russia',
  'Russian Federation',
  'Saudi Arabia',
  'South Africa',
  'Taiwan',
  'Thailand',
  'Turkey',
  'Türkiye',
  'United Arab Emirates',
};

/// Fetches the MSCI ACWI region weights.
///
/// MSCI's own site blocks automated requests, so this reads the daily
/// holdings file of State Street's SPDR MSCI ACWI UCITS ETF (physical, full
/// replication of the index — its country weights match the index's to a
/// few hundredths of a point), publicly downloadable as .xlsx, and sums
/// each holding's weight by country into US / developed Europe / emerging.
/// Other developed markets (Japan, Canada, Australia…) count in none of the
/// three, exactly like on the factsheet.
class AcwiWeightsService {
  static const _holdingsUrl =
      'https://www.ssga.com/library-content/products/fund-data/etfs/emea/holdings-daily-emea-en-spyy-gy.xlsx';

  Future<AcwiWeights> fetch() async {
    final response = await http
        .get(
          Uri.parse(_holdingsUrl),
          headers: {'User-Agent': 'Mozilla/5.0 (etf_reminder app)'},
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw AcwiFetchException(
        'Fichier des positions MSCI ACWI indisponible (${response.statusCode}).',
      );
    }
    return parseHoldingsXlsx(response.bodyBytes, fetchedAt: DateTime.now());
  }

  @visibleForTesting
  static AcwiWeights parseHoldingsXlsx(
    List<int> bytes, {
    required DateTime fetchedAt,
  }) {
    final rows = readFirstSheet(bytes);

    final headerIndex = rows.indexWhere((r) => r.contains('Percent of Fund'));
    if (headerIndex < 0) {
      throw AcwiFetchException(
        'Format du fichier des positions MSCI ACWI inattendu.',
      );
    }
    final header = rows[headerIndex];
    final weightCol = header.indexOf('Percent of Fund');
    final countryCol = header.indexWhere((c) => c.contains('Country'));
    if (countryCol < 0) {
      throw AcwiFetchException(
        'Colonne pays absente du fichier des positions MSCI ACWI.',
      );
    }

    double us = 0, europe = 0, emerging = 0, total = 0;
    for (final row in rows.skip(headerIndex + 1)) {
      if (row.length <= weightCol || row.length <= countryCol) continue;
      final weight = double.tryParse(row[weightCol]);
      if (weight == null) continue;
      final country = row[countryCol].trim();
      total += weight;
      if (country == 'United States') {
        us += weight;
      } else if (_europeDeveloped.contains(country)) {
        europe += weight;
      } else if (_emerging.contains(country)) {
        emerging += weight;
      }
    }
    // Sanity check: a complete holdings file sums to ~100 %.
    if (total < 90 || us <= 0 || europe <= 0 || emerging <= 0) {
      throw AcwiFetchException('Fichier des positions MSCI ACWI incomplet.');
    }

    DateTime? asOf;
    for (final row in rows.take(headerIndex)) {
      if (row.length >= 2 && row[0].startsWith('Holdings As Of')) {
        asOf = _parseAsOf(row[1]);
      }
    }

    return AcwiWeights(
      us: us / total * 100,
      europe: europe / total * 100,
      emerging: emerging / total * 100,
      asOf: asOf,
      fetchedAt: fetchedAt,
    );
  }

  /// Rows of the first worksheet of an .xlsx, as strings (shared strings
  /// resolved, numbers as written in the file).
  @visibleForTesting
  static List<List<String>> readFirstSheet(List<int> bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final shared = <String>[];
    if (archive.findFile('xl/sharedStrings.xml') != null) {
      final doc = XmlDocument.parse(
        _utf8(archive.findFile('xl/sharedStrings.xml')!.content),
      );
      for (final si in doc.findAllElements('si')) {
        shared.add(si.findAllElements('t').map((t) => t.innerText).join());
      }
    }

    final sheetName = archive.files
        .map((f) => f.name)
        .where((n) => n.startsWith('xl/worksheets/sheet') && n.endsWith('.xml'))
        .fold<String?>(null, (a, b) => a == null || b.compareTo(a) < 0 ? b : a);
    if (sheetName == null) {
      throw AcwiFetchException('Fichier .xlsx sans feuille.');
    }
    final sheet = XmlDocument.parse(
      _utf8(archive.findFile(sheetName)!.content),
    );

    final rows = <List<String>>[];
    for (final row in sheet.findAllElements('row')) {
      final cells = <String>[];
      for (final c in row.findElements('c')) {
        // Cells can skip columns (empty ones aren't written): pad using
        // the cell reference, e.g. "G12" → column index 6.
        final ref = c.getAttribute('r');
        if (ref != null) {
          final col = _columnIndex(ref);
          while (cells.length < col) {
            cells.add('');
          }
        }
        final type = c.getAttribute('t');
        final v = c.getElement('v')?.innerText ?? '';
        if (type == 's') {
          final i = int.tryParse(v);
          cells.add(i != null && i < shared.length ? shared[i] : '');
        } else if (type == 'inlineStr') {
          cells.add(c.findAllElements('t').map((t) => t.innerText).join());
        } else {
          cells.add(v);
        }
      }
      rows.add(cells);
    }
    return rows;
  }

  static String _utf8(List<int> bytes) => const Utf8Decoder().convert(bytes);

  static int _columnIndex(String ref) {
    var col = 0;
    for (final ch in ref.codeUnits) {
      if (ch < 65 || ch > 90) break;
      col = col * 26 + (ch - 64);
    }
    return col - 1;
  }

  static const _months = {
    'Jan': 1,
    'Feb': 2,
    'Mar': 3,
    'Apr': 4,
    'May': 5,
    'Jun': 6,
    'Jul': 7,
    'Aug': 8,
    'Sep': 9,
    'Oct': 10,
    'Nov': 11,
    'Dec': 12,
  };

  /// "14-Dec-2026" → 2026-12-14.
  static DateTime? _parseAsOf(String raw) {
    final parts = raw.trim().split('-');
    if (parts.length != 3) return null;
    final day = int.tryParse(parts[0]);
    final month = _months[parts[1]];
    final year = int.tryParse(parts[2]);
    if (day == null || month == null || year == null) return null;
    return DateTime(year, month, day);
  }
}
