import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class PriceFetchException implements Exception {
  final String message;
  PriceFetchException(this.message);

  @override
  String toString() => message;
}

const _userAgent = {'User-Agent': 'Mozilla/5.0 (etf_reminder app)'};

/// Without it, a flaky connection can leave a request hanging forever.
const _timeout = Duration(seconds: 15);

/// Fetches ETF prices from Yahoo Finance's public (unofficial) endpoints.
/// No API key required, but they're not officially supported and could
/// change without notice.
///
/// ISINs don't reliably map to a Yahoo ticker by just appending ".PA" —
/// some ETFs are listed under a different exchange/mnemonic (e.g.
/// FR0011550193 trades as ETZ.PA/ETSZ.DE, not FR0011550193.PA, which
/// returns stale zero data on Yahoo). So every ISIN is first resolved to
/// its actual Yahoo symbol via the search endpoint, then quoted.
class YahooFinanceService {
  static const _searchUrl =
      'https://query2.finance.yahoo.com/v1/finance/search';
  static const _chartUrl = 'https://query1.finance.yahoo.com/v8/finance/chart';

  final Map<String, String> _resolvedSymbolCache = {};

  Future<String> _resolveSymbol(String isin) async {
    final cached = _resolvedSymbolCache[isin];
    if (cached != null) return cached;

    final uri = Uri.parse('$_searchUrl?q=$isin');
    final response = await http.get(uri, headers: _userAgent).timeout(_timeout);
    if (response.statusCode != 200) {
      throw PriceFetchException(
        'Recherche Yahoo Finance impossible pour $isin (${response.statusCode})',
      );
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final quotes =
        (body['quotes'] as List<dynamic>?)?.cast<Map<String, dynamic>>() ?? [];
    final etfQuotes = quotes.where((q) => q['quoteType'] == 'ETF').toList();
    final candidates = etfQuotes.isNotEmpty ? etfQuotes : quotes;
    if (candidates.isEmpty) {
      throw PriceFetchException('Aucun ticker Yahoo Finance trouvé pour $isin');
    }

    final best = candidates.firstWhere(
      (q) => q['exchange'] == 'PAR',
      orElse: () => candidates.first,
    );
    final symbol = best['symbol'] as String?;
    if (symbol == null) {
      throw PriceFetchException('Aucun ticker Yahoo Finance trouvé pour $isin');
    }
    _resolvedSymbolCache[isin] = symbol;
    return symbol;
  }

  /// Latest price plus the 6-month performance (today's price vs. the
  /// last close on or before the same day 6 months ago), from a single
  /// 1-year daily chart request.
  Future<EtfQuote> fetchQuote(String isin, {DateTime? now}) async {
    final symbol = await _resolveSymbol(isin);
    final uri = Uri.parse('$_chartUrl/$symbol?interval=1d&range=1y');
    final response = await http.get(uri, headers: _userAgent).timeout(_timeout);

    if (response.statusCode != 200) {
      throw PriceFetchException(
        'Yahoo Finance a répondu ${response.statusCode} pour $symbol',
      );
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final chart = body['chart'] as Map<String, dynamic>?;
    final error = chart?['error'];
    if (error != null) {
      throw PriceFetchException('Erreur Yahoo Finance pour $symbol : $error');
    }

    final results = chart?['result'] as List<dynamic>?;
    if (results == null || results.isEmpty) {
      throw PriceFetchException('Aucune donnée Yahoo Finance pour $symbol');
    }
    final result = results.first as Map<String, dynamic>;

    final meta = result['meta'] as Map<String, dynamic>?;
    final price = meta?['regularMarketPrice'];
    if (price is! num || price <= 0) {
      throw PriceFetchException(
        'Prix invalide renvoyé par Yahoo Finance pour $symbol',
      );
    }

    return EtfQuote(
      price: price.toDouble(),
      perf6mPct: perf6mFromChart(
        result,
        price.toDouble(),
        now ?? DateTime.now(),
      ),
    );
  }

  @visibleForTesting
  static double? perf6mFromChart(
    Map<String, dynamic> result,
    double latest,
    DateTime now,
  ) {
    final timestamps = (result['timestamp'] as List<dynamic>?)?.cast<num>();
    final indicators = result['indicators'] as Map<String, dynamic>?;
    final quote =
        (indicators?['quote'] as List<dynamic>?)?.firstOrNull
            as Map<String, dynamic>?;
    final closes = quote?['close'] as List<dynamic>?;
    if (timestamps == null || closes == null) return null;

    final sixMonthsAgo = DateTime(now.year, now.month - 6, now.day);
    final cutoff = sixMonthsAgo.millisecondsSinceEpoch ~/ 1000 + 86400;
    double? past;
    for (var i = 0; i < timestamps.length && i < closes.length; i++) {
      if (timestamps[i] >= cutoff) break;
      final c = closes[i];
      if (c is num && c > 0) past = c.toDouble();
    }
    if (past == null) return null;
    return (latest / past - 1) * 100;
  }

  /// Fetches each ISIN independently: a failure on one ETF (e.g. a wrong
  /// ISIN or a delisted ETF) must not prevent the others from updating.
  /// Returns the quotes and the errors, both keyed by ISIN.
  Future<({Map<String, EtfQuote> quotes, Map<String, Object> errors})>
  fetchQuotes(List<String> isins) async {
    final quotes = <String, EtfQuote>{};
    final errors = <String, Object>{};
    await Future.wait([
      for (final isin in isins)
        fetchQuote(isin).then((q) => quotes[isin] = q).catchError((Object e) {
          errors[isin] = e;
          return const EtfQuote(price: 0, perf6mPct: null);
        }),
    ]);
    return (quotes: quotes, errors: errors);
  }
}

class EtfQuote {
  final double price;

  /// Null if the chart doesn't go back 6 months (recently listed ETF) or
  /// came back incomplete.
  final double? perf6mPct;

  const EtfQuote({required this.price, required this.perf6mPct});
}
