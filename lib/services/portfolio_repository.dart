import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/etf.dart';
import '../models/inflation_rate.dart';
import '../models/investment_transaction.dart';
import 'acwi_weights_service.dart';
import 'api_failure.dart';
import 'allocation_calculator.dart';
import 'local_cache_service.dart';
import 'sheets_service.dart';
import 'target_allocation.dart';
import 'yahoo_finance_service.dart';

/// Central app state: holds the ETF config, transaction history, inflation
/// table, cached prices and user settings. Loads instantly from local
/// cache, then re-syncs with Google Sheets (the source of truth) whenever
/// possible.
class PortfolioRepository extends ChangeNotifier {
  final SheetsService _sheetsService;
  final YahooFinanceService _priceService;
  final LocalCacheService _cache;
  final AcwiWeightsService _acwiService;

  PortfolioRepository({
    SheetsService? sheetsService,
    YahooFinanceService? priceService,
    LocalCacheService? cacheService,
    AcwiWeightsService? acwiService,
  }) : _sheetsService = sheetsService ?? SheetsService(),
       _priceService = priceService ?? YahooFinanceService(),
       _cache = cacheService ?? LocalCacheService(),
       _acwiService = acwiService ?? AcwiWeightsService();

  List<Etf> etfs = [];
  List<InvestmentTransaction> transactions = [];
  List<InflationRate> inflationRates = [];
  Map<String, double> pricesByIsin = {};
  DateTime? pricesFetchedAt;

  /// 6-month performance per ISIN, in %, from the last successful fetch.
  Map<String, double> perf6mByIsin = {};

  /// This month's "mi-chemin + tendance" target, recomputed on every launch
  /// / refresh (and whenever the ETF list changes) and written back to the
  /// `config` tab of the Google Sheet. The monthly plan always uses the
  /// latest one, i.e. the allocation as of the moment of investing.
  TargetAllocation? _targetAllocation;
  TargetAllocation get targetAllocation =>
      _targetAllocation ??= _computeTargets();

  /// MSCI ACWI region weights, fetched on every launch / refresh together
  /// with the prices (see [refreshPrices]). Null until the first successful
  /// fetch on this phone.
  AcwiWeights? acwiWeights;

  /// Region weight used for [etf]: the fetched one for the 3 standard
  /// regions (falling back to the last value written to the sheet if never
  /// fetched on this phone), the hand-entered one otherwise.
  double acwiWeightFor(Etf etf) =>
      acwiWeights?.forRegion(etf.region) ?? etf.acwiWeightPct;

  TargetAllocation _computeTargets() => computeTargetAllocation(
    etfs: etfs,
    acwiWeightPctByIsin: {for (final e in etfs) e.isin: acwiWeightFor(e)},
    perf6mPctByIsin: perf6mByIsin,
  );

  double monthlyBudget = 200;
  double minOrderAmount = 200;
  double commissionRatePct = 0.5;
  bool reminderEnabled = true;
  int reminderDay = 1;
  int reminderHour = 9;
  int reminderMinute = 0;

  bool isSignedIn = false;
  bool isSyncing = false;

  /// Network/API failures, batched per user-visible operation (launch,
  /// refresh, saving a transaction…) so that e.g. airplane mode yields a
  /// single banner listing every value concerned rather than five in a row.
  Stream<List<ApiFailure>> get failures => _failures.stream;
  final _failures = StreamController<List<ApiFailure>>.broadcast();
  final _pendingFailures = <ApiFailure>[];
  int _batchDepth = 0;

  void _report(String value, Object error, FailureKind kind) {
    _pendingFailures.add(ApiFailure.from(value, error, kind));
    if (_batchDepth == 0) _flushFailures();
  }

  void _flushFailures() {
    if (_pendingFailures.isEmpty) return;
    _failures.add(List.of(_pendingFailures));
    _pendingFailures.clear();
  }

  /// Runs [operation], holding back failures until it's done (nested calls
  /// join the outermost batch).
  Future<T> _batch<T>(Future<T> Function() operation) async {
    _batchDepth++;
    try {
      return await operation();
    } finally {
      _batchDepth--;
      if (_batchDepth == 0) _flushFailures();
    }
  }

  Future<void> init() => _batch(_init);

