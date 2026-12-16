package com.digitalmunshi.call_native

import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.Person
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/**
 * Keeps a call going with the screen off or the app in the background: a
 * phoneCall + microphone foreground service, shown as Android's ongoing
 * call notification ("Sara · 02:14", Hang up). Started while the app is in
 * front (Android only lets the microphone run in the background then).
 */
class OngoingCallService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }
        IncomingCallNotifier.ensureChannels(this)
        val name = intent?.getStringExtra(EXTRA_NAME).orEmpty().ifBlank { "Call" }
        val status = intent?.getStringExtra(EXTRA_STATUS).orEmpty()
        val since = intent?.getLongExtra(EXTRA_SINCE, 0L) ?: 0L
        val callId = intent?.getStringExtra(EXTRA_CALL_ID).orEmpty()
        val person = Person.Builder().setName(name).setImportant(true).build()
        val hangUp = PendingIntent.getBroadcast(
            this,
            NOTIFICATION_ID + 1,
            Intent(this, CallActionReceiver::class.java)
                .setAction(CallActionReceiver.ACTION_HANG_UP)
                .putExtra(CallArgs.K_CALL_ID, callId)
                .putExtra(CallArgs.K_FUNCTIONS, intent?.getStringExtra(CallArgs.K_FUNCTIONS))
                .putExtra(CallArgs.K_TOKEN, intent?.getStringExtra(CallArgs.K_TOKEN)),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val open = packageManager.getLaunchIntentForPackage(packageName)?.let {
            it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            PendingIntent.getActivity(this, NOTIFICATION_ID, it, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }
        val builder = NotificationCompat.Builder(this, IncomingCallNotifier.CHANNEL_ONGOING)
            .setSmallIcon(IncomingCallNotifier.smallIcon(this))
            .setContentTitle(name)
            .setContentText(status)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(open)
            .setStyle(NotificationCompat.CallStyle.forOngoingCall(person, hangUp))
        if (since > 0) builder.setWhen(since).setUsesChronometer(true).setShowWhen(true)

        val types = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
        } else {
            0
        }
        try {
            ServiceCompat.startForeground(this, NOTIFICATION_ID, builder.build(), types)
        } catch (e: Exception) {
            // Not allowed now (e.g. started from the background): the call
            // still works while the app is open.
            stopSelf()
        }
        return START_NOT_STICKY
    }

    /** The app was swiped away: the call goes with it (the server ends it). */
    override fun onTaskRemoved(rootIntent: Intent?) {
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    companion object {
        const val NOTIFICATION_ID = 0x6B00_0001
        private const val ACTION_STOP = "call_native.stop"
        private const val EXTRA_NAME = "call_native.name"
        private const val EXTRA_STATUS = "call_native.status"
        private const val EXTRA_SINCE = "call_native.since"
        private const val EXTRA_CALL_ID = CallArgs.K_CALL_ID

        /** Starts or updates the ongoing call. [since]: talking since (ms), or 0. */
        fun start(context: Context, args: Map<*, *>) {
            val intent = Intent(context, OngoingCallService::class.java)
                .putExtra(EXTRA_CALL_ID, args["callId"] as? String)
                .putExtra(EXTRA_NAME, args["name"] as? String)
                .putExtra(EXTRA_STATUS, args["status"] as? String)
                .putExtra(EXTRA_SINCE, (args["since"] as? Number)?.toLong() ?: 0L)
                .putExtra(CallArgs.K_FUNCTIONS, args["functionsBase"] as? String)
                .putExtra(CallArgs.K_TOKEN, args["idToken"] as? String)
            ContextCompat.startForegroundService(context, intent)
        }

        fun stop(context: Context) {
            try {
                context.startService(Intent(context, OngoingCallService::class.java).setAction(ACTION_STOP))
            } catch (e: Exception) {
                // Not running, and can't be started from the background.
            }
        }
    }
}
