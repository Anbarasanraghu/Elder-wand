import 'package:flutter/material.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'assistant_screen.dart';
import 'foreground_service.dart';
import 'history_store.dart';
import 'package:android_alarm_manager_plus/android_alarm_manager_plus.dart';
import 'api_registry.dart';
import 'memory_store.dart';
import 'message_agent.dart';
import 'crm/crm_config.dart';
import 'overlay_app.dart';
import 'splash_screen.dart';
import 'theme.dart';
import 'widgets/assistant_orb.dart';
import 'widgets/gradient_border.dart';
import 'gemma_service.dart';

/// Entry point for the floating overlay's own isolate (found by
/// flutter_overlay_window). Renders the compact "assistant over other apps"
/// panel; the main app pushes state into it via shareData.
@pragma('vm:entry-point')
void overlayMain() {
  runApp(const OverlayApp());
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AkeriyanForegroundService.init();
  await HistoryStore.init(); // load saved transcript (offline + survives restart)
  await ApiUsage.init(); // load persisted API-usage counts for the APIs page
  await MemoryStore.init(); // load permanent facts the assistant knows about you
  await MessageStore.init(); // load scheduled message-agent reminders
  try {
    await AndroidAlarmManager.initialize(); // exact background alarms for the agent
  } catch (_) {}
  await CrmConfig.init(); // connect the cloud CRM if it's been set up
  await AkTheme.load(); // restore the user's light/dark/system choice
  // Register the on-device LLM engine (LiteRT-LM) for the Gemma brain.
  try {
    await GemmaService.initEngine();
  } catch (_) {}
  runApp(const AkeriyanApp());
}

class AkeriyanApp extends StatelessWidget {
  const AkeriyanApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: AkTheme.mode,
      builder: (_, mode, __) => MaterialApp(
        title: 'Elder Wand',
        debugShowCheckedModeBanner: false,
        theme: Ak.light(),
        darkTheme: Ak.dark(),
        themeMode: mode,
        home: const SplashScreen(next: HomeGate()),
      ),
    );
  }
}

/// Opens the assistant straight away using saved backend settings — no connect
/// form up front. The backend screen is still reachable from the home menu.
class HomeGate extends StatefulWidget {
  const HomeGate({super.key});
  @override
  State<HomeGate> createState() => _HomeGateState();
}

class _HomeGateState extends State<HomeGate> {
  String? _url;
  String _token = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    setState(() {
      _url = p.getString('backend_url') ?? '';
      _token = p.getString('device_token') ?? '';
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_url == null) {
      return Scaffold(backgroundColor: context.ak.bg, body: const SizedBox());
    }
    return AssistantScreen(backendUrl: _url!, token: _token);
  }
}

class ConnectionScreen extends StatefulWidget {
  const ConnectionScreen({super.key});

  @override
  State<ConnectionScreen> createState() => _ConnectionScreenState();
}

class _ConnectionScreenState extends State<ConnectionScreen> {
  final _urlController = TextEditingController();
  final _tokenController = TextEditingController();
  final _dio = Dio();