  Future<void> _init() async {
    etfs = await _cache.loadEtfs();
    transactions = await _cache.loadTransactions();
    inflationRates = await _cache.loadInflationRates();
    pricesByIsin = await _cache.loadPrices();
    pricesFetchedAt = await _cache.pricesFetchedAt();
    perf6mByIsin = await _cache.loadPerf6m();
    _targetAllocation = await _cache.loadTargetAllocation();
    acwiWeights = await _cache.loadAcwiWeights();
    monthlyBudget = await _cache.monthlyBudget();
    minOrderAmount = await _cache.minOrderAmount();
    commissionRatePct = await _cache.commissionRatePct();
    reminderEnabled = await _cache.reminderEnabled();
    reminderDay = await _cache.reminderDay();
    reminderHour = await _cache.reminderHour();
    reminderMinute = await _cache.reminderMinute();
    periodOverrideStart = await _cache.periodOverrideStart();
    notifyListeners();

    try {
      final account = await _sheetsService.signInSilently();
      isSignedIn = account != null;
    } catch (e) {
      // No cached Google session (or Google Play services unavailable) —
      // the user can still sign in manually from the home screen. Only
      // worth a banner when it's the network that's missing.
      isSignedIn = false;
      if (describeError(e) == 'pas de connexion') {
        _report('Connexion Google', e, FailureKind.readKeptLastValue);
      }
    }
    notifyListeners();
    if (isSignedIn) {
      await syncFromSheets();
    }
    // Market data fetching doesn't depend on Google Sheets, so it runs regardless
    // of sign-in state.
    await refreshPrices();
  }

  Future<void> signIn() => _batch(() async {
    try {
      await _sheetsService.signIn();
    } catch (e) {
      _report('Connexion Google', e, FailureKind.notSaved);
      return;
    }
    isSignedIn = true;
    notifyListeners();
    await syncFromSheets();
    await refreshPrices();
  });

  /// Pull-to-refresh: everything, as a single batch of failures.
  Future<void> refreshAll() => _batch(() async {
    if (isSignedIn) await syncFromSheets();
    await refreshPrices();
  });

  Future<void> syncFromSheets() async {
    isSyncing = true;
    notifyListeners();
    try {
      final configRows = await _sheetsService.readConfigRows();
      etfs = configRows.where((r) => r.isNotEmpty).map(Etf.fromRow).toList();
      await _cache.saveEtfs(etfs);
      await _recomputeTargets(writeToSheet: false);

      final txRows = await _sheetsService.readTransactionRows();
      transactions = txRows
          .where((r) => r.isNotEmpty)
          .map(InvestmentTransaction.fromRow)
          .toList();
      await _cache.saveTransactions(transactions);

      final inflationRows = await _sheetsService.readInflationRows();
      inflationRates = inflationRows
          .where((r) => r.isNotEmpty)
          .map(InflationRate.fromRow)
          .toList();
      await _cache.saveInflationRates(inflationRates);
    } catch (e) {
      _report(
        'Lecture du Google Sheet (ETF, transactions, inflation)',
        e,
        FailureKind.readKeptLastValue,
      );
    } finally {
      isSyncing = false;
      notifyListeners();
    }
  }

  /// Single refresh path, run on every launch, pull-to-refresh and ETF
  /// change: fetches prices, 6-month performances and MSCI ACWI weights,
  /// then recomputes the month's target once and writes it to the sheet
  /// once. Any piece that fails keeps its last known value.
  Future<void> refreshPrices() => _batch(_refreshPrices);

  Future<void> _refreshPrices() async {
    if (etfs.isEmpty) return;
    try {
      final weightsFuture = _fetchAcwiWeights();
      final result = await _priceService.fetchQuotes(
        etfs.map((e) => e.isin).toList(),
      );
      await weightsFuture;
      for (final entry in result.errors.entries) {
        final name = etfs.firstWhere((e) => e.isin == entry.key).name;
        _report(
          'Cours et perf. 6 mois de $name',
          entry.value,
          FailureKind.readKeptLastValue,
        );
      }
      final quotes = result.quotes;
      for (final entry in quotes.entries) {
        pricesByIsin[entry.key] = entry.value.price;
        final perf = entry.value.perf6mPct;
        if (perf != null) perf6mByIsin[entry.key] = perf;
      }
      if (quotes.isNotEmpty) pricesFetchedAt = DateTime.now();
      await _cache.savePrices(pricesByIsin);
      await _cache.savePerf6m(perf6mByIsin);
      await _recomputeTargets(writeToSheet: true);
    } catch (e) {
      _report('Cours des ETF', e, FailureKind.readKeptLastValue);
    } finally {
      notifyListeners();
    }
  }

