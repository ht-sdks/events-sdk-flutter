package com.hightouch.flutter.delivery_test_app

import android.app.NotificationManager
import com.google.firebase.messaging.RemoteMessage
import com.hightouch.analytics.kotlin.push.fcm.HightouchFirebaseMessagingService
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/** Device-test transport: hand an FCM data envelope to the same entry point
 * used by host-owned messaging services, without Firebase credentials. */
class MainActivity : FlutterActivity() {
    private val executor = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, "delivery_test/inject").setMethodCallHandler { call, result ->
            when (call.method) {
                "notificationsEnabled" -> {
                    val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
                    result.success(manager.areNotificationsEnabled())
                }
                "fcm" -> {
                    val message = RemoteMessage.Builder("local-fixture")
                        .setData(mapOf("hightouch" to call.arguments as String, "title" to "Local push")).build()
                    executor.execute {
                        val handled = HightouchFirebaseMessagingService.handleMessageReceived(applicationContext, message)
                        runOnUiThread { result.success(handled) }
                    }
                }
                "tap" -> {
                    val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
                    val button = call.arguments as? String
                    val intent = manager.activeNotifications.firstNotNullOfOrNull {
                        if (button == null) it.notification.contentIntent
                        else it.notification.actions?.find { action -> action.title.toString() == button }?.actionIntent
                    }
                    if (intent == null) result.error("missing_notification", "Expected a posted notification or action", null)
                    else {
                        intent.send()
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        executor.shutdown()
        super.onDestroy()
    }
}
