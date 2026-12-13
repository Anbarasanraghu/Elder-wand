import 'package:shared_preferences/shared_preferences.dart';

/// Position-size result for a given account risk and stop distance.
class RiskResult {
  final double lots; // standard lots (100k units FX / 100oz gold / 5000oz silver)
  final double units; // notional units of the base asset
  final double riskAmount; // $ at risk if the stop is hit
  final double stopDistance; // |entry - stop| in price
  final double rewardAmount; // $ gained if the target is hit
  final double rMultiple; // reward : risk
  RiskResult({
    required this.lots,
    required this.units,
    required this.riskAmount,
    required this.stopDistance,
    required this.rewardAmount,
    required this.rMultiple,
  });
}

/// Free, on-device forex/metal position sizing. No broker, no API — just the
/// math every disciplined scalper does before clicking buy/sell.
class RiskCalc {
  static const _kBal = 'scalp_balance';
  static const _kRisk = 'scalp_risk';

  static Future<double> balance() async =>
      (await SharedPreferences.getInstance()).getDouble(_kBal) ?? 0;
  static Future<double> riskPct() async =>
      (await SharedPreferences.getInstance()).getDouble(_kRisk) ?? 1.0;
  static Future<void> save(double bal, double risk) async {
    final p = await SharedPreferences.getInstance();
    await p.setDouble(_kBal, bal);
    await p.setDouble(_kRisk, risk);
  }

  /// Units contained in one standard lot for [symbol].
  static double unitsPerLot(String symbol) {
    if (symbol == 'XAU/USD') return 100; // 100 troy oz
    if (symbol == 'XAG/USD') return 5000; // 5000 troy oz
    return 100000; // standard FX lot
  }

  /// Dollar move per 1.0 of price, per standard lot.
  static double _dollarsPerPricePerLot(String symbol, double price) {
    if (symbol == 'XAU/USD') return 100; // 100 oz × $1
    if (symbol == 'XAG/USD') return 5000; // 5000 oz × $1
    final parts = symbol.split('/');
    if (parts.length == 2 && parts[1] == 'USD') return 100000; // USD quote
    if (parts.length == 2 && parts[0] == 'USD') {
      return price == 0 ? 100000 : 100000 / price; // USD base (e.g. USD/JPY)
    }
    return 100000;
  }

  static RiskResult? compute({
    required String symbol,
    required double balance,
    required double riskPct,
    double? entry,
    double? sl,
    double? tp,
  }) {
    if (entry == null || sl == null || balance <= 0 || riskPct <= 0) return null;
    final stop = (entry - sl).abs();
    if (stop <= 0) return null;
    final riskAmt = balance * riskPct / 100;
    final dpp = _dollarsPerPricePerLot(symbol, entry);
    if (dpp <= 0) return null;
    final lots = riskAmt / (dpp * stop);
    final target = tp == null ? 0.0 : (tp - entry).abs();
    final reward = target * dpp * lots;
    return RiskResult(
      lots: lots,
      units: lots * unitsPerLot(symbol),
      riskAmount: riskAmt,
      stopDistance: stop,
      rewardAmount: reward,
      rMultiple: reward > 0 && riskAmt > 0 ? reward / riskAmt : 0,
    );
  }
}
