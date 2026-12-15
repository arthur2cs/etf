import 'package:flutter_test/flutter_test.dart';

import 'package:etf_reminder/services/yahoo_finance_service.dart';

int ts(int y, int m, int d) => DateTime.utc(y, m, d, 8).millisecondsSinceEpoch ~/ 1000;

void main() {
  test('6-month perf compares to the last close on or before 6 months ago', () {
    final chart = {
      'timestamp': [ts(2026, 6, 12), ts(2026, 6, 15), ts(2026, 6, 16), ts(2026, 12, 14)],
      'indicators': {
        'quote': [
          {
            'close': [18.0, 20.0, 22.0, 24.0],
          },
        ],
      },
    };
    final perf = YahooFinanceService.perf6mFromChart(chart, 25.0, DateTime(2026, 12, 15));
    expect(perf, closeTo(25.0, 1e-9)); // 25 vs 20 (15 June close)
  });

  test('null when the chart does not go back 6 months', () {
    final chart = {
      'timestamp': [ts(2026, 10, 1)],
      'indicators': {
        'quote': [
          {
            'close': [20.0],
          },
        ],
      },
    };
    expect(YahooFinanceService.perf6mFromChart(chart, 25.0, DateTime(2026, 12, 15)), isNull);
  });
}
