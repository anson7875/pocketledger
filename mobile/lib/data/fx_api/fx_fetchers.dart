import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:decimal/decimal.dart';

import '../../domain/errors.dart';
import '../../domain/fx.dart';

typedef HttpGetFn = Future<({int statusCode, String body})> Function(
  Uri uri,
  Duration timeout,
);

/// Snapshot returned by a public FX rate provider:
/// `(asOfDate, {foreignCurrency: 1_foreign_in_base})`.
typedef FxFetchSnapshot = (DateTime asOfDate, Map<String, Decimal> ratesToBase);

/// Pluggable privacy-safe public FX rate provider (sends only base currency ISO code).
abstract interface class FxRateFetcher {
  Future<FxFetchSnapshot> fetchRatesToBase(String baseCurrency);
}

final RegExp _openErRatesBlockRegex = RegExp(
  r'"rates"\s*:\s*\{([^}]*)\}',
  dotAll: true,
);

final RegExp _openErRateEntryRegex = RegExp(
  r'"([A-Za-z]{3})"\s*:\s*(?:"([+-]?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)"|([+-]?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?))',
);

Future<({int statusCode, String body})> defaultHttpGet(
  Uri uri,
  Duration timeout,
) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client.getUrl(uri).timeout(timeout);
    request.headers.set(HttpHeaders.userAgentHeader, 'PocketLedger/0.1');
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close().timeout(timeout);
    final body = await response.transform(utf8.decoder).join().timeout(timeout);
    return (statusCode: response.statusCode, body: body);
  } finally {
    client.close(force: true);
  }
}

/// Invert `1 base = X foreign` string entries into `1 foreign = Y base` [Decimal] rates.
Map<String, Decimal> invertRatesMap(
  Map<String, String> rawRates, {
  required String normBase,
}) {
  final ratesToBase = <String, Decimal>{};
  for (final entry in rawRates.entries) {
    final code = entry.key.trim().toUpperCase();
    if (!supportedCurrencyCodes.contains(code) || code == normBase) {
      continue;
    }
    try {
      final perBase = quantizeRate(entry.value);
      final inverted = (oneRate / perBase).toDecimal(
        scaleOnInfinitePrecision: 12,
      );
      ratesToBase[code] = quantizeRate(inverted);
    } on Object {
      continue;
    }
  }
  return ratesToBase;
}

/// Parse Coinbase v2 `/v2/exchange-rates` JSON payload without float conversion.
FxFetchSnapshot parseCoinbaseRatesPayload(
  String rawText, {
  required String baseCurrency,
  DateTime? today,
}) {
  final normBase = normalizeCurrency(baseCurrency);
  final Object? decoded;
  try {
    decoded = jsonDecode(rawText);
  } on FormatException catch (exc) {
    throw ValidationError('即時匯率回應格式無效：$exc');
  }

  if (decoded is! Map<String, dynamic>) {
    throw const ValidationError('即時匯率回應格式無效。');
  }
  final data = decoded['data'];
  if (data is! Map<String, dynamic>) {
    throw const ValidationError('即時匯率回應缺少有效 data 欄位。');
  }
  final rawRatesObj = data['rates'];
  if (rawRatesObj is! Map<String, dynamic>) {
    throw const ValidationError('即時匯率回應缺少有效 rates 欄位。');
  }

  final rawStringRates = <String, String>{};
  for (final entry in rawRatesObj.entries) {
    final val = entry.value;
    if (val is String) {
      rawStringRates[entry.key] = val;
    } else if (val is int) {
      rawStringRates[entry.key] = val.toString();
    }
  }

  final ratesToBase = invertRatesMap(rawStringRates, normBase: normBase);
  if (ratesToBase.isEmpty) {
    throw const ValidationError('即時匯率回應中沒有可用的貨幣匯率。');
  }

  final now = today ?? DateTime.now();
  return (DateTime(now.year, now.month, now.day), ratesToBase);
}

