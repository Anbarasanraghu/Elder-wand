import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../notification_service.dart';
import '../theme.dart';
import 'candle_chart.dart';
import 'economic_calendar.dart';
import 'liquidity.dart';
import 'market_data.dart';
import 'risk.dart';
import 'scalp_data.dart';
import 'scalp_report.dart';
import 'scalp_sentiment.dart';
import 'scalp_signal.dart';
import 'structure.dart';
import 'trade_history_screen.dart';
import 'trade_log.dart';
import 'widget_service.dart';

/// Live 1m/5m scalping terminal — chart + per-minute signal + News Radar + PDF.
/// Data: Twelve Data free API (~1-3s, polled to respect the free tier).
class ScalpTerminalScreen extends StatefulWidget {
  const ScalpTerminalScreen({super.key});

  @override
  State<ScalpTerminalScreen> createState() => _ScalpTerminalScreenState();
}

class _ScalpTerminalScreenState extends State<ScalpTerminalScreen> {
  String _symbol = 'XAU/USD';
  String _tf = '1min';
  List<Candle> _candles = [];
  Signal? _sig;
  Sentiment? _sent;
  Liquidity? _liq;
  MarketStructure? _ms;
  bool _loading = true;
  String? _error;
  Timer? _timer;
  DateTime? _sentAt;

  // signal alerts (local push)
  bool _alertsOn = true;
  String? _lastAlertKey;
  double? _prevPrice;

  // multi-timeframe confluence: '1m' | '5m' | '15m' -> bias
  Map<String, String> _bias = {};
  DateTime? _mtfAt;

  // economic-calendar guard
  List<EconEvent> _econ = const [];

  // risk / position sizing
  double _balance = 0;
  double _riskPct = 1.0;

  // trade result log + chart snapshotting
  final GlobalKey _chartKey = GlobalKey();
  List<TradeAlert> _alerts = [];

  // theme-aware colours (light/dark)
  AkColors get _c => context.ak;

