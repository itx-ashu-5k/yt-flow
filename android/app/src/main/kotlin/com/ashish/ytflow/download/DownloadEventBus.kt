package com.ashish.ytflow.download

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel

object DownloadEventBus {
    private val mainHandler = Handler(Looper.getMainLooper())
    @Volatile
    private var downloadSink: EventChannel.EventSink? = null

    private val pendingEvents = ArrayDeque<Map<String, Any?>>()

    fun hasActiveDownloadSink(): Boolean = downloadSink != null

    fun attachDownloadSink(sink: EventChannel.EventSink?) {
        downloadSink = sink
        if (sink != null) {
            val drained = synchronized(pendingEvents) {
                val list = pendingEvents.toList()
                pendingEvents.clear()
                list
            }
            mainHandler.post {
                for (evt in drained) {
                    downloadSink?.success(evt)
                }
            }
        }
    }

    fun emitDownloadEvent(event: Map<String, Any?>) {
        val current = downloadSink
        if (current == null) {
            synchronized(pendingEvents) {
                if (pendingEvents.size > 120) {
                    pendingEvents.removeFirst()
                }
                pendingEvents.addLast(event)
            }
            return
        }
        mainHandler.post {
            downloadSink?.success(event)
        }
    }
}
