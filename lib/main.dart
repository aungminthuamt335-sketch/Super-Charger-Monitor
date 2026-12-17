import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SuperChargerMonitorApp());
}

class SuperChargerMonitorApp extends StatefulWidget {
  const SuperChargerMonitorApp({super.key});

  @override
  State<SuperChargerMonitorApp> createState() => _SuperChargerMonitorAppState();
}

class _SuperChargerMonitorAppState extends State<SuperChargerMonitorApp> {
  bool _isMyanmar = true;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: _isMyanmar
          ? 'စူပါ ချာဂျာ မော်နီတာ OMEGA-MAX'
          : 'Super Charger Monitor OMEGA-MAX',
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF040907),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF34D399),
          secondary: Color(0xFF38BDF8),
          tertiary: Color(0xFFFBBF24),
          surface: Color(0xFF0D1813),
        ),
      ),
      home: MonitorHomePage(
        isMyanmar: _isMyanmar,
        onToggleLang: () => setState(() => _isMyanmar = !_isMyanmar),
      ),
    );
  }
}

class TelemetrySample {
  final int timestampMs;
  final double powerW;
  final double voltageV;
  final double currentMa;
  final double tempC;
  final int percentage;

  const TelemetrySample({
    required this.timestampMs,
    required this.powerW,
    required this.voltageV,
    required this.currentMa,
    required this.tempC,
    required this.percentage,
  });

  Map<String, dynamic> toJson() => {
        'timestampMs': timestampMs,
        'powerW': double.parse(powerW.toStringAsFixed(2)),
        'voltageV': double.parse(voltageV.toStringAsFixed(3)),
        'currentMa': double.parse(currentMa.toStringAsFixed(1)),
        'tempC': double.parse(tempC.toStringAsFixed(1)),
        'percentage': percentage,
      };
}

class ChargingSession {
  final String id;
  final int startMs;
  final int endMs;
  final double peakPowerW;
  final double avgPowerW;
  final double minPowerW;
  final double energyWh;
  final double maxTempC;
  final int startPct;
  final int endPct;
  final String source;

  const ChargingSession({
    required this.id,
    required this.startMs,
    required this.endMs,
    required this.peakPowerW,
    required this.avgPowerW,
    required this.minPowerW,
    required this.energyWh,
    required this.maxTempC,
    required this.startPct,
    required this.endPct,
    required this.source,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'startMs': startMs,
        'endMs': endMs,
        'peakPowerW': double.parse(peakPowerW.toStringAsFixed(2)),
        'avgPowerW': double.parse(avgPowerW.toStringAsFixed(2)),
        'minPowerW': double.parse(minPowerW.toStringAsFixed(2)),
        'energyWh': double.parse(energyWh.toStringAsFixed(3)),
        'maxTempC': double.parse(maxTempC.toStringAsFixed(1)),
        'startPct': startPct,
        'endPct': endPct,
        'source': source,
      };

  factory ChargingSession.fromJson(Map<String, dynamic> json) =>
      ChargingSession(
        id: json['id']?.toString() ?? '',
        startMs: (json['startMs'] as num?)?.toInt() ?? 0,
        endMs: (json['endMs'] as num?)?.toInt() ?? 0,
        peakPowerW: (json['peakPowerW'] as num?)?.toDouble() ?? 0,
        avgPowerW: (json['avgPowerW'] as num?)?.toDouble() ?? 0,
        minPowerW: (json['minPowerW'] as num?)?.toDouble() ?? 0,
        energyWh: (json['energyWh'] as num?)?.toDouble() ?? 0,
        maxTempC: (json['maxTempC'] as num?)?.toDouble() ?? 0,
        startPct: (json['startPct'] as num?)?.toInt() ?? 0,
        endPct: (json['endPct'] as num?)?.toInt() ?? 0,
        source: json['source']?.toString() ?? 'Unknown',
      );
}

class MonitorHomePage extends StatefulWidget {
  final bool isMyanmar;
  final VoidCallback onToggleLang;

  const MonitorHomePage({
    super.key,
    required this.isMyanmar,
    required this.onToggleLang,
  });

  @override
  State<MonitorHomePage> createState() => _MonitorHomePageState();
}

class _MonitorHomePageState extends State<MonitorHomePage> {
  static const MethodChannel _channel =
      MethodChannel('com.example.super_monitor/battery');
  final Battery _battery = Battery();
  final TextEditingController _searchController = TextEditingController();

  Timer? _timer;
  int _selectedTab = 0;

  int _percentage = 0;
  int _voltageMv = 0;
  double _currentMa = 0;
  double _tempC = 0;
  double _chargeCounterMah = -1;
  String _status = 'Unknown';
  String _source = 'Unplugged';
  bool _isCharging = false;

  double _tempAlertC = 42.0;
  double _powerAlertW = 65.0;
  double _batteryCapacityMah = 5000.0;
  String _activePreset = 'Custom';
  String _sessionFilter = 'ALL';
  String _sessionSort = 'NEWEST';
  String _searchQuery = '';
  bool _showDualOverlay = true;

  int? _scrubIndex;

  final List<TelemetrySample> _samples = [];
  final List<ChargingSession> _sessions = [];

  bool _activeSession = false;
  int _sessionStartMs = 0;
  int _sessionLastMs = 0;
  int _sessionStartPct = 0;
  double _sessionPeakW = 0;
  double _sessionMinW = 0;
  double _sessionSumW = 0;
  double _sessionEnergyWh = 0;
  int _sessionCount = 0;
  double _sessionMaxTemp = 0;

