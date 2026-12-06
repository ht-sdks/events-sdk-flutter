package com.hightouch.flutter.delivery

import android.os.Bundle
import com.hightouch.analytics.kotlin.push.HightouchPush
import com.hightouch.analytics.kotlin.push.messages.HightouchMessage
import com.hightouch.analytics.kotlin.push.messages.HightouchMessageQuery
import com.hightouch.analytics.kotlin.push.messages.HightouchMessageSort
import com.hightouch.analytics.kotlin.push.messages.HightouchMessages
import com.hightouch.analytics.kotlin.push.messages.HightouchMessagesListener
import com.hightouch.analytics.kotlin.push.messages.HightouchSyncOutcome
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.PluginRegistry
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject

class HightouchDeliveryPlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler,
    ActivityPluginBinding.OnSaveInstanceStateListener {
    private companion object {
        const val HANDLED_LAUNCH = "com.hightouch.flutter.delivery.handledLaunch"
    }

    private var activity: ActivityPluginBinding? = null
    private var launchIdentity = 0L
    private val newIntentListener = PluginRegistry.NewIntentListener { intent ->
        HightouchDeliveryHost.onNotificationIntent(intent)
        false
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding
        launchIdentity = HightouchDeliveryHost.identityVersion
        binding.addOnNewIntentListener(newIntentListener)
        binding.addOnSaveStateListener(this)
        // Flutter restores plugin state after attaching the activity. An engine
        // attached to an already running activity may get no restoration callback.
        binding.activity.window.decorView.post {
            if (activity === binding) handleLaunchIntent(restored = false)
        }
    }

    override fun onRestoreInstanceState(bundle: Bundle?) {
        handleLaunchIntent(restored = bundle?.getBoolean(HANDLED_LAUNCH) == true)
    }

    private fun handleLaunchIntent(restored: Boolean) {
        val discard = restored || launchIdentity != HightouchDeliveryHost.identityVersion
        HightouchDeliveryHost.onNotificationIntent(activity?.activity?.intent, alreadyHandled = discard)
    }

    override fun onSaveInstanceState(bundle: Bundle) {
        bundle.putBoolean(HANDLED_LAUNCH, HightouchDeliveryHost.hasHandled(activity?.activity?.intent))
    }

    override fun onDetachedFromActivity() {
        activity?.removeOnSaveStateListener(this)
        activity?.removeOnNewIntentListener(newIntentListener)
        activity = null
    }

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)

    private lateinit var methods: MethodChannel
    private lateinit var changes: EventChannel
    private lateinit var pushes: EventChannel
    private var changeListener: HightouchMessagesListener? = null
    private var pushSink: EventChannel.EventSink? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val messenger = binding.binaryMessenger
        methods = MethodChannel(messenger, "com.hightouch.flutter/delivery")
        methods.setMethodCallHandler(this)
        changes = EventChannel(messenger, "com.hightouch.flutter/messageChanges")
        changes.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                cancelChanges()
                changeListener = HightouchMessagesListener { change ->
                    events.success(mapOf("insertedIds" to change.insertedIds, "updatedIds" to change.updatedIds,
                        "removedIds" to change.removedIds))
                }.also(HightouchMessages::addListener)
            }
            override fun onCancel(arguments: Any?) = cancelChanges()
        })
        pushes = EventChannel(messenger, "com.hightouch.flutter/pushEvents")
        pushes.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                HightouchDeliveryHost.cancel(pushSink)
                pushSink = events
                HightouchDeliveryHost.listen(events)
            }
            override fun onCancel(arguments: Any?) = cancelPush()
        })
    }

    private fun cancelChanges() {
        changeListener?.let(HightouchMessages::removeListener)
        changeListener = null
    }

    private fun cancelPush() {
        HightouchDeliveryHost.cancel(pushSink)
        pushSink = null
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        cancelChanges()
        cancelPush()
        methods.setMethodCallHandler(null)
        pushes.setStreamHandler(null)
        changes.setStreamHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (!HightouchDeliveryHost.initialized) {
            result.error("uninitialized", "Initialize HightouchDeliveryHost at app launch.", null)
            return
        }
        try {
            when (call.method) {
                "userId" -> result.success(HightouchPush.userId)
                "anonymousId" -> result.success(HightouchPush.anonymousId)
                "collectionEnabled" -> result.success(HightouchPush.isDataCollectionEnabled)
                "identify" -> {
                    val id = requireNotNull(call.argument<String>("userId"))
                    require(id.isNotBlank())
                    val traits = call.argument<String>("traits") ?: "{}"
                    val parsed = Json.parseToJsonElement(traits).jsonObject
                    val previous = HightouchPush.userId
                    if (previous != null && previous != id) HightouchDeliveryHost.clearPending()
                    HightouchPush.identify(id, parsed)
                    result.success(null)
                }
                "registerToken" -> {
                    val token = call.arguments as String
                    require(token.isNotBlank())
                    HightouchPush.register(token)
                    result.success(null)
                }
                "logout", "wipeData" -> {
                    HightouchDeliveryHost.clearPending()
                    if (call.method == "logout") HightouchPush.logout() else HightouchPush.wipeData()
                    result.success(null)
                }
                "setCollectionEnabled" -> {
                    HightouchPush.setDataCollectionEnabled(call.arguments as Boolean)
                    result.success(null)
                }
                "setBadge" -> result.error("unsupported", "Setting an app badge requires iOS.", null)
                "sync" -> HightouchMessages.sync(call.arguments as Boolean) { outcome ->
                    when (outcome) {
                        is HightouchSyncOutcome.Changed -> result.success(outcome.messageCount)
                        HightouchSyncOutcome.Unchanged -> result.success(0)
                        is HightouchSyncOutcome.Failed -> result.error("sync_failed", outcome.error.message, null)
                    }
                }
                "messages" -> HightouchMessages.loadMessages(query(call)) { messages ->
                    result.success(messages.map(::encode))
                }
                "message" -> result.success(HightouchMessages.message(call.arguments as String)?.let(::encode))
                "messagesEnabled" -> result.success(HightouchMessages.isInitialized)
                "messageCount" -> {
                    val query = query(call)
                    val count = HightouchMessages.messageCount(query)
                    // The Kotlin SDK counts every match, even when the query has a limit.
                    val limit = query.limit ?: 0
                    result.success(if (limit > 0) minOf(count, limit) else count)
                }
                "clearMessages" -> HightouchMessages.clearCachedMessages { result.success(it) }
                "deleteMessage" -> HightouchMessages.deleteMessage(call.arguments as String) { result.success(it) }
                "trackClick" -> {
                    HightouchMessages.trackClick(requireNotNull(call.argument("messageId")), call.argument("identifier"))
                    result.success(null)
                }
                "trackImpression", "trackDismissed" -> {
                    val id = call.arguments as String
                    if (call.method == "trackImpression") HightouchMessages.trackImpression(id)
                    else HightouchMessages.trackDismissed(id)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (error: IllegalArgumentException) {
            result.error("invalid_argument", error.message, null)
        }
    }

    private fun encode(message: HightouchMessage) = mapOf(
        "payload" to message.raw.toString(),
        "createdAt" to message.createdAtMillis,
        "expiresAt" to message.expiresAtMillis,
    )

    private fun query(call: MethodCall) = HightouchMessageQuery(
        locationId = call.argument("locationId"), variantSlug = call.argument("variantSlug"),
        // StandardMessageCodec uses Long for Dart integers outside the Int range.
        limit = call.argument<Number>("limit")?.toLong()?.coerceIn(0, Int.MAX_VALUE.toLong())?.toInt(),
        includeExpired = call.argument<Boolean>("includeExpired") ?: false,
        nowMillis = call.argument<Number>("now")?.toLong(),
        sort = when (call.argument<String>("sort")) {
            "oldestFirst" -> HightouchMessageSort.OLDEST_FIRST
            "newestFirst" -> HightouchMessageSort.NEWEST_FIRST
            "priorityThenOldest" -> HightouchMessageSort.PRIORITY_THEN_OLDEST
            else -> HightouchMessageSort.PRIORITY_THEN_NEWEST
        },
    )
}
