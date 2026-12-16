package com.digitalmunshi.call_native

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.Person

/**
 * The incoming call: Android's call notification (Answer / Decline) with a
 * full-screen intent, so it rings over the lock screen and with the app
 * closed. Where Android 14+ refuses full screen, the same notification
 * shows as a heads-up. Its channel plays the phone's ringtone, looping
 * until it's answered, declined or removed; silent mode and Do Not Disturb
 * apply as for any call.
 */
object IncomingCallNotifier {
    const val CHANNEL_INCOMING = "calls_incoming"
    const val CHANNEL_ONGOING = "calls_ongoing"

    fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(CHANNEL_INCOMING) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_INCOMING, "Incoming calls", NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "Rings when someone calls you"
                    setSound(
                        RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE),
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                            .build(),
                    )
                    enableVibration(true)
                    vibrationPattern = longArrayOf(0, 1000, 1000)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                },
            )
        }
        if (nm.getNotificationChannel(CHANNEL_ONGOING) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ONGOING, "Ongoing calls", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Shows while you're in a call"
                    setSound(null, null)
                    enableVibration(false)
                },
            )
        }
    }

    /** May this app ring full screen (Android 14+ asks the user)? */
    fun canUseFullScreen(context: Context): Boolean =
        Build.VERSION.SDK_INT < 34 ||
            context.getSystemService(NotificationManager::class.java).canUseFullScreenIntent()

    fun smallIcon(context: Context): Int {
        val id = context.resources.getIdentifier("ic_stat_notification", "drawable", context.packageName)
        return if (id != 0) id else android.R.drawable.sym_call_incoming
    }

    /** Opens the app on the call ([action]: show it, or answer it). */
    fun launchIntent(context: Context, args: CallArgs, action: String): PendingIntent {
        val intent = (context.packageManager.getLaunchIntentForPackage(context.packageName) ?: Intent())
            .apply {
                setPackage(context.packageName)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                putExtras(args.toBundle())
                putExtra(CallArgs.K_ACTION, action)
            }
        val code = args.notificationId + if (action == CallArgs.ACTION_ANSWER) 1 else 0
        return PendingIntent.getActivity(
            context, code, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    fun show(context: Context, args: CallArgs) {
        ensureChannels(context)
        val left = args.ringUntil - System.currentTimeMillis()
        if (left <= 0) return
        val caller = Person.Builder()
            .setName(args.callerName.ifBlank { "Someone" })
            .setKey(args.callerId)
            .setImportant(true)
            .build()
        val decline = PendingIntent.getBroadcast(
            context,
            args.notificationId + 2,
            Intent(context, CallActionReceiver::class.java)
                .setAction(CallActionReceiver.ACTION_DECLINE)
                .putExtras(args.toBundle()),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = NotificationCompat.Builder(context, CHANNEL_INCOMING)
            .setSmallIcon(smallIcon(context))
            .setContentTitle(args.callerName.ifBlank { "Incoming call" })
            .setContentText("Incoming voice call")
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setAutoCancel(false)
            // Stops ringing when the ring is over, even if no push says so.
            .setTimeoutAfter(left)
            .setContentIntent(launchIntent(context, args, CallArgs.ACTION_SHOW))
            .setFullScreenIntent(launchIntent(context, args, CallArgs.ACTION_SHOW), true)
            .setStyle(
                NotificationCompat.CallStyle.forIncomingCall(
                    caller, decline, launchIntent(context, args, CallArgs.ACTION_ANSWER),
                ),
            )
            .addPerson(caller)
            .build()
        // The ringtone loops until the notification goes.
        notification.flags = notification.flags or Notification.FLAG_INSISTENT
        try {
            NotificationManagerCompat.from(context).notify(args.notificationId, notification)
        } catch (e: SecurityException) {
            // Notifications are off for the app: nothing can ring.
        }
    }

    fun cancel(context: Context, callId: String) {
        NotificationManagerCompat.from(context).cancel(CallArgs.idFor(callId))
    }
}