  @override
  void initState() {
    super.initState();
    _boot();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _boot() async {
    // restore alert toggle + risk settings
    final p = await SharedPreferences.getInstance();
    _alertsOn = p.getBool('scalp_alerts_on') ?? true;
    _balance = await RiskCalc.balance();
    _riskPct = await RiskCalc.riskPct();
    _alerts = await TradeLog.all();
    await _poll();
    // Yahoo feed has no daily credit cap — poll fast for live scalping.
    _timer = Timer.periodic(const Duration(seconds: 7), (_) => _poll());
  }

  Future<void> _poll() async {
    try {
      final c = await MarketData.candles(_symbol, _tf);
      if (!mounted) return;
      final liq = c.length > 12 ? LiquidityFinder.analyze(c) : null;
      final sig = c.length > 30
          ? SignalEngine.compute(c, symbol: _symbol, liq: liq)
          : null;
      setState(() {
        _candles = c;
        _sig = sig;
        _liq = liq;
        _ms = c.length > 50 ? StructureFinder.analyze(c) : null;
        _error = null;
        _loading = false;
      });
      if (sig != null) _maybeSignalAlert(sig);
      if (c.isNotEmpty) _maybeLevelAlert(c.last.c, liq);
      _evaluatePending(c); // resolve open trades to win/loss
      if (c.isNotEmpty) _manageOpenTrade(c.last.c); // +1R break-even nudge
      _pushWidget(sig, c); // refresh the home-screen widget
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
    // sentiment on symbol change or every 60s (Google News — no TD quota)
    if (_sent == null ||
        _sentAt == null ||
        DateTime.now().difference(_sentAt!).inSeconds > 60) {
      final s = await NewsSentiment.forSymbol(_symbol);
      _sentAt = DateTime.now();
      if (mounted) setState(() => _sent = s);
    }
    // multi-timeframe bias + economic calendar refresh every ~60s
    if (_mtfAt == null || DateTime.now().difference(_mtfAt!).inSeconds > 60) {
      _mtfAt = DateTime.now();
      await _refreshMtf();
      final ev = await EconCalendar.upcoming(_symbol);
      if (mounted) setState(() => _econ = ev);
    }
  }

  /// Fetch 1m/5m/15m and read each frame's bias for confluence. Reuses the
  /// active-frame candles already on screen so only 2 extra requests hit TD.
  Future<void> _refreshMtf() async {
    const frames = {'1min': '1m', '5min': '5m', '15min': '15m'};
    final biases = <String, String>{};
    for (final entry in frames.entries) {
      try {
        final cc = (entry.key == _tf && _candles.length > 50)
            ? _candles
            : await MarketData.candles(_symbol, entry.key, size: 60);
        biases[entry.value] =
            cc.length > 50 ? StructureFinder.analyze(cc).bias : '—';
      } catch (_) {
        biases[entry.value] = _bias[entry.value] ?? '—';
      }
    }
    if (mounted) setState(() => _bias = biases);
  }

  Future<void> _maybeSignalAlert(Signal s) async {
    if (!_alertsOn) return;
    if (s.verdict != 'TAKE') {
      _lastAlertKey = null; // re-arm so the next fresh TAKE alerts again
      return;
    }
    // One trade at a time: don't surface a new setup while an earlier TAKE is
    // still open — the user manages the current trade until it hits TP or SL.
    if (_openTrade != null) return;
    final key = '$_symbol|$_tf|${s.side}';
    if (key == _lastAlertKey) return;
    _lastAlertKey = key;
    NotificationService.show(
      '$_symbol ${_tfLabel(_tf)} → TAKE (${s.side} ${s.confidence}%)',
      'Entry ${_fp(s.entry ?? s.price)} · SL ${_fpn(s.sl)} · TP ${_fpn(s.tp)}. '
          '${s.guidance}',
    );
    // log the alert as a reviewable result (with a chart snapshot)
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final img = await _captureChart(id);
    _addAlert(TradeAlert(
      id: id,
      symbol: _symbol,
      tf: _tf,
      side: s.side,
      kind: 'TAKE',
      confidence: s.confidence,
      entry: s.entry,
      sl: s.sl,
      tp: s.tp,
      time: DateTime.now(),
      barTime: _candles.isNotEmpty ? _candles.last.t : DateTime.now(),
      imagePath: img,
    ));
  }

  void _maybeLevelAlert(double price, Liquidity? liq) {
    if (_alertsOn && liq != null && _prevPrice != null) {
      final a = liq.nearestAbove, b = liq.nearestBelow;
      if (a != null && _prevPrice! < a && price >= a) {
        NotificationService.show('$_symbol swept buy-side liquidity',
            'Price tapped BSL ${_fp(a)} — watch for a reversal or continuation.');
        _logSweep('LONG', price);
      }
      if (b != null && _prevPrice! > b && price <= b) {
        NotificationService.show('$_symbol swept sell-side liquidity',
            'Price tapped SSL ${_fp(b)} — watch for a reversal or continuation.');
        _logSweep('SHORT', price);
      }
    }
    _prevPrice = price;
  }

  void _logSweep(String side, double price) {
    _addAlert(TradeAlert(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      symbol: _symbol,
      tf: _tf,
      side: side,
      kind: 'SWEEP',
      confidence: 0,
      entry: price,
      sl: null,
      tp: null,
      time: DateTime.now(),
      barTime: _candles.isNotEmpty ? _candles.last.t : DateTime.now(),
      status: 'info',
    ));
  }

  void _addAlert(TradeAlert a) {
    _alerts.insert(0, a);
    TradeLog.saveAll(_alerts);
    if (mounted) setState(() {});
  }

  /// The single open TAKE trade being managed (null if none) — while set, new
  /// setups are suppressed so the user handles one trade at a time.
  TradeAlert? get _openTrade {
    for (final a in _alerts) {
      if (a.kind == 'TAKE' && a.status == 'pending') return a;
    }
    return null;
  }

  /// Save a PNG snapshot of the live chart; returns its file path (or null).
  Future<String?> _captureChart(String id) async {
    try {
      final obj = _chartKey.currentContext?.findRenderObject();
      if (obj is! RenderRepaintBoundary) return null;
      final image = await obj.toImage(pixelRatio: 2.0);
      final bd = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bd == null) return null;
      final dir = await getApplicationDocumentsDirectory();
      final f = File('${dir.path}/alerts/$id.png');
      await f.parent.create(recursive: true);
      await f.writeAsBytes(bd.buffer.asUint8List());
      return f.path;
    } catch (_) {
      return null;
    }
  }

  /// Resolve open TAKE trades for the visible symbol to win/loss by scanning
  /// the candles that printed after the alert fired.
  void _evaluatePending(List<Candle> c) {
    var changed = false;
    for (final a in _alerts) {
      if (a.status != 'pending' || a.kind != 'TAKE') continue;
      if (a.symbol != _symbol) continue;
      if (a.entry == null || a.sl == null || a.tp == null) continue;
      final long = a.side == 'LONG';
      for (final k in c) {
        if (!k.t.isAfter(a.barTime)) continue;
        final hitSl = long ? k.l <= a.sl! : k.h >= a.sl!;
        final hitTp = long ? k.h >= a.tp! : k.l <= a.tp!;
        if (hitSl) {
          // if both tags happen in the same candle, treat as the loss (worst case)
          a.status = 'loss';
          a.closePrice = a.sl;
          a.closedAt = k.t;
          changed = true;
          break;
        } else if (hitTp) {
          a.status = 'win';
          a.closePrice = a.tp;
          a.closedAt = k.t;
          changed = true;
          break;
        }
      }
    }
    if (changed) {
      TradeLog.saveAll(_alerts);
      if (mounted) setState(() {});
    }
  }

  /// When the open trade reaches +1R, nudge the user once to lock in risk.
  void _manageOpenTrade(double price) {
    final t = _openTrade;
    if (t == null || t.beDone || t.entry == null || t.sl == null) return;
    final risk = (t.entry! - t.sl!).abs();
    if (risk <= 0) return;
    final favorable =
        t.side == 'LONG' ? price - t.entry! : t.entry! - price;
    if (favorable >= risk) {
      t.beDone = true;
      TradeLog.saveAll(_alerts);
      if (_alertsOn) {
        NotificationService.show(
          '${t.symbol} ${t.side} hit +1R 🎯',
          'Your open trade is +1R in profit. Move the stop to break-even '
              '(${_fpn(t.entry)}) and consider taking partial profit — let the '
              'rest run to TP ${_fpn(t.tp)}.',
        );
      }
      if (mounted) setState(() {});
    }
  }

  String _tfLabel(String tf) => tf == '1min' ? '1m' : tf == '5min' ? '5m' : tf;

  void _pushWidget(Signal? sig, List<Candle> c) {
    if (c.isEmpty) return;
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');

    final price = c.last.c;
    final prev = c.length > 1 ? c[c.length - 2].c : price;
    final chg = price - prev;
    final pct = prev != 0 ? chg / prev * 100 : 0;
    final up = chg >= 0;

    // timeframe confluence label
    String confluence = '—';
    if (_bias.isNotEmpty) {
      final vals = ['1m', '5m', '15m'].map((k) => _bias[k] ?? '—').toList();
      final allBull = vals.every((v) => v == 'Bullish');
      final allBear = vals.every((v) => v == 'Bearish');
      confluence = (allBull || allBear) ? 'Aligned' : 'Mixed';
    }

    final signalTxt = sig == null
        ? '—'
        : sig.side == 'WAIT'
            ? 'Wait'
            : '${sig.side} ${sig.confidence}%';

    // active trade
    final t = _openTrade;
    final data = <String, String>{
      'w_symbol': '$_symbol · ${_tfLabel(_tf)}',
      'w_price': _fp(price),
      'w_change':
          '${up ? '+' : ''}${_fp(chg)} (${up ? '+' : ''}${pct.toStringAsFixed(2)}%)',
      'w_changeup': up ? '1' : '0',
      'w_verdict': sig?.verdict ?? '—',
      'w_signal': signalTxt,
      'w_side': sig?.side ?? '—',
      'w_conf': sig != null ? '${sig.confidence}' : '',
      'w_bias': _ms?.bias ?? '—',
      'w_confluence': confluence,
      'w_updated': '${two(now.hour)}:${two(now.minute)}',
      'w_sub': t != null
          ? 'Managing one trade · tap to open'
          : 'Tap to open the terminal',
      'w_trade_on': t != null ? '1' : '0',
    };
    if (t != null) {
      double prog = 0;
      if (t.entry != null && t.tp != null && t.tp != t.entry) {
        prog = t.side == 'LONG'
            ? (price - t.entry!) / (t.tp! - t.entry!)
            : (t.entry! - price) / (t.entry! - t.tp!);
        prog = prog.clamp(0.0, 1.0);
      }
      data['w_trade_side'] = '${t.side} · ${(prog * 100).round()}% to TP';
      data['w_trade_levels'] =
          'E ${_fpn(t.entry)}  SL ${_fpn(t.sl)}  TP ${_fpn(t.tp)}';
      data['w_trade_prog'] = '${(prog * 100).round()}';
    }
    ElderWidget.push(data);
  }

  void _reload() {
    setState(() {
      _candles = [];
      _sig = null;
      _sent = null;
      _liq = null;
      _ms = null;
      _bias = {};
      _econ = const [];
      _lastAlertKey = null;
      _prevPrice = null;
      _mtfAt = null;
      _loading = true;
    });
    _poll();
  }

  Future<void> _toggleAlerts() async {
    setState(() => _alertsOn = !_alertsOn);
    final p = await SharedPreferences.getInstance();
    await p.setBool('scalp_alerts_on', _alertsOn);
    if (_alertsOn) await NotificationService.init(); // prompt permission if needed
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(_alertsOn
            ? 'Alerts ON — you\'ll get a push on a TAKE setup or liquidity sweep'
            : 'Alerts OFF'),
        duration: const Duration(seconds: 2),
      ));
    }
  }

  Future<void> _sharePdf() async {
    if (_sig == null) return;
    try {
      await ScalpReport.share(
        symbol: _symbol,
        interval: _tf,
        s: _sig!,
        sent: _sent ?? Sentiment(0, 'Neutral', const []),
        liq: _liq ?? Liquidity(const [], null, null, 'No data.'),
        ms: _ms,
        at: DateTime.now(),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('PDF failed: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _c.bg,
      appBar: AppBar(
        backgroundColor: _c.bg,
        elevation: 0,
        title: const Text('Scalp Terminal',
            style: TextStyle(fontFamily: Ak.dot, letterSpacing: 2)),
        actions: [
          IconButton(
            icon: Icon(Icons.history, color: _c.accent),
            tooltip: 'Trade results',
            onPressed: () async {
              await Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const TradeHistoryScreen()));
              _alerts = await TradeLog.all(); // refresh after any clear
              if (mounted) setState(() {});
            },
          ),
          IconButton(
            icon: Icon(
                _alertsOn ? Icons.notifications_active : Icons.notifications_off,
                color: _alertsOn ? _c.accent : _c.textMid),
            tooltip: _alertsOn ? 'Alerts on' : 'Alerts off',
            onPressed: _toggleAlerts,
          ),
          IconButton(
            icon: Icon(Icons.picture_as_pdf_outlined, color: _c.accent),
            tooltip: 'PDF report',
            onPressed: _sig == null ? null : _sharePdf,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 28),
              children: [
                _controls(),
                _econBanner(),
                const SizedBox(height: 10),
                SizedBox(
                  height: 250,
                  child: _candles.length < 2
                      ? Center(
                          child: Text(_error ?? 'No data',
                              style: TextStyle(color: _c.textLo)))
                      : RepaintBoundary(
                          key: _chartKey,
                          child: Container(
                            decoration: _c.card(radius: 14),
                            padding: const EdgeInsets.all(8),
                            child: CandleChart(
                                candles: _candles,
                                levels: _liq?.pools ?? const [],
                                support: _ms?.support ?? const [],
                                resistance: _ms?.resistance ?? const []),
                          ),
                        ),
                ),
                const SizedBox(height: 12),
                if (_openTrade != null) _activeTradeCard(_openTrade!),
                if (_openTrade != null) const SizedBox(height: 12),
                if (_sig != null) _verdictCard(_sig!),
                const SizedBox(height: 12),
                if (_bias.isNotEmpty) _confluenceCard(),
                if (_bias.isNotEmpty) const SizedBox(height: 12),
                if (_ms != null) _structureCard(_ms!),
                const SizedBox(height: 12),
                if (_sig != null) _signalCard(_sig!),
                const SizedBox(height: 12),
                if (_sig != null) _riskCard(_sig!),
                if (_sig != null) const SizedBox(height: 12),
                if (_sig != null) _indicators(_sig!),
                const SizedBox(height: 12),
                if (_ms != null) _levelsCard(_ms!),
                const SizedBox(height: 12),
                if (_liq != null) _liquidityCard(_liq!),
                const SizedBox(height: 12),
                _newsRadar(),
                const SizedBox(height: 10),
                Text(
                  'Not financial advice. Signals are algorithmic and sentiment is '
                  'a gauge — not a prediction. Gold = real spot via Binance PAXG; '
                  'FX via Yahoo Finance. Free, no key, no daily limit.',
                  style: TextStyle(color: _c.textLo, fontSize: 11, height: 1.4),
                ),
              ],
            ),
    );
  }

  Widget _controls() {
    final price = _candles.isNotEmpty ? _candles.last.c : 0.0;
    final prev = _candles.length > 1 ? _candles[_candles.length - 2].c : price;
    final chg = price - prev;
    final up = chg >= 0;
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: _c.card(radius: 12),
          child: DropdownButton<String>(
            value: _symbol,
            dropdownColor: _c.surface,
            underline: const SizedBox.shrink(),
            style: TextStyle(
                color: _c.textHi, fontWeight: FontWeight.w700, fontSize: 15),
            items: [
              for (final s in ScalpConfig.symbols)
                DropdownMenuItem(value: s, child: Text(s)),
            ],
            onChanged: (v) {
              if (v != null) {
                _symbol = v;
                _reload();
              }
            },
          ),
        ),
        const SizedBox(width: 8),
        _tfBtn('1min', '1m'),
        _tfBtn('5min', '5m'),
        const Spacer(),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(price.toStringAsFixed(price > 100 ? 2 : 4),
                style: TextStyle(
                    color: _c.textHi, fontSize: 18, fontWeight: FontWeight.w800)),
            Text('${up ? '+' : ''}${chg.toStringAsFixed(price > 100 ? 2 : 4)}',
                style: TextStyle(color: up ? _c.up : _c.down, fontSize: 12)),
          ],
        ),
      ],
    );
  }

  Widget _tfBtn(String tf, String label) {
    final on = _tf == tf;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: GestureDetector(
        onTap: () {
          if (!on) {
            _tf = tf;
            _reload();
          }
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: on ? _c.accent.withValues(alpha: 0.18) : _c.glassFill,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
                color: on ? _c.accent.withValues(alpha: 0.5) : _c.line),
          ),
          child: Text(label,
              style: TextStyle(
                  color: on ? _c.accent : _c.textMid,
                  fontWeight: FontWeight.w700,
                  fontSize: 13)),
        ),
      ),
    );
  }

  Widget _activeTradeCard(TradeAlert a) {
    final col = a.side == 'LONG' ? _c.up : _c.down;
    final price = _candles.isNotEmpty ? _candles.last.c : (a.entry ?? 0);
    double prog = 0;
    if (a.entry != null && a.tp != null && a.tp != a.entry) {
      prog = a.side == 'LONG'
          ? (price - a.entry!) / (a.tp! - a.entry!)
          : (a.entry! - price) / (a.entry! - a.tp!);
      prog = prog.clamp(0.0, 1.0);
    }
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: LinearGradient(colors: [
          col.withValues(alpha: 0.20),
          col.withValues(alpha: 0.05),
        ]),
        border: Border.all(color: col.withValues(alpha: 0.5)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.lock_clock, size: 16, color: col),
          const SizedBox(width: 8),
          Text('MANAGING TRADE',
              style: TextStyle(
                  color: col, fontWeight: FontWeight.w900, letterSpacing: 1)),
          const Spacer(),
          Text('${a.symbol} · ${a.side}',
              style: TextStyle(
                  color: _c.textHi, fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: 12),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          _lvl('Entry', a.entry),
          _lvl('Now', price, color: _c.textHi),
          _lvl('Stop', a.sl, color: _c.down),
          _lvl('Target', a.tp, color: _c.up),
        ]),
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: prog,
            minHeight: 7,
            backgroundColor: _c.glassFill,
            color: col,
          ),
        ),
        const SizedBox(height: 4),
        Text('${(prog * 100).toStringAsFixed(0)}% to target',
            style: TextStyle(color: _c.textLo, fontSize: 11)),
        if (a.beDone) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
                color: _c.up.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _c.up.withValues(alpha: 0.4))),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.verified_outlined, size: 14, color: _c.up),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                    '+1R reached — move stop to break-even (${_fpn(a.entry)}) '
                    'and/or take partial. Let the rest run.',
                    style: TextStyle(
                        color: _c.up, fontSize: 11.5, fontWeight: FontWeight.w600)),
              ),
            ]),
          ),
        ],
        const SizedBox(height: 8),
        Text(
            'New setups are paused until this trade closes (hits TP or SL). '
            'One trade at a time.',
            style: TextStyle(color: _c.textMid, fontSize: 12, height: 1.4)),
      ]),
    );
  }

  Widget _verdictCard(Signal s) {
    const amber = Color(0xFFE0A83B);
    final col = s.verdict == 'TAKE'
        ? _c.up
        : s.verdict == 'AVOID'
            ? _c.down
            : amber;
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: LinearGradient(colors: [
          col.withValues(alpha: 0.22),
          col.withValues(alpha: 0.06),
        ]),
        border: Border.all(color: col.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(s.verdict,
                  style: TextStyle(
                      color: col, fontSize: 22, fontWeight: FontWeight.w900)),
              const SizedBox(width: 10),
              Text('the trade',
                  style: TextStyle(color: _c.textMid, fontSize: 13)),
              const Spacer(),
              Text('${s.side} · ${s.confidence}%',
                  style: TextStyle(
                      color: _c.textHi, fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 8),
          Text(s.guidance,
              style: TextStyle(color: _c.textHi, fontSize: 13, height: 1.45)),
        ],
      ),
    );
  }

  String _fp(double v) => v.toStringAsFixed(v > 100 ? 2 : 4);
  String _fpn(double? v) => v == null ? '—' : _fp(v);

  Widget _structureCard(MarketStructure m) {
    final biasCol = m.bias == 'Bullish'
        ? _c.up
        : m.bias == 'Bearish'
            ? _c.down
            : _c.textMid;
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: _c.card(radius: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(Icons.architecture, size: 16, color: _c.accent),
            const SizedBox(width: 8),
            Text('Market Structure',
                style: TextStyle(color: _c.textHi, fontWeight: FontWeight.w700)),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                  color: biasCol.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8)),
              child: Text(m.bias,
                  style: TextStyle(color: biasCol, fontWeight: FontWeight.w800, fontSize: 12)),
            ),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Trend strength',
                    style: TextStyle(color: _c.textLo, fontSize: 11)),
                const SizedBox(height: 4),
                LinearProgressIndicator(
                  value: m.trendStrength / 100,
                  minHeight: 6,
                  backgroundColor: _c.glassFill,
                  color: biasCol,
                ),
                const SizedBox(height: 3),
                Text('${m.trendStrength}%',
                    style: TextStyle(color: _c.textHi, fontWeight: FontWeight.w700, fontSize: 12)),
              ]),
            ),
            const SizedBox(width: 16),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Row(children: [
                Icon(Icons.circle,
                    size: 8, color: m.sessionHot ? _c.up : _c.textLo),
                const SizedBox(width: 6),
                Text(m.session,
                    style: TextStyle(color: _c.textHi, fontWeight: FontWeight.w600, fontSize: 12)),
              ]),
              const SizedBox(height: 4),
              if (m.bos != null)
                Text(m.bos!,
                    style: TextStyle(
                        color: m.bos!.startsWith('Bull') ? _c.up : _c.down,
                        fontWeight: FontWeight.w700,
                        fontSize: 12)),
            ]),
          ]),
        ],
      ),
    );
  }

  Widget _levelsCard(MarketStructure m) {
    Widget lvlList(String title, List<double> arr, Color color) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: TextStyle(color: _c.textLo, fontSize: 11)),
            const SizedBox(height: 4),
            if (arr.isEmpty)
              Text('—', style: TextStyle(color: _c.textLo))
            else
              for (final v in arr)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 1),
                  child: Text(_fp(v),
                      style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 13)),
                ),
          ]),
        );
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: _c.card(radius: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Key Levels & Zones',
              style: TextStyle(color: _c.textHi, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            lvlList('Resistance', m.resistance, _c.down),
            lvlList('Support', m.support, _c.up),
          ]),
          if (m.orderBlock != null || m.fvg != null) ...[
            Divider(color: _c.line, height: 22),
            if (m.orderBlock != null)
              _zoneRow('Order block',
                  '${_fp(m.orderBlock!.low)} – ${_fp(m.orderBlock!.high)}',
                  m.orderBlock!.bull),
            if (m.fvg != null)
              _zoneRow('Fair value gap',
                  '${_fp(m.fvg!.low)} – ${_fp(m.fvg!.high)}', m.fvg!.bull),
          ],
        ],
      ),
    );
  }

  Widget _zoneRow(String label, String range, bool bull) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Icon(bull ? Icons.arrow_upward : Icons.arrow_downward,
              size: 14, color: bull ? _c.up : _c.down),
          const SizedBox(width: 8),
          Text('$label  ',
              style: TextStyle(color: _c.textMid, fontSize: 12.5)),
          const Spacer(),
          Text(range,
              style: TextStyle(
                  color: bull ? _c.up : _c.down,
                  fontWeight: FontWeight.w700,
                  fontSize: 12.5)),
        ]),
      );

  Widget _liquidityCard(Liquidity q) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: _c.card(radius: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(Icons.water_drop_outlined, size: 16, color: _c.accent),
            const SizedBox(width: 8),
            Text('Liquidity — likely hunt',
                style: TextStyle(color: _c.textHi, fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _liqPill('Buy-side above (BSL)', q.nearestAbove, _c.down),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _liqPill('Sell-side below (SSL)', q.nearestBelow, _c.up),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(q.hunt,
              style: TextStyle(color: _c.textMid, fontSize: 12.5, height: 1.4)),
        ],
      ),
    );
  }

  Widget _liqPill(String label, double? v, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(color: _c.textLo, fontSize: 10)),
            const SizedBox(height: 2),
            Text(v == null ? '—' : v.toStringAsFixed(v > 100 ? 2 : 4),
                style: TextStyle(
                    color: color, fontSize: 15, fontWeight: FontWeight.w800)),
          ],
        ),
      );

  Widget _signalCard(Signal s) {
    final col = s.side == 'LONG'
        ? _c.up
        : s.side == 'SHORT'
            ? _c.down
            : _c.textMid;
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: _c.card(radius: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                    color: col, borderRadius: BorderRadius.circular(10)),
                child: Column(
                  children: [
                    Text(s.side,
                        style: const TextStyle(
                            color: Colors.black,
                            fontSize: 18,
                            fontWeight: FontWeight.w900)),
                    Text('${s.confidence}%',
                        style: const TextStyle(color: Colors.black87, fontSize: 10)),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _lvl('Entry', s.entry),
                    _lvl('Stop', s.sl, color: _c.down),
                    _lvl('Target', s.tp, color: _c.up),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (final r in s.reasons.take(4))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('• ', style: TextStyle(color: col)),
                  Expanded(
                      child: Text(r,
                          style: TextStyle(color: _c.textMid, fontSize: 12.5))),
                ],
              ),
            ),
          if (s.side != 'WAIT' && s.tpReason.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _c.up.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _c.up.withValues(alpha: 0.25)),
              ),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Icon(Icons.my_location, size: 14, color: _c.up),
                      const SizedBox(width: 6),
                      Text('Why this target · ${s.tpPips.round()} pips',
                          style: TextStyle(
                              color: _c.textHi,
                              fontWeight: FontWeight.w700,
                              fontSize: 12.5)),
                    ]),
                    const SizedBox(height: 6),
                    Text(s.tpReason,
                        style: TextStyle(
                            color: _c.textMid, fontSize: 12.5, height: 1.45)),
                  ]),
            ),
          ],
        ],
      ),
    );
  }

  Widget _lvl(String label, double? v, {Color? color}) => Column(
        children: [
          Text(v == null ? '—' : v.toStringAsFixed(v > 100 ? 2 : 4),
              style: TextStyle(
                  color: color ?? _c.textHi,
                  fontSize: 13,
                  fontWeight: FontWeight.w700)),
          Text(label, style: TextStyle(color: _c.textLo, fontSize: 10)),
        ],
      );

  Widget _indicators(Signal s) {
    Widget chip(String l, String v) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: _c.card(radius: 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l, style: TextStyle(color: _c.textLo, fontSize: 10)),
            Text(v,
                style: TextStyle(
                    color: _c.textHi, fontWeight: FontWeight.w700, fontSize: 14)),
          ]),
        );
    return Wrap(spacing: 8, runSpacing: 8, children: [
      chip('RSI', s.rsi.toStringAsFixed(0)),
      chip('MACD h', s.macdHist.toStringAsFixed(3)),
      chip('EMA9', s.ema9.toStringAsFixed(s.ema9 > 100 ? 2 : 4)),
      chip('EMA21', s.ema21.toStringAsFixed(s.ema21 > 100 ? 2 : 4)),
      chip('ATR', s.atr.toStringAsFixed(s.atr > 100 ? 2 : 4)),
    ]);
  }

  Widget _newsRadar() {
    final s = _sent;
    final col = s == null
        ? _c.textMid
        : s.label == 'Bullish'
            ? _c.up
            : s.label == 'Bearish'
                ? _c.down
                : _c.textMid;
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: _c.card(radius: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(Icons.newspaper, size: 16, color: col),
            const SizedBox(width: 8),
            Text('News Radar',
                style: TextStyle(
                    color: _c.textHi, fontWeight: FontWeight.w700)),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                  color: col.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8)),
              child: Text(s?.label ?? '…',
                  style: TextStyle(color: col, fontWeight: FontWeight.w700, fontSize: 12)),
            ),
          ]),
          const SizedBox(height: 8),
          if (s == null)
            Text('Loading headlines…', style: TextStyle(color: _c.textLo, fontSize: 12))
          else
            for (final h in s.headlines.take(5))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text('· $h',
                    style: TextStyle(color: _c.textMid, fontSize: 12, height: 1.3)),
              ),
        ],
      ),
    );
  }

  // ---- economic-calendar guard banner ----
  Widget _econBanner() {
    if (_econ.isEmpty) return const SizedBox.shrink();
    final e = _econ.first;
    final m = e.minutesAway;
    if (m > 180) return const SizedBox.shrink(); // only surface within 3h
    final imminent = m <= 30;
    const amber = Color(0xFFE0A83B);
    final col = imminent ? _c.down : amber;
    final when = m < 1
        ? 'now'
        : m < 60
            ? 'in ${m}m'
            : 'in ${m ~/ 60}h ${m % 60}m';
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: col.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: col.withValues(alpha: 0.5)),
        ),
        child: Row(children: [
          Icon(imminent ? Icons.warning_amber_rounded : Icons.event,
              size: 18, color: col),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${e.country} · ${e.title}',
                  style: TextStyle(
                      color: _c.textHi, fontWeight: FontWeight.w700, fontSize: 12.5)),
              Text(
                  imminent
                      ? 'High-impact news $when — avoid new trades / widen stops'
                      : 'High-impact news $when',
                  style: TextStyle(color: col, fontSize: 11.5)),
            ]),
          ),
        ]),
      ),
    );
  }

  // ---- multi-timeframe confluence ----
  Widget _confluenceCard() {
    const order = ['1m', '5m', '15m'];
    final vals = [for (final k in order) _bias[k] ?? '—'];
    final allBull = vals.every((v) => v == 'Bullish');
    final allBear = vals.every((v) => v == 'Bearish');
    final aligned = allBull || allBear;
    const amber = Color(0xFFE0A83B);
    final col = allBull ? _c.up : allBear ? _c.down : amber;
    Color bc(String v) =>
        v == 'Bullish' ? _c.up : v == 'Bearish' ? _c.down : _c.textMid;
    final side = _sig?.side;
    String note;
    if (aligned) {
      note = 'All three timeframes agree — strongest confluence for '
          '${allBull ? 'longs' : 'shorts'}.';
    } else if (side == 'LONG' && (vals[1] == 'Bearish' || vals[2] == 'Bearish')) {
      note = 'Higher timeframe leans against this long — lower size or wait for '
          '5m/15m to turn up.';
    } else if (side == 'SHORT' &&
        (vals[1] == 'Bullish' || vals[2] == 'Bullish')) {
      note = 'Higher timeframe leans against this short — lower size or wait for '
          '5m/15m to turn down.';
    } else {
      note = 'Timeframes are mixed — trade the active frame with tighter risk.';
    }
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: _c.card(radius: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.layers_outlined, size: 16, color: _c.accent),
          const SizedBox(width: 8),
          Text('Timeframe Confluence',
              style: TextStyle(color: _c.textHi, fontWeight: FontWeight.w700)),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
                color: col.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(8)),
            child: Text(aligned ? 'Aligned' : 'Mixed',
                style: TextStyle(
                    color: col, fontWeight: FontWeight.w800, fontSize: 12)),
          ),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          for (var i = 0; i < order.length; i++) ...[
            Expanded(child: _tfBias(order[i], vals[i], bc(vals[i]))),
            if (i < order.length - 1) const SizedBox(width: 8),
          ],
        ]),
        const SizedBox(height: 10),
        Text(note,
            style: TextStyle(color: _c.textMid, fontSize: 12.5, height: 1.4)),
      ]),
    );
  }

  Widget _tfBias(String tf, String bias, Color col) => Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: col.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: col.withValues(alpha: 0.3)),
        ),
        child: Column(children: [
          Text(tf, style: TextStyle(color: _c.textLo, fontSize: 11)),
          const SizedBox(height: 3),
          Text(bias,
              style: TextStyle(
                  color: col, fontWeight: FontWeight.w800, fontSize: 12.5)),
        ]),
      );

  // ---- risk & position sizing ----
  Widget _riskCard(Signal s) {
    final r = RiskCalc.compute(
        symbol: _symbol,
        balance: _balance,
        riskPct: _riskPct,
        entry: s.entry,
        sl: s.sl,
        tp: s.tp);
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: _c.card(radius: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.calculate_outlined, size: 16, color: _c.accent),
          const SizedBox(width: 8),
          Text('Risk & Position Size',
              style: TextStyle(color: _c.textHi, fontWeight: FontWeight.w700)),
          const Spacer(),
          GestureDetector(
            onTap: _editRisk,
            child: Row(children: [
              Icon(Icons.edit, size: 13, color: _c.textMid),
              SizedBox(width: 4),
              Text('Edit', style: TextStyle(color: _c.textMid, fontSize: 12)),
            ]),
          ),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
              child: _riskStat('Balance',
                  _balance <= 0 ? '— set it' : '\$${_fmtMoney(_balance)}')),
          Expanded(
              child: _riskStat('Risk',
                  '${_riskPct.toStringAsFixed(_riskPct == _riskPct.roundToDouble() ? 0 : 1)}%')),
          Expanded(
              child: _riskStat(
                  'At risk', r == null ? '—' : '\$${_fmtMoney(r.riskAmount)}')),
        ]),
        const SizedBox(height: 12),
        if (r == null)
          Text(
              _balance <= 0
                  ? 'Tap Edit to set your account balance and risk % — I\'ll size the '
                      'trade for you off the signal\'s stop.'
                  : (s.side == 'WAIT'
                      ? 'No active entry to size — waiting for a setup.'
                      : 'Waiting for a valid stop.'),
              style: TextStyle(color: _c.textLo, fontSize: 12.5, height: 1.4))
        else
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
                color: _c.accent.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _c.accent.withValues(alpha: 0.3))),
            child: Row(children: [
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Position size',
                          style: TextStyle(color: _c.textLo, fontSize: 11)),
                      const SizedBox(height: 2),
                      Text('${r.lots.toStringAsFixed(2)} lots',
                          style: TextStyle(
                              color: _c.textHi,
                              fontSize: 18,
                              fontWeight: FontWeight.w900)),
                      Text(
                          '${_fmtUnits(r.units)} units · stop ${_fp(r.stopDistance)}',
                          style: TextStyle(color: _c.textMid, fontSize: 11)),
                    ]),
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text('Reward ≈ \$${_fmtMoney(r.rewardAmount)}',
                    style: TextStyle(
                        color: _c.up, fontSize: 12, fontWeight: FontWeight.w700)),
                Text('${r.rMultiple.toStringAsFixed(1)}R',
                    style: TextStyle(color: _c.textMid, fontSize: 11)),
              ]),
            ]),
          ),
      ]),
    );
  }

  Widget _riskStat(String l, String v) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(l, style: TextStyle(color: _c.textLo, fontSize: 11)),
        const SizedBox(height: 2),
        Text(v,
            style: TextStyle(
                color: _c.textHi, fontWeight: FontWeight.w700, fontSize: 13)),
      ]);

  String _fmtMoney(double v) {
    final neg = v < 0;
    final s = v.abs().toStringAsFixed(2);
    final parts = s.split('.');
    final digits = parts[0];
    final b = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) b.write(',');
      b.write(digits[i]);
    }
    return '${neg ? '-' : ''}$b.${parts[1]}';
  }

  String _fmtUnits(double v) => v >= 1000
      ? '${(v / 1000).toStringAsFixed(v >= 100000 ? 0 : 1)}k'
      : v.toStringAsFixed(0);

  Future<void> _editRisk() async {
    final balCtrl = TextEditingController(
        text: _balance > 0 ? _balance.toStringAsFixed(0) : '');
    final riskCtrl = TextEditingController(text: _riskPct.toString());
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _c.surface,
        title: Text('Risk settings', style: TextStyle(color: _c.textHi)),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: balCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: TextStyle(color: _c.textHi),
            decoration: InputDecoration(
                labelText: 'Account balance (\$)',
                labelStyle: TextStyle(color: _c.textMid)),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: riskCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: TextStyle(color: _c.textHi),
            decoration: InputDecoration(
                labelText: 'Risk per trade (%)',
                labelStyle: TextStyle(color: _c.textMid)),
          ),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _c.accent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok == true) {
      final b = double.tryParse(balCtrl.text.trim()) ?? _balance;
      final rp = double.tryParse(riskCtrl.text.trim()) ?? _riskPct;
      setState(() {
        _balance = b < 0 ? 0 : b;
        _riskPct = rp.clamp(0.1, 100).toDouble();
      });
      await RiskCalc.save(_balance, _riskPct);
    }
  }

}
