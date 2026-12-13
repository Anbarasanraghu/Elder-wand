import 'dart:convert';

import 'package:http/http.dart' as http;

/// One high-impact economic event (from the free Forex Factory weekly feed).
class EconEvent {
  final String title;
  final String country; // currency code, e.g. USD, EUR
  final String impact; // High | Medium | Low | Holiday
  final DateTime time; // local time
  EconEvent(this.title, this.country, this.impact, this.time);

  int get minutesAway => time.difference(DateTime.now()).inMinutes;
}

/// Free economic calendar guard — warns before high-impact news (NFP, CPI,
/// FOMC…) so you don't get caught scalping into a spike. Source: Forex Factory
/// weekly JSON (no key, no cost). Cached ~10 min.
class EconCalendar {
  static List<EconEvent>? _cache;
  static DateTime? _at;

  /// The currencies that move [symbol]. Metals (XAU/XAG) key off USD.
  static Set<String> currenciesFor(String symbol) {
    final out = <String>{};
    for (final p in symbol.split('/')) {
      if (p.startsWith('X')) {
        out.add('USD');
      } else {
        out.add(p);
      }
    }
    return out;
  }

  static Future<List<EconEvent>> _load() async {
    if (_cache != null &&
        _at != null &&
        DateTime.now().difference(_at!).inMinutes < 10) {
      return _cache!;
    }
    final r = await http
        .get(Uri.parse('https://nfs.faireconomy.media/ff_calendar_thisweek.json'))
        .timeout(const Duration(seconds: 12));
    final list = jsonDecode(r.body) as List;
    final events = <EconEvent>[];
    for (final e in list) {
      final m = e as Map<String, dynamic>;
      final t = DateTime.tryParse('${m['date']}');
      if (t == null) continue;
      events.add(EconEvent(
        '${m['title']}',
        '${m['country']}',
        '${m['impact']}',
        t.toLocal(),
      ));
    }
    _cache = events;
    _at = DateTime.now();
    return events;
  }

  /// Upcoming high-impact events for [symbol]'s currencies, soonest first.
  /// Returns [] on any failure — a calendar hiccup must never block trading.
  static Future<List<EconEvent>> upcoming(String symbol) async {
    try {
      final ccy = currenciesFor(symbol);
      final now = DateTime.now();
      final all = await _load();
      return all
          .where((e) =>
              e.impact == 'High' &&
              ccy.contains(e.country) &&
              e.time.isAfter(now.subtract(const Duration(minutes: 5))))
          .toList()
        ..sort((a, b) => a.time.compareTo(b.time));
    } catch (_) {
      return [];
    }
  }
}
