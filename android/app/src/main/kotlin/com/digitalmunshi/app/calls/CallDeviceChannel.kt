package com.digitalmunshi.app.calls

import android.app.Activity
import android.content.Context
import android.os.PowerManager
import android.view.WindowManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * The phone during a call (lib/services/calls/call_device.dart): keeps the
 * call screen on, and turns the screen off while it's held to the ear
 * (proximity sensor), only while the sound is on the earpiece.
 */
class CallDeviceChannel(private val activity: Activity) {
    private var proximity: PowerManager.WakeLock? = null

    fun register(engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "update" -> {
                        update(
                            inCall = call.argument<Boolean>("inCall") ?: false,
                            nearEar = call.argument<Boolean>("proximity") ?: false,
                        )
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun update(inCall: Boolean, nearEar: Boolean) {
        activity.runOnUiThread {
            if (inCall) {
                activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            } else {
                activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
        }
        setProximity(inCall && nearEar)
    }

    private fun setProximity(on: Boolean) {
        val lock = proximity ?: run {
            val pm = activity.getSystemService(Context.POWER_SERVICE) as PowerManager
            if (!pm.isWakeLockLevelSupported(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK)) return
            pm.newWakeLock(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK, "DigitalMunshi:call")
                .also { it.setReferenceCounted(false); proximity = it }
        }
        if (on && !lock.isHeld) {
            // Released by the call ending at the latest; the timeout is a
            // safety net for a call that never told us it ended.
            lock.acquire(4 * 60 * 60 * 1000L)
        } else if (!on && lock.isHeld) {
            // Wait until the phone leaves the ear before the screen comes on.
            lock.release(PowerManager.RELEASE_FLAG_WAIT_FOR_NO_PROXIMITY)
        }
    }

    /** The activity is going: never leave the screen locked off. */
    fun dispose() {
        proximity?.let { if (it.isHeld) it.release() }
        proximity = null
    }

    companion object {
        const val CHANNEL = "digital_munshi/call_device"
    }
}
