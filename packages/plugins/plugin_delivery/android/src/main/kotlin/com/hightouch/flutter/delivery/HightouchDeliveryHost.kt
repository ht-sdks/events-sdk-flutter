package com.hightouch.flutter.delivery

import android.content.Intent
import android.os.Handler
import android.os.Looper
import com.hightouch.analytics.kotlin.core.Analytics
import com.hightouch.analytics.kotlin.push.HightouchActionSource
import com.hightouch.analytics.kotlin.push.HightouchPush
import com.hightouch.analytics.kotlin.push.HightouchPushConfig
import io.flutter.plugin.common.EventChannel

/** Initialize from Application.onCreate, including on an FCM background launch. */
object HightouchDeliveryHost {
    internal var initialized = false
        private set
    private val main = Handler(Looper.getMainLooper())
    private val seenIntents = java.util.WeakHashMap<Intent, Boolean>()
    @Volatile internal var identityVersion = 0L
        private set
    private val pending = ArrayDeque<Map<String, Any?>>()
    private val listeners = mutableSetOf<EventChannel.EventSink>()

    /** Start with this builder to send silent payloads and custom actions to Dart.
     * A host can replace either listener to run its own native background work.
     */
    fun config(appId: String) = HightouchPushConfig.Builder(appId)
        .setSilentPushListener { data -> emit(mapOf("kind" to "silent", "customData" to data)) }
        .setCustomActionHandler { action, context ->
            val button = context.source as? HightouchActionSource.ActionButton
            emit(mapOf("kind" to "customAction", "actionType" to action.type, "actionData" to action.data,
                "buttonIdentifier" to button?.identifier, "customData" to context.customData))
            // Let the native router launch the Flutter activity for foreground actions.
            false
        }

    fun initialize(analytics: Analytics, config: HightouchPushConfig) {
        HightouchPush.initialize(analytics, config)
        initialized = true
    }

    /** Leave the launch intent intact for other handlers and ignore reattachments. */
    internal fun onNotificationIntent(intent: Intent?, alreadyHandled: Boolean = false) {
        if (intent == null) return
        val data = HightouchPush.getCustomData(intent) ?: return
        if (seenIntents.put(intent, true) != null || alreadyHandled) return
        emit(mapOf("kind" to "tap", "customData" to data))
    }

    internal fun hasHandled(intent: Intent?) = seenIntents.containsKey(intent)

    internal fun listen(sink: EventChannel.EventSink) {
        listeners.add(sink)
        while (pending.isNotEmpty()) sink.success(pending.removeFirst())
    }

    internal fun cancel(sink: EventChannel.EventSink?) { listeners.remove(sink) }
    internal fun clearPending() {
        identityVersion++
        pending.clear()
    }

    private fun emit(event: Map<String, Any?>) {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            // A sign-out can reach the main looper before this FCM callback.
            val version = identityVersion
            main.post { if (version == identityVersion) emit(event) }
        } else if (listeners.isEmpty()) {
            if (pending.size == 32) pending.removeFirst()
            pending.addLast(event)
        } else {
            listeners.forEach { it.success(event) }
        }
    }
}
