import 'dart:io';

import 'package:flutter/material.dart';

import '../theme.dart';
import 'trade_analytics_screen.dart';
import 'trade_log.dart';

/// Reviewable log of every trade alert that fired — with the time it triggered,
/// the auto-resolved outcome (win/loss), the running success rate, and the
/// chart snapshot captured at the moment of the signal.
class TradeHistoryScreen extends StatefulWidget {
  const TradeHistoryScreen({super.key});

  @override
  State<TradeHistoryScreen> createState() => _TradeHistoryScreenState();
}

class _TradeHistoryScreenState extends State<TradeHistoryScreen> {
  List<TradeAlert> _alerts = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final a = await TradeLog.all();
    if (mounted) {
      setState(() {
        _alerts = a;
        _loading = false;
      });
    }
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Ak.bg2,
        title: const Text('Clear all results?',
            style: TextStyle(color: Ak.textHi)),
        content: const Text('This deletes the trade log and snapshots.',
            style: TextStyle(color: Ak.textMid)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Ak.down),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Clear')),
        ],
      ),
    );
    if (ok == true) {
      await TradeLog.clear();
      _load();
    }
  }

  String _fp(double v) => v.toStringAsFixed(v > 100 ? 2 : 4);

  String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes}m ago';
    if (d.inHours < 24) return '${d.inHours}h ago';
    return '${d.inDays}d ago';
  }

  String _when(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.day}/${t.month} ${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final stats = TradeLog.stats(_alerts);
    return Scaffold(
      backgroundColor: Ak.bg0,
      appBar: AppBar(
        backgroundColor: Ak.bg0,
        elevation: 0,
        title: const Text('Trade Results',
            style: TextStyle(fontFamily: Ak.dot, letterSpacing: 2)),
        actions: [
          IconButton(
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const TradeAnalyticsScreen())),
              tooltip: 'Edge report',
              icon: const Icon(Icons.query_stats, color: Ak.purple)),
          if (_alerts.isNotEmpty)
            IconButton(
                onPressed: _clear,
                tooltip: 'Clear',
                icon: const Icon(Icons.delete_outline, color: Ak.textMid)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 28),
              children: [
                _statsCard(stats),
                const SizedBox(height: 14),
                if (_alerts.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 60),
                    child: Column(children: [
                      Icon(Icons.inbox_outlined, size: 48, color: Ak.textLo),
                      const SizedBox(height: 12),
                      Text('No alerts yet.',
                          style: TextStyle(color: Ak.textMid)),
                      const SizedBox(height: 4),
                      Text(
                          'Keep the Scalp Terminal open with alerts on — every '
                          'TAKE setup lands here with its outcome.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Ak.textLo, fontSize: 12.5)),
                    ]),
                  )
                else
                  for (final a in _alerts) _row(a),
              ],
            ),
    );
  }

  Widget _statsCard(TradeStats s) {
    final rateCol = s.winRate >= 55
        ? Ak.up
        : s.winRate >= 45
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
      child: Column(children: [
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Success rate',
                style: TextStyle(color: Ak.textMid, fontSize: 12)),
            const SizedBox(height: 2),
            Text('${s.winRate.toStringAsFixed(0)}%',
                style: TextStyle(
                    color: rateCol,
                    fontSize: 40,
                    fontWeight: FontWeight.w900,
                    height: 1.0)),
            Text('${s.wins}W · ${s.losses}L · ${s.pending} open',
                style: TextStyle(color: Ak.textLo, fontSize: 12)),
          ]),
          const Spacer(),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            _miniStat('Signals', '${s.total}'),
            const SizedBox(height: 10),
            _miniStat('Avg R',
                '${s.avgR >= 0 ? '+' : ''}${s.avgR.toStringAsFixed(2)}',
                color: s.avgR >= 0 ? Ak.up : Ak.down),
          ]),
        ]),
      ]),
    );
  }

  Widget _miniStat(String l, String v, {Color color = Ak.textHi}) => Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(l, style: TextStyle(color: Ak.textLo, fontSize: 11)),
          Text(v,
              style: TextStyle(
                  color: color, fontSize: 18, fontWeight: FontWeight.w800)),
        ],
      );

  Widget _row(TradeAlert a) {
    final sideCol = a.side == 'LONG' ? Ak.up : Ak.down;
    final (statusCol, statusLabel) = switch (a.status) {
      'win' => (Ak.up, 'WIN'),
      'loss' => (Ak.down, 'LOSS'),
      'info' => (Ak.silver, 'SWEEP'),
      _ => (const Color(0xFFE0A83B), 'OPEN'),
    };
    return GestureDetector(
      onTap: () => _detail(a),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(10),
        decoration: Ak.bento(radius: 14),
        child: Row(children: [
          _thumb(a),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Text(a.symbol,
                        style: const TextStyle(
                            color: Ak.textHi,
                            fontWeight: FontWeight.w800,
                            fontSize: 14)),
                    const SizedBox(width: 6),
                    Text(a.tf == '1min' ? '1m' : a.tf == '5min' ? '5m' : a.tf,
                        style: TextStyle(color: Ak.textLo, fontSize: 11)),
                    const SizedBox(width: 6),
                    if (a.kind == 'TAKE')
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                            color: sideCol.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(6)),
                        child: Text('${a.side} ${a.confidence}%',
                            style: TextStyle(
                                color: sideCol,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700)),
                      ),
                  ]),
                  const SizedBox(height: 4),
                  Text(
                      a.kind == 'TAKE'
                          ? 'Entry ${_fpn(a.entry)} · SL ${_fpn(a.sl)} · TP ${_fpn(a.tp)}'
                          : 'Liquidity swept',
                      style: TextStyle(color: Ak.textMid, fontSize: 11.5)),
                  const SizedBox(height: 3),
                  Text('${_when(a.time)} · ${_ago(a.time)}',
                      style: TextStyle(color: Ak.textLo, fontSize: 11)),
                ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                  color: statusCol.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8)),
              child: Text(statusLabel,
                  style: TextStyle(
                      color: statusCol,
                      fontWeight: FontWeight.w800,
                      fontSize: 11)),
            ),
            if (a.realizedR != null && (a.status == 'win' || a.status == 'loss'))
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                    '${a.realizedR! >= 0 ? '+' : ''}${a.realizedR!.toStringAsFixed(1)}R',
                    style: TextStyle(color: statusCol, fontSize: 11)),
              ),
          ]),
        ]),
      ),
    );
  }

  String _fpn(double? v) => v == null ? '—' : _fp(v);

  Widget _thumb(TradeAlert a) {
    final path = a.imagePath;
    if (path != null && File(path).existsSync()) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.file(File(path),
            width: 64, height: 64, fit: BoxFit.cover),
      );
    }
    return Container(
      width: 64,
      height: 64,
      decoration: BoxDecoration(
          color: Ak.glassFill, borderRadius: BorderRadius.circular(10)),
      child: Icon(Icons.show_chart, color: Ak.textLo),
    );
  }

  void _detail(TradeAlert a) {
    final path = a.imagePath;
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Ak.bg2,
        insetPadding: const EdgeInsets.all(16),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (path != null && File(path).existsSync())
              ClipRRect(
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(12)),
                child: Image.file(File(path), fit: BoxFit.cover),
              ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${a.symbol} · ${a.side}',
                        style: const TextStyle(
                            color: Ak.textHi,
                            fontSize: 18,
                            fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text('Fired ${_when(a.time)}  (${_ago(a.time)})',
                        style: TextStyle(color: Ak.textLo, fontSize: 12)),
                    const Divider(color: Ak.glassLine, height: 24),
                    _kv('Status', a.status.toUpperCase()),
                    _kv('Confidence', '${a.confidence}%'),
                    _kv('Entry', _fpn(a.entry)),
                    _kv('Stop', _fpn(a.sl)),
                    _kv('Target', _fpn(a.tp)),
                    if (a.closePrice != null)
                      _kv('Closed at', _fp(a.closePrice!)),
                    if (a.realizedR != null)
                      _kv('Result',
                          '${a.realizedR! >= 0 ? '+' : ''}${a.realizedR!.toStringAsFixed(2)}R'),
                  ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(k, style: TextStyle(color: Ak.textMid, fontSize: 13)),
          Text(v,
              style: const TextStyle(
                  color: Ak.textHi, fontSize: 13, fontWeight: FontWeight.w600)),
        ]),
      );
}