  String t(String mm, String en) => widget.isMyanmar ? mm : en;

  @override
  void initState() {
    super.initState();
    _loadSavedData();
    _pollTelemetry();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _pollTelemetry());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedData() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _tempAlertC = prefs.getDouble('temp_alert_c') ?? 42.0;
      _powerAlertW = prefs.getDouble('power_alert_w') ?? 65.0;
      _batteryCapacityMah = prefs.getDouble('battery_cap_mah') ?? 5000.0;
      _activePreset = prefs.getString('active_preset') ?? 'Custom';
      _showDualOverlay = prefs.getBool('show_dual_overlay') ?? true;
      final rawSessions = prefs.getStringList('charging_sessions') ?? [];
      _sessions
        ..clear()
        ..addAll(rawSessions.map((item) {
          final map = jsonDecode(item) as Map<String, dynamic>;
          return ChargingSession.fromJson(map);
        }));
    });
  }

  Future<void> _saveSessions() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      'charging_sessions',
      _sessions.map((s) => jsonEncode(s.toJson())).toList(),
    );
  }

  Future<void> _saveSettings({String? presetName}) async {
    final prefs = await SharedPreferences.getInstance();
    if (presetName != null) {
      _activePreset = presetName;
    }
    await prefs.setDouble('temp_alert_c', _tempAlertC);
    await prefs.setDouble('power_alert_w', _powerAlertW);
    await prefs.setDouble('battery_cap_mah', _batteryCapacityMah);
    await prefs.setString('active_preset', _activePreset);
    await prefs.setBool('show_dual_overlay', _showDualOverlay);
  }

  Future<void> _applyPreset(String name, double tempC, double powerW) async {
    setState(() {
      _activePreset = name;
      _tempAlertC = tempC;
      _powerAlertW = powerW;
    });
    await _saveSettings(presetName: name);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          t(
            '$name preset ကို သတ်မှတ်ပြီးပါပြီ (${tempC.toStringAsFixed(0)}°C / ${powerW.toStringAsFixed(0)}W)',
            'Applied $name preset (${tempC.toStringAsFixed(0)}°C / ${powerW.toStringAsFixed(0)}W)',
          ),
        ),
      ),
    );
  }

  Future<void> _pollTelemetry() async {
    int pct = _percentage;
    int mv = _voltageMv;
    double ma = _currentMa;
    double temp = _tempC;
    double mah = _chargeCounterMah;
    String status = _status;
    String source = _source;
    bool charging = _isCharging;

    try {
      final res =
          await _channel.invokeMapMethod<String, dynamic>('getBatteryTelemetry');
      if (res != null) {
        pct = (res['percentage'] as num?)?.toInt() ?? pct;
        mv = (res['voltageMv'] as num?)?.toInt() ?? mv;
        ma = (res['currentMa'] as num?)?.toDouble() ?? ma;
        temp = (res['temperatureC'] as num?)?.toDouble() ?? temp;
        mah = (res['chargeCounterMah'] as num?)?.toDouble() ?? mah;
        status = res['status']?.toString() ?? status;
        source = res['source']?.toString() ?? source;
        charging = res['isCharging'] == true;
      }
    } catch (_) {
      try {
        pct = await _battery.batteryLevel;
        final state = await _battery.batteryState;
        charging = state == BatteryState.charging || state == BatteryState.full;
        status = charging ? 'Charging' : 'Discharging';
      } catch (_) {}
    }

    final double voltageV = mv / 1000.0;
    final double powerW = voltageV * (ma / 1000.0);
    final int nowMs = DateTime.now().millisecondsSinceEpoch;

    final sample = TelemetrySample(
      timestampMs: nowMs,
      powerW: powerW,
      voltageV: voltageV,
      currentMa: ma,
      tempC: temp,
      percentage: pct,
    );

    if (charging && !_activeSession) {
      _activeSession = true;
      _sessionStartMs = nowMs;
      _sessionLastMs = nowMs;
      _sessionStartPct = pct;
      _sessionPeakW = powerW;
      _sessionMinW = powerW;
      _sessionSumW = powerW;
      _sessionEnergyWh = 0;
      _sessionCount = 1;
      _sessionMaxTemp = temp;
    } else if (charging && _activeSession) {
      final dtHours = math.max(0.0, (nowMs - _sessionLastMs) / 3600000.0);
      _sessionEnergyWh += powerW.abs() * dtHours;
      _sessionLastMs = nowMs;
      _sessionPeakW = math.max(_sessionPeakW, powerW);
      _sessionMinW = math.min(_sessionMinW, powerW);
      _sessionSumW += powerW;
      _sessionCount += 1;
      _sessionMaxTemp = math.max(_sessionMaxTemp, temp);
    } else if (!charging && _activeSession) {
      final session = ChargingSession(
        id: '$_sessionStartMs',
        startMs: _sessionStartMs,
        endMs: nowMs,
        peakPowerW: _sessionPeakW,
        avgPowerW: _sessionCount > 0 ? _sessionSumW / _sessionCount : 0,
        minPowerW: _sessionMinW,
        energyWh: _sessionEnergyWh,
        maxTempC: _sessionMaxTemp,
        startPct: _sessionStartPct,
        endPct: pct,
        source: source,
      );
      _sessions.insert(0, session);
      if (_sessions.length > 5000) {
        _sessions.removeLast();
      }
      _activeSession = false;
      await _saveSessions();
    }

    if (!mounted) return;
    setState(() {
      _percentage = pct;
      _voltageMv = mv;
      _currentMa = ma;
      _tempC = temp;
      _chargeCounterMah = mah;
      _status = status;
      _source = source;
      _isCharging = charging;
      _samples.add(sample);
      if (_samples.length > 5000) {
        _samples.removeAt(0);
      }
      if (_scrubIndex != null && _scrubIndex! >= _samples.length) {
        _scrubIndex = _samples.isEmpty ? null : _samples.length - 1;
      }
    });
  }

  String _speedLabel(double powerW) {
    if (!_isCharging) return t('အားထုတ်သုံးစွဲနေသည်', 'Discharging');
    if (powerW >= 65) return t('အလွန်မြန် (65W+)', 'Ultra Fast (65W+)');
    if (powerW >= 30) return t('တာဘိုမြန် (30W+)', 'Turbo Fast (30W+)');
    if (powerW >= 15) return t('မြန်ဆန် (15W+)', 'Fast Charge (15W+)');
    if (powerW >= 5) return t('ပုံမှန် (5W+)', 'Standard (5W+)');
    return t('နှေးကွေး', 'Slow Charge');
  }

  double _powerRippleW() {
    if (_samples.length < 4) return 0;
    final recent =
        _samples.sublist(_samples.length - math.min(15, _samples.length));
    final minP = recent.map((e) => e.powerW).reduce(math.min);
    final maxP = recent.map((e) => e.powerW).reduce(math.max);
    return (maxP - minP).abs();
  }

  double _voltageSagV() {
    if (_samples.length < 4) return 0;
    final recent =
        _samples.sublist(_samples.length - math.min(15, _samples.length));
    final minV = recent.map((e) => e.voltageV).reduce(math.min);
    final maxV = recent.map((e) => e.voltageV).reduce(math.max);
    return (maxV - minV).abs();
  }

  int _stabilityScore(double rippleW) {
    final score = (100.0 - (rippleW * 6.5)).round();
    return score.clamp(10, 100);
  }

  double _cRate() {
    if (_batteryCapacityMah <= 0) return 0;
    return _currentMa.abs() / _batteryCapacityMah;
  }

  String _stressIndexLabel(double cRate, bool tempWarn) {
    if (tempWarn || cRate >= 1.2) return t('မြင့်မား', 'High Stress');
    if (cRate >= 0.6) return t('အလယ်အလတ်', 'Moderate');
    return t('ညင်သာ', 'Gentle');
  }

  String _chargerVerdict(int stability, double sagV, bool tempWarn) {
    if (tempWarn) return t('အပူလွန်ကဲ', 'Thermal Limit');
    if (stability >= 85 && sagV < 0.35) {
      return t('OMEGA-MAX Grade A+ တည်ငြိမ်', 'OMEGA-MAX Grade A+ Stable');
    }
    if (stability >= 65) return t('ပုံမှန် ကောင်းမွန်', 'Good / Normal');
    return t('ကြိုး/အဒက်တာ အတက်အကျ', 'Cable / Power Fluctuation');
  }

  double _thermalRatePerMin() {
    if (_samples.length < 6) return 0;
    final first = _samples[_samples.length - 6];
    final last = _samples.last;
    final elapsedMin = (last.timestampMs - first.timestampMs) / 60000.0;
    if (elapsedMin <= 0.05) return 0;
    return (last.tempC - first.tempC) / elapsedMin;
  }

  String _estimateTimeLabel() {
    final absMa = _currentMa.abs();
    if (absMa < 50 || _batteryCapacityMah <= 0) {
      return t('ခန့်မှန်းမရသေးပါ', 'Estimating...');
    }
    if (_isCharging) {
      if (_percentage >= 100) return t('အားပြည့်ပြီးပါပြီ', 'Full');
      final remMah = _batteryCapacityMah * ((100 - _percentage) / 100.0);
      final mins = ((remMah / absMa) * 60).round();
      return t('အားပြည့်ရန် ~${mins}m', '~${mins}m to full');
    } else {
      final remMah = _batteryCapacityMah * (_percentage / 100.0);
      final mins = ((remMah / absMa) * 60).round();
      return t('သုံးစွဲနိုင်ချိန် ~${mins}m', '~${mins}m left');
    }
  }

  String _activeDurationLabel() {
    if (!_activeSession || _sessionStartMs <= 0) return '0s';
    final sec = math.max(1,
        ((DateTime.now().millisecondsSinceEpoch - _sessionStartMs) / 1000).round());
    if (sec < 60) return '${sec}s';
    final min = (sec / 60).floor();
    final rem = sec % 60;
    return '${min}m ${rem}s';
  }

  Future<void> _copyText(String text, String snackMsg) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(snackMsg)));
  }

  Future<void> _copyExport(String mode) async {
    String payload;
    String snackMsg;
    if (mode == 'json') {
      payload = const JsonEncoder.withIndent('  ').convert({
        'app': 'Super Charger Monitor OMEGA-MAX',
        'exportedAt': DateTime.now().toIso8601String(),
        'preset': _activePreset,
        'batteryCapacityMah': _batteryCapacityMah,
        'alerts': {
          'tempAlertC': _tempAlertC,
          'powerAlertW': _powerAlertW,
        },
        'samples': _samples.map((e) => e.toJson()).toList(),
        'sessions': _sessions.map((e) => e.toJson()).toList(),
      });
      snackMsg = t('JSON အပြည့်အစုံ ကူးယူပြီးပါပြီ', 'Full JSON copied');
    } else if (mode == 'csv') {
      final buf = StringBuffer(
          'timestamp_ms,power_w,voltage_v,current_ma,temp_c,percentage\n');
      for (final s in _samples) {
        buf.writeln(
          '${s.timestampMs},${s.powerW.toStringAsFixed(2)},${s.voltageV.toStringAsFixed(3)},${s.currentMa.toStringAsFixed(1)},${s.tempC.toStringAsFixed(1)},${s.percentage}',
        );
      }
      payload = buf.toString();
      snackMsg = t('CSV ဒေတာ ကူးယူပြီးပါပြီ', 'CSV copied');
    } else if (mode == 'sessions') {
      payload = const JsonEncoder.withIndent('  ')
          .convert(_sessions.map((e) => e.toJson()).toList());
      snackMsg = t('Session JSON ကူးယူပြီးပါပြီ', 'Sessions JSON copied');
    } else {
      final v = _voltageMv / 1000.0;
      final p = v * (_currentMa / 1000.0);
      final rip = _powerRippleW();
      final sag = _voltageSagV();
      final stab = _stabilityScore(rip);
      final cRateVal = _cRate();
      payload = [
        'Super Charger Monitor OMEGA-MAX Report',
        'Status: $_percentage% ($_status via $_source)',
        'Power: ${p.toStringAsFixed(2)} W (${_speedLabel(p)})',
        'Verdict: ${_chargerVerdict(stab, sag, _tempC >= _tempAlertC)}',
        'C-Rate & Stress: ${cRateVal.toStringAsFixed(2)}C (${_stressIndexLabel(cRateVal, _tempC >= _tempAlertC)})',
        'Session Energy: ${_sessionEnergyWh.toStringAsFixed(3)} Wh (${_activeDurationLabel()})',
        'Voltage / Current: $_voltageMv mV / ${_currentMa.toStringAsFixed(0)} mA (Sag ${sag.toStringAsFixed(2)} V)',
        'Temperature: ${_tempC.toStringAsFixed(1)} °C (${_thermalRatePerMin().toStringAsFixed(1)} °C/min)',
        'Stability Score: $stab% (Ripple ${rip.toStringAsFixed(1)} W)',
        'Recorded Sessions: ${_sessions.length}',
      ].join('\n');
      snackMsg = t('Summary Report ကူးယူပြီးပါပြီ', 'Summary report copied');
    }

    await _copyText(payload, snackMsg);
  }

  void _openSessionSheet(ChargingSession s) {
    final durationSec = math.max(1, ((s.endMs - s.startMs) / 1000).round());
    final deltaPct = s.endPct - s.startPct;
    final summary = [
      'Session ${s.startPct}% -> ${s.endPct}% (${deltaPct >= 0 ? '+' : ''}$deltaPct%, ${s.source})',
      'Peak: ${s.peakPowerW.toStringAsFixed(2)} W | Avg: ${s.avgPowerW.toStringAsFixed(2)} W | Min: ${s.minPowerW.toStringAsFixed(2)} W',
      'Energy: ${s.energyWh.toStringAsFixed(3)} Wh | Max Temp: ${s.maxTempC.toStringAsFixed(1)} °C | Duration: ${durationSec}s',
    ].join('\n');

    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${s.startPct}% → ${s.endPct}% (${deltaPct >= 0 ? '+' : ''}$deltaPct%) · ${s.source}',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            Text(
                '${t('အမြင့်ဆုံး ပါဝါ', 'Peak Power')}: ${s.peakPowerW.toStringAsFixed(2)} W'),
            Text(
                '${t('ပျမ်းမျှ ပါဝါ', 'Avg Power')}: ${s.avgPowerW.toStringAsFixed(2)} W'),
            Text(
                '${t('အနိမ့်ဆုံး ပါဝါ', 'Min Power')}: ${s.minPowerW.toStringAsFixed(2)} W'),
            Text(
                '${t('စွမ်းအင်', 'Energy Delivered')}: ${s.energyWh.toStringAsFixed(3)} Wh'),
            Text(
                '${t('အပူဆုံး', 'Max Temp')}: ${s.maxTempC.toStringAsFixed(1)} °C'),
            Text('${t('ကြာချိန်', 'Duration')}: ${durationSec}s'),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _copyText(summary,
                        t('Session မှတ်တမ်း ကူးယူပြီးပါပြီ', 'Session copied'));
                  },
                  icon: const Icon(Icons.copy, size: 18),
                  label: Text(t('ကူးယူရန်', 'Copy')),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(t('ပိတ်ရန်', 'Close')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final voltageV = _voltageMv / 1000.0;
    final powerW = voltageV * (_currentMa / 1000.0);
    final bool tempWarn = _tempC >= _tempAlertC;
    final bool powerWarn = powerW.abs() >= _powerAlertW;
    final double rippleW = _powerRippleW();
    final double sagV = _voltageSagV();
    final int stabilityScore = _stabilityScore(rippleW);
    final bool unstablePower = rippleW >= 6.0;
    final double tempRate = _thermalRatePerMin();
    final double cRateVal = _cRate();

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(t('စူပါ ချာဂျာ မော်နီတာ OMEGA-MAX',
                'Super Charger Monitor OMEGA-MAX')),
            Text(
              '$_activePreset · ${_speedLabel(powerW)} · ${_estimateTimeLabel()}',
              style: const TextStyle(fontSize: 11, color: Color(0xFF90E5FF)),
            ),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: widget.onToggleLang,
            icon: const Icon(Icons.translate, size: 18),
            label: Text(widget.isMyanmar ? 'EN' : 'MM'),
          ),
        ],
      ),
      body: IndexedStack(
        index: _selectedTab,
        children: [
          _buildLiveTab(
            voltageV: voltageV,
            powerW: powerW,
            tempWarn: tempWarn,
            powerWarn: powerWarn,
            rippleW: rippleW,
            sagV: sagV,
            stabilityScore: stabilityScore,
            unstablePower: unstablePower,
            tempRate: tempRate,
            cRateVal: cRateVal,
          ),
          _buildHistoryTab(),
          _buildSettingsTab(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedTab,
        onDestinationSelected: (idx) => setState(() => _selectedTab = idx),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.bolt),
            label: t('တိုက်ရိုက်', 'Live'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.history),
            label: t('မှတ်တမ်း', 'History'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.tune),
            label: t('ချိန်ညှိချက်', 'Presets & Export'),
          ),
        ],
      ),
    );
  }

  Widget _buildLiveTab({
    required double voltageV,
    required double powerW,
    required bool tempWarn,
    required bool powerWarn,
    required double rippleW,
    required double sagV,
    required int stabilityScore,
    required bool unstablePower,
    required double tempRate,
    required double cRateVal,
  }) {
    final peakW = _activeSession
        ? _sessionPeakW
        : (_samples.isEmpty
            ? powerW
            : _samples.map((e) => e.powerW).reduce(math.max));
    final avgW = _activeSession && _sessionCount > 0
        ? _sessionSumW / _sessionCount
        : (_samples.isEmpty
            ? powerW
            : _samples.map((e) => e.powerW).reduce((a, b) => a + b) /
                _samples.length);
    final minW = _samples.isEmpty
        ? powerW
        : _samples.map((e) => e.powerW).reduce(math.min);

    final gaugeProgress =
        (powerW.abs() / math.max(10.0, _powerAlertW)).clamp(0.0, 1.0);

    final scrubbed = (_scrubIndex != null && _scrubIndex! < _samples.length)
        ? _samples[_scrubIndex!]
        : null;

    final primaryVals = _samples.map((e) => e.powerW).toList();
    final pMin = primaryVals.isEmpty ? 0.0 : primaryVals.reduce(math.min);
    final pMax = primaryVals.isEmpty ? 0.0 : primaryVals.reduce(math.max);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (tempWarn || powerWarn || unstablePower)
          Card(
            color: tempWarn || powerWarn
                ? const Color(0xFF451A1A)
                : const Color(0xFF3B2E0D),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    color: tempWarn || powerWarn
                        ? const Color(0xFFF87171)
                        : const Color(0xFFFBBF24),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      tempWarn
                          ? t(
                              'အပူချိန် သတိပေးချက် — ${_tempC.toStringAsFixed(1)} °C ကျော်လွန်နေပါသည်',
                              'Temp Alert — ${_tempC.toStringAsFixed(1)} °C exceeded threshold',
                            )
                          : powerWarn
                              ? t(
                                  'ပါဝါ သတိပေးချက် — ${powerW.abs().toStringAsFixed(1)} W ကျော်လွန်နေပါသည်',
                                  'Power Alert — ${powerW.abs().toStringAsFixed(1)} W exceeded threshold',
                                )
                              : t(
                                  'ပါဝါ မငြိမ်မှု သတိပေးချက် — ${rippleW.toStringAsFixed(1)} W အတက်အကျ ရှိနေသည်',
                                  'Power Fluctuation — ${rippleW.toStringAsFixed(1)} W swing detected',
                                ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '$_percentage% · $_status',
                      style: const TextStyle(
                        color: Color(0xFF34D399),
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    Text(
                      '$_source · ${_speedLabel(powerW)}',
                      style: const TextStyle(color: Color(0xFF90E5FF)),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${_chargerVerdict(stabilityScore, sagV, tempWarn)} · ${cRateVal.toStringAsFixed(2)}C (${_stressIndexLabel(cRateVal, tempWarn)})',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFFFBBF24),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '${powerW.toStringAsFixed(2)} W',
                  style: const TextStyle(
                      fontSize: 36, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: gaugeProgress,
                    minHeight: 8,
                    backgroundColor: const Color(0xFF15261F),
                    valueColor: AlwaysStoppedAnimation<Color>(
                      powerWarn
                          ? const Color(0xFFF87171)
                          : const Color(0xFF34D399),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 14,
                  runSpacing: 6,
                  children: [
                    Text(
                        '${t('အမြင့်ဆုံး', 'Peak')}: ${peakW.toStringAsFixed(1)} W'),
                    Text(
                        '${t('ပျမ်းမျှ', 'Avg')}: ${avgW.toStringAsFixed(1)} W'),
                    Text(
                        '${t('အနိမ့်ဆုံး', 'Min')}: ${minW.toStringAsFixed(1)} W'),
                    Text(
                        '${t('စွမ်းအင်', 'Energy')}: ${_sessionEnergyWh.toStringAsFixed(2)} Wh'),
                    Text(
                        '${t('တည်ငြိမ်မှု', 'Stability')}: $stabilityScore%'),
                    Text(
                        '${t('ကြာချိန်', 'Session')}: ${_activeDurationLabel()}'),
                  ],
                ),
                const Divider(height: 20),
                Wrap(
                  spacing: 14,
                  runSpacing: 8,
                  children: [
                    Text(
                        '${t('ဗို့အား', 'Voltage')}: $_voltageMv mV (${voltageV.toStringAsFixed(2)} V · Sag ${sagV.toStringAsFixed(2)}V)'),
                    Text(
                        '${t('လျှပ်စီး', 'Current')}: ${_currentMa.toStringAsFixed(0)} mA'),
                    Text(
                        '${t('အပူချိန်', 'Temp')}: ${_tempC.toStringAsFixed(1)} °C (${tempRate >= 0 ? '+' : ''}${tempRate.toStringAsFixed(1)} °C/min)'),
                    Text('Samples: ${_samples.length} (2s)'),
                    if (_chargeCounterMah > 0)
                      Text(
                          '${t('ကောင်တာ', 'Counter')}: ${_chargeCounterMah.toStringAsFixed(0)} mAh'),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (scrubbed != null)
          Card(
            color: const Color(0xFF10242A),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '${scrubbed.powerW.toStringAsFixed(2)} W · ${scrubbed.voltageV.toStringAsFixed(2)} V · ${scrubbed.currentMa.toStringAsFixed(0)} mA',
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                  Text(
                    '${scrubbed.tempC.toStringAsFixed(1)} °C · ${scrubbed.percentage}%',
                    style: const TextStyle(
                        color: Color(0xFF38BDF8), fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _showDualOverlay
                          ? t('Dual ဂရပ်ဖ် (W + °C — ထိ/ဆွဲ ကြည့်နိုင်)',
                              'Dual Graph (W + °C — Tap or Drag)')
                          : t('ပါဝါ ဂရပ်ဖ် (W — ထိ/ဆွဲ ကြည့်နိုင်)',
                              'Power Graph (W — Tap or Drag)'),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Row(
                      children: [
                        if (_scrubIndex != null)
                          GestureDetector(
                            onTap: () => setState(() => _scrubIndex = null),
                            child: Padding(
                              padding: const EdgeInsets.only(right: 12),
                              child: Text(
                                t('ပိတ်ရန်', 'Clear'),
                                style: const TextStyle(
                                    color: Color(0xFFFBBF24), fontSize: 12),
                              ),
                            ),
                          ),
                        GestureDetector(
                          onTap: () async {
                            setState(() => _showDualOverlay = !_showDualOverlay);
                            await _saveSettings();
                          },
                          child: Text(
                            _showDualOverlay ? 'Single' : 'Dual',
                            style: const TextStyle(
                                color: Color(0xFF34D399), fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                if (primaryVals.length >= 2)
                  Text(
                    'W Range: ${pMin.toStringAsFixed(1)} W → ${pMax.toStringAsFixed(1)} W',
                    style: const TextStyle(fontSize: 11, color: Colors.white60),
                  ),
                const SizedBox(height: 8),
                LayoutBuilder(
                  builder: (context, constraints) {
                    return GestureDetector(
                      onPanDown: (d) =>
                          _updateScrub(d.localPosition.dx, constraints.maxWidth),
                      onPanUpdate: (d) =>
                          _updateScrub(d.localPosition.dx, constraints.maxWidth),
                      onTapDown: (d) =>
                          _updateScrub(d.localPosition.dx, constraints.maxWidth),
                      child: SizedBox(
                        height: 200,
                        width: double.infinity,
                        child: CustomPaint(
                          painter: _DualMetricPainter(
                            primaryValues: primaryVals,
                            secondaryValues: _showDualOverlay
                                ? _samples.map((e) => e.tempC).toList()
                                : null,
                            primaryColor: const Color(0xFF34D399),
                            secondaryColor: const Color(0xFF38BDF8),
                            selectedIndex: _scrubIndex,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  void _updateScrub(double dx, double width) {
    if (_samples.isEmpty || width <= 0) return;
    final ratio = (dx / width).clamp(0.0, 1.0);
    final idx =
        (ratio * (_samples.length - 1)).round().clamp(0, _samples.length - 1);
    setState(() => _scrubIndex = idx);
  }

  Widget _buildHistoryTab() {
    final q = _searchQuery.trim().toLowerCase();
    final filtered = _sessions.where((s) {
      if (_sessionFilter == 'FAST' && s.peakPowerW < 25.0) return false;
      if (_sessionFilter == 'HOT' && s.maxTempC < _tempAlertC) return false;
      if (q.isNotEmpty) {
        final hay =
            '${s.source} ${s.startPct} ${s.endPct} ${s.peakPowerW} ${s.maxTempC}'
                .toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();

    if (_sessionSort == 'PEAK_W') {
      filtered.sort((a, b) => b.peakPowerW.compareTo(a.peakPowerW));
    } else if (_sessionSort == 'MAX_TEMP') {
      filtered.sort((a, b) => b.maxTempC.compareTo(a.maxTempC));
    } else {
      filtered.sort((a, b) => b.startMs.compareTo(a.startMs));
    }

    final totalEnergy =
        _sessions.fold<double>(0, (sum, item) => sum + item.energyWh);
    final allTimePeakW = _sessions.isEmpty
        ? 0.0
        : _sessions.map((s) => s.peakPowerW).reduce(math.max);
    final allTimeMaxTemp = _sessions.isEmpty
        ? 0.0
        : _sessions.map((s) => s.maxTempC).reduce(math.max);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '${_sessions.length} ${t('ကြိမ်', 'sessions')} · ${totalEnergy.toStringAsFixed(2)} Wh',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    if (_sessions.isNotEmpty)
                      TextButton.icon(
                        onPressed: () async {
                          setState(() => _sessions.clear());
                          await _saveSessions();
                        },
                        icon: const Icon(Icons.delete_outline, size: 18),
                        label: Text(t('အကုန်ဖျက်', 'Clear All')),
                      ),
                  ],
                ),
                if (_sessions.isNotEmpty)
                  Text(
                    '${t('စံချိန် Peak', 'Top Peak')}: ${allTimePeakW.toStringAsFixed(1)} W · ${t('စံချိန် အပူ', 'Max Temp')}: ${allTimeMaxTemp.toStringAsFixed(1)} °C',
                    style:
                        const TextStyle(fontSize: 12, color: Color(0xFF90E5FF)),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _searchController,
          onChanged: (val) => setState(() => _searchQuery = val),
          decoration: InputDecoration(
            hintText: t('မှတ်တမ်း ရှာရန် (AC, USB, W, °C)...',
                'Search sessions (AC, USB, W, °C)...'),
            prefixIcon: const Icon(Icons.search),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            ChoiceChip(
              label: Text(t('အားလုံး', 'All')),
              selected: _sessionFilter == 'ALL',
              onSelected: (_) => setState(() => _sessionFilter = 'ALL'),
            ),
            ChoiceChip(
              label: Text(t('မြန်ဆန် (25W+)', 'Fast (25W+)')),
              selected: _sessionFilter == 'FAST',
              onSelected: (_) => setState(() => _sessionFilter = 'FAST'),
            ),
            ChoiceChip(
              label: Text(t('အပူချိန်မြင့်', 'High Temp')),
              selected: _sessionFilter == 'HOT',
              onSelected: (_) => setState(() => _sessionFilter = 'HOT'),
            ),
            ChoiceChip(
              label: Text(t('အမြင့်ဆုံး W', 'Top W')),
              selected: _sessionSort == 'PEAK_W',
              onSelected: (_) => setState(() =>
                  _sessionSort = _sessionSort == 'PEAK_W' ? 'NEWEST' : 'PEAK_W'),
            ),
            ChoiceChip(
              label: Text(t('အပူဆုံး °C', 'Hottest')),
              selected: _sessionSort == 'MAX_TEMP',
              onSelected: (_) => setState(() => _sessionSort =
                  _sessionSort == 'MAX_TEMP' ? 'NEWEST' : 'MAX_TEMP'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (filtered.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 40),
            child: Center(
              child: Text(
                t('အားသွင်း မှတ်တမ်း မရှိသေးပါ', 'No matching charging sessions'),
              ),
            ),
          )
        else
          ...filtered.map((s) {
            final durationSec =
                math.max(1, ((s.endMs - s.startMs) / 1000).round());
            final deltaPct = s.endPct - s.startPct;
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                onTap: () => _openSessionSheet(s),
                leading: const Icon(Icons.battery_charging_full,
                    color: Color(0xFF34D399)),
                title: Text(
                  '${s.startPct}% → ${s.endPct}% (${deltaPct >= 0 ? '+' : ''}$deltaPct%) · ${t('အမြင့်ဆုံး', 'Peak')} ${s.peakPowerW.toStringAsFixed(1)} W · ${s.energyWh.toStringAsFixed(2)} Wh',
                ),
                subtitle: Text(
                  '${s.source} · ${t('ပျမ်းမျှ', 'Avg')} ${s.avgPowerW.toStringAsFixed(1)} W · ${t('အပူဆုံး', 'Max Temp')} ${s.maxTempC.toStringAsFixed(1)} °C · ${durationSec}s',
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () async {
                    setState(() =>
                        _sessions.removeWhere((item) => item.id == s.id));
                    await _saveSessions();
                  },
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _buildSettingsTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t('အမြန် Preset များ', 'Quick Presets'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: Text(t(
                          'Fast Watch (44°C / 100W)', 'Fast Watch (44°C / 100W)')),
                      selected: _activePreset == 'Fast Watch',
                      onSelected: (_) => _applyPreset('Fast Watch', 44.0, 100.0),
                    ),
                    ChoiceChip(
                      label: Text(t('Thermal Safe (39°C / 45W)',
                          'Thermal Safe (39°C / 45W)')),
                      selected: _activePreset == 'Thermal Safe',
                      onSelected: (_) =>
                          _applyPreset('Thermal Safe', 39.0, 45.0),
                    ),
                    ChoiceChip(
                      label: Text(t('Solar / Powerbank (42°C / 65W)',
                          'Solar / Powerbank (42°C / 65W)')),
                      selected: _activePreset == 'Solar / Powerbank',
                      onSelected: (_) =>
                          _applyPreset('Solar / Powerbank', 42.0, 65.0),
                    ),
                  ],
                ),
                const Divider(height: 24),
                Text(
                  '${t('ဘက်ထရီ ပမာဏ (mAh)', 'Battery Capacity (mAh)')}: ${_batteryCapacityMah.toStringAsFixed(0)} mAh',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                Slider(
                  value: _batteryCapacityMah,
                  min: 2000,
                  max: 10000,
                  divisions: 80,
                  label: '${_batteryCapacityMah.toStringAsFixed(0)} mAh',
                  onChanged: (v) => setState(() => _batteryCapacityMah = v),
                  onChangeEnd: (_) => _saveSettings(),
                ),
                const SizedBox(height: 8),
                Text(
                  '${t('အပူချိန် သတိပေးချက် (°C)', 'Temp Alert (°C)')}: ${_tempAlertC.toStringAsFixed(1)} °C',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                Slider(
                  value: _tempAlertC,
                  min: 30,
                  max: 55,
                  divisions: 25,
                  label: '${_tempAlertC.toStringAsFixed(1)} °C',
                  onChanged: (v) => setState(() {
                    _tempAlertC = v;
                    _activePreset = 'Custom';
                  }),
                  onChangeEnd: (_) => _saveSettings(presetName: 'Custom'),
                ),
                const SizedBox(height: 8),
                Text(
                  '${t('ပါဝါ သတိပေးချက် (W)', 'Power Alert (W)')}: ${_powerAlertW.toStringAsFixed(0)} W',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                Slider(
                  value: _powerAlertW,
                  min: 10,
                  max: 140,
                  divisions: 26,
                  label: '${_powerAlertW.toStringAsFixed(0)} W',
                  onChanged: (v) => setState(() {
                    _powerAlertW = v;
                    _activePreset = 'Custom';
                  }),
                  onChangeEnd: (_) => _saveSettings(presetName: 'Custom'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t('ဒေတာ ထုတ်ယူရန် (Export)', 'Export Telemetry & Sessions'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    FilledButton.icon(
                      onPressed: () => _copyExport('json'),
                      icon: const Icon(Icons.data_object),
                      label: const Text('JSON'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _copyExport('csv'),
                      icon: const Icon(Icons.table_chart),
                      label: const Text('CSV'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _copyExport('sessions'),
                      icon: const Icon(Icons.history),
                      label: const Text('Sessions'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _copyExport('report'),
                      icon: const Icon(Icons.description_outlined),
                      label: Text(t('Report', 'Report')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _DualMetricPainter extends CustomPainter {
  final List<double> primaryValues;
  final List<double>? secondaryValues;
  final Color primaryColor;
  final Color secondaryColor;
  final int? selectedIndex;

  _DualMetricPainter({
    required this.primaryValues,
    this.secondaryValues,
    required this.primaryColor,
    required this.secondaryColor,
    this.selectedIndex,
  });

  Path _buildSeriesPath(List<double> vals, Size size) {
    final path = Path();
    if (vals.length < 2) return path;
    double minVal = vals.reduce(math.min);
    double maxVal = vals.reduce(math.max);
    if ((maxVal - minVal).abs() < 0.001) {
      maxVal = minVal + 1.0;
    }
    for (int i = 0; i < vals.length; i++) {
      final x = (i / (vals.length - 1)) * size.width;
      final norm = (vals[i] - minVal) / (maxVal - minVal);
      final y = size.height - (norm * (size.height - 22) + 11);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()
      ..color = const Color(0xFF07100C)
      ..style = PaintingStyle.fill;
    canvas.drawRect(Offset.zero & size, bgPaint);

    final gridPaint = Paint()
      ..color = Colors.white10
      ..strokeWidth = 1.0;
    for (int g = 1; g <= 3; g++) {
      final gy = (size.height / 4) * g;
      canvas.drawLine(Offset(0, gy), Offset(size.width, gy), gridPaint);
    }

    if (primaryValues.length < 2) return;

    if (secondaryValues != null && secondaryValues!.length >= 2) {
      final secPath = _buildSeriesPath(secondaryValues!, size);
      canvas.drawPath(
        secPath,
        Paint()
          ..color = secondaryColor.withValues(alpha: 0.75)
          ..strokeWidth = 2.0
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round,
      );
    }

    final priPath = _buildSeriesPath(primaryValues, size);
    canvas.drawPath(
      priPath,
      Paint()
        ..color = primaryColor
        ..strokeWidth = 2.6
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );

    if (selectedIndex != null &&
        selectedIndex! >= 0 &&
        selectedIndex! < primaryValues.length) {
      final x = (selectedIndex! / (primaryValues.length - 1)) * size.width;
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        Paint()
          ..color = Colors.white24
          ..strokeWidth = 1.2,
      );
      double minVal = primaryValues.reduce(math.min);
      double maxVal = primaryValues.reduce(math.max);
      if ((maxVal - minVal).abs() < 0.001) maxVal = minVal + 1.0;
      final norm =
          (primaryValues[selectedIndex!] - minVal) / (maxVal - minVal);
      final y = size.height - (norm * (size.height - 22) + 11);
      canvas.drawCircle(Offset(x, y), 5, Paint()..color = Colors.white);
      canvas.drawCircle(Offset(x, y), 3, Paint()..color = primaryColor);
    }
  }

  @override
  bool shouldRepaint(covariant _DualMetricPainter oldDelegate) {
    return oldDelegate.primaryValues != primaryValues ||
        oldDelegate.secondaryValues != secondaryValues ||
        oldDelegate.selectedIndex != selectedIndex;
  }
}
