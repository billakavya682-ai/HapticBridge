package com.example.haptic_bridge

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.os.Build
import android.os.IBinder
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.util.Log
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.database.ChildEventListener
import com.google.firebase.database.DataSnapshot
import com.google.firebase.database.DatabaseError
import com.google.firebase.database.DatabaseReference
import com.google.firebase.database.FirebaseDatabase
import com.google.firebase.database.Query
import com.google.firebase.database.ServerValue

/**
 * Emergency room watcher. Keeps listening to the saved room while the app is
 * closed or in the background, and vibrates + notifies when an SOS
 * (HapticLang urgency E) arrives. While the app is on screen, Flutter plays
 * messages itself, so this service stays quiet.
 */
class SosWatchService : Service() {

    companion object {
        private const val TAG = "SosWatch"
        private const val CHANNEL_ROOM = "hb_room"
        private const val CHANNEL_SOS = "hb_sos"
        private const val CHANNEL_MSG = "hb_msg"
        const val EXTRA_OPEN_CONNECT = "open_connect"
        private const val ONGOING_ID = 41
        private const val PREFS = "hb_sos_watch"

        /** True while MainActivity is on screen. */
        @Volatile
        var appVisible = false

        /** True while the Flutter Connect screen is connected and playing messages. */
        @Volatile
        var roomListening = false

        /** Flutter plays it itself only when on screen and connected. */
        val flutterPlays get() = appVisible && roomListening

        fun start(context: Context, room: String, databaseUrl: String?) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putString("room", room)
                .putString("url", databaseUrl)
                .apply()
            val intent = Intent(context, SosWatchService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        /** Removes message notifications once the chat has been seen. */
        fun clearMessageNotifications(context: Context) {
            if (Build.VERSION.SDK_INT < 26) return
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            for (n in nm.activeNotifications) {
                if (n.notification.channelId == CHANNEL_MSG) nm.cancel(n.id)
            }
        }

        fun stop(context: Context) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .remove("room").apply()
            context.stopService(Intent(context, SosWatchService::class.java))
        }
    }

