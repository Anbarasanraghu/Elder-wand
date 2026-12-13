import 'dart:convert';

import 'package:http/http.dart' as http;

import 'scalp_data.dart';

/// Free candles from Yahoo Finance — no API key, no daily credit cap. This is
/// the primary feed; Twelve Data is only used as a fallback if a key is set.
class YahooClient {
  static const _map = {
    'XAU/USD': 'GC=F', // COMEX gold future ≈ spot
    'XAG/USD': 'SI=F', // COMEX silver future
    'EUR/USD': 'EURUSD=X',
    'GBP/USD': 'GBPUSD=X',
    'USD/JPY': 'USDJPY=X',
    'AUD/USD': 'AUDUSD=X',
    'USD/CAD': 'USDCAD=X',
  };

  static String ySymbol(String s) =>
      _map[s] ?? '${s.replaceAll('/', '')}=X';

  static (String, String) _iv(String interval) => switch (interval) {
        '5min' => ('5m', '5d'),
        '15min' => ('15m', '5d'),
        _ => ('1m', '1d'),
      };

  static Future<List<Candle>> candles(String symbol, String interval,
      {int size = 120}) async {
    final (iv, range) = _iv(interval);
    final ys = ySymbol(symbol);
    final url = 'https://query1.finance.yahoo.com/v8/finance/chart/'
        '${Uri.encodeComponent(ys)}?interval=$iv&range=$range';
    final r = await http.get(Uri.parse(url), headers: {
      'User-Agent': 'Mozilla/5.0',
    }).timeout(const Duration(seconds: 12));
    if (r.statusCode != 200) throw 'Yahoo ${r.statusCode}';
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    final res = (j['chart']?['result'] as List?);
    if (res == null || res.isEmpty) throw 'Yahoo: no data';
    final r0 = res.first as Map<String, dynamic>;
    final ts = (r0['timestamp'] as List?) ?? const [];
    final quote = (r0['indicators']?['quote'] as List?);
    if (quote == null || quote.isEmpty) throw 'Yahoo: no quote';
    final q = quote.first as Map<String, dynamic>;
    final o = q['open'] as List?,
        h = q['high'] as List?,
        l = q['low'] as List?,
        c = q['close'] as List?;
    final out = <Candle>[];
    for (var i = 0; i < ts.length; i++) {
      final oo = o?[i], hh = h?[i], ll = l?[i], cc = c?[i];
      if (oo == null || hh == null || ll == null || cc == null) continue;
      out.add(Candle(
        DateTime.fromMillisecondsSinceEpoch((ts[i] as num).toInt() * 1000),
        (oo as num).toDouble(),
        (hh as num).toDouble(),
        (ll as num).toDouble(),
        (cc as num).toDouble(),
      ));
    }
    if (out.length > size) return out.sublist(out.length - size);
    return out;
  }
}

/// Real spot-gold candles from Binance PAXG (Paxos Gold — each token is backed
/// by 1 fine troy oz, so it trades at genuine XAU/USD spot). Free, no key; the
/// public data mirror is used first as it isn't geo-restricted.
class BinanceClient {
  static const _hosts = [
    'https://data-api.binance.vision',
    'https://api.binance.com',
  ];

  static String _iv(String interval) => switch (interval) {
        '5min' => '5m',
        '15min' => '15m',
        _ => '1m',
      };

  static Future<List<Candle>> klines(String symbol, String interval,
      {int limit = 120}) async {
    final iv = _iv(interval);
    Object? lastErr;
    for (final host in _hosts) {
      try {
        final url =
            '$host/api/v3/klines?symbol=$symbol&interval=$iv&limit=$limit';
        final r =
            await http.get(Uri.parse(url)).timeout(const Duration(seconds: 12));
        if (r.statusCode != 200) {
          lastErr = 'Binance ${r.statusCode}';
          continue;
        }
        final rows = jsonDecode(r.body) as List;
        final out = <Candle>[];
        for (final row in rows) {
          final a = row as List;
          out.add(Candle(
            DateTime.fromMillisecondsSinceEpoch((a[0] as num).toInt()),
            double.parse('${a[1]}'),
            double.parse('${a[2]}'),
            double.parse('${a[3]}'),
            double.parse('${a[4]}'),
          ));
        }
        if (out.length >= 2) return out;
        lastErr = 'Binance: empty';
      } catch (e) {
        lastErr = e;
      }
    }
    throw lastErr ?? 'Binance unavailable';
  }
}

/// Live spot price for gold/silver from gold-api.com (free, no key). Used to
/// calibrate Yahoo's futures candles onto the real XAU/USD (spot) pair price.
class MetalSpot {
  static final Map<String, (double, DateTime)> _cache = {};

  static Future<double?> price(String metal) async {
    final hit = _cache[metal];
    if (hit != null && DateTime.now().difference(hit.$2).inSeconds < 8) {
      return hit.$1;
    }
    try {
      final r = await http
          .get(Uri.parse('https://api.gold-api.com/price/$metal'))
          .timeout(const Duration(seconds: 8));
      if (r.statusCode != 200) return hit?.$1;
      final j = jsonDecode(r.body) as Map<String, dynamic>;
      final p = (j['price'] as num?)?.toDouble();
      if (p != null && p > 0) {
        _cache[metal] = (p, DateTime.now());
        return p;
      }
    } catch (_) {}
    return hit?.$1;
  }
}

/// Facade: Yahoo first (free, unlimited), metals calibrated to live spot,
/// Twelve Data fallback if a key exists.
class MarketData {
  static Future<List<Candle>> candles(String symbol, String interval,
      {int size = 120}) async {
    // Gold: real spot candles straight from Binance PAXG.
    if (symbol == 'XAU/USD') {
      try {
        final c = await BinanceClient.klines('PAXGUSDT', interval, limit: size);
        if (c.length >= 2) return c;
      } catch (_) {
        // fall through to Yahoo future + spot calibration
      }
    }
    try {
      var c = await YahooClient.candles(symbol, interval, size: size);
      if (c.length >= 2) {
        // Yahoo serves the front-month FUTURE for metals (~$60 off spot).
        // Shift the candles by the live future→spot basis so the price shown
        // is the real XAU/USD (spot) pair. Indicators are shift-invariant.
        final metal = symbol == 'XAU/USD'
            ? 'XAU'
            : symbol == 'XAG/USD'
                ? 'XAG'
                : null;
        if (metal != null) {
          final spot = await MetalSpot.price(metal);
          if (spot != null) {
            final off = spot - c.last.c;
            c = c
                .map((k) => Candle(
                    k.t, k.o + off, k.h + off, k.l + off, k.c + off))
                .toList();
          }
        }
        return c;
      }
    } catch (_) {
      // fall through to Twelve Data
    }
    if ((await ScalpConfig.key()).isNotEmpty) {
      return TdClient.candles(symbol, interval, size: size);
    }
    throw 'No market data right now — check your connection and retry.';
  }
}
