package com.digitalmunshi.call_native

import android.content.Intent
import android.os.Bundle

/**
 * One incoming call, as the ring push described it. [functionsBase] and
 * [idToken] let a notification button tell the server without the app
 * (decline from the lock screen): the token lives an hour, a ring 30 s.
 */
data class CallArgs(
    val callId: String,
    val chatId: String,
    val callerId: String,
    val callerName: String,
    val callType: String,
    val ringUntil: Long,
    val functionsBase: String,
    val idToken: String,
) {
    fun toBundle(): Bundle = Bundle().apply {
        putString(K_CALL_ID, callId)
        putString(K_CHAT_ID, chatId)
        putString(K_CALLER_ID, callerId)
        putString(K_CALLER_NAME, callerName)
        putString(K_CALL_TYPE, callType)
        putLong(K_RING_UNTIL, ringUntil)
        putString(K_FUNCTIONS, functionsBase)
        putString(K_TOKEN, idToken)
    }

    /** What Dart gets back (never the token). */
    fun toMap(action: String): Map<String, Any> = mapOf(
        "action" to action,
        "callId" to callId,
        "chatId" to chatId,
        "callerId" to callerId,
        "callerName" to callerName,
        "callType" to callType,
        "ringUntil" to ringUntil,
    )

    /** Notification ids for this call's ring. */
    val notificationId: Int get() = idFor(callId)

    companion object {
        const val K_CALL_ID = "call_native.callId"
        const val K_CHAT_ID = "call_native.chatId"
        const val K_CALLER_ID = "call_native.callerId"
        const val K_CALLER_NAME = "call_native.callerName"
        const val K_CALL_TYPE = "call_native.callType"
        const val K_RING_UNTIL = "call_native.ringUntil"
        const val K_FUNCTIONS = "call_native.functions"
        const val K_TOKEN = "call_native.token"
        const val K_ACTION = "call_native.action"

        /** The app was opened to show the incoming call, or to answer it. */
        const val ACTION_SHOW = "show"
        const val ACTION_ANSWER = "answer"

        fun idFor(callId: String): Int = 0x6A00_0000 or (callId.hashCode() and 0x00FF_FFFF)

        fun fromMap(m: Map<*, *>): CallArgs? {
            val callId = m["callId"] as? String ?: return null
            return CallArgs(
                callId = callId,
                chatId = m["chatId"] as? String ?: "",
                callerId = m["callerId"] as? String ?: "",
                callerName = m["callerName"] as? String ?: "",
                callType = m["callType"] as? String ?: "audio",
                ringUntil = (m["ringUntil"] as? Number)?.toLong() ?: 0L,
                functionsBase = m["functionsBase"] as? String ?: "",
                idToken = m["idToken"] as? String ?: "",
            )
        }

        fun fromBundle(b: Bundle?): CallArgs? {
            val callId = b?.getString(K_CALL_ID) ?: return null
            return CallArgs(
                callId = callId,
                chatId = b.getString(K_CHAT_ID) ?: "",
                callerId = b.getString(K_CALLER_ID) ?: "",
                callerName = b.getString(K_CALLER_NAME) ?: "",
                callType = b.getString(K_CALL_TYPE) ?: "audio",
                ringUntil = b.getLong(K_RING_UNTIL),
                functionsBase = b.getString(K_FUNCTIONS) ?: "",
                idToken = b.getString(K_TOKEN) ?: "",
            )
        }

        fun fromIntent(i: Intent?): CallArgs? = fromBundle(i?.extras)
    }
}
