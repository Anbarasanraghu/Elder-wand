import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// A trade alert captured at the moment it fired, later resolved to a real
/// outcome (win/loss) so the terminal can show a genuine success rate.
class TradeAlert {
  final String id;
  final String symbol;
  final String tf;
  final String side; // LONG | SHORT
  final String kind; // TAKE | SWEEP
  final int confidence;
  final double? entry, sl, tp;
  final DateTime time; // wall-clock when it fired
  final DateTime barTime; // last candle time at creation (same tz as feed)
  String status; // pending | win | loss | info
  DateTime? closedAt;
  double? closePrice;
  String? imagePath;
  bool beDone; // +1R break-even nudge already sent

  TradeAlert({
    required this.id,
    required this.symbol,
    required this.tf,
    required this.side,
    required this.kind,
    required this.confidence,
    required this.entry,
    required this.sl,
    required this.tp,
    required this.time,
    required this.barTime,
    this.status = 'pending',
    this.closedAt,
    this.closePrice,
    this.imagePath,
    this.beDone = false,
  });

  /// Reward-to-risk actually achieved (signed): +ve = profit, -ve = loss.
  double? get realizedR {
    if (entry == null || sl == null || closePrice == null) return null;
    final risk = (entry! - sl!).abs();
    if (risk == 0) return null;
    final move = side == 'LONG' ? closePrice! - entry! : entry! - closePrice!;
    return move / risk;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'symbol': symbol,
        'tf': tf,
        'side': side,
        'kind': kind,
        'confidence': confidence,
        'entry': entry,
        'sl': sl,
        'tp': tp,
        'time': time.toIso8601String(),
        'barTime': barTime.toIso8601String(),
        'status': status,
        'closedAt': closedAt?.toIso8601String(),
        'closePrice': closePrice,
        'imagePath': imagePath,
        'beDone': beDone,
      };

  factory TradeAlert.fromJson(Map<String, dynamic> j) => TradeAlert(
        id: '${j['id']}',
        symbol: '${j['symbol']}',
        tf: '${j['tf']}',
        side: '${j['side']}',
        kind: '${j['kind'] ?? 'TAKE'}',
        confidence: (j['confidence'] ?? 0) is int
            ? j['confidence'] ?? 0
            : (j['confidence'] as num).toInt(),
        entry: (j['entry'] as num?)?.toDouble(),
        sl: (j['sl'] as num?)?.toDouble(),
        tp: (j['tp'] as num?)?.toDouble(),
        time: DateTime.parse('${j['time']}'),
        barTime: DateTime.parse('${j['barTime'] ?? j['time']}'),
        status: '${j['status'] ?? 'pending'}',
        closedAt:
            j['closedAt'] != null ? DateTime.parse('${j['closedAt']}') : null,
        closePrice: (j['closePrice'] as num?)?.toDouble(),
        imagePath: j['imagePath'] as String?,
        beDone: j['beDone'] == true,
      );
}

class TradeStats {
  final int wins, losses, pending, total;
  final double avgR; // average realized R over closed trades
  TradeStats(this.wins, this.losses, this.pending, this.total, this.avgR);
  double get winRate =>
      (wins + losses) == 0 ? 0 : wins / (wins + losses) * 100;
}

/// Persistent store for trade alerts (SharedPreferences JSON — free, offline).
class TradeLog {
  static const _k = 'trade_alerts_v1';

  static Future<List<TradeAlert>> all() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_k);
    if (raw == null || raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List)
          .map((e) => TradeAlert.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Persist the list (kept newest-first, capped at 200 to stay light).
  static Future<void> saveAll(List<TradeAlert> list) async {
    final p = await SharedPreferences.getInstance();
    final capped = list.length > 200 ? list.sublist(0, 200) : list;
    await p.setString(_k, jsonEncode(capped.map((e) => e.toJson()).toList()));
  }

  static Future<void> clear() async =>
      (await SharedPreferences.getInstance()).remove(_k);

  static TradeStats stats(List<TradeAlert> list) {
    var w = 0, l = 0, pend = 0;
    double rSum = 0;
    var rN = 0;
    for (final a in list) {
      if (a.kind != 'TAKE') continue;
      if (a.status == 'win') {
        w++;
      } else if (a.status == 'loss') {
        l++;
      } else if (a.status == 'pending') {
        pend++;
      }
      final r = a.realizedR;
      if (r != null && (a.status == 'win' || a.status == 'loss')) {
        rSum += r;
        rN++;
      }
    }
    return TradeStats(w, l, pend, w + l + pend, rN == 0 ? 0 : rSum / rN);
  }
}
