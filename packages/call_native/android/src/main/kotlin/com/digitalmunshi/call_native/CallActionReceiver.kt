package com.digitalmunshi.call_native

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import kotlin.concurrent.thread

/**
 * The call notifications' buttons that don't open the app: Decline on an
 * incoming call, Hang up on an ongoing one. The app is told when it's
 * running; otherwise the server is called directly (a callable function is
 * an HTTPS POST with the user's ID token).
 */
class CallActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val callId = intent.getStringExtra(CallArgs.K_CALL_ID) ?: return
        when (intent.action) {
            ACTION_DECLINE -> {
                IncomingCallNotifier.cancel(context, callId)
                CallNativePlugin.stopInAppRinging()
                if (CallNativePlugin.emit(mapOf("action" to "decline", "callId" to callId))) return
                post(intent, "declineCall", callId)
            }
            ACTION_HANG_UP -> {
                if (CallNativePlugin.emit(mapOf("action" to "hangup", "callId" to callId))) return
                OngoingCallService.stop(context)
                post(intent, "endCall", callId)
            }
        }
    }

    private fun post(intent: Intent, function: String, callId: String) {
        val base = intent.getStringExtra(CallArgs.K_FUNCTIONS).orEmpty()
        val token = intent.getStringExtra(CallArgs.K_TOKEN).orEmpty()
        if (base.isEmpty() || token.isEmpty()) return
        val pending = goAsync()
        thread {
            try {
                val conn = URL("$base/$function").openConnection() as HttpURLConnection
                conn.requestMethod = "POST"
                conn.connectTimeout = 10_000
                conn.readTimeout = 10_000
                conn.doOutput = true
                conn.setRequestProperty("Content-Type", "application/json")
                conn.setRequestProperty("Authorization", "Bearer $token")
                val body = JSONObject().put("data", JSONObject().put("callId", callId)).toString()
                conn.outputStream.use { it.write(body.toByteArray()) }
                conn.responseCode // send it; the server's state is the truth either way
                conn.disconnect()
            } catch (e: Exception) {
                // Offline: the ring times out on the server and becomes missed.
            } finally {
                pending.finish()
            }
        }
    }

    companion object {
        const val ACTION_DECLINE = "com.digitalmunshi.call_native.DECLINE"
        const val ACTION_HANG_UP = "com.digitalmunshi.call_native.HANG_UP"
    }
}