/// Parse `open.er-api.com` JSON payload extracting raw numeric tokens as strings
/// before `jsonDecode` so IEEE-754 `double` is never created.
FxFetchSnapshot parseOpenErApiRatesPayload(
  String rawText, {
  required String baseCurrency,
  DateTime? today,
}) {
  final normBase = normalizeCurrency(baseCurrency);
  final Object? decoded;
  try {
    decoded = jsonDecode(rawText);
  } on FormatException catch (exc) {
    throw ValidationError('外部匯率回應格式無效：$exc');
  }

  if (decoded is! Map<String, dynamic> || decoded['result'] != 'success') {
    throw const ValidationError('外部匯率服務暫時無法使用。');
  }

  final blockMatch = _openErRatesBlockRegex.firstMatch(rawText);
  if (blockMatch == null) {
    throw const ValidationError('外部匯率回應缺少有效 rates 欄位。');
  }

  final ratesBody = blockMatch.group(1) ?? '';
  final rawStringRates = <String, String>{};
  for (final match in _openErRateEntryRegex.allMatches(ratesBody)) {
    final code = match.group(1);
    final numLiteral = match.group(2) ?? match.group(3);
    if (code != null && numLiteral != null) {
      rawStringRates[code] = numLiteral;
    }
  }

  final ratesToBase = invertRatesMap(rawStringRates, normBase: normBase);
  if (ratesToBase.isEmpty) {
    throw const ValidationError('外部匯率回應中沒有可用的貨幣匯率。');
  }

  final now = today ?? DateTime.now();
  return (DateTime(now.year, now.month, now.day), ratesToBase);
}

class CoinbaseFxFetcher implements FxRateFetcher {
  CoinbaseFxFetcher({
    this.timeout = const Duration(seconds: 5),
    HttpGetFn? httpGet,
  }) : _httpGet = httpGet ?? defaultHttpGet;

  final Duration timeout;
  final HttpGetFn _httpGet;

  @override
  Future<FxFetchSnapshot> fetchRatesToBase(String baseCurrency) async {
    final normBase = normalizeCurrency(baseCurrency);
    final uri = Uri.https('api.coinbase.com', '/v2/exchange-rates', {
      'currency': normBase,
    });
    final ({int statusCode, String body}) resp;
    try {
      resp = await _httpGet(uri, timeout);
    } on Object {
      throw const ValidationError('無法連線取得即時匯率，將改用備援或快取匯率。');
    }
    if (resp.statusCode != 200) {
      throw ValidationError('即時匯率服務回應異常（HTTP ${resp.statusCode}）。');
    }
    return parseCoinbaseRatesPayload(resp.body, baseCurrency: normBase);
  }
}

class OpenErApiFetcher implements FxRateFetcher {
  OpenErApiFetcher({
    this.timeout = const Duration(seconds: 5),
    HttpGetFn? httpGet,
  }) : _httpGet = httpGet ?? defaultHttpGet;

  final Duration timeout;
  final HttpGetFn _httpGet;

  @override
  Future<FxFetchSnapshot> fetchRatesToBase(String baseCurrency) async {
    final normBase = normalizeCurrency(baseCurrency);
    final uri = Uri.https('open.er-api.com', '/v6/latest/$normBase');
    final ({int statusCode, String body}) resp;
    try {
      resp = await _httpGet(uri, timeout);
    } on Object {
      throw const ValidationError('無法連線取得最新匯率，請稍後再試或改用手動設定。');
    }
    if (resp.statusCode != 200) {
      throw ValidationError('外部匯率服務回應異常（HTTP ${resp.statusCode}）。');
    }
    return parseOpenErApiRatesPayload(resp.body, baseCurrency: normBase);
  }
}

class FallbackFxFetcher implements FxRateFetcher {
  FallbackFxFetcher(this.fetchers) {
    if (fetchers.isEmpty) {
      throw ArgumentError('FallbackFxFetcher requires at least one fetcher.');
    }
  }

  final List<FxRateFetcher> fetchers;

  @override
  Future<FxFetchSnapshot> fetchRatesToBase(String baseCurrency) async {
    ValidationError? lastError;
    for (final fetcher in fetchers) {
      try {
        return await fetcher.fetchRatesToBase(baseCurrency);
      } on ValidationError catch (exc) {
        lastError = exc;
      }
    }
    throw lastError ?? const ValidationError('無法取得最新匯率，請稍後再試或手動設定。');
  }
}

FxRateFetcher createDefaultFxFetcher({
  Duration timeout = const Duration(milliseconds: 2500),
}) {
  return FallbackFxFetcher([
    CoinbaseFxFetcher(timeout: timeout),
    OpenErApiFetcher(timeout: timeout),
  ]);
}
