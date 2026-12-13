import 'package:flutter/material.dart';

import '../theme.dart';
import 'trade_log.dart';

/// Turns the trade log into an edge report — win rate, expectancy, an equity
/// curve, and a breakdown by pair and by session so you can see where your
/// edge actually is (and where it isn't).
class TradeAnalyticsScreen extends StatefulWidget {
  const TradeAnalyticsScreen({super.key});

  @override
  State<TradeAnalyticsScreen> createState() => _TradeAnalyticsScreenState();
}

class _TradeAnalyticsScreenState extends State<TradeAnalyticsScreen> {
  List<TradeAlert> _closed = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final all = await TradeLog.all();
    final closed = all
        .where((a) =>
            a.kind == 'TAKE' && (a.status == 'win' || a.status == 'loss'))
        .toList()
      ..sort((a, b) =>
          (a.closedAt ?? a.time).compareTo(b.closedAt ?? b.time));
    if (mounted) {
      setState(() {
        _closed = closed;
        _loading = false;
      });
    }
  }

  static String _session(DateTime t) {
    final h = t.toUtc().hour;
    if (h >= 13 && h < 21) return 'New York';
    if (h >= 7 && h < 13) return 'London';
    if (h >= 0 && h < 7) return 'Asian';
    return 'Off-hours';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Ak.bg0,
      appBar: AppBar(
        backgroundColor: Ak.bg0,
        elevation: 0,
        title: const Text('Edge Report',
            style: TextStyle(fontFamily: Ak.dot, letterSpacing: 2)),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _closed.isEmpty
              ? _empty()
              : ListView(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 28),
                  children: [
                    _summary(),
                    const SizedBox(height: 14),
                    _equityCard(),
                    const SizedBox(height: 14),
                    _breakdownCard('By pair', _group((a) => a.symbol)),
                    const SizedBox(height: 14),
                    _breakdownCard(
                        'By session', _group((a) => _session(a.time))),
                    const SizedBox(height: 14),
                    _highlight(),
                  ],
                ),
    );
  }

  Widget _empty() => Center(
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.query_stats, size: 48, color: Ak.textLo),
            const SizedBox(height: 12),
            Text('No closed trades yet.',
                style: TextStyle(color: Ak.textMid)),
            const SizedBox(height: 4),
            Text(
                'Once a few TAKE setups resolve to win/loss, your edge report '
                'builds automatically.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Ak.textLo, fontSize: 12.5)),
          ]),
        ),
      );

  // ---- aggregates ----
  ({int w, int l, double avgR, double sumR}) _agg(List<TradeAlert> list) {
    var w = 0, l = 0;
    double sum = 0;
    var n = 0;
    for (final a in list) {
      if (a.status == 'win') w++;
      if (a.status == 'loss') l++;
      final r = a.realizedR;
      if (r != null) {
        sum += r;
        n++;
      }
    }
    return (w: w, l: l, avgR: n == 0 ? 0 : sum / n, sumR: sum);
  }

  Map<String, List<TradeAlert>> _group(String Function(TradeAlert) key) {
    final m = <String, List<TradeAlert>>{};
    for (final a in _closed) {
      (m[key(a)] ??= []).add(a);
    }
    return m;
  }

  Widget _summary() {
    final g = _agg(_closed);
    final total = g.w + g.l;
    final wr = total == 0 ? 0.0 : g.w / total * 100;
    final rateCol = wr >= 55
        ? Ak.up
        : wr >= 45
            ? const Color(0xFFE0A83B)
            : Ak.down;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(colors: [
          Ak.purple.withValues(alpha: 0.18),
          Ak.violet.withValues(alpha: 0.05),
        ]),
        border: Border.all(color: Ak.glassLine),
      ),
      child: Row(children: [
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Win rate', style: TextStyle(color: Ak.textMid, fontSize: 12)),
          Text('${wr.toStringAsFixed(0)}%',
              style: TextStyle(
                  color: rateCol,
                  fontSize: 40,
                  fontWeight: FontWeight.w900,
                  height: 1.0)),
          Text('${g.w}W · ${g.l}L · $total closed',
              style: TextStyle(color: Ak.textLo, fontSize: 12)),
        ]),
        const Spacer(),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          _mini('Expectancy',
              '${g.avgR >= 0 ? '+' : ''}${g.avgR.toStringAsFixed(2)}R',
              color: g.avgR >= 0 ? Ak.up : Ak.down),
          const SizedBox(height: 10),
          _mini('Net',
              '${g.sumR >= 0 ? '+' : ''}${g.sumR.toStringAsFixed(1)}R',
              color: g.sumR >= 0 ? Ak.up : Ak.down),
        ]),
      ]),
    );
  }

  Widget _mini(String l, String v, {Color color = Ak.textHi}) => Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(l, style: TextStyle(color: Ak.textLo, fontSize: 11)),
          Text(v,
              style: TextStyle(
                  color: color, fontSize: 18, fontWeight: FontWeight.w800)),
        ],
      );

  Widget _equityCard() {
    double cum = 0;
    final pts = <double>[0];
    for (final a in _closed) {
      cum += a.realizedR ?? 0;
      pts.add(cum);
    }
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: Ak.bento(radius: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.trending_up, size: 16, color: Ak.violet),
          const SizedBox(width: 8),
          const Text('Equity curve (R)',
              style: TextStyle(color: Ak.textHi, fontWeight: FontWeight.w700)),
          const Spacer(),
          Text('${cum >= 0 ? '+' : ''}${cum.toStringAsFixed(1)}R',
              style: TextStyle(
                  color: cum >= 0 ? Ak.up : Ak.down,
                  fontWeight: FontWeight.w800)),
        ]),
        const SizedBox(height: 12),
        SizedBox(
          height: 130,
          width: double.infinity,
          child: CustomPaint(painter: _EquityPainter(pts)),
        ),
      ]),
    );
  }

  Widget _breakdownCard(String title, Map<String, List<TradeAlert>> groups) {
    final rows = groups.entries.toList()
      ..sort((a, b) {
        final ga = _agg(a.value), gb = _agg(b.value);
        final wa = (ga.w + ga.l) == 0 ? 0 : ga.w / (ga.w + ga.l);
        final wb = (gb.w + gb.l) == 0 ? 0 : gb.w / (gb.w + gb.l);
        return wb.compareTo(wa);
      });
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: Ak.bento(radius: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title,
            style: const TextStyle(
                color: Ak.textHi, fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        for (final e in rows) _breakdownRow(e.key, e.value),
      ]),
    );
  }

  Widget _breakdownRow(String label, List<TradeAlert> list) {
    final g = _agg(list);
    final total = g.w + g.l;
    final wr = total == 0 ? 0.0 : g.w / total * 100;
    final col = wr >= 55
        ? Ak.up
        : wr >= 45
            ? const Color(0xFFE0A83B)
            : Ak.down;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(label,
                style: const TextStyle(
                    color: Ak.textHi,
                    fontWeight: FontWeight.w600,
                    fontSize: 13)),
          ),
          Text('${wr.toStringAsFixed(0)}%  ',
              style: TextStyle(color: col, fontWeight: FontWeight.w800, fontSize: 13)),
          Text('${g.w}W/${g.l}L · ${g.avgR >= 0 ? '+' : ''}${g.avgR.toStringAsFixed(2)}R',
              style: TextStyle(color: Ak.textLo, fontSize: 11)),
        ]),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: wr / 100,
            minHeight: 5,
            backgroundColor: Ak.glassFill,
            color: col,
          ),
        ),
      ]),
    );
  }

  Widget _highlight() {
    final pairs = _group((a) => a.symbol);
    final sessions = _group((a) => _session(a.time));
    String best(Map<String, List<TradeAlert>> m) {
      String? bk;
      double bw = -1;
      m.forEach((k, v) {
        final g = _agg(v);
        final t = g.w + g.l;
        if (t >= 2) {
          final w = g.w / t;
          if (w > bw) {
            bw = w;
            bk = '$k (${(w * 100).round()}%)';
          }
        }
      });
      return bk ?? 'not enough data yet';
    }

    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: Ak.up.withValues(alpha: 0.08),
        border: Border.all(color: Ak.up.withValues(alpha: 0.25)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.emoji_events_outlined, size: 16, color: Ak.up),
          const SizedBox(width: 8),
          const Text('Where your edge is',
              style: TextStyle(color: Ak.textHi, fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: 8),
        Text('Best pair: ${best(pairs)}',
            style: TextStyle(color: Ak.textMid, fontSize: 12.5, height: 1.5)),
        Text('Best session: ${best(sessions)}',
            style: TextStyle(color: Ak.textMid, fontSize: 12.5, height: 1.5)),
        const SizedBox(height: 4),
        Text('Lean into these; size down or skip the rest.',
            style: TextStyle(color: Ak.textLo, fontSize: 11.5)),
      ]),
    );
  }
}

