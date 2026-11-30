package com.ashish.ytflow

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.ashish.ytflow.download.DownloadEventBus
import com.ashish.ytflow.download.DownloadForegroundService
import com.ashish.ytflow.extractor.ExtractorService
import com.ashish.ytflow.media.MediaStorageHelper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class MainActivity : FlutterActivity() {
    companion object {
        private const val METHOD_CHANNEL = "com.ashish.ytflow/native"
        private const val DOWNLOAD_EVENTS_CHANNEL = "com.ashish.ytflow/download_events"
        private const val SHARE_EVENTS_CHANNEL = "com.ashish.ytflow/share_events"
        private const val REQ_PERMISSIONS = 2201
    }

    private val activityScope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var initialSharedUrl: String? = null
    private var pendingPermResult: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        initialSharedUrl = extractSharedText(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val shared = extractSharedText(intent)
        if (!shared.isNullOrBlank()) {
            initialSharedUrl = shared
            DownloadEventBus.emitSharedUrl(shared)
        }
    }

    override fun onDestroy() {
        activityScope.cancel()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                handleMethodCall(call, result)
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, DOWNLOAD_EVENTS_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    DownloadEventBus.attachDownloadSink(events)
                }

                override fun onCancel(arguments: Any?) {
                    DownloadEventBus.attachDownloadSink(null)
                }
            })

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, SHARE_EVENTS_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    DownloadEventBus.attachShareSink(events)
                }

                override fun onCancel(arguments: Any?) {
                    DownloadEventBus.attachShareSink(null)
                }
            })
    }

    private fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getInitialSharedUrl" -> {
                val url = initialSharedUrl
                initialSharedUrl = null
                result.success(url)
            }
            "analyzeInput" -> {
                val input = call.argument<String>("input") ?: ""
                activityScope.launch {
                    try {
                        val map = withContext(Dispatchers.IO) {
                            ExtractorService.analyzeInput(input)
                        }
                        result.success(map)
                    } catch (e: Exception) {
                        result.error(
                            "ANALYZE_ERROR",
                            e.message ?: "Failed to analyze link or search YouTube",
                            null,
                        )
                    }
                }
            }
            "searchYouTube" -> {
                val query = call.argument<String>("query") ?: ""
                activityScope.launch {
                    try {
                        val map = withContext(Dispatchers.IO) {
                            ExtractorService.searchYouTube(query)
                        }
                        result.success(map)
                    } catch (e: Exception) {
                        result.error("SEARCH_ERROR", e.message ?: "Search failed", null)
                    }
                }
            }
            "enqueueDownload" -> {
                val intent = buildServiceIntent(DownloadForegroundService.ACTION_ENQUEUE, call)
                ContextCompat.startForegroundService(this, intent)
                result.success(true)
            }
            "pauseDownload" -> {
                val id = call.argument<String>("id") ?: ""
                val intent = Intent(this, DownloadForegroundService::class.java).apply {
                    action = DownloadForegroundService.ACTION_PAUSE
                    putExtra(DownloadForegroundService.EXTRA_ID, id)
                }
                startService(intent)
                result.success(true)
            }
            "resumeDownload" -> {
                val intent = buildServiceIntent(DownloadForegroundService.ACTION_RESUME, call)
                ContextCompat.startForegroundService(this, intent)
                result.success(true)
            }
            "cancelDownload" -> {
                val id = call.argument<String>("id") ?: ""
                val intent = Intent(this, DownloadForegroundService::class.java).apply {
                    action = DownloadForegroundService.ACTION_CANCEL
                    putExtra(DownloadForegroundService.EXTRA_ID, id)
                }
                startService(intent)
                result.success(true)
            }
            "updateServicePrefs" -> {
                val intent = Intent(this, DownloadForegroundService::class.java).apply {
                    action = DownloadForegroundService.ACTION_UPDATE_PREFS
                    putExtra(
                        DownloadForegroundService.EXTRA_WIFI_ONLY,
                        call.argument<Boolean>("wifiOnly") ?: false,
                    )
                    putExtra(
                        DownloadForegroundService.EXTRA_NOTIFICATIONS_ENABLED,
                        call.argument<Boolean>("notificationsEnabled") ?: true,
                    )
                }
                startService(intent)
                result.success(true)
            }
            "openFile" -> {
                val uri = call.argument<String>("uri") ?: ""
                val mime = call.argument<String>("mimeType") ?: "*/*"
                result.success(MediaStorageHelper.openFile(this, uri, mime))
            }
            "shareFile" -> {
                val uri = call.argument<String>("uri") ?: ""
                val mime = call.argument<String>("mimeType") ?: "*/*"
                val title = call.argument<String>("title") ?: "YT Flow Media"
                result.success(MediaStorageHelper.shareFile(this, uri, mime, title))
            }
            "deleteFile" -> {
                val uri = call.argument<String>("uri") ?: ""
                activityScope.launch {
                    val ok = withContext(Dispatchers.IO) {
                        MediaStorageHelper.deleteFile(this@MainActivity, uri)
                    }
                    result.success(ok)
                }
            }
            "fileExists" -> {
                val uri = call.argument<String>("uri") ?: ""
                activityScope.launch {
                    val exists = withContext(Dispatchers.IO) {
                        MediaStorageHelper.fileExists(this@MainActivity, uri)
                    }
                    result.success(exists)
                }
            }
            "getStorageInfo" -> {
                activityScope.launch {
                    val info = withContext(Dispatchers.IO) {
                        mapOf(
                            "tempCacheBytes" to MediaStorageHelper.getTempCacheBytes(this@MainActivity),
                            "freeBytes" to MediaStorageHelper.getFreeStorageBytes(this@MainActivity),
                        )
                    }
                    result.success(info)
                }
            }
            "clearTempCache" -> {
                activityScope.launch {
                    val cleared = withContext(Dispatchers.IO) {
                        MediaStorageHelper.clearTempCache(this@MainActivity)
                    }
                    result.success(cleared)
                }
            }
            "requestPermissions" -> {
                requestNeededPermissions(result)
            }
            else -> result.notImplemented()
        }
    }

    private fun buildServiceIntent(actionName: String, call: MethodCall): Intent {
        return Intent(this, DownloadForegroundService::class.java).apply {
            action = actionName
            putExtra(DownloadForegroundService.EXTRA_ID, call.argument<String>("id") ?: "")
            putExtra(DownloadForegroundService.EXTRA_TITLE, call.argument<String>("title") ?: "YT Flow Media")
            putExtra(DownloadForegroundService.EXTRA_UPLOADER, call.argument<String>("uploader") ?: "Unknown")
            putExtra(DownloadForegroundService.EXTRA_PAGE_URL, call.argument<String>("pageUrl") ?: "")
            putExtra(DownloadForegroundService.EXTRA_THUMBNAIL_URL, call.argument<String>("thumbnailUrl") ?: "")
            putExtra(DownloadForegroundService.EXTRA_MEDIA_KIND, call.argument<String>("mediaKind") ?: "video")
            putExtra(DownloadForegroundService.EXTRA_FORMAT, call.argument<String>("format") ?: "MP4")
            putExtra(DownloadForegroundService.EXTRA_QUALITY_LABEL, call.argument<String>("qualityLabel") ?: "720p")
            putExtra(DownloadForegroundService.EXTRA_RESOLUTION, call.argument<Int>("resolution") ?: 0)
            putExtra(DownloadForegroundService.EXTRA_BITRATE_KBPS, call.argument<Int>("bitrateKbps") ?: 192)
            putExtra(DownloadForegroundService.EXTRA_VIDEO_URL, call.argument<String>("videoUrl") ?: "")
            putExtra(DownloadForegroundService.EXTRA_AUDIO_URL, call.argument<String>("audioUrl") ?: "")
            putExtra(DownloadForegroundService.EXTRA_NEEDS_MUXING, call.argument<Boolean>("needsMuxing") ?: false)
            putExtra(DownloadForegroundService.EXTRA_NEEDS_TRANSCODE, call.argument<Boolean>("needsTranscode") ?: false)
            putExtra(DownloadForegroundService.EXTRA_VIDEO_ITAG, call.argument<Int>("videoItag") ?: -1)
            putExtra(DownloadForegroundService.EXTRA_AUDIO_ITAG, call.argument<Int>("audioItag") ?: -1)
            val exp = call.argument<Number>("expectedBytes")?.toLong() ?: 0L
            putExtra(DownloadForegroundService.EXTRA_EXPECTED_BYTES, exp)
            putExtra(
                DownloadForegroundService.EXTRA_LOCATION_MODE,
                call.argument<String>("locationMode") ?: "media_library",
            )
            putExtra(DownloadForegroundService.EXTRA_WIFI_ONLY, call.argument<Boolean>("wifiOnly") ?: false)
            putExtra(
                DownloadForegroundService.EXTRA_NOTIFICATIONS_ENABLED,
                call.argument<Boolean>("notificationsEnabled") ?: true,
            )
        }
    }

    private fun requestNeededPermissions(result: MethodChannel.Result) {
        val missing = mutableListOf<String>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS)
                != PackageManager.PERMISSION_GRANTED
            ) {
                missing.add(Manifest.permission.POST_NOTIFICATIONS)
            }
        }
        if (Build.VERSION.SDK_INT <= Build.VERSION_CODES.P) {
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.WRITE_EXTERNAL_STORAGE)
                != PackageManager.PERMISSION_GRANTED
            ) {
                missing.add(Manifest.permission.WRITE_EXTERNAL_STORAGE)
            }
        }
        if (missing.isEmpty()) {
            result.success(true)
            return
        }
        pendingPermResult = result
        ActivityCompat.requestPermissions(this, missing.toTypedArray(), REQ_PERMISSIONS)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_PERMISSIONS) {
            val allGranted = grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED }
            pendingPermResult?.success(allGranted)
            pendingPermResult = null
        }
    }

    private fun extractSharedText(intent: Intent?): String? {
        if (intent == null) return null
        if (intent.action != Intent.ACTION_SEND || intent.type != "text/plain") return null
        val text = intent.getStringExtra(Intent.EXTRA_TEXT) ?: return null
        val urlMatch = Regex("https?://\\S+").find(text)
        return urlMatch?.value ?: text.trim()
    }
}