  /// Recomputes this month's target from the ACWI weights and the latest
  /// 6-month performances, caches it, and (optionally) writes it to the
  /// `config` tab so the sheet always shows the allocation in effect.
  Future<void> _recomputeTargets({required bool writeToSheet}) async {
    _targetAllocation = _computeTargets();
    await _cache.saveTargetAllocation(_targetAllocation!);
    notifyListeners();
    if (writeToSheet && isSignedIn) {
      try {
        await _sheetsService.overwriteConfigRows(_configRows());
      } catch (e) {
        _report(
          'Répartition du mois dans le Google Sheet',
          e,
          FailureKind.background,
        );
      }
    }
  }

  List<List<Object?>> _configRows([
    List<Etf>? forEtfs,
    TargetAllocation? forTarget,
  ]) {
    final etfs = forEtfs ?? this.etfs;
    final target = forTarget ?? targetAllocation;
    final at = target.computedAt;
    String two(int v) => v.toString().padLeft(2, '0');
    final stamp =
        '${at.year}-${two(at.month)}-${two(at.day)} ${two(at.hour)}:${two(at.minute)}';
    double r2(double v) => (v * 100).round() / 100;
    return [
      for (final e in etfs)
        () {
          final t = target.byIsin[e.isin];
          return <Object?>[
            e.isin,
            e.name,
            e.category,
            e.region.code,
            r2(t?.acwiWeightPct ?? e.acwiWeightPct),
            r2(t?.basePct ?? 0),
            t?.perf6mPct == null ? '' : r2(t!.perf6mPct!),
            t?.tiltPct ?? 0,
            r2(t?.monthPct ?? 0),
            stamp,
          ];
        }(),
    ];
  }

  Future<void> _fetchAcwiWeights() async {
    if (!etfs.any((e) => e.region != AcwiRegion.manual)) return;
    try {
      acwiWeights = await _acwiService.fetch();
      await _cache.saveAcwiWeights(acwiWeights!);
    } catch (e) {
      _report('Poids MSCI ACWI', e, FailureKind.readKeptLastValue);
    }
  }

  Future<void> addOrUpdateEtf(Etf etf) => _batch(() => _addOrUpdateEtf(etf));

  Future<void> _addOrUpdateEtf(Etf etf) async {
    final updated = List.of(etfs);
    final index = updated.indexWhere((e) => e.isin == etf.isin);
    if (index >= 0) {
      updated[index] = etf;
    } else {
      updated.add(etf);
    }
    if (!await _saveEtfs(updated, 'ETF ${etf.name}')) return;
    await refreshPrices();
  }

  Future<void> removeEtf(String isin) => _batch(() => _removeEtf(isin));

  Future<void> _removeEtf(String isin) async {
    final removed = etfs.firstWhere((e) => e.isin == isin);
    final updated = etfs.where((e) => e.isin != isin).toList();
    await _saveEtfs(updated, 'Suppression de ${removed.name}');
  }

  /// Writes the new ETF list to the Sheet first, and only applies it on
  /// the phone once Google has confirmed — otherwise the next sync would
  /// silently bring back the Sheet's old version. Returns false (and
  /// reports it) if Google didn't confirm.
  Future<bool> _saveEtfs(List<Etf> updated, String label) async {
    final target = computeTargetAllocation(
      etfs: updated,
      acwiWeightPctByIsin: {for (final e in updated) e.isin: acwiWeightFor(e)},
      perf6mPctByIsin: perf6mByIsin,
    );
    if (isSignedIn) {
      try {
        await _sheetsService.overwriteConfigRows(_configRows(updated, target));
      } catch (e) {
        _report(label, e, FailureKind.notSaved);
        return false;
      }
    }
    etfs = updated;
    await _cache.saveEtfs(etfs);
    await _recomputeTargets(writeToSheet: false);
    return true;
  }