  String _status = 'Not connected yet';
  Color _statusColor = Ak.textLo;
  IconData _statusIcon = Icons.circle_outlined;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadSaved();
  }

  Future<void> _loadSaved() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _urlController.text =
          prefs.getString('backend_url') ?? 'http://192.168.1.35:8000';
      _tokenController.text = prefs.getString('device_token') ?? '';
    });
  }

  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _status = 'Connecting…';
      _statusColor = Ak.gold;
      _statusIcon = Icons.sync;
    });

    final url = _urlController.text.trim();
    final token = _tokenController.text.trim();

    try {
      final health = await _dio.get('$url/v1/health',
          options: Options(receiveTimeout: const Duration(seconds: 5)));
      if (health.data['status'] != 'ok') {
        throw Exception('Backend unhealthy');
      }
      final hello = await _dio.get('$url/v1/hello',
          options: Options(headers: {'Authorization': 'Bearer $token'}));

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('backend_url', url);
      await prefs.setString('device_token', token);

      setState(() {
        _status = hello.data['message'];
        _statusColor = Ak.green;
        _statusIcon = Icons.check_circle;
      });
    } on DioException catch (e) {
      setState(() {
        if (e.response?.statusCode == 401) {
          _status = 'Wrong token. Check it matches config.py exactly.';
        } else {
          _status =
              'Cannot reach backend. Check: same Wi-Fi, IP address, firewall, backend running.';
        }
        _statusColor = Ak.pink;
        _statusIcon = Icons.error;
      });
    } catch (e) {
      setState(() {
        _status = 'Error: $e';
        _statusColor = Ak.pink;
        _statusIcon = Icons.error;
      });
    } finally {
      setState(() => _busy = false);
    }
  }

  void _openAssistant() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AssistantScreen(
          backendUrl: _urlController.text.trim(),
          token: _tokenController.text.trim(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.ak;
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(child: ColoredBox(color: c.bg)),
          Positioned.fill(child: Ak.ambientGlow()),
          SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: IconButton(
                    onPressed: AkTheme.cycle,
                    tooltip: 'Theme: ${AkTheme.label()}',
                    icon: Icon(AkTheme.icon(), color: c.textMid),
                  ),
                ),
                const Center(
                    child: AssistantOrb(state: OrbState.idle, size: 150)),
                const SizedBox(height: 20),
                Center(
                  child: Text(
                    'ELDER WAND',
                    style: Ak.display(size: 34, spacing: 4, color: c.textHi),
                  ),
                ),
                const SizedBox(height: 8),
                Center(
                  child: Text('YOUR PERSONAL AI',
                      style: Ak.display(size: 12, spacing: 4, color: c.textMid)),
                ),
                const SizedBox(height: 40),
                _field(_urlController, 'Backend URL', Icons.dns,
                    hint: 'http://192.168.1.35:8000', ak: c),
                const SizedBox(height: 16),
                _field(_tokenController, 'Device Token', Icons.key,
                    obscure: true, ak: c),
                const SizedBox(height: 28),
                _primaryButton(),
                const SizedBox(height: 14),
                TextButton.icon(
                  onPressed: _openAssistant,
                  icon: Icon(Icons.mic_none, color: c.accent),
                  label: Text('Skip & open assistant',
                      style: TextStyle(color: c.accent)),
                ),
                const SizedBox(height: 20),
                _statusCard(c),
              ],
            ),
          ),
          ),
        ],
      ),
    );
  }

  Widget _field(TextEditingController c, String label, IconData icon,
      {String? hint, bool obscure = false, required AkColors ak}) {
    return GradientBorder(
      radius: 16,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: TextField(
        controller: c,
        obscureText: obscure,
        style: TextStyle(color: ak.textHi),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          labelStyle: TextStyle(color: ak.textLo),
          hintStyle: TextStyle(color: ak.textLo),
          prefixIcon: Icon(icon, color: ak.accent, size: 20),
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
        ),
      ),
    );
  }

  Widget _primaryButton() {
    return GestureDetector(
      onTap: _busy ? null : _connect,
      child: Container(
        height: 56,
        decoration: BoxDecoration(
          gradient: Ak.goldGradient,
          borderRadius: BorderRadius.circular(16),
          boxShadow: Ak.glow(Ak.orange.withAlpha(90), blur: 24),
        ),
        child: Center(
          child: _busy
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                      strokeWidth: 2.5, color: Ak.bg0),
                )
              : const Text('CONNECT',
                  style: TextStyle(
                      color: Ak.bg0,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 2)),
        ),
      ),
    );
  }

  Widget _statusCard(AkColors ak) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: ak.card(),
      child: Row(
        children: [
          Icon(_statusIcon, color: _statusColor, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Text(_status,
                style: TextStyle(color: _statusColor, fontSize: 14)),
          ),
        ],
      ),
    );
  }
}