class _EquityPainter extends CustomPainter {
  final List<double> pts;
  _EquityPainter(this.pts);

  @override
  void paint(Canvas canvas, Size size) {
    if (pts.length < 2) return;
    var lo = pts.first, hi = pts.first;
    for (final p in pts) {
      if (p < lo) lo = p;
      if (p > hi) hi = p;
    }
    if (lo > 0) lo = 0;
    if (hi < 0) hi = 0;
    final range = (hi - lo).abs() < 1e-9 ? 1 : hi - lo;
    double x(int i) => size.width * i / (pts.length - 1);
    double y(double v) => size.height - (v - lo) / range * size.height;

    // zero line
    final zeroY = y(0);
    canvas.drawLine(
        Offset(0, zeroY),
        Offset(size.width, zeroY),
        Paint()
          ..color = Ak.glassLine
          ..strokeWidth = 1);

    // area + line
    final path = Path()..moveTo(0, y(pts.first));
    for (var i = 1; i < pts.length; i++) {
      path.lineTo(x(i), y(pts[i]));
    }
    final end = pts.last;
    final col = end >= 0 ? Ak.up : Ak.down;
    final area = Path.from(path)
      ..lineTo(size.width, zeroY)
      ..lineTo(0, zeroY)
      ..close();
    canvas.drawPath(
        area,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [col.withValues(alpha: 0.28), col.withValues(alpha: 0.02)],
          ).createShader(Offset.zero & size));
    canvas.drawPath(
        path,
        Paint()
          ..color = col
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeJoin = StrokeJoin.round);
    // endpoint dot
    canvas.drawCircle(
        Offset(x(pts.length - 1), y(end)), 3.5, Paint()..color = col);
  }

  @override
  bool shouldRepaint(covariant _EquityPainter old) => old.pts != pts;
}