  /// Sheet first, phone second (see [_saveEtfs]).
  Future<void> upsertInflationRate(InflationRate rate) async {
    final updated = List.of(inflationRates);
    final index = updated.indexWhere((r) => r.year == rate.year);
    if (index >= 0) {
      updated[index] = rate;
    } else {
      updated.add(rate);
    }
    updated.sort((a, b) => a.year.compareTo(b.year));
    if (isSignedIn) {
      try {
        await _sheetsService.overwriteInflationRows(
          updated.map((r) => r.toRow()).toList(),
        );
      } catch (e) {
        _report('Taux d\'inflation ${rate.year}', e, FailureKind.notSaved);
        return;
      }
    }
    inflationRates = updated;
    await _cache.saveInflationRates(inflationRates);
    notifyListeners();
  }

  /// Saves the month's purchases: all rows are appended to the Sheet in a
  /// single request, and only once Google has confirmed are they recorded
  /// on the phone (and the month marked done). On failure nothing is
  /// recorded anywhere and the failure is returned — not broadcast — so the
  /// confirmation sheet, still open, can show it and let the user retry
  /// without retyping anything.
  Future<ApiFailure?> addTransactions(List<InvestmentTransaction> list) async {
    if (list.isEmpty) return null;
    if (isSignedIn) {
      try {
        await _sheetsService.appendTransactionRows(
          list.map((t) => t.toRow()).toList(),
        );
      } catch (e) {
        final label = list.length > 1 ? 'Transactions' : 'Transaction';
        return ApiFailure.from(
          '$label du ${_ddmm(list.first.date)}',
          e,
          FailureKind.notSaved,
        );
      }
    }
    transactions.addAll(list);
    await _cache.saveTransactions(transactions);
    notifyListeners();
    return null;
  }

