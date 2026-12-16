import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SuperChargerMonitorApp());
}

class SuperChargerMonitorApp extends StatelessWidget {
  const SuperChargerMonitorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Super Charger Monitor',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF00BFA5),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const ChargerSuperMonitorPage(),
    );
  }
}

class TelemetrySample {
  final DateTime time;
  final double percentage;
  final int voltageMv;
  final double currentMa;
  final double temperatureC;
  final String status;
  final bool isCharging;
  final String source;
  final double chargeCounterMah;

  const TelemetrySample({
    required this.time,
    required this.percentage,
    required this.voltageMv,
    required this.currentMa,
    required this.temperatureC,
    required this.status,
    required this.isCharging,
    required this.source,
    required this.chargeCounterMah,
  });

  double get voltageV => voltageMv / 1000.0;
  double get currentA => currentMa / 1000.0;
  double get powerW => voltageV * currentA;
  double get temperatureF => (temperatureC * 9 / 5) + 32;
}

class ChargeSessionRecord {
  final DateTime startedAt;
  DateTime? endedAt;
  String source;
  double startPct;
  double endPct;
  double peakPowerW;
  double maxTempC;
  final List<double> powerSamplesW = [];

  ChargeSessionRecord({
    required this.startedAt,
    required this.source,
    required this.startPct,
    required this.peakPowerW,
    required this.maxTempC,
  }) : endPct = startPct;

  double get avgPowerW {
    if (powerSamplesW.isEmpty) return 0.0;
    return powerSamplesW.reduce((a, b) => a + b) / powerSamplesW.length;
  }

  Duration get duration => (endedAt ?? DateTime.now()).difference(startedAt);
}

enum PowerQualityLevel {
  excellent('Excellent', 'ဓာတ်အားအလွန်တည်ငြိမ်ပြီး အပူချိန်ပုံမှန်ဖြစ်သည်။', Color(0xFF00E676)),
  stable('Stable', 'ဗို့အားနှင့် အားဝင်နှုန်း ပုံမှန်တည်ငြိမ်သည်။', Color(0xFF29B6F6)),
  fluctuating('Fluctuating', 'အားဝင်နှုန်း သို့မဟုတ် ဗို့အား အနည်းငယ်မတည်ငြိမ်ပါ။', Color(0xFFFFCA28)),
  warning('Unstable / Heat Warning', 'ဗို့အားကျဆင်းမှု၊ မတည်ငြိမ်မှု သို့မဟုတ် အပူချိန်မြင့်တက်မှု ရှိနေသည်။', Color(0xFFFF5252));

  final String label;
  final String description;
  final Color color;

  const PowerQualityLevel(this.label, this.description, this.color);
}

class ThermalStateInfo {
  final String label;
  final String detail;
  final Color color;

  const ThermalStateInfo({
    required this.label,
    required this.detail,
    required this.color,
  });
}

class ChargerSuperMonitorPage extends StatefulWidget {
  const ChargerSuperMonitorPage({super.key});

  @override
  State<ChargerSuperMonitorPage> createState() => _ChargerSuperMonitorPageState();
}

class _ChargerSuperMonitorPageState extends State<ChargerSuperMonitorPage> {
  static const MethodChannel _channel = MethodChannel('com.example.super_monitor/battery');

  Timer? _pollTimer;
  final List<TelemetrySample> _samples = [];
  final List<ChargeSessionRecord> _sessions = [];
  ChargeSessionRecord? _activeSession;

  double _batteryCapacityMah = 5000.0;
  String? _lastError;

