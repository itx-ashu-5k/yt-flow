package com.ashish.ytflow

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.ashish.ytflow.download.DownloadEventBus
import com.ashish.ytflow.download.DownloadForegroundService
import com.ashish.ytflow.download.NativePrefsStore
import com.ashish.ytflow.extractor.CookieStore
import com.ashish.ytflow.extractor.ExtractorService
import com.ashish.ytflow.media.MediaStorageHelper
import com.ashish.ytflow.player.LocalMediaPlayerManager
import com.ashish.ytflow.pro.DeviceIdentityHelper
import com.ashish.ytflow.pro.ProLicenseHelper
import com.ashish.ytflow.update.UpdateHelper
import com.ashish.ytflow.vault.PrivateVaultHelper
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
        private const val UPDATE_EVENTS_CHANNEL = "com.ashish.ytflow/update_events"
        private const val PLAYER_EVENTS_CHANNEL = "com.ashish.ytflow/player_events"
        private const val REQ_PERMISSIONS = 2201
        private const val REQ_VAULT_PICK_MEDIA = 2203
        private const val REQ_VAULT_DELETE_PICKED = 2204
    }

    private val activityScope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val mainHandler = Handler(Looper.getMainLooper())
    private var pendingPermResult: MethodChannel.Result? = null
    private var pendingVaultPickResult: MethodChannel.Result? = null
    private var pendingVaultDeleteResult: MethodChannel.Result? = null
    private var pendingVaultDirectDeletedCount: Int = 0
    private var pendingVaultDeleteCandidateCount: Int = 0
    private var playerManager: LocalMediaPlayerManager? = null
    @Volatile
    private var updateEventSink: EventChannel.EventSink? = null
    @Volatile
    private var pendingOpenPro: Boolean = false
    @Volatile
    private var pendingOpenVault: Boolean = false

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        if (intent?.getBooleanExtra("openProScreen", false) == true) {
            pendingOpenPro = true
        }
        if (intent?.getBooleanExtra("openVaultScreen", false) == true) {
            pendingOpenVault = true
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.getBooleanExtra("openProScreen", false)) {
            pendingOpenPro = true
        }
        if (intent.getBooleanExtra("openVaultScreen", false)) {
            pendingOpenVault = true
        }
        if (intent.getBooleanExtra("openPlayerScreen", false)) {
            playerManager?.emitExpandAction()
        }
    }

    override fun onStop() {
        if (!isChangingConfigurations) {
            playerManager?.pauseIfVideo()
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
        super.onStop()
    }

    override fun onDestroy() {
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        playerManager?.destroyManager()
        playerManager = null
        activityScope.cancel()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        CookieStore.init(applicationContext)

        playerManager?.destroyManager()
        val pm = LocalMediaPlayerManager(
            applicationContext,
            flutterEngine.renderer,
        ) { keepOn ->
            if (keepOn) {
                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            } else {
                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
        }
        playerManager = pm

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

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATE_EVENTS_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    updateEventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    updateEventSink = null
                }
            })

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, PLAYER_EVENTS_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    playerManager?.attachEventSink(events)
                }

                override fun onCancel(arguments: Any?) {
                    playerManager?.attachEventSink(null)
                }
            })
    }

    private fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "analyzeInput" -> {
                val input = call.argument<String>("input") ?: ""
                activityScope.launch {
                    try {
                        val map = withContext(Dispatchers.IO) {
                            ExtractorService.analyzeInput(input)
                        }
                        result.success(map)
                    } catch (e: Exception) {
                        val cleanMsg = e.message
                            ?.trim()
                            ?.takeIf { it.isNotEmpty() && !it.equals("null", ignoreCase = true) }
                            ?: "Failed to analyze link or search"
                        result.error("ANALYZE_ERROR", cleanMsg, null)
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
                        val cleanMsg = e.message
                            ?.trim()
                            ?.takeIf { it.isNotEmpty() && !it.equals("null", ignoreCase = true) }
                            ?: "Search failed"
                        result.error("SEARCH_ERROR", cleanMsg, null)
                    }
                }
            }
            "getTrendingVideos" -> {
                activityScope.launch {
                    try {
                        val map = withContext(Dispatchers.IO) {
                            ExtractorService.getTrendingVideos()
                        }
                        result.success(map)
                    } catch (e: Exception) {
                        val cleanMsg = e.message
                            ?.trim()
                            ?.takeIf { it.isNotEmpty() && !it.equals("null", ignoreCase = true) }
                            ?: "Failed to load trending videos"
                        result.error("TRENDING_ERROR", cleanMsg, null)
                    }
                }
            }
            "getKioskFeed" -> {
                val kioskId = call.argument<String>("kioskId") ?: "trending"
                val region = call.argument<String>("region")
                activityScope.launch {
                    try {
                        val map = withContext(Dispatchers.IO) {
                            ExtractorService.getKioskFeed(kioskId, region)
                        }
                        result.success(map)
                    } catch (e: Exception) {
                        val cleanMsg = e.message
                            ?.trim()
                            ?.takeIf { it.isNotEmpty() && !it.equals("null", ignoreCase = true) }
                            ?: "Failed to load feed"
                        result.error("KIOSK_ERROR", cleanMsg, null)
                    }
                }
            }
            "setCookies" -> {
                val raw = call.argument<String>("raw") ?: ""
                val domain = call.argument<String>("defaultDomain") ?: "instagram.com"
                result.success(CookieStore.setRawCookies(applicationContext, raw, domain))
            }
            "getCookiesStatus" -> {
                result.success(CookieStore.getSummary(applicationContext))
            }
            "clearCookies" -> {
                result.success(CookieStore.clear(applicationContext))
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
                val wifiOnly = call.argument<Boolean>("wifiOnly") ?: false
                val notificationsEnabled = call.argument<Boolean>("notificationsEnabled") ?: true
                val maxConcurrent = call.argument<Int>("maxConcurrentDownloads") ?: 3
                NativePrefsStore.save(
                    context = this,
                    defaultVideoRes = call.argument<Int>("defaultVideoRes") ?: 720,
                    defaultVideoFormat = call.argument<String>("defaultVideoFormat") ?: "MP4",
                    defaultAudioFormat = call.argument<String>("defaultAudioFormat") ?: "MP3",
                    defaultAudioBitrate = call.argument<Int>("defaultAudioBitrate") ?: 192,
                    locationMode = call.argument<String>("locationMode") ?: "downloads",
                    wifiOnly = wifiOnly,
                    notificationsEnabled = notificationsEnabled,
                    maxConcurrentDownloads = maxConcurrent,
                )
                val intent = Intent(this, DownloadForegroundService::class.java).apply {
                    action = DownloadForegroundService.ACTION_UPDATE_PREFS
                    putExtra(DownloadForegroundService.EXTRA_WIFI_ONLY, wifiOnly)
                    putExtra(
                        DownloadForegroundService.EXTRA_NOTIFICATIONS_ENABLED,
                        notificationsEnabled,
                    )
                    putExtra(DownloadForegroundService.EXTRA_MAX_CONCURRENT, maxConcurrent)
                }
                startService(intent)
                result.success(true)
            }
            "openExternalUrl" -> {
                val rawUrl = call.argument<String>("url") ?: ""
                if (!rawUrl.startsWith("https://", ignoreCase = true)) {
                    result.success(false)
                    return
                }
                val ok = try {
                    val viewIntent = Intent(Intent.ACTION_VIEW, Uri.parse(rawUrl)).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(viewIntent)
                    true
                } catch (_: Exception) {
                    false
                }
                result.success(ok)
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
            "shareText" -> {
                val text = call.argument<String>("text") ?: ""
                val subject = call.argument<String>("subject") ?: "YT Flow"
                val ok = if (text.isBlank()) {
                    false
                } else {
                    try {
                        val sendIntent = Intent(Intent.ACTION_SEND).apply {
                            type = "text/plain"
                            putExtra(Intent.EXTRA_SUBJECT, subject)
                            putExtra(Intent.EXTRA_TEXT, text)
                        }
                        val chooser = Intent.createChooser(sendIntent, subject).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(chooser)
                        true
                    } catch (_: Exception) {
                        false
                    }
                }
                result.success(ok)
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
            "findMissingFiles" -> {
                val rawItems = call.argument<List<Map<String, Any?>>>("items") ?: emptyList()
                val entries = rawItems.mapNotNull { row ->
                    val id = row["id"] as? String
                    val uri = row["uri"] as? String
                    if (!id.isNullOrBlank() && !uri.isNullOrBlank()) Pair(id, uri) else null
                }
                activityScope.launch {
                    val missing = withContext(Dispatchers.IO) {
                        MediaStorageHelper.findMissingFileIds(this@MainActivity, entries)
                    }
                    result.success(missing)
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
            "checkForUpdate" -> {
                val manifestUrl = call.argument<String>("manifestUrl")
                    ?: UpdateHelper.DEFAULT_MANIFEST_URL
                val forceFresh = call.argument<Boolean>("forceFresh") ?: false
                activityScope.launch {
                    try {
                        val info = withContext(Dispatchers.IO) {
                            UpdateHelper.checkForUpdateWithFallback(
                                this@MainActivity,
                                manifestUrl,
                                forceFresh = forceFresh,
                            )
                        }
                        result.success(info)
                    } catch (e: Exception) {
                        result.error("UPDATE_CHECK_ERROR", e.message ?: "Update check failed", null)
                    }
                }
            }
            "downloadAndInstallUpdate" -> {
                val apkUrl = call.argument<String>("apkUrl") ?: ""
                activityScope.launch {
                    try {
                        val outcome = withContext(Dispatchers.IO) {
                            UpdateHelper.downloadAndInstallUpdate(this@MainActivity, apkUrl) { pct ->
                                mainHandler.post {
                                    updateEventSink?.success(pct)
                                }
                            }
                        }
                        result.success(outcome)
                    } catch (e: Exception) {
                        result.error("UPDATE_INSTALL_ERROR", e.message ?: "Update download failed", null)
                    }
                }
            }
            "canInstallPackages" -> {
                result.success(UpdateHelper.canRequestPackageInstalls(this))
            }
            "getProStatus" -> {
                result.success(ProLicenseHelper.getStatus(this))
            }
            "activateProKey" -> {
                val rawKey = call.argument<String>("key") ?: ""
                try {
                    result.success(ProLicenseHelper.activateKey(this, rawKey))
                } catch (e: Exception) {
                    result.error("PRO_KEY_ERROR", e.message ?: "Invalid Pro license key", null)
                }
            }
            "clearProKey" -> {
                result.success(ProLicenseHelper.clearKey(this))
            }
            "consumePendingProRoute" -> {
                val open = pendingOpenPro
                pendingOpenPro = false
                result.success(open)
            }
            "consumePendingVaultRoute" -> {
                val open = pendingOpenVault
                pendingOpenVault = false
                result.success(open)
            }
            "vaultGetStatus" -> {
                activityScope.launch {
                    val status = withContext(Dispatchers.Default) {
                        PrivateVaultHelper.getStatus(applicationContext)
                    }
                    result.success(status)
                }
            }
            "vaultSetupPin" -> {
                val pin = call.argument<String>("pin") ?: ""
                val question = call.argument<String>("question") ?: ""
                val answer = call.argument<String>("answer") ?: ""
                activityScope.launch {
                    try {
                        val status = withContext(Dispatchers.Default) {
                            PrivateVaultHelper.setupPin(applicationContext, pin, question, answer)
                        }
                        result.success(status)
                    } catch (e: Exception) {
                        result.error("VAULT_SETUP_ERROR", e.message ?: "Failed to set Vault PIN", null)
                    }
                }
            }
            "vaultVerifyPin" -> {
                val pin = call.argument<String>("pin") ?: ""
                activityScope.launch {
                    val res = withContext(Dispatchers.Default) {
                        PrivateVaultHelper.verifyPin(applicationContext, pin)
                    }
                    result.success(res)
                }
            }
            "vaultChangePin" -> {
                val oldPin = call.argument<String>("oldPin") ?: ""
                val newPin = call.argument<String>("newPin") ?: ""
                activityScope.launch {
                    try {
                        val res = withContext(Dispatchers.Default) {
                            PrivateVaultHelper.changePin(applicationContext, oldPin, newPin)
                        }
                        result.success(res)
                    } catch (e: Exception) {
                        result.error("VAULT_CHANGE_ERROR", e.message ?: "Failed to change PIN", null)
                    }
                }
            }
            "vaultUpdateSecurityQuestion" -> {
                val currentPin = call.argument<String>("pin") ?: ""
                val question = call.argument<String>("question") ?: ""
                val answer = call.argument<String>("answer") ?: ""
                activityScope.launch {
                    try {
                        val res = withContext(Dispatchers.Default) {
                            PrivateVaultHelper.updateSecurityQuestion(
                                applicationContext,
                                currentPin,
                                question,
                                answer,
                            )
                        }
                        result.success(res)
                    } catch (e: Exception) {
                        result.error(
                            "VAULT_QUESTION_ERROR",
                            e.message ?: "Failed to update security question",
                            null,
                        )
                    }
                }
            }
            "vaultResetWithSecurityAnswer" -> {
                val answer = call.argument<String>("answer") ?: ""
                val newPin = call.argument<String>("newPin") ?: ""
                activityScope.launch {
                    try {
                        val res = withContext(Dispatchers.Default) {
                            PrivateVaultHelper.resetPinWithSecurityAnswer(
                                applicationContext,
                                answer,
                                newPin,
                            )
                        }
                        result.success(res)
                    } catch (e: Exception) {
                        result.error("VAULT_RESET_ERROR", e.message ?: "Failed to reset PIN", null)
                    }
                }
            }
            "vaultWipeAndReset" -> {
                val keepPin = call.argument<Boolean>("keepPin") ?: false
                activityScope.launch {
                    val res = withContext(Dispatchers.IO) {
                        PrivateVaultHelper.wipeVaultAndResetPin(applicationContext, keepPin = keepPin)
                    }
                    result.success(res)
                }
            }
            "vaultMoveToPublic" -> {
                val uri = call.argument<String>("uri") ?: ""
                val title = call.argument<String>("title") ?: "YT Flow Media"
                val format = call.argument<String>("format") ?: "MP4"
                val mimeType = call.argument<String>("mimeType") ?: "video/mp4"
                val mediaKind = call.argument<String>("mediaKind") ?: "video"
                val locationMode = call.argument<String>("locationMode") ?: "downloads"
                val artist = call.argument<String>("artist") ?: "YT Flow"
                activityScope.launch {
                    try {
                        val moved = withContext(Dispatchers.IO) {
                            MediaStorageHelper.movePrivateFileToPublic(
                                context = this@MainActivity,
                                privatePath = uri,
                                title = title,
                                format = format,
                                mimeType = mimeType,
                                mediaKind = mediaKind,
                                targetLocationMode = locationMode,
                                artist = artist,
                            )
                        }
                        result.success(
                            mapOf(
                                "savedUri" to moved.uriString,
                                "displayPath" to moved.displayPath,
                                "fileSize" to moved.fileSize,
                            ),
                        )
                    } catch (e: Exception) {
                        result.error("VAULT_MOVE_ERROR", e.message ?: "Failed to move media", null)
                    }
                }
            }
            "vaultMoveToPrivate" -> {
                val uri = call.argument<String>("uri") ?: ""
                val format = call.argument<String>("format") ?: "MP4"
                val mediaKind = call.argument<String>("mediaKind") ?: "video"
                activityScope.launch {
                    try {
                        val moved = withContext(Dispatchers.IO) {
                            MediaStorageHelper.movePublicFileToPrivate(
                                context = this@MainActivity,
                                uriOrPath = uri,
                                mediaKind = mediaKind,
                                format = format,
                            )
                        }
                        result.success(
                            mapOf(
                                "savedUri" to moved.uriString,
                                "displayPath" to moved.displayPath,
                                "fileSize" to moved.fileSize,
                            ),
                        )
                    } catch (e: Exception) {
                        result.error("VAULT_HIDE_ERROR", e.message ?: "Failed to hide media", null)
                    }
                }
            }
            "vaultPickAndHideMedia" -> {
                pendingVaultPickResult?.success(emptyList<Map<String, Any?>>())
                pendingVaultPickResult = result
                val picker = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*"
                    putExtra(
                        Intent.EXTRA_MIME_TYPES,
                        arrayOf("video/*", "audio/*", "image/*"),
                    )
                    putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                @Suppress("DEPRECATION")
                startActivityForResult(
                    Intent.createChooser(picker, "Hide Video, Audio or Photo in Private Folder"),
                    REQ_VAULT_PICK_MEDIA,
                )
            }
            "vaultDeleteExternalUris" -> {
                val uris = call.argument<List<String>>("uris") ?: emptyList()
                if (uris.isEmpty()) {
                    result.success(0)
                    return
                }
                activityScope.launch {
                    val (directDeleted, pendingMediaUris) = withContext(Dispatchers.IO) {
                        MediaStorageHelper.deleteOrCollectMediaStoreUris(this@MainActivity, uris)
                    }
                    if (pendingMediaUris.isNotEmpty() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        pendingVaultDeleteResult?.success(pendingVaultDirectDeletedCount)
                        pendingVaultDeleteResult = result
                        pendingVaultDirectDeletedCount = directDeleted
                        pendingVaultDeleteCandidateCount = pendingMediaUris.size
                        try {
                            val pi = MediaStore.createDeleteRequest(contentResolver, pendingMediaUris)
                            @Suppress("DEPRECATION")
                            startIntentSenderForResult(
                                pi.intentSender,
                                REQ_VAULT_DELETE_PICKED,
                                null,
                                0,
                                0,
                                0,
                            )
                        } catch (_: Exception) {
                            pendingVaultDeleteResult = null
                            result.success(directDeleted)
                        }
                    } else {
                        result.success(directDeleted)
                    }
                }
            }
            "setSecureScreen" -> {
                val secure = call.argument<Boolean>("secure") ?: false
                if (secure) {
                    window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                } else {
                    window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                }
                result.success(true)
            }
            "openUpiPayment" -> {
                val upiId = (call.argument<String>("upiId") ?: "").trim()
                val payeeName = (call.argument<String>("payeeName") ?: "Ashish Sharma").trim()
                val amount = (call.argument<String>("amount") ?: "").trim()
                val note = (call.argument<String>("note") ?: "YT Flow").trim()
                if (upiId.isEmpty() || !upiId.contains("@")) {
                    result.success(false)
                    return
                }
                val builder = Uri.Builder()
                    .scheme("upi")
                    .authority("pay")
                    .appendQueryParameter("pa", upiId)
                    .appendQueryParameter("pn", payeeName)
                    .appendQueryParameter("cu", "INR")
                    .appendQueryParameter("tn", note)
                if (amount.isNotEmpty()) {
                    builder.appendQueryParameter("am", amount)
                }
                val ok = try {
                    val intent = Intent(Intent.ACTION_VIEW, builder.build())
                    val chooser = Intent.createChooser(intent, "Pay via UPI").apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(chooser)
                    true
                } catch (_: Exception) {
                    false
                }
                result.success(ok)
            }
            "openEmailSupport" -> {
                val email = (call.argument<String>("email") ?: "").trim()
                val subject = (call.argument<String>("subject") ?: "YT Flow Support").trim()
                if (email.isEmpty() || !email.contains("@")) {
                    result.success(false)
                    return
                }
                val mailUri = Uri.parse(
                    "mailto:${Uri.encode(email)}?subject=${Uri.encode(subject)}",
                )
                val ok = try {
                    val intent = Intent(Intent.ACTION_SENDTO, mailUri).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(Intent.createChooser(intent, "Send Email"))
                    true
                } catch (_: Exception) {
                    false
                }
                result.success(ok)
            }
            "getDeviceReferralCode" -> {
                result.success(DeviceIdentityHelper.getDeviceReferralCode(applicationContext))
            }
            "playerLoad" -> {
                val uri = call.argument<String>("uri") ?: ""
                val isVideo = call.argument<Boolean>("isVideo") ?: false
                val speed = (call.argument<Number>("speed")?.toFloat() ?: 1.0f)
                val title = call.argument<String>("title") ?: "YT Flow Media"
                val artist = call.argument<String>("artist") ?: "YT Flow"
                val isPrivate = call.argument<Boolean>("isPrivate") ?: false
                val pm = playerManager
                if (pm == null) {
                    result.error("PLAYER_UNAVAILABLE", "Media player is not initialized", null)
                    return
                }
                try {
                    result.success(pm.loadMedia(uri, isVideo, speed, title, artist, isPrivate))
                } catch (e: Exception) {
                    result.error("PLAYER_LOAD_ERROR", e.message ?: "Unable to load media", null)
                }
            }
            "playerPlay" -> {
                result.success(playerManager?.play() ?: emptyMap<String, Any?>())
            }
            "playerPause" -> {
                result.success(playerManager?.pause() ?: emptyMap<String, Any?>())
            }
            "playerSeek" -> {
                val posMs = call.argument<Number>("positionMs")?.toInt() ?: 0
                result.success(playerManager?.seekTo(posMs) ?: emptyMap<String, Any?>())
            }
            "playerSetSpeed" -> {
                val speed = call.argument<Number>("speed")?.toFloat() ?: 1.0f
                result.success(playerManager?.setSpeed(speed) ?: emptyMap<String, Any?>())
            }
            "playerGetVolume" -> {
                result.success(playerManager?.getMediaVolumeNormalized() ?: 0.5)
            }
            "playerSetVolume" -> {
                val fraction = call.argument<Number>("volume")?.toDouble() ?: 0.5
                result.success(playerManager?.setMediaVolumeNormalized(fraction) ?: 0.5)
            }
            "playerSetBrightness" -> {
                val brightness = call.argument<Number>("brightness")?.toFloat() ?: -1.0f
                val lp = window.attributes
                lp.screenBrightness = if (brightness < 0f) {
                    android.view.WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                } else {
                    brightness.coerceIn(0.02f, 1.0f)
                }
                window.attributes = lp
                result.success(true)
            }
            "playerDispose" -> {
                val lp = window.attributes
                lp.screenBrightness =
                    android.view.WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                window.attributes = lp
                playerManager?.dispose()
                result.success(true)
            }
            "getMediaArtwork" -> {
                val uri = call.argument<String>("uri") ?: ""
                val pm = playerManager
                if (pm == null || uri.isBlank()) {
                    result.success(null)
                    return
                }
                activityScope.launch {
                    val bytes = withContext(Dispatchers.IO) {
                        pm.extractArtworkBytes(uri)
                    }
                    result.success(bytes)
                }
            }
            "readMediaBytes" -> {
                val uri = call.argument<String>("uri") ?: ""
                if (uri.isBlank()) {
                    result.success(null)
                    return
                }
                activityScope.launch {
                    val bytes = withContext(Dispatchers.IO) {
                        MediaStorageHelper.readImageBytes(this@MainActivity, uri)
                    }
                    result.success(bytes)
                }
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
                call.argument<String>("locationMode") ?: "downloads",
            )
            putExtra(DownloadForegroundService.EXTRA_WIFI_ONLY, call.argument<Boolean>("wifiOnly") ?: false)
            putExtra(
                DownloadForegroundService.EXTRA_NOTIFICATIONS_ENABLED,
                call.argument<Boolean>("notificationsEnabled") ?: true,
            )
            putExtra(
                DownloadForegroundService.EXTRA_AUDIO_TRACK_KEY,
                call.argument<String>("audioTrackKey") ?: "",
            )
            putExtra(
                DownloadForegroundService.EXTRA_IS_PRIVATE,
                call.argument<Boolean>("isPrivate") ?: false,
            )
            putExtra(
                DownloadForegroundService.EXTRA_MAX_CONCURRENT,
                call.argument<Int>("maxConcurrentDownloads") ?: 3,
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

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_VAULT_PICK_MEDIA) {
            val cb = pendingVaultPickResult
            pendingVaultPickResult = null
            if (cb == null) return
            if (resultCode != Activity.RESULT_OK || data == null) {
                cb.success(emptyList<Map<String, Any?>>())
                return
            }
            val uris = mutableListOf<Uri>()
            data.clipData?.let { clip ->
                for (i in 0 until clip.itemCount) {
                    clip.getItemAt(i).uri?.let { uris.add(it) }
                }
            }
            if (uris.isEmpty()) {
                data.data?.let { uris.add(it) }
            }
            if (uris.isEmpty()) {
                cb.success(emptyList<Map<String, Any?>>())
                return
            }
            activityScope.launch {
                val imported = withContext(Dispatchers.IO) {
                    uris.mapNotNull { u ->
                        runCatching {
                            MediaStorageHelper.importPickedUriToPrivate(this@MainActivity, u)
                        }.getOrNull()
                    }
                }
                cb.success(imported)
            }
        } else if (requestCode == REQ_VAULT_DELETE_PICKED) {
            val cb = pendingVaultDeleteResult
            pendingVaultDeleteResult = null
            val total = if (resultCode == Activity.RESULT_OK) {
                pendingVaultDirectDeletedCount + pendingVaultDeleteCandidateCount
            } else {
                pendingVaultDirectDeletedCount
            }
            pendingVaultDirectDeletedCount = 0
            pendingVaultDeleteCandidateCount = 0
            cb?.success(total)
        }
    }
}
