package com.example.haptic_bridge

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    companion object {
        private const val NOTIFICATION_CHANNEL =
            "com.example.haptic_bridge/notifications"
        private const val HAPTICS_CHANNEL =
            "com.example.haptic_bridge/haptics"
        private const val COMPASS_CHANNEL =
            "com.example.haptic_bridge/compass"

        private var notificationChannel: MethodChannel? = null

        /** Set when the app was opened from a room message notification. */
        private var openConnectPending = false

        /** Called by HapticNotificationListener. Ignored when the app UI is not running. */
        fun sendNotification(title: String, packageName: String, category: String = "") {
            Handler(Looper.getMainLooper()).post {
                notificationChannel?.invokeMethod(
                    "notificationReceived",
                    mapOf(
                        "title" to title,
                        "package" to packageName,
                        "category" to category
                    )
                )
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        notificationChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            NOTIFICATION_CHANNEL
        )

        notificationChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "openNotificationSettings" -> {
                    try {
                        val intent = Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SETTINGS_ERROR", e.message, null)
                    }
                }

                "takeOpenConnect" -> {
                    result.success(openConnectPending)
                    openConnectPending = false
                }

                "isNotificationAccessEnabled" -> {
                    result.success(isNotificationAccessEnabled())
                }

                // False in the public download build, which leaves the
                // listener out (see android/app/build.gradle.kts).
                "isNotificationListenerAvailable" -> {
                    val intent = Intent("android.service.notification.NotificationListenerService")
                        .setPackage(packageName)
                    result.success(packageManager.queryIntentServices(intent, 0).isNotEmpty())
                }

                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            HAPTICS_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "startSosWatch" -> {
                    val room = call.argument<String>("room")
                    if (room == null) {
                        result.success(false)
                    } else {
                        askNotificationPermission()
                        try {
                            SosWatchService.start(this, room, call.argument<String>("url"))
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("SOS_WATCH", e.message, null)
                        }
                    }
                }

                "openSms" -> {
                    try {
                        val phone = call.argument<String>("phone") ?: ""
                        val intent = Intent(
                            Intent.ACTION_SENDTO,
                            android.net.Uri.parse("smsto:" + android.net.Uri.encode(phone))
                        ).putExtra("sms_body", call.argument<String>("body") ?: "SOS")
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SMS", e.message, null)
                    }
                }

                "setRoomListening" -> {
                    SosWatchService.roomListening = call.argument<Boolean>("on") == true
                    result.success(null)
                }

                "clearMessageNotifications" -> {
                    SosWatchService.clearMessageNotifications(this)
                    result.success(null)
                }

                "stopSosWatch" -> {
                    SosWatchService.stop(this)
                    result.success(true)
                }

                "getCapabilities" -> {
                    try {
                        result.success(hapticCapabilities())
                    } catch (e: Exception) {
                        result.error("CAPABILITY_ERROR", e.message, null)
                    }
                }

                else -> result.notImplemented()
            }
        }

        registerCompass(flutterEngine)
    }

    private var compassListener: SensorEventListener? = null

    /**
     * Streams the phone's compass heading (degrees, 0 = north, clockwise) from
     * the rotation-vector sensor, at most 10 times per second. The sensor only
     * runs while Flutter is listening.
     */
    private fun registerCompass(flutterEngine: FlutterEngine) {
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, COMPASS_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    val manager = getSystemService(Context.SENSOR_SERVICE) as? SensorManager
                    val sensor = manager?.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
                        ?: manager?.getDefaultSensor(Sensor.TYPE_GEOMAGNETIC_ROTATION_VECTOR)
                    if (manager == null || sensor == null) {
                        events.error("NO_COMPASS", "This phone has no compass sensor.", null)
                        return
                    }
                    val rotation = FloatArray(9)
                    val orientation = FloatArray(3)
                    var lastSent = 0L
                    val listener = object : SensorEventListener {
                        override fun onSensorChanged(event: SensorEvent) {
                            val now = System.currentTimeMillis()
                            if (now - lastSent < 100) return
                            lastSent = now
                            SensorManager.getRotationMatrixFromVector(rotation, event.values)
                            SensorManager.getOrientation(rotation, orientation)
                            val degrees =
                                (Math.toDegrees(orientation[0].toDouble()) + 360.0) % 360.0
                            events.success(
                                mapOf("heading" to degrees, "accuracy" to event.accuracy)
                            )
                        }

                        override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
                    }
                    compassListener = listener
                    manager.registerListener(listener, sensor, SensorManager.SENSOR_DELAY_UI)
                }

                override fun onCancel(arguments: Any?) {
                    val manager = getSystemService(Context.SENSOR_SERVICE) as? SensorManager
                    compassListener?.let { manager?.unregisterListener(it) }
                    compassListener = null
                }
            })
    }

    private fun isNotificationAccessEnabled(): Boolean {
        val enabled = Settings.Secure.getString(
            contentResolver,
            "enabled_notification_listeners"
        ) ?: return false
        val mine = ComponentName(this, HapticNotificationListener::class.java)
        return enabled.split(":").any {
            ComponentName.unflattenFromString(it) == mine
        }
    }

    private fun vibrator(): Vibrator? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)
                ?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
    }

    /** Reports what the vibration hardware supports on this phone. */
    private fun hapticCapabilities(): Map<String, Any?> {
        val vibrator = vibrator()
        val hasVibrator = vibrator?.hasVibrator() ?: false
        val map = mutableMapOf<String, Any?>(
            "sdkInt" to Build.VERSION.SDK_INT,
            "manufacturer" to Build.MANUFACTURER,
            "model" to Build.MODEL,
            "hasVibrator" to hasVibrator,
            "hasAmplitudeControl" to
                (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                    (vibrator?.hasAmplitudeControl() ?: false))
        )

        map["vibratorCount"] = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)
                ?.vibratorIds?.size ?: 0
        } else {
            if (hasVibrator) 1 else 0
        }

        // Frequency control is only public on recent Android versions, so it is
        // read by reflection. Null means "not reported by this Android version".
        map["hasFrequencyControl"] = try {
            vibrator?.javaClass?.getMethod("hasFrequencyControl")
                ?.invoke(vibrator) as? Boolean
        } catch (e: Exception) {
            null
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && vibrator != null) {
            val primitives = mutableMapOf(
                "click" to VibrationEffect.Composition.PRIMITIVE_CLICK,
                "tick" to VibrationEffect.Composition.PRIMITIVE_TICK,
                "quickRise" to VibrationEffect.Composition.PRIMITIVE_QUICK_RISE,
                "slowRise" to VibrationEffect.Composition.PRIMITIVE_SLOW_RISE,
                "quickFall" to VibrationEffect.Composition.PRIMITIVE_QUICK_FALL
            )
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                primitives["thud"] = VibrationEffect.Composition.PRIMITIVE_THUD
                primitives["spin"] = VibrationEffect.Composition.PRIMITIVE_SPIN
                primitives["lowTick"] = VibrationEffect.Composition.PRIMITIVE_LOW_TICK
            }
            map["primitives"] = primitives.mapValues { (_, id) ->
                vibrator.areAllPrimitivesSupported(id)
            }
        }
        return map
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        if (intent?.getBooleanExtra(SosWatchService.EXTRA_OPEN_CONNECT, false) == true) {
            openConnectPending = true
        }
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.getBooleanExtra(SosWatchService.EXTRA_OPEN_CONNECT, false)) {
            notificationChannel?.invokeMethod("openConnect", null)
        }
    }

    override fun onResume() {
        super.onResume()
        SosWatchService.appVisible = true
    }

    override fun onPause() {
        SosWatchService.appVisible = false
        super.onPause()
    }

    private fun askNotificationPermission() {
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) !=
            android.content.pm.PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 7)
        }
    }

    override fun onDestroy() {
        notificationChannel = null
        compassListener?.let {
            (getSystemService(Context.SENSOR_SERVICE) as? SensorManager)?.unregisterListener(it)
        }
        compassListener = null
        super.onDestroy()
    }
}
