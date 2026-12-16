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
      home: ChargerSuperMonitorPage(),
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
    'အားဝင်နှုန်း သို့မဟုတ် ဗို့အား အနည်းငယ်မတည်ငြိမ်ပါ။',
  ),
  warning(
    Color(0xFFFF5252),
    'Unstable / Heat Warning',
    'သတိပြုရန် / အပူများ',
    'Voltage drop, instability, or elevated battery temperature detected.',
    'ဗို့အားကျဆင်းမှု၊ မတည်ငြိမ်မှု သို့မဟုတ် အပူချိန်မြင့်တက်မှု ရှိနေသည်။',
  );

  final Color color;
  final String enLabel;
  final String myLabel;
  final String enDesc;
  final String myDesc;

  const PowerQualityLevel(
    this.color,
    this.enLabel,
    this.myLabel,
    this.enDesc,
    this.myDesc,
  );

  String label(AppLang lang) => lang == AppLang.my ? myLabel : enLabel;
  String desc(AppLang lang) => lang == AppLang.my ? myDesc : enDesc;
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

class AiDiagnosticReport {
  final int score;
  final String stage;
  final String diagnosis;
  final String recommendation;
  final Color accentColor;

  const AiDiagnosticReport({
    required this.score,
    required this.stage,
    required this.diagnosis,
    required this.recommendation,
    required this.accentColor,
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

  AppLang _lang = AppLang.my;
  DigitStyle _digitStyle = DigitStyle.latin;
  int _decimals = 2;
  double _batteryCapacityMah = 5100.0;
  String? _lastError;

  static const List<String> _myDigits = ['၀', '၁', '၂', '၃', '၄', '၅', '၆', '၇', '၈', '၉'];

  String _t(String myText, String enText) => _lang == AppLang.my ? myText : enText;

  String _applyDigits(String input) {
    final bool useBurmese =
        _digitStyle == DigitStyle.burmese || (_digitStyle == DigitStyle.auto && _lang == AppLang.my);
    if (!useBurmese) return input;
    return input.replaceAllMapped(RegExp(r'[0-9]'), (m) {
      final idx = int.tryParse(m.group(0)!) ?? 0;
      return _myDigits[idx];
    });
  }

  String _fmtNum(double value, {int? decimals, bool signed = false}) {
    final int dec = decimals ?? _decimals;
    final double absVal = value.abs();
    String formatted = absVal.toStringAsFixed(dec);
    if (value < -1e-9) {
      formatted = '-$formatted';
    } else if (signed && value > 1e-9) {
      formatted = '+$formatted';
    }
    return _applyDigits(formatted);
  }

  String _fmtInt(int value, {bool signed = false}) {
    String s = value.abs().toString();
    if (value < 0) {
      s = '-$s';
    } else if (signed && value > 0) {
      s = '+$s';
    }
    return _applyDigits(s);
  }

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
        time: DateTime.fromMillisecondsSinceEpoch(
          (raw['timestampMs'] as int?) ?? DateTime.now().millisecondsSinceEpoch,
        ),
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

  String _formatStatus(String rawStatus) {
    if (_lang == AppLang.en) return rawStatus;
    switch (rawStatus) {
      case 'Charging':
        return 'အားသွင်းနေသည်';
      case 'Full':
        return 'အားပြည့်ပြီ';
      case 'Discharging':
        return 'အားကုန်နေသည်';
      case 'Not Charging':
        return 'အားမသွင်းပါ';
      default:
        return 'မသိရှိပါ';
    }
  }

  String _formatSource(String rawSource) {
    if (_lang == AppLang.en) return rawSource;
    switch (rawSource) {
      case 'AC Adapter':
        return 'ပလပ် / ချာဂျာ';
      case 'USB Port':
        return 'USB ပေါက်';
      case 'Wireless':
        return 'ကြိုးမဲ့အားသွင်း';
      default:
        return 'ဖြုတ်ထားသည်';
    }
  }

  ThermalStateInfo _classifyTemperature(double tempC) {
    if (tempC < 20.0) {
      return ThermalStateInfo(
        label: _t('အေးမြ', 'Cool'),
        detail: _t(
          'ဘက်ထရီအေးမြနေသည်။ အေးလွန်းပါက fast charge အနည်းငယ်နှေးနိုင်သည်။',
          'Battery is cool. Very low temperatures may slow fast charging.',
        ),
        color: const Color(0xFF40C4FF),
      );
    }
    if (tempC <= 37.5) {
      return ThermalStateInfo(
        label: _t('ပုံမှန်', 'Normal'),
        detail: _t(
          'ဘက်ထရီအပူချိန် ပုံမှန်ကောင်းမွန်သော အခြေအနေ ဖြစ်သည်။',
          'Battery temperature is in a normal, healthy range.',
        ),
        color: const Color(0xFF00E676),
      );
    }
    if (tempC <= 42.5) {
      return ThermalStateInfo(
        label: _t('နွေးနေသည်', 'Warm'),
        detail: _t(
          'အားသွင်းစဉ် အနည်းငယ်နွေးလာသည်။ ဖုန်း cover ဖြုတ်ထားနိုင်သည်။',
          'Battery is getting warm while charging. Removing the case can help.',
        ),
        color: const Color(0xFFFFCA28),
      );
    }
    return ThermalStateInfo(
      label: _t('အပူလွန်ကဲ', 'High Heat'),
      detail: _t(
        'အပူချိန်မြင့်နေသည်။ အားသွင်းနှုန်း လျှော့ချနိုင်ပြီး သတိပြုပါ။',
        'High temperature detected. Charging speed may throttle.',
      ),
      color: const Color(0xFFFF5252),
    );
  }

  String _classifySpeed(TelemetrySample s) {
    if (!s.isCharging) return _t('အသုံးပြုနေဆဲ / ရပ်နား', 'Discharging / Idle');
    final w = s.powerW;
    if (w >= 45.0) return _t('အလွန်မြန် (Ultra Fast)', 'Ultra / Super Fast');
    if (w >= 25.0) return _t('တာဘိုမြန်နှုန်း (Turbo Fast)', 'Turbo Fast Charge');
    if (w >= 12.0) return _t('အမြန်သွင်း (Fast Charge)', 'Fast Charge');
    if (w >= 4.5) return _t('ပုံမှန်သွင်း (Standard)', 'Standard Charge');
    return _t('ဖြည်းဖြည်းသွင်း (Slow)', 'Trickle / Slow Charge');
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

  AiDiagnosticReport _analyzeWithAi(TelemetrySample s) {
    int score = 100;

    String stage;
    if (!s.isCharging) {
      stage = _t('ဓာတ်အား ထုတ်ယူ / ရပ်နားအဆင့်', 'Discharge / Standby Stage');
    } else if (s.percentage >= 99.5) {
      stage = _t('အားပြည့် ထိန်းသိမ်းအဆင့် (Full)', 'Full / Top-off Stage');
    } else if (s.percentage >= 80.0) {
      stage = _t('အားလျှော့သွင်းအဆင့် (Trickle / Taper)', 'Taper / Trickle Stage');
    } else if (s.powerW >= 20.0) {
      stage = _t('မြန်နှုန်းမြင့် အားသွင်းအဆင့် (High-Rate)', 'High-Rate Fast Stage');
    } else {
      stage = _t('ပုံမှန် လျှပ်စီးထိန်းအဆင့် (Constant-Current)', 'Constant-Current Stage');
    }

    final recent = _samples.length > 10 ? _samples.sublist(_samples.length - 10) : _samples;
    double voltageSpread = 0;
    double currentSpread = 0;
    double powerDelta = 0;
    double tempDelta = 0;

    if (recent.length >= 2) {
      final volts = recent.map((e) => e.voltageMv.toDouble()).toList();
      final currs = recent.map((e) => e.currentMa.abs()).toList();
      voltageSpread = volts.reduce(max) - volts.reduce(min);
      currentSpread = currs.reduce(max) - currs.reduce(min);
      powerDelta = recent.last.powerW - recent.first.powerW;
      tempDelta = recent.last.temperatureC - recent.first.temperatureC;
    }

    if (s.temperatureC >= 43.0) {
      score -= 35;
    } else if (s.temperatureC >= 40.0) {
      score -= 18;
    } else if (s.temperatureC > 37.5) {
      score -= 8;
    }

    if (voltageSpread > 450) {
      score -= 22;
    } else if (voltageSpread > 220) {
      score -= 10;
    }

    if (currentSpread > 1200) {
      score -= 20;
    } else if (currentSpread > 650) {
      score -= 10;
    }

    if (s.isCharging && s.voltageMv > 0 && s.voltageMv < 3500) {
      score -= 20;
    }

    score = score.clamp(15, 100);

    final tempStr = '${_fmtNum(s.temperatureC, decimals: 1)} °C';
    final vSwingStr = '${_fmtNum(voltageSpread, decimals: 0)} mV';
    final cSwingStr = '${_fmtNum(currentSpread, decimals: 0)} mA';
    final pStr = '${_fmtNum(s.powerW, decimals: 1)} W';
    final tDeltaStr = '${_fmtNum(tempDelta, decimals: 1, signed: true)} °C';

    String diagnosis;
    String recommendation;
    Color accent;

    if (s.temperatureC >= 42.5 && powerDelta < -2.0 && s.percentage < 85.0) {
      diagnosis = _t(
        'အပူချိန် ($tempStr) တက်လာချိန် ပါဝါကျဆင်းနေသဖြင့် Thermal Throttling ဖြစ်နေနိုင်သည်။',
        'Power dropped while temperature ($tempStr) rose, indicating likely thermal throttling.',
      );
      recommendation = _t(
        'ဖုန်း case ဖြုတ်ပါ၊ လေဝင်လေထွက်ကောင်းသော နေရာတွင် ထားပါ သို့မဟုတ် ဖုန်းအသုံးပြုမှု ခဏရပ်ပါ။',
        'Remove the phone case, move to a cooler spot, and pause heavy phone usage.',
      );
      accent = const Color(0xFFFF5252);
    } else if (voltageSpread > 260 || currentSpread > 700) {
      diagnosis = _t(
        'ဗို့အား ($vSwingStr) သို့မဟုတ် လျှပ်စီး ($cSwingStr) အတက်အကျများနေသည်။ ကြိုး/ပလပ်အဆက် မငြိမ်မှု ဖြစ်နိုင်သည်။',
        'Noticeable voltage ($vSwingStr) or current ($cSwingStr) swing—possible loose cable or power source ripple.',
      );
      recommendation = _t(
        'USB ကြိုးနှင့် ချာဂျာခေါင်း/ပလပ်အဆက်ကို သေချာပြန်စစ်ပါ၊ အခြားကြိုး သို့မဟုတ် ပါဝါရင်းမြစ်ဖြင့် ယှဉ်စမ်းပါ။',
        'Reseat the cable and charger plug, and test with another known-good cable or power outlet.',
      );
      accent = const Color(0xFFFFCA28);
    } else if (s.isCharging && s.powerW < 4.5 && s.percentage < 85.0) {
      diagnosis = _t(
        'ဘက်ထရီ ${_applyDigits('85')}% မပြည့်သေးဘဲ ပါဝါ ($pStr) နည်းနေသည်။ Slow/USB limit သို့မဟုတ် ကြိုးအရည်အသွေးကြောင့် ဖြစ်နိုင်သည်။',
        'Low power ($pStr) below 85% charge—may be limited by USB port, cable rating, or low temp.',
      );
      recommendation = _t(
        'Fast charger / PD/QC ကြိုးစစ်ဆေးပါ၊ အေးလွန်းသော နေရာဖြစ်ပါက အပူချိန် ($tDeltaStr ပြောင်းလဲမှု) ကို စောင့်ကြည့်ပါ။',
        'Check fast-charge cable/adapter support and monitor if cold ambient temperature is slowing intake.',
      );
      accent = const Color(0xFF29B6F6);
    } else {
      diagnosis = _t(
        'လက်ရှိ အားသွင်းလမ်းကြောင်း အခြေအနေ ကောင်းမွန်ပြီး ဗို့အား/အပူချိန် မျှတနေသည်။',
        'Current charging path telemetry looks healthy with balanced voltage and thermal behavior.',
      );
      recommendation = _t(
        'လက်ရှိ ချာဂျာနှင့် ကြိုးကို ဆက်လက်အသုံးပြုနိုင်ပြီး အပူချိန် ${_applyDigits('40')} °C ကျော်ပါက သတိထားပါ။',
        'Current charger and cable look good; keep an eye on temperature if it passes 40 °C.',
      );
      accent = const Color(0xFF00E676);
    }

    return AiDiagnosticReport(
      score: score,
      stage: stage,
      diagnosis: diagnosis,
      recommendation: recommendation,
      accentColor: accent,
    );
  }

  String _estimateTimeToFull(TelemetrySample s) {
    if (!s.isCharging) return '--:--';
    if (s.percentage >= 99.5) return _t('00:00 (ပြည့်ပြီ)', '00:00 (Full)');

    final remainingFraction = max(0.0, (100.0 - s.percentage) / 100.0);
    final remainingMah = remainingFraction * _batteryCapacityMah;
    final effectiveCurrentMa = max(150.0, s.currentMa.abs());

    final taperFactor = s.percentage >= 80.0 ? 1.65 : 1.15;
    final hours = (remainingMah / effectiveCurrentMa) * taperFactor;
    final totalMinutes = max(1, (hours * 60).round());
    final h = totalMinutes ~/ 60;
    final m = totalMinutes % 60;
    final hStr = _applyDigits(h.toString().padLeft(2, '0'));
    final mStr = _applyDigits(m.toString().padLeft(2, '0'));
    return '${hStr}h ${mStr}m';
  }

  Future<void> _openNumberSettingsDialog() async {
    int tempDecimals = _decimals;
    DigitStyle tempDigitStyle = _digitStyle;
    final capController = TextEditingController(
      text: _batteryCapacityMah.round().toString(),
    );

    final bool? saved = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              title: Text(_t('ကိန်းနှင့် ဘက်ထရီ ဆက်တင်', 'Number & Capacity Settings')),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _t('ဒသမကိန်း နေရာ (Decimals)', 'Decimal Places'),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    SegmentedButton<int>(
                      segments: [
                        ButtonSegment(value: 0, label: Text(_applyDigits('0'))),
                        ButtonSegment(value: 1, label: Text(_applyDigits('1'))),
                        ButtonSegment(value: 2, label: Text(_applyDigits('2'))),
                      ],
                      selected: {tempDecimals},
                      onSelectionChanged: (sel) {
                        setDialogState(() => tempDecimals = sel.first);
                      },
                    ),
                    const SizedBox(height: 16),
                    Text(
                      _t('ဂဏန်းပုံစံ (Digit Style)', 'Digit Style'),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ChoiceChip(
                          label: Text(_t('123 (အင်္ဂလိပ်)', '123 (Latin)')),
                          selected: tempDigitStyle == DigitStyle.latin,
                          onSelected: (_) => setDialogState(() => tempDigitStyle = DigitStyle.latin),
                        ),
                        ChoiceChip(
                          label: Text(_t('၁၂၃ (မြန်မာ)', '၁၂၃ (Burmese)')),
                          selected: tempDigitStyle == DigitStyle.burmese,
                          onSelected: (_) => setDialogState(() => tempDigitStyle = DigitStyle.burmese),
                        ),
                        ChoiceChip(
                          label: Text(_t('အလိုအလျောက်', 'Auto')),
                          selected: tempDigitStyle == DigitStyle.auto,
                          onSelected: (_) => setDialogState(() => tempDigitStyle = DigitStyle.auto),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: capController,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: _t('ဘက်ထရီ ပမာဏ (ဥပမာ 5100)', 'Battery Capacity (e.g. 5100)'),
                        suffixText: 'mAh',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(_t('မလုပ်တော့ပါ', 'Cancel')),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(_t('သိမ်းမည်', 'Save')),
                ),
              ],
            );
          },
        );
      },
    );

    if (saved == true && mounted) {
      final parsedCap = double.tryParse(capController.text.trim());
      setState(() {
        _decimals = tempDecimals;
        _digitStyle = tempDigitStyle;
        if (parsedCap != null && parsedCap >= 500 && parsedCap <= 30000) {
          _batteryCapacityMah = parsedCap;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final latest = _samples.isNotEmpty ? _samples.last : null;
    final quality = _evaluatePowerQuality();

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _t('Super Charger Monitor', 'Super Charger Monitor'),
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.tune),
            tooltip: _t('ကိန်းနှင့် ဘက်ထရီ ဆက်တင်', 'Number & Battery Settings'),
            onPressed: _openNumberSettingsDialog,
          ),
          TextButton(
            onPressed: () {
              setState(() {
                _lang = _lang == AppLang.my ? AppLang.en : AppLang.my;
              });
            },
            child: Text(
              _lang == AppLang.my ? 'EN' : 'မြန်မာ',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      body: latest == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  _lastError ?? _t('ဘက်ထရီ အချက်အလက် ဖတ်နေသည်...', 'Reading battery telemetry...'),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(14),
              children: [
                _buildHeroStatusCard(latest, quality),
                const SizedBox(height: 12),
                _buildAiAnalyzerCard(latest),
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
    final statusText = _formatStatus(s.status);
    final sourceText = _formatSource(s.source);
    final pctText = '${_fmtInt(s.percentage.round())}%';
    final tempText = '${_fmtNum(s.temperatureC, decimals: 1)} °C';
    final capText = '${_fmtInt(_batteryCapacityMah.round())} mAh';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    '$pctText  •  $statusText',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          height: 1.25,
                        ),
                  ),
                ),
                const SizedBox(width: 8),
                Chip(
                  avatar: Icon(Icons.bolt, color: quality.color, size: 18),
                  label: Text(quality.label(_lang)),
                ),
              ],
            ),
            const SizedBox(height: 10),
            _infoLine(_t('အရင်းအမြစ်', 'Source'), '$sourceText  •  $speedLabel'),
            const SizedBox(height: 4),
            _infoLine(_t('ဘက်ထရီ အပူချိန်', 'Battery Temp'), '$tempText (${thermal.label})'),
            const SizedBox(height: 4),
            _infoLine(_t('အားပြည့်ခန့်မှန်းချိန်', 'ETA to Full'), '$eta  ($capText)'),
            const SizedBox(height: 10),
            Text(
              '${_t('ဓာတ်အား အရည်အသွေး', 'Power Quality')}: ${quality.desc(_lang)}',
              style: TextStyle(color: quality.color, fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }

  Widget _infoLine(String label, String value) {
    return RichText(
      text: TextSpan(
        style: Theme.of(context).textTheme.bodyMedium,
        children: [
          TextSpan(
            text: '$label: ',
            style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w500),
          ),
          TextSpan(
            text: value,
            style: const TextStyle(color: Colors.white),
          ),
        ],
      ),
    );
  }

  Widget _buildAiAnalyzerCard(TelemetrySample s) {
    final ai = _analyzeWithAi(s);
    final scoreText = '${_applyDigits(ai.score.toString())}/${_applyDigits('100')}';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.auto_awesome, color: ai.accentColor, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _t('AI အားသွင်းလမ်းကြောင်း သုံးသပ်ချက်', 'AI Charging Path Analyzer'),
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, height: 1.3),
                  ),
                ),
                const SizedBox(width: 8),
                Chip(
                  label: Text(
                    '${_t('ရမှတ်', 'Score')}: $scoreText',
                    style: TextStyle(color: ai.accentColor, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '${_t('အဆင့်', 'Stage')}: ${ai.stage}',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(ai.diagnosis, style: TextStyle(color: ai.accentColor)),
            const SizedBox(height: 6),
            Text(
              '${_t('အကြံပြုချက်', 'Tip')}: ${ai.recommendation}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white70),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMetricsGrid(TelemetrySample s) {
    final thermal = _classifyTemperature(s.temperatureC);
    final powerText = '${_fmtNum(s.powerW, signed: true)} W';
    final currentMaText = '${_fmtNum(s.currentMa, decimals: 0, signed: true)} mA';
    final currentAText = '${_fmtNum(s.currentA, signed: true)} A';
    final voltageMvText = '${_fmtInt(s.voltageMv)} mV';
    final voltageVText = '${_fmtNum(s.voltageV)} V';
    final tempCText = '${_fmtNum(s.temperatureC, decimals: 1)} °C';
    final tempFText = '${_fmtNum(s.temperatureF, decimals: 1)} °F';

    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 1.48,
      children: [
        _metricTile(
          _t('ပါဝါ စီးဆင်းမှု', 'Power Flow'),
          powerText,
          _t('ဗို့အား × လျှပ်စီး နှုန်း', 'V × A live rate'),
          Icons.flash_on,
        ),
        _metricTile(
          _t('လျှပ်စီး (Current)', 'Current'),
          currentMaText,
          currentAText,
          Icons.speed,
        ),
        _metricTile(
          _t('ဗို့အား (Voltage)', 'Voltage'),
          voltageMvText,
          voltageVText,
          Icons.electrical_services,
        ),
        _metricTile(
          _t('ဘက်ထရီ အပူချိန်', 'Battery Temp'),
          tempCText,
          '${thermal.label} • $tempFText',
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
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.labelLarge,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(icon, size: 18, color: accentColor),
              ],
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: accentColor,
                    ),
              ),
            ),
            Text(
              subtitle,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white70),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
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
    final nowTempStr = '${_fmtNum(s.temperatureC, decimals: 1)} °C';
    final minTempStr = '${_fmtNum(minT, decimals: 1)} °C';
    final maxTempStr = '${_fmtNum(maxT, decimals: 1)} °C';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    _t('ဘက်ထရီ အပူချိန် စောင့်ကြည့်မှု', 'Battery Thermal Monitor'),
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, height: 1.3),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '$nowTempStr (${thermal.label})',
                  style: TextStyle(color: thermal.color, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(thermal.detail, style: TextStyle(color: thermal.color)),
            const SizedBox(height: 8),
            Text(
              '${_t('အနည်းဆုံး / အများဆုံး', 'Min / Max Range')}: $minTempStr  •  $maxTempStr',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white70),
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
            Text(
              _t('ပါဝါ အတက်အကျ ဂရပ် (Watts)', 'Power Trend (Watts over time)'),
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, height: 1.3),
            ),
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
            Text(
              _t('အားသွင်း မှတ်တမ်းများ', 'Charging Sessions'),
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, height: 1.3),
            ),
            const SizedBox(height: 8),
            if (_sessions.isEmpty)
              Text(
                _t(
                  'အားသွင်းမှတ်တမ်း မရှိသေးပါ။ ချာဂျာထိုးပြီး စမ်းသပ်ကြည့်ပါ။',
                  'No charging session recorded yet. Plug in charger to track.',
                ),
              )
            else
              ..._sessions.take(8).map((sess) {
                final mins = _applyDigits(sess.duration.inMinutes.toString());
                final peakStr = '${_fmtNum(sess.peakPowerW, decimals: 1)}W';
                final avgStr = '${_fmtNum(sess.avgPowerW, decimals: 1)}W';
                final startPctStr = '${_fmtInt(sess.startPct.round())}%';
                final endPctStr = '${_fmtInt(sess.endPct.round())}%';
                final maxTempStr = '${_fmtNum(sess.maxTempC, decimals: 1)}°C';

                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.history),
                  title: Text(
                    '${_formatSource(sess.source)}  •  ${_t('အမြင့်ဆုံး', 'Peak')} $peakStr  •  ${_t('ပျမ်းမျှ', 'Avg')} $avgStr',
                  ),
                  subtitle: Text(
                    '$startPctStr -> $endPctStr  |  ${mins}m  |  ${_t('အပူဆုံး', 'Max Temp')} $maxTempStr',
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
