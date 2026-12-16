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
        textTheme: const TextTheme(
          bodyMedium: TextStyle(height: 1.45),
          bodySmall: TextStyle(height: 1.4),
          labelLarge: TextStyle(height: 1.3),
        ),
      ),
      home: const ChargerSuperMonitorPage(),
    );
  }
}

enum AppLang { my, en }

enum DigitStyle { auto, latin, burmese }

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
  double get temperatureF => (temperatureC * 9.0 / 5.0) + 32.0;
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
  excellent(
    Color(0xFF00E676),
    'Excellent',
    'အလွန်ကောင်းမွန်',
    'Stable power and normal battery temperature.',
    'ဓာတ်အားအလွန်တည်ငြိမ်ပြီး အပူချိန်ပုံမှန်ဖြစ်သည်။',
  ),
  stable(
    Color(0xFF29B6F6),
    'Stable',
    'တည်ငြိမ်',
    'Voltage and charging current are steady.',
    'ဗို့အားနှင့် အားဝင်နှုန်း ပုံမှန်တည်ငြိမ်သည်။',
  ),
  fluctuating(
    Color(0xFFFFCA28),
    'Fluctuating',
    'အတက်အကျရှိနေ',
    'Minor fluctuations in charging current or voltage.',
    'အားဝင်နှုန်း သ