  static String _ddmm(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  Future<void> setMonthlyBudget(double value) async {
    monthlyBudget = value;
    await _cache.setMonthlyBudget(value);
    notifyListeners();
  }

  Future<void> setMinOrderAmount(double value) async {
    minOrderAmount = value;
    await _cache.setMinOrderAmount(value);
    notifyListeners();
  }

  Future<void> setCommissionRatePct(double value) async {
    commissionRatePct = value;
    await _cache.setCommissionRatePct(value);
    notifyListeners();
  }

  Future<void> setReminderEnabled(bool value) async {
    reminderEnabled = value;
    await _cache.setReminderEnabled(value);
    notifyListeners();
  }

  Future<void> setReminderDay(int day) async {
    if (day != reminderDay && transactionsInCurrentPeriod.isNotEmpty) {
      // A transaction already covers the period as currently defined —
      // grandfather that boundary so moving the day doesn't retroactively
      // erase credit for it (see currentPeriodStart).
      periodOverrideStart = currentPeriodStart;
      await _cache.setPeriodOverrideStart(periodOverrideStart);
    }
    reminderDay = day;
    await _cache.setReminderDay(day);
    notifyListeners();
  }

  Future<void> setReminderTime({required int hour, required int minute}) async {
    reminderHour = hour;
    reminderMinute = minute;
    await _cache.setReminderTime(hour: hour, minute: minute);
    notifyListeners();
  }

  double investedIn(String isin) => transactions
      .where((t) => t.isin == isin)
      .fold(0, (sum, t) => sum + t.amountEur);

  double get totalInvested =>
      transactions.fold(0, (sum, t) => sum + t.amountEur);

  double sharesIn(String isin) => transactions
      .where((t) => t.isin == isin)
      .fold(0, (sum, t) => sum + t.shares);

  List<EtfHolding> get holdings => etfs
      .map(
        (etf) => EtfHolding(
          etf: etf,
          sharesHeld: sharesIn(etf.isin),
          investedEur: investedIn(etf.isin),
          currentPrice: pricesByIsin[etf.isin],
          targetPct: targetAllocation.monthPctFor(etf.isin),
        ),
      )
      .toList();

  /// Market value of the whole portfolio at the latest known prices. Lines
  /// without a known price count at cost, as a fallback.
  double get totalMarketValue =>
      holdings.fold(0, (sum, h) => sum + (h.marketValue ?? h.investedEur));

  /// Clamps [reminderDay] into a real day of the given month, same rule
  /// [NotificationService.nextOccurrence] uses — so a period boundary here
  /// always lines up with when the reminder actually rolls over.
  DateTime _periodStartFor(int year, int month) {
    final daysInMonth = DateTime(year, month + 1, 0).day;
    return DateTime(year, month, reminderDay.clamp(1, daysInMonth));
  }

  /// One cycle (one month) after [start], on [reminderDay].
  DateTime _cycleAfter(DateTime start) {
    final nextMonth = start.month == 12 ? 1 : start.month + 1;
    final nextYear = start.month == 12 ? start.year + 1 : start.year;
    return _periodStartFor(nextYear, nextMonth);
  }

  /// Start of the investing period containing "now" if [reminderDay] had
  /// always been what it is right now — i.e. ignoring [periodOverrideStart].
  DateTime _standardPeriodStart(DateTime now) {
    final thisMonthStart = _periodStartFor(now.year, now.month);
    if (!now.isBefore(thisMonthStart)) return thisMonthStart;
    final prevMonth = now.month == 1 ? 12 : now.month - 1;
    final prevYear = now.month == 1 ? now.year - 1 : now.year;
    return _periodStartFor(prevYear, prevMonth);
  }

  /// Grandfathered period start, set by [setReminderDay] whenever the
  /// reminder day is changed while the current period was already
  /// satisfied — so nudging the day earlier/later doesn't retroactively
  /// erase credit for a transaction already made this cycle. Cleared
  /// implicitly once [_standardPeriodStart] moves past it (see
  /// [currentPeriodStart]); not persisted-and-reloaded eagerly, only read
  /// through [currentPeriodStart].
  DateTime? periodOverrideStart;

  /// Start of the investing period containing "now", anchored to
  /// [reminderDay] rather than the calendar month — e.g. reminderDay=10
  /// means each period runs from the 10th to the next month's 10th. This
  /// has to match the reminder's own period so a transaction validated
  /// anywhere in the period is reflected as "done" for the whole period,
  /// not just until the calendar month happens to roll over.
  ///
  /// While [periodOverrideStart] is set and hasn't yet reached its own
  /// natural end (one cycle after it), it wins over the standard
  /// computation — see [setReminderDay].
  DateTime get currentPeriodStart {
    final now = DateTime.now();
    final standard = _standardPeriodStart(now);
    final override = periodOverrideStart;
    if (override != null && now.isBefore(_cycleAfter(override))) {
      return override;
    }
    return standard;
  }

  DateTime get _currentPeriodEnd => _cycleAfter(currentPeriodStart);

  List<InvestmentTransaction> get transactionsInCurrentPeriod {
    final start = currentPeriodStart;
    final end = _currentPeriodEnd;
    return transactions
        .where((t) => !t.date.isBefore(start) && t.date.isBefore(end))
        .toList();
  }

  /// What's left of this period's budget after transactions already made
  /// since [currentPeriodStart] — can go negative if more was spent than
  /// planned.
  double get budgetLeftThisMonth {
    final spent = transactionsInCurrentPeriod.fold<double>(
      0,
      (sum, t) => sum + t.amountEur,
    );
    return monthlyBudget - spent;
  }

  /// True once there's nothing left to do this period — either a
  /// transaction has already been recorded since [currentPeriodStart]
  /// (whatever its amount: the recommended purchase is already optimized
  /// for the budget, so validating it — even edited — counts as "done" for
  /// the period), or there's nothing sensible to recommend in the first
  /// place (remaining budget can't cover a minimum order, or the portfolio
  /// is already at its target allocation). Used both to decide what the
  /// home screen shows and to gate the reminder notification (it stops
  /// nagging once this is true).
  bool get monthPlanComplete {
    if (etfs.isEmpty) return true;
    if (transactionsInCurrentPeriod.isNotEmpty) return true;
    if (budgetLeftThisMonth < minOrderAmount) return true;
    try {
      final plan = AllocationCalculator().computeMonthlyPlan(
        holdings: holdings,
        availableBudget: budgetLeftThisMonth,
        minOrderAmount: minOrderAmount,
        commissionRatePct: commissionRatePct,
      );
      return plan.purchases.isEmpty;
    } on AllocationError {
      return true;
    }
  }
}
