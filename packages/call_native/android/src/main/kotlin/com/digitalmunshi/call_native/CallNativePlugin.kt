package com.digitalmunshi.call_native

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry

/**
 * Android side of calls (lib/services/calls/call_native.dart). Registered
 * in every Flutter engine, so the background isolate that receives a ring
 * push with the app closed can ring too.
 *
 * Events to the app (only the engine with the app's screen): the app was
 * opened to show or answer a call, and the Decline / Hang up buttons.
 */
class CallNativePlugin : FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware,
    PluginRegistry.NewIntentListener, EventChannel.StreamHandler {

    private lateinit var context: Context
    private lateinit var methods: MethodChannel
    private lateinit var events: EventChannel
    private var activity: Activity? = null
    private var binding: ActivityPluginBinding? = null
    private var sink: EventChannel.EventSink? = null
    private var proximity: PowerManager.WakeLock? = null

    /** The app was opened for a call before Dart was listening. */
    private var launchAction: Map<String, Any>? = null

    override fun onAttachedToEngine(b: FlutterPlugin.FlutterPluginBinding) {
        context = b.applicationContext
        methods = MethodChannel(b.binaryMessenger, "call_native")
        methods.setMethodCallHandler(this)
        events = EventChannel(b.binaryMessenger, "call_native/events")
        events.setStreamHandler(this)
        IncomingCallNotifier.ensureChannels(context)
    }

    override fun onDetachedFromEngine(b: FlutterPlugin.FlutterPluginBinding) {
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        watchingCalls = false
        main.removeCallbacks(phoneCallCheck)
    }

    // ------------------------------------------------------------ methods

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "showIncoming" -> {
                val args = CallArgs.fromMap(call.arguments as Map<*, *>)
                if (args != null) IncomingCallNotifier.show(context, args)
                result.success(null)
            }
            "cancelIncoming" -> {
                (call.argument<String>("callId"))?.let { IncomingCallNotifier.cancel(context, it) }
                stopInAppRinging()
                result.success(null)
            }
            "ringInApp" -> {
                main.post { ringer(context).start() }
                result.success(null)
            }
            "startOngoing" -> {
                try {
                    OngoingCallService.start(context, call.arguments as Map<*, *>)
                    result.success(true)
                } catch (e: Exception) {
                    result.success(false)
                }
            }
            "stopOngoing" -> {
                OngoingCallService.stop(context)
                result.success(null)
            }
            "canUseFullScreenIntent" -> result.success(IncomingCallNotifier.canUseFullScreen(context))
            "openFullScreenIntentSettings" -> {
                openFullScreenSettings()
                result.success(null)
            }
            "isOnPhoneCall" -> {
                val mode = context.getSystemService(AudioManager::class.java).mode
                result.success(
                    mode == AudioManager.MODE_IN_CALL ||
                        mode == AudioManager.MODE_IN_COMMUNICATION ||
                        mode == AudioManager.MODE_RINGTONE,
                )
            }
            "updateDevice" -> {
                updateDevice(
                    inCall = call.argument<Boolean>("inCall") ?: false,
                    nearEar = call.argument<Boolean>("proximity") ?: false,
                    onLockScreen = call.argument<Boolean>("onLockScreen") ?: false,
                )
                result.success(null)
            }
            "takeLaunchAction" -> {
                result.success(launchAction)
                launchAction = null
            }
            else -> result.notImplemented()
        }
    }

    private fun openFullScreenSettings() {
        if (Build.VERSION.SDK_INT < 34) return
        val intent = Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT)
            .setData(Uri.parse("package:${context.packageName}"))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            (activity ?: context).startActivity(intent)
        } catch (e: Exception) {
            // Older ROMs without the screen.
        }
    }

    // ------------------------------------------------------------ device

    /**
     * During a call: keep the screen on, turn it off at the ear (earpiece
     * only), and show the call over the lock screen.
     */
    private fun updateDevice(inCall: Boolean, nearEar: Boolean, onLockScreen: Boolean) {
        val a = activity
        a?.runOnUiThread {
            if (inCall) {
                a.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            } else {
                a.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
            showOnLockScreen(a, onLockScreen)
        }
        setProximity(inCall && nearEar)
        watchPhoneCalls(inCall)
    }

    /**
     * While our call is on, a normal phone call being answered (the audio
     * mode turns to MODE_IN_CALL; ours is MODE_IN_COMMUNICATION) is sent to
     * the app, which ends our call. Polled: the mode listener needs API 31,
     * and the call-state listener needs READ_PHONE_STATE.
     */
    private var watchingCalls = false
    private val phoneCallCheck = object : Runnable {
        override fun run() {
            if (!watchingCalls) return
            val mode = context.getSystemService(AudioManager::class.java).mode
            if (mode == AudioManager.MODE_IN_CALL) {
                watchingCalls = false
                sink?.success(mapOf("action" to "phonecall"))
                return
            }
            main.postDelayed(this, 1000)
        }
    }

    private fun watchPhoneCalls(on: Boolean) {
        main.post {
            if (on == watchingCalls) return@post
            watchingCalls = on
            main.removeCallbacks(phoneCallCheck)
            if (on) main.postDelayed(phoneCallCheck, 1000)
        }
    }

    private fun showOnLockScreen(a: Activity, on: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            a.setShowWhenLocked(on)
            a.setTurnScreenOn(on)
        } else {
            @Suppress("DEPRECATION")
            val flags = WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            if (on) a.window.addFlags(flags) else a.window.clearFlags(flags)
        }
    }

    private fun setProximity(on: Boolean) {
        val lock = proximity ?: run {
            val pm = context.getSystemService(PowerManager::class.java)
            if (!pm.isWakeLockLevelSupported(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK)) return
            pm.newWakeLock(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK, "DigitalMunshi:call")
                .also { it.setReferenceCounted(false); proximity = it }
        }
        if (on && !lock.isHeld) {
            lock.acquire(4 * 60 * 60 * 1000L) // released when the call ends
        } else if (!on && lock.isHeld) {
            lock.release(PowerManager.RELEASE_FLAG_WAIT_FOR_NO_PROXIMITY)
        }
    }

    // ------------------------------------------------------------ launches

    /** The app was opened from a call notification ([CallArgs.K_ACTION]). */
    private fun handleIntent(intent: Intent?): Boolean {
        val action = intent?.getStringExtra(CallArgs.K_ACTION) ?: return false
        val args = CallArgs.fromIntent(intent) ?: return false
        // Handled once: a later recreation of the screen must not re-ring.
        intent.removeExtra(CallArgs.K_ACTION)
        if (action == CallArgs.ACTION_ANSWER) {
            IncomingCallNotifier.cancel(context, args.callId)
        }
        activity?.let { showOnLockScreen(it, true) }
        val event = args.toMap(action)
        val s = sink
        if (s != null) s.success(event) else launchAction = event
        return true
    }

    override fun onNewIntent(intent: Intent): Boolean = handleIntent(intent)

    override fun onAttachedToActivity(b: ActivityPluginBinding) {
        activity = b.activity
        binding = b
        b.addOnNewIntentListener(this)
        if (sink != null) appPlugin = this
        handleIntent(b.activity.intent)
    }

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()

    override fun onReattachedToActivityForConfigChanges(b: ActivityPluginBinding) {
        activity = b.activity
        binding = b
        b.addOnNewIntentListener(this)
        if (sink != null) appPlugin = this
    }

    override fun onDetachedFromActivity() {
        binding?.removeOnNewIntentListener(this)
        binding = null
        activity = null
        proximity?.let { if (it.isHeld) it.release() }
        proximity = null
        if (appPlugin === this) appPlugin = null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
        // Only the engine with the app's screen takes button presses.
        if (activity != null) appPlugin = this
        launchAction?.let { events.success(it); launchAction = null }
    }

    override fun onCancel(arguments: Any?) {
        sink = null
        if (appPlugin === this) appPlugin = null
    }

    companion object {
        private val main = Handler(Looper.getMainLooper())
        private var appPlugin: CallNativePlugin? = null
        private var inAppRinger: InAppRinger? = null

        private fun ringer(context: Context): InAppRinger =
            inAppRinger ?: InAppRinger(context.applicationContext).also { inAppRinger = it }

        fun stopInAppRinging() {
            main.post { inAppRinger?.stop() }
        }

        /** Hands [event] to the running app; false when it isn't listening. */
        fun emit(event: Map<String, Any>): Boolean {
            val plugin = appPlugin ?: return false
            val s = plugin.sink ?: return false
            main.post { s.success(event) }
            return true
        }
    }
}