    private var roomRef: DatabaseReference? = null
    private var query: Query? = null
    private var listener: ChildEventListener? = null
    private var watchingRoom: String? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val prefs = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val room = prefs.getString("room", null)
        createChannels()
        val ongoing = ongoingNotification(room ?: "")
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(
                ONGOING_ID, ongoing,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_REMOTE_MESSAGING
            )
        } else {
            startForeground(ONGOING_ID, ongoing)
        }
        if (room == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (room != watchingRoom) watch(room, prefs.getString("url", null))
        return START_STICKY
    }

    private fun watch(room: String, url: String?) {
        detach()
        watchingRoom = room
        val auth = FirebaseAuth.getInstance()
        val user = auth.currentUser
        if (user != null) {
            attach(room, url, user.uid)
        } else {
            auth.signInAnonymously()
                .addOnSuccessListener { attach(room, url, it.user?.uid ?: return@addOnSuccessListener) }
                .addOnFailureListener { Log.w(TAG, "Sign-in failed", it) }
        }
    }

    private fun attach(room: String, url: String?, uid: String) {
        val db = try {
            if (url.isNullOrEmpty()) FirebaseDatabase.getInstance()
            else FirebaseDatabase.getInstance(url)
        } catch (e: Exception) {
            Log.w(TAG, "Database unavailable", e)
            return
        }
        val ref = db.getReference("rooms/$room")
        roomRef = ref
        // Last 10 minutes too, so an SOS sent just before the service started
        // is still felt (the receipt check below stops repeats).
        val since = (System.currentTimeMillis() - 10 * 60 * 1000).toDouble()
        val q = ref.child("messages").orderByChild("timestamp").startAt(since)
        val l = object : ChildEventListener {
            override fun onChildAdded(snapshot: DataSnapshot, previousChildName: String?) =
                onMessage(snapshot, uid)

            override fun onChildChanged(snapshot: DataSnapshot, previousChildName: String?) {}
            override fun onChildRemoved(snapshot: DataSnapshot) {}
            override fun onChildMoved(snapshot: DataSnapshot, previousChildName: String?) {}
            override fun onCancelled(error: DatabaseError) {
                Log.w(TAG, "Listen cancelled: ${error.message}")
            }
        }
        q.addChildEventListener(l)
        query = q
        listener = l
    }

    private fun onMessage(snapshot: DataSnapshot, uid: String) {
        val key = snapshot.key ?: return
        val code = snapshot.child("code").getValue(String::class.java) ?: return
        if (snapshot.child("senderId").getValue(String::class.java) == uid) return
        if (!code.contains("|URG:E")) {
            onChatMessage(snapshot, key, uid)
            return
        }
        // On screen and connected, Flutter plays and acknowledges it.
        if (flutterPlays) return
        val text = snapshot.child("text").getValue(String::class.java) ?: ""
        val ack = roomRef?.child("acks/$key/$uid") ?: return
        ack.get().addOnSuccessListener { existing ->
            if (existing.exists() || flutterPlays) return@addOnSuccessListener
            ack.setValue(ServerValue.TIMESTAMP)
            alert(text)
        }
    }

    /**
     * Ordinary message: a notification like a chat app, unless the app is on
     * screen. If the app is not running at all, this service also vibrates
     * and sends the "felt" receipt.
     */
    private fun onChatMessage(snapshot: DataSnapshot, key: String, uid: String) {
        if (appVisible) return
        val ts = snapshot.child("timestamp").getValue(Long::class.java) ?: return
        val prefs = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val last = prefs.getLong("lastNotified", System.currentTimeMillis() - 10 * 60 * 1000)
        if (ts <= last) return
        prefs.edit().putLong("lastNotified", ts).apply()
        val text = snapshot.child("text").getValue(String::class.java) ?: ""
        val ref = roomRef ?: return
        ref.child("acks/seen_$key/$uid").get().addOnSuccessListener { seen ->
            if (seen.exists() || appVisible) return@addOnSuccessListener
            notifyMessage(key, text)
            if (!roomListening) {
                val felt = ref.child("acks/$key/$uid")
                felt.get().addOnSuccessListener { f ->
                    if (!f.exists()) {
                        felt.setValue(ServerValue.TIMESTAMP)
                        vibrateMessage()
                    }
                }
            }
        }
    }

    private fun openConnectIntent(requestCode: Int): PendingIntent = PendingIntent.getActivity(
        this, requestCode,
        Intent(this, MainActivity::class.java)
            .putExtra(EXTRA_OPEN_CONNECT, true)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )

    private fun notifyMessage(key: String, text: String) {
        val n = builder(CHANNEL_MSG)
            .setSmallIcon(android.R.drawable.stat_notify_chat)
            .setContentTitle("New message in room $watchingRoom")
            .setContentText(if (text.isEmpty()) "HapticLang message" else text)
            .setContentIntent(openConnectIntent(2))
            .setAutoCancel(true)
            .setCategory(Notification.CATEGORY_MESSAGE)
            .build()
        try {
            notificationManager().notify(key.hashCode(), n)
        } catch (e: SecurityException) {
            Log.w(TAG, "Notification permission missing", e)
        }
    }

    private fun vibrateMessage() {
        val vibrator = if (Build.VERSION.SDK_INT >= 31) {
            (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
        }
        val timings = longArrayOf(0, 120, 120, 120)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vibrator.vibrate(VibrationEffect.createWaveform(timings, -1))
        } else {
            @Suppress("DEPRECATION")
            vibrator.vibrate(timings, -1)
        }
    }

    private fun alert(text: String) {
        vibrateEmergency()
        val open = openConnectIntent(0)
        val body = if (text.isEmpty()) "Someone in room $watchingRoom needs help."
        else "Room $watchingRoom: $text"
        val n = builder(CHANNEL_SOS)
            .setSmallIcon(android.R.drawable.stat_sys_warning)
            .setContentTitle("SOS received")
            .setContentText(body)
            .setContentIntent(open)
            .setAutoCancel(true)
            .setCategory(Notification.CATEGORY_ALARM)
            .build()
        try {
            notificationManager().notify(System.currentTimeMillis().toInt(), n)
        } catch (e: SecurityException) {
            Log.w(TAG, "Notification permission missing", e)
        }
    }

    /** HapticLang emergency: long pulse + rapid burst of five, three times. */
    private fun vibrateEmergency() {
        val one = longArrayOf(500, 150, 90, 70, 90, 70, 90, 70, 90, 70, 90, 450)
        val timings = LongArray(1 + one.size * 3)
        for (r in 0 until 3) one.copyInto(timings, 1 + r * one.size)
        val vibrator = if (Build.VERSION.SDK_INT >= 31) {
            (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
        }
        val attrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ALARM)
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            @Suppress("DEPRECATION")
            vibrator.vibrate(VibrationEffect.createWaveform(timings, -1), attrs)
        } else {
            @Suppress("DEPRECATION")
            vibrator.vibrate(timings, -1, attrs)
        }
    }

    private fun ongoingNotification(room: String): Notification {
        val open = PendingIntent.getActivity(
            this, 1, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE
        )
        return builder(CHANNEL_ROOM)
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle("Emergency room $room is on")
            .setContentText("You will feel an SOS even when the app is closed.")
            .setContentIntent(open)
            .setOngoing(true)
            .build()
    }

    private fun builder(channel: String): Notification.Builder =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(this, channel)
        else @Suppress("DEPRECATION") Notification.Builder(this)

    private fun notificationManager() =
        getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    private fun createChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = notificationManager()
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_ROOM, "Emergency room", NotificationManager.IMPORTANCE_MIN)
        )
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_SOS, "SOS alerts", NotificationManager.IMPORTANCE_HIGH).apply {
                // The service plays the HapticLang emergency pattern itself.
                enableVibration(false)
            }
        )
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_MSG, "Room messages", NotificationManager.IMPORTANCE_HIGH).apply {
                // The app plays the HapticLang pattern itself.
                enableVibration(false)
            }
        )
    }

    private fun detach() {
        listener?.let { query?.removeEventListener(it) }
        listener = null
        query = null
        roomRef = null
        watchingRoom = null
    }

    override fun onDestroy() {
        detach()
        super.onDestroy()
    }
}
