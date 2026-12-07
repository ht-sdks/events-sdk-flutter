package com.hightouch.flutter.delivery_test_app

import android.app.Application
import com.hightouch.analytics.kotlin.android.Analytics
import com.hightouch.analytics.kotlin.push.messages.HightouchMessagesConfig
import com.hightouch.flutter.delivery.HightouchDeliveryHost

class DeliveryApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        val host = "localhost:18749"
        val analytics = Analytics("local-write-key", this) {
            apiHost = "$host/v1"
            cdnHost = host
            flushAt = 1
        }
        val config = HightouchDeliveryHost.config("local-app").setMessages(
            HightouchMessagesConfig.Builder().setMessagesHost(host).setSyncOnLaunch(false).build()
        ).build()
        HightouchDeliveryHost.initialize(analytics, config)
    }
}
