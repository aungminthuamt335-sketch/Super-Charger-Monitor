package com.example.super_monitor

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Color
import android.os.BatteryManager
import android.widget.RemoteViews
import androidx.annotation.NonNull
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Locale
import kotlin.math.abs

internal object TelemetryReader {
    fun read(context: Context): Map<String, Any> {
        val batteryManager = context.getSystemService(Context.BATTERY_SERVICE) as BatteryManager
        val intent = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))

        val level = intent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = intent?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
        val percentage = if (level >= 0 && scale > 0) ((level * 100.0) / scale).toInt() else 0

        val voltageMv = intent?.getIntExtra(BatteryManager.EXTRA_VOLTAGE, 0) ?: 0
        val tempTenthsC = intent?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0) ?: 0
        val tempC = tempTenthsC / 10.0

        val status = intent?.getIntExtra(BatteryManager.EXTRA_STATUS, BatteryManager.BATTERY_STATUS_UNKNOWN)
            ?: BatteryManager.BATTERY_STATUS_UNKNOWN
        val plugged = intent?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0

        val rawCurrent = batteryManager.getIntProperty(BatteryManager.BATTERY_PROPERTY_CURRENT_NOW)
        val currentMa = normalizeCurrentToMa(rawCurrent, status)

        val chargeCounterUah = batteryManager.getIntProperty(BatteryManager.BATTERY_PROPERTY_CHARGE_COUNTER)
        val capacityPct = batteryManager.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)

        return mapOf(
            "percentage" to percentage,
            "voltageMv" to voltageMv,
            "currentMa" to currentMa,
            "temperatureC" to tempC,
            "status" to statusLabel(status),
            "isCharging" to (status == BatteryManager.BATTERY_STATUS_CHARGING || status == BatteryManager.BATTERY_STATUS_FULL),
            "source" to pluggedLabel(plugged),
            "chargeCounterMah" to if (chargeCounterUah != Int.MIN_VALUE && chargeCounterUah > 0) chargeCounterUah / 1000.0 else -1.0,
            "capacityReported" to if (capacityPct != Int.MIN_VALUE) capacityPct else -1,
            "timestampMs" to System.currentTimeMillis()
        )
    }

    private fun normalizeCurrentToMa(raw: Int, status: Int): Double {
        if (raw == Int.MIN_VALUE || raw == 0) return 0.0
        var ma = raw.toDouble()
        if (abs(ma) >= 20000.0) {
            ma /= 1000.0
        }
        if (status == BatteryManager.BATTERY_STATUS_CHARGING && ma < 0) {
            ma = abs(ma)
        } else if (status == BatteryManager.BATTERY_STATUS_DISCHARGING && ma > 0) {
            ma = -ma
        }
        return ma
    }

    private fun statusLabel(status: Int): String = when (status) {
        BatteryManager.BATTERY_STATUS_CHARGING -> "Charging"
        BatteryManager.BATTERY_STATUS_FULL -> "Full"
        BatteryManager.BATTERY_STATUS_DISCHARGING -> "Discharging"
        BatteryManager.BATTERY_STATUS_NOT_CHARGING -> "Not Charging"
        else -> "Unknown"
    }

    private fun pluggedLabel(plugged: Int): String = when (plugged) {
        BatteryManager.BATTERY_PLUGGED_AC -> "AC Adapter"
        BatteryManager.BATTERY_PLUGGED_USB -> "USB Port"
        BatteryManager.BATTERY_PLUGGED_WIRELESS -> "Wireless"
        else -> "Unplugged"
    }
}

class ChargerHomeWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (appWidgetId in appWidgetIds) {
            updatingWidget(context, appWidgetManager, appWidgetId)
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == ACTION_REFRESH_WIDGET || intent.action == Intent.ACTION_BATTERY_CHANGED) {
            val mgr = AppWidgetManager.getInstance(context)
            val ids = mgr.getAppWidgetIds(ComponentName(context, ChargerHomeWidgetProvider::class.java))
            if (ids.isNotEmpty()) {
                onUpdate(context, mgr, ids)
            }
        }
    }

    companion object {
        const val ACTION_REFRESH_WIDGET = "com.example.super_monitor.ACTION_REFRESH_WIDGET"

        fun speedLabel(isCharging: Boolean, powerW: Double): String {
            if (!isCharging) return "Discharging"
            if (powerW >= 45.0) return "Ultra Fast"
            if (powerW >= 25.0) return "Turbo Fast"
            if (powerW >= 10.0) return "Fast Charge"
            if (powerW >= 4.5) return "Standard"
            return "Slow Charge"
        }

        fun updatingWidget(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetId: Int
        ) {
            val data = TelemetryReader.read(context)
            val pct = (data["percentage"] as? Int) ?: 0
            val status = (data["status"] as? String) ?: "Unplugged"
            val source = (data["source"] as? String) ?: "Unplugged"
            val isCharging = (data["isCharging"] as? Boolean) ?: false
            val voltageMv = (data["voltageMv"] as? Int) ?: 0
            val currentMa = (data["currentMa"] as? Double) ?: 0.0
            val tempC = (data["temperatureC"] as? Double) ?: 0.0

            val voltageV = voltageMv / 1000.0
            val currentA = currentMa / 1000.0
            val powerW = voltageV * currentA
            val speed = speedLabel(isCharging, powerW)

            val views = RemoteViews(context.packageName, R.layout.charger_widget)
            views.setTextViewText(
                R.id.widget_pct_status,
                String.format(Locale.US, "%d%% · %s", pct, status)
            )
            views.setTextViewText(
                R.id.widget_power,
                String.format(Locale.US, "%.2f W", powerW)
            )
            views.setTextViewTextColor(
                R.id.widget_power,
                if (powerW >= 0.0) Color.parseColor("#34D399") else Color.parseColor("#F87171")
            )
            views.setTextViewText(
                R.id.widget_source_speed,
                String.format(Locale.US, "%s · %s", source, speed)
            )
            views.setTextViewText(
                R.id.widget_voltage_line,
                String.format(Locale.US, "Voltage: %d mV (%.2f V)", voltageMv, voltageV)
            )
            views.setTextViewText(
                R.id.widget_details,
                String.format(Locale.US, "Current: %.0f mA · Temp: %.1f °C", currentMa, tempC)
            )

            val refreshIntent = Intent(context, ChargerHomeWidgetProvider::class.java).apply {
                action = ACTION_REFRESH_WIDGET
            }
            val pendingIntent = PendingIntent.getBroadcast(
                context,
                appWidgetId,
                refreshIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.widget_root, pendingIntent)

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}

class MainActivity : FlutterActivity() {
    private val channelName = "com.example.super_monitor/battery"

    override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                if (call.method == "getBatteryTelemetry") {
                    try {
                        result.success(TelemetryReader.read(this))
                    } catch (e: Exception) {
                        result.error("TELEMETRY_ERROR", e.message, null)
                    }
                } else {
                    result.notImplemented()
                }
            }
    }
}
