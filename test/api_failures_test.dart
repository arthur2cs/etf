import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:etf_reminder/models/etf.dart';
import 'package:etf_reminder/models/investment_transaction.dart';
import 'package:etf_reminder/services/acwi_weights_service.dart';
import 'package:etf_reminder/services/api_failure.dart';
import 'package:etf_reminder/services/portfolio_repository.dart';
import 'package:etf_reminder/services/sheets_service.dart';
import 'package:etf_reminder/services/yahoo_finance_service.dart';

class _OfflineYahoo extends YahooFinanceService {
  @override
  Future<EtfQuote> fetchQuote(String isin, {DateTime? now}) async {
    if (isin == 'EU') return const EtfQuote(price: 20, perf6mPct: 5);
    throw const SocketException('Failed host lookup');
  }
}

class _OfflineAcwi extends AcwiWeightsService {
  @override
  Future<AcwiWeights> fetch() async => throw const SocketException('Failed host lookup');
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  writeFirstTests();

  test('one refresh = one banner listing every value concerned, last values kept', () async {
    final repo = PortfolioRepository(priceService: _OfflineYahoo(), acwiService: _OfflineAcwi());
    repo.etfs = const [
      Etf(isin: 'US', name: 'S&P 500', category: 'US', region: AcwiRegion.us, acwiWeightPct: 62.7),
      Etf(isin: 'EU', name: 'Europe', category: 'Europe', region: AcwiRegion.europe, acwiWeightPct: 14.9),
    ];
    repo.pricesByIsin = {'US': 21.0};

    final batches = <List<ApiFailure>>[];
    final sub = repo.failures.listen(batches.add);
    await repo.refreshPrices();
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();

    expect(batches, hasLength(1));
    final values = batches.single.map((f) => f.value).toList();
    expect(values, containsAll(['Poids MSCI ACWI', 'Cours et perf. 6 mois de S&P 500']));
    expect(values, hasLength(2));
    expect(batches.single.every((f) => f.reason == 'pas de connexion'), isTrue);
    expect(repo.pricesByIsin['US'], 21.0); // last known price kept
    expect(repo.pricesByIsin['EU'], 20.0);
  });
}

class _FlakySheets extends SheetsService {
  bool online = false;
  final appended = <List<Object?>>[];

  @override
  Future<void> appendTransactionRows(List<List<Object?>> rows) async {
    if (!online) throw const SocketException('Failed host lookup');
    appended.addAll(rows);
  }
}

void writeFirstTests() {
  test('a transaction is recorded on the phone only once Google confirmed', () async {
    final sheets = _FlakySheets();
    final repo = PortfolioRepository(sheetsService: sheets)..isSignedIn = true;
    final tx = [
      InvestmentTransaction(date: DateTime(2026, 12, 15), isin: 'US', amountEur: 294.42, unitPrice: 21.03, shares: 14),
      InvestmentTransaction(date: DateTime(2026, 12, 15), isin: 'EU', amountEur: 18.46, unitPrice: 18.46, shares: 1),
    ];

    final failure = await repo.addTransactions(tx);
    expect(failure, isNotNull);
    expect(failure!.kind, FailureKind.notSaved);
    expect(failure.reason, 'pas de connexion');
    expect(repo.transactions, isEmpty);

    sheets.online = true;
    expect(await repo.addTransactions(tx), isNull);
    expect(repo.transactions, hasLength(2));
    expect(sheets.appended, hasLength(2));
  });
}