  @override
  void initState() {
    super.initState();
    _fetchSample();
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) => _fetchSample());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _fetchSample() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('getBatteryTelemetry');
      if (raw == null || !mounted) return;

      final sample = TelemetrySample(
        time: DateTime.fromMillisecondsSinceEpoch((raw['timestampMs'] as int?) ?? DateTime.now().millisecondsSinceEpoch),
        percentage: ((raw['percentage'] as num?) ?? 0).toDouble(),
        voltageMv: ((raw['voltageMv'] as num?) ?? 0).toInt(),
        currentMa: ((raw['currentMa'] as num?) ?? 0).toDouble(),
        temperatureC: ((raw['temperatureC'] as num?) ?? 0).toDouble(),
        status: (raw['status'] as String?) ?? 'Unknown',
        isCharging: (raw['isCharging'] as bool?) ?? false,
        source: (raw['source'] as String?) ?? 'Unplugged',
        chargeCounterMah: ((raw['chargeCounterMah'] as num?) ?? -1).toDouble(),
      );

      setState(() {
        _lastError = null;
        _samples.add(sample);
        if (_samples.length > 90) {
          _samples.removeAt(0);
        }

        if (sample.isCharging) {
          if (_activeSession == null || _activeSession!.source != sample.source) {
            if (_activeSession != null) {
              _activeSession!.endedAt = sample.time;
            }
            _activeSession = ChargeSessionRecord(
              startedAt: sample.time,
              source: sample.source,
              startPct: sample.percentage,
              peakPowerW: max(0.0, sample.powerW),
              maxTempC: sample.temperatureC,
            );
            _sessions.insert(0, _activeSession!);
          }
          _activeSession!.endPct = sample.percentage;
          _activeSession!.peakPowerW = max(_activeSession!.peakPowerW, max(0.0, sample.powerW));
          _activeSession!.maxTempC = max(_activeSession!.maxTempC, sample.temperatureC);
          _activeSession!.powerSamplesW.add(max(0.0, sample.powerW));
        } else if (_activeSession != null) {
          _activeSession!.endedAt = sample.time;
          _activeSession!.endPct = sample.percentage;
          _activeSession = null;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _lastError = e.toString());
    }
  }

  ThermalStateInfo _classifyTemperature(double tempC) {
    if (tempC < 20.0) {
      return const ThermalStateInfo(
        label: 'Cool',
        detail: 'ဘက်ထရီအေးမြနေသည်။ အေးလွန်းပါက fast charge နှေးနိုင်သည်။',
        color: Color(0xFF40C4FF),
      );
    }
    if (tempC <= 37.5) {
      return const ThermalStateInfo(
        label: 'Normal',
        detail: 'ဘက်ထရီအပူချိန် ပုံမှန်ကောင်းမွန်သော အခြေအနေ ဖြစ်သည်။',
        color: Color(0xFF00E676),
      );
    }
    if (tempC <= 42.5) {
      return const ThermalStateInfo(
        label: 'Warm',
        detail: 'အားသွင်းစဉ် အနည်းငယ်နွေးလာသည်။ ဖုန်း cover ဖြုတ်ထားနိုင်သည်။',
        color: Color(0xFFFFCA28),
      );
    }
    return const ThermalStateInfo(
      label: 'High Heat',
      detail: 'အပူချိန်မြင့်နေသည်။ အားသွင်းနှုန်း လျှော့ချနိုင်ပြီး ဂရုပြုပါ။',
      color: Color(0xFFFF5252),
    );
  }

  String _classifySpeed(TelemetrySample s) {
    if (!s.isCharging) return 'Discharging / Idle';
    final w = s.powerW;
    if (w >= 45.0) return 'Ultra / Super Fast';
    if (w >= 25.0) return 'Turbo Fast Charge';
    if (w >= 12.0) return 'Fast Charge';
    if (w >= 4.5) return 'Standard Charge';
    return 'Trickle / Slow Charge';
  }

  PowerQualityLevel _evaluatePowerQuality() {
    if (_samples.isEmpty) return PowerQualityLevel.stable;
    final latest = _samples.last;

    if (latest.temperatureC >= 43.0) {
      return PowerQualityLevel.warning;
    }
    if (latest.isCharging && latest.voltageMv > 0 && latest.voltageMv < 3500) {
      return PowerQualityLevel.warning;
    }

    final recent = _samples.length > 12 ? _samples.sublist(_samples.length - 12) : _samples;
    if (recent.length < 3) {
      return latest.temperatureC <= 36.0 ? PowerQualityLevel.excellent : PowerQualityLevel.stable;
    }

    final currents = recent.map((e) => e.currentMa.abs()).toList();
    final voltages = recent.map((e) => e.voltageMv.toDouble()).toList();

    final currentSpread = currents.reduce(max) - currents.reduce(min);
    final voltageSpread = voltages.reduce(max) - voltages.reduce(min);
    final tempDelta = recent.last.temperatureC - recent.first.temperatureC;

    if (voltageSpread > 450 || currentSpread > 1200 || tempDelta > 3.5) {
      return PowerQualityLevel.warning;
    }
    if (voltageSpread > 220 || currentSpread > 650 || tempDelta > 1.8) {
      return PowerQualityLevel.fluctuating;
    }
    if (latest.temperatureC <= 36.5 && voltageSpread <= 90 && currentSpread <= 250) {
      return PowerQualityLevel.excellent;
    }
    return PowerQualityLevel.stable;
  }

  String _estimateTimeToFull(TelemetrySample s) {
    if (!s.isCharging) return '--:--';
    if (s.percentage >= 99.5) return '00:00 (Full)';

    final remainingFraction = max(0.0, (100.0 - s.percentage) / 100.0);
    final remainingMah = remainingFraction * _batteryCapacityMah;
    final effectiveCurrentMa = max(150.0, s.currentMa.abs());

    final taperFactor = s.percentage >= 80.0 ? 1.65 : 1.15;
    final hours = (remainingMah / effectiveCurrentMa) * taperFactor;
    final totalMinutes = max(1, (hours * 60).round());
    final h = totalMinutes ~/ 60;
    final m = totalMinutes % 60;
    return '${h.toString().padLeft(2, '0')}h ${m.toString().padLeft(2, '0')}m';
  }

  Future<void> _editCapacityDialog() async {
    final controller = TextEditingController(text: _batteryCapacityMah.toStringAsFixed(0));
    final result = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Battery Capacity (mAh)'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Nominal Capacity (e.g. 5000)',
            suffixText: 'mAh',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final val = double.tryParse(controller.text.trim());
              if (val != null && val >= 500 && val <= 30000) {
                Navigator.pop(ctx, val);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (result != null && mounted) {
      setState(() => _batteryCapacityMah = result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final latest = _samples.isNotEmpty ? _samples.last : null;
    final quality = _evaluatePowerQuality();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Super Charger Monitor'),
        actions: [
          IconButton(
            icon: const Icon(Icons.battery_charging_full),
            tooltip: 'Set Battery mAh',
            onPressed: _editCapacityDialog,
          ),
        ],
      ),
      body: latest == null
          ? Center(
              child: Text(
                _lastError ?? 'Reading battery telemetry...',
                textAlign: TextAlign.center,
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(14),
              children: [
                _buildHeroStatusCard(latest, quality),
                const SizedBox(height: 12),
                _buildMetricsGrid(latest),
                const SizedBox(height: 12),
                _buildThermalDetailCard(latest),
                const SizedBox(height: 12),
                _buildPowerGraphCard(),
                const SizedBox(height: 12),
                _buildSessionsCard(),
              ],
            ),
    );
  }

  Widget _buildHeroStatusCard(TelemetrySample s, PowerQualityLevel quality) {
    final speedLabel = _classifySpeed(s);
    final eta = _estimateTimeToFull(s);
    final thermal = _classifyTemperature(s.temperatureC);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${s.percentage.toStringAsFixed(0)}%  •  ${s.status}',
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
                ),
                Chip(
                  avatar: Icon(Icons.bolt, color: quality.color, size: 18),
                  label: Text(quality.label),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text('Source: ${s.source}  |  Speed: $speedLabel'),
            Text('Battery Temp: ${s.temperatureC.toStringAsFixed(1)} °C (${thermal.label})'),
            Text('Estimated Time to Full: $eta  (Cap: ${_batteryCapacityMah.toStringAsFixed(0)} mAh)'),
            const SizedBox(height: 8),
            Text(
              'Power Quality: ${quality.description}',
              style: TextStyle(color: quality.color, fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMetricsGrid(TelemetrySample s) {
    final powerSignedW = s.powerW;
    final sign = powerSignedW > 0 ? '+' : '';
    final thermal = _classifyTemperature(s.temperatureC);
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 1.55,
      children: [
        _metricTile('Power Flow', '$sign${powerSignedW.toStringAsFixed(2)} W', 'V × A live rate', Icons.flash_on),
        _metricTile('Current', '${s.currentMa >= 0 ? '+' : ''}${s.currentMa.toStringAsFixed(0)} mA', '${s.currentA.toStringAsFixed(2)} A', Icons.speed),
        _metricTile('Voltage', '${s.voltageMv} mV', '${s.voltageV.toStringAsFixed(2)} V', Icons.electrical_services),
        _metricTile(
          'Battery Temp',
          '${s.temperatureC.toStringAsFixed(1)} °C',
          '${thermal.label} • ${s.temperatureF.toStringAsFixed(1)} °F',
          Icons.thermostat,
          accentColor: thermal.color,
        ),
      ],
    );
  }

  Widget _metricTile(
    String title,
    String value,
    String subtitle,
    IconData icon, {
    Color? accentColor,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(title, style: Theme.of(context).textTheme.labelLarge),
                Icon(icon, size: 18, color: accentColor),
              ],
            ),
            Text(
              value,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: accentColor,
                  ),
            ),
            Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }

  Widget _buildThermalDetailCard(TelemetrySample s) {
    final thermal = _classifyTemperature(s.temperatureC);
    final temps = _samples.map((e) => e.temperatureC).toList();
    final minT = temps.isEmpty ? s.temperatureC : temps.reduce(min);
    final maxT = temps.isEmpty ? s.temperatureC : temps.reduce(max);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Battery Thermal Monitor', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                Text(
                  '${s.temperatureC.toStringAsFixed(1)} °C (${thermal.label})',
                  style: TextStyle(color: thermal.color, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(thermal.detail, style: TextStyle(color: thermal.color)),
            const SizedBox(height: 8),
            Text(
              'Session/Sample Range: Min ${minT.toStringAsFixed(1)} °C  •  Max ${maxT.toStringAsFixed(1)} °C',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPowerGraphCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Power Trend (Watts over time)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 10),
            SizedBox(
              height: 150,
              width: double.infinity,
              child: CustomPaint(
                painter: _PowerLinePainter(samples: _samples),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSessionsCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Charging Sessions', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            if (_sessions.isEmpty)
              const Text('No charging session recorded yet. Plug in charger to track.')
            else
              ..._sessions.take(8).map((sess) {
                final mins = sess.duration.inMinutes;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.history),
                  title: Text('${sess.source}  •  Peak ${sess.peakPowerW.toStringAsFixed(1)}W  •  Avg ${sess.avgPowerW.toStringAsFixed(1)}W'),
                  subtitle: Text(
                    '${sess.startPct.toStringAsFixed(0)}% -> ${sess.endPct.toStringAsFixed(0)}%  |  ${mins}m  |  Max Temp ${sess.maxTempC.toStringAsFixed(1)}°C',
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}

class _PowerLinePainter extends CustomPainter {
  final List<TelemetrySample> samples;

  _PowerLinePainter({required this.samples});

  @override
  void paint(Canvas canvas, Size size) {
    final axisPaint = Paint()
      ..color = Colors.white24
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, size.height - 1), Offset(size.width, size.height - 1), axisPaint);

    if (samples.length < 2) return;

    final values = samples.map((e) => e.powerW).toList();
    final minVal = min(0.0, values.reduce(min));
    final maxVal = max(10.0, values.reduce(max));
    final span = max(1.0, maxVal - minVal);

    final linePaint = Paint()
      ..color = const Color(0xFF00E5FF)
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke;

    final path = Path();
    for (int i = 0; i < samples.length; i++) {
      final x = (i / (samples.length - 1)) * size.width;
      final norm = (values[i] - minVal) / span;
      final y = size.height - (norm * (size.height - 12)) - 6;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, linePaint);
  }

  @override
  bool shouldRepaint(covariant _PowerLinePainter oldDelegate) => true;
}
