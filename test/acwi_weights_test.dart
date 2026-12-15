import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:etf_reminder/models/etf.dart';
import 'package:etf_reminder/services/acwi_weights_service.dart';

/// Minimal .xlsx shaped like the SPDR holdings file: a few header lines,
/// then one row per holding with "Percent of Fund" and "Trade Country Name".
List<int> _xlsx(List<List<Object>> rows) {
  final strings = <String>[];
  int sid(String s) {
    final i = strings.indexOf(s);
    if (i >= 0) return i;
    strings.add(s);
    return strings.length - 1;
  }

  final sheet = StringBuffer('<worksheet><sheetData>');
  for (var r = 0; r < rows.length; r++) {
    sheet.write('<row r="${r + 1}">');
    for (var c = 0; c < rows[r].length; c++) {
      final ref = '${String.fromCharCode(65 + c)}${r + 1}';
      final v = rows[r][c];
      if (v is num) {
        sheet.write('<c r="$ref"><v>$v</v></c>');
      } else {
        sheet.write('<c r="$ref" t="s"><v>${sid(v as String)}</v></c>');
      }
    }
    sheet.write('</row>');
  }
  sheet.write('</sheetData></worksheet>');
  final sst = '<sst>${strings.map((s) => '<si><t>$s</t></si>').join()}</sst>';

  final archive = Archive()
    ..addFile(ArchiveFile.bytes('xl/sharedStrings.xml', utf8.encode(sst)))
    ..addFile(ArchiveFile.bytes('xl/worksheets/sheet1.xml', utf8.encode(sheet.toString())));
  return ZipEncoder().encode(archive);
}

void main() {
  test('sums holdings by region and reads the as-of date', () {
    final bytes = _xlsx([
      ['Fund Name:', 'SPDR MSCI ACWI'],
      ['Holdings As Of:', '14-Dec-2026'],
      ['ISIN', 'Security Name', 'Percent of Fund', 'Trade Country Name'],
      ['US1', 'Apple', 40.0, 'United States'],
      ['US2', 'Nvidia', 24.0, 'United States'],
      ['GB1', 'Shell', 6.0, 'United Kingdom'],
      ['FR1', 'LVMH', 8.0, 'France'],
      ['TW1', 'TSMC', 7.0, 'Taiwan'],
      ['CN1', 'Tencent', 4.0, 'China'],
      ['JP1', 'Toyota', 11.0, 'Japan'],
    ]);
    final w = AcwiWeightsService.parseHoldingsXlsx(bytes, fetchedAt: DateTime(2027, 1, 2));
    expect(w.us, closeTo(64, 1e-9));
    expect(w.europe, closeTo(14, 1e-9));
    expect(w.emerging, closeTo(11, 1e-9));
    expect(w.asOf, DateTime(2026, 12, 14));
    expect(w.forRegion(AcwiRegion.manual), isNull);
  });

  test('rejects a file that does not look like a holdings file', () {
    final bytes = _xlsx([
      ['Something else'],
    ]);
    expect(
      () => AcwiWeightsService.parseHoldingsXlsx(bytes, fetchedAt: DateTime(2027)),
      throwsA(isA<AcwiFetchException>()),
    );
  });

  test('region is guessed from legacy free-text categories', () {
    expect(AcwiRegion.guessFromCategory('Émergents'), AcwiRegion.emerging);
    expect(AcwiRegion.guessFromCategory('Europe'), AcwiRegion.europe);
    expect(AcwiRegion.guessFromCategory('US'), AcwiRegion.us);
    expect(AcwiRegion.guessFromCategory('S&P 500'), AcwiRegion.us);
    expect(AcwiRegion.guessFromCategory('Japon'), AcwiRegion.manual);
  });

  test('legacy config row (number in 4th column) still reads', () {
    final etf = Etf.fromRow(['FR0011550193', 'BNP', 'Europe', 50]);
    expect(etf.region, AcwiRegion.europe);
    expect(etf.acwiWeightPct, 50);
    final newRow = Etf.fromRow(['X', 'Y', 'Asie', 'manuel', 5.5]);
    expect(newRow.region, AcwiRegion.manual);
    expect(newRow.acwiWeightPct, 5.5);
  });
}
