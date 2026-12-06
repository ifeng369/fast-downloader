package com.quarklite.quarklite

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.PowerManager
import android.provider.Settings
import android.webkit.CookieManager
import android.webkit.WebStorage
import androidx.annotation.NonNull
import androidx.core.app.NotificationCompat
import androidx.core.content.FileProvider
import com.gopeed.libgopeed.Libgopeed
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File

open class MainActivity : FlutterActivity() {
    private val GOPEED_CHANNEL = "quarklite.com/gopeed"
    private val SYS_CHANNEL = "quarklite.com/system"
    private val LIVE_CHANNEL = "quarklite.com/live"
    private val QQ_CHANNEL = "quarklite.com/qqlogin"

    /// QQ 登录诊断的请求码与挂起的结果回调
    private val REQ_QQ_LOGIN = 9071
    private var qqLoginResult: MethodChannel.Result? = null

    // 必须与 Dart 侧 DownloadNotifier._serviceNotificationId 保持一致：
    // 进度卡片用同一个 ID 覆盖前台服务通知，通知栏只留一条。
    private val LIVE_NOTIF_ID = 210
    // 渠道 ID 带版本后缀：系统不会更新已存在渠道的重要性，
    // 换新 ID 确保 DEFAULT 配置真正生效（部分 ROM 要求 >= DEFAULT 才上屏）
    private val LIVE_CHANNEL_ID = "quarklite_live_v2"
    private val LIVE_CHANNEL_LEGACY = "quarklite_live"

    /// ACTION_SEND 分享进来的文本，等 Dart 侧取走
    private var pendingSharedText: String? = null

    override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // 冷启动：可能是从浏览器「分享」进来的
        captureShared(intent)
        val taskQueue =
            flutterEngine.dartExecutor.binaryMessenger.makeBackgroundTaskQueue()
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            GOPEED_CHANNEL,
            StandardMethodCodec.INSTANCE,
            taskQueue
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    val cfg = call.argument<String>("cfg")
                    try {
                        val port = Libgopeed.start(cfg)
                        result.success(port)
                    } catch (e: Exception) {
                        result.error("ERROR", e.message, null)
                    }
                }
                "stop" -> {
                    Libgopeed.stop()
                    result.success(null)
                }
                else -> {
                    result.notImplemented()
                }
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SYS_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "canWriteDownload" -> result.success(canWriteDownload())
                    "installApk" -> {
                        val path = call.argument<String>("path") ?: ""
                        try {
                            result.success(installApk(path))
                        } catch (e: Exception) {
                            result.error("ERROR", e.message, null)
                        }
                    }
                    "takeSharedText" -> {
                        val text = pendingSharedText
                        pendingSharedText = null
                        result.success(text)
                    }
                    "getCookies" -> {
                        val url = call.argument<String>("url") ?: ""
                        try {
                            result.success(CookieManager.getInstance().getCookie(url))
                        } catch (e: Exception) {
                            result.error("ERROR", e.message, null)
                        }
                    }
                    "clearCookies" -> {
                        try {
                            val cm = CookieManager.getInstance()
                            cm.removeAllCookies {
                                cm.flush()
                                WebStorage.getInstance().deleteAllData()
                                result.success(null)
                            }
                        } catch (e: Exception) {
                            result.error("ERROR", e.message, null)
                        }
                    }
                    "openAllFilesAccess" -> {
                        openAllFilesAccess()
                        result.success(null)
                    }
                    "isIgnoringBatteryOptimizations" -> {
                        val pm = getSystemService(PowerManager::class.java)
                        result.success(pm?.isIgnoringBatteryOptimizations(packageName) ?: true)
                    }
                    "requestIgnoreBatteryOptimizations" -> {
                        try {
                            result.success(requestIgnoreBatteryOptimizations())
                        } catch (e: Exception) {
                            result.error("ERROR", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LIVE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "show" -> {
                        try {
                            showLiveUpdate(
                                title = call.argument<String>("title") ?: "",
                                text = call.argument<String>("text") ?: "",
                                // Dart int 小于 2^31 时以 Integer 到达，需用 Number 兼容转换
                                done = (call.argument<Number>("done") ?: 0L).toLong(),
                                total = (call.argument<Number>("total") ?: 0L).toLong(),
                                chip = call.argument<String>("chip") ?: "",
                            )
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("ERROR", e.message, null)
                        }
                    }
                    "cancel" -> {
                        cancelLiveUpdate()
                        result.success(null)
                    }
                    "check" -> {
                        try {
                            result.success(checkLiveUpdate())
                        } catch (e: Exception) {
                            result.error("ERROR", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // QQ 登录诊断：用 startActivityForResult 唤起 QQ，观察其是否回传登录结果。
        // 普通 url_launcher 走 startActivity（无结果回调），QQ 只能打开 s_url，
        // 表现就是「QQ 登录完成后回调到了浏览器」。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, QQ_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startLogin" -> {
                        val url = call.argument<String>("url") ?: ""
                        if (url.isEmpty()) {
                            result.error("EMPTY_URL", "url is empty", null)
                        } else {
                            startQqLogin(url, result)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // ---------------- QQ 登录诊断 ----------------

    private fun startQqLogin(url: String, result: MethodChannel.Result) {
        if (qqLoginResult != null) {
            result.error("BUSY", "qq login already running", null)
            return
        }
        try {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
            qqLoginResult = result
            startActivityForResult(intent, REQ_QQ_LOGIN)
        } catch (e: Exception) {
            qqLoginResult = null
            result.error("ERROR", e.message, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_QQ_LOGIN) {
            val pending = qqLoginResult
            qqLoginResult = null
            val payload = HashMap<String, Any?>()
            payload["resultCode"] = resultCode
            val extras = data?.extras
            if (extras != null) {
                for (key in extras.keySet()) {
                    val value = extras.get(key)
                    payload[key] = if (value is String) value else value?.toString()
                }
            }
            pending?.success(payload)
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    // ---------------- 实时动态（Live Updates，Android 16+） ----------------

    private fun ensureLiveChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(NotificationManager::class.java)
        // 清理旧渠道（其重要性为 LOW 且系统不允许更新，只保留通知会占位）
        nm.deleteNotificationChannel(LIVE_CHANNEL_LEGACY)
        val channel = NotificationChannel(
            LIVE_CHANNEL_ID,
            "下载进度",
            NotificationManager.IMPORTANCE_DEFAULT
        ).apply {
            description = "下载任务实时进度"
            setShowBadge(false)
        }
        nm.createNotificationChannel(channel)
    }

    /// 点击进度通知回到应用
    private fun liveContentIntent(): PendingIntent? {
        val intent = packageManager.getLaunchIntentForPackage(packageName) ?: return null
        var flags = PendingIntent.FLAG_UPDATE_CURRENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            flags = flags or PendingIntent.FLAG_IMMUTABLE
        }
        return PendingIntent.getActivity(this, 0, intent, flags)
    }

    @Suppress("DEPRECATION")
    private fun buildLiveUpdateNotification(
        title: String,
        text: String,
        done: Long,
        total: Long,
        chip: String,
    ): Notification {
        ensureLiveChannel()
        if (Build.VERSION.SDK_INT >= 36) {
            // Android 16+ 实时动态：直接用框架 Builder，
            // 确保 ongoing/title 等原生字段完整写入（兼容层有丢失风险）
            // 注意：实测小米 ROM 的 hasPromotableCharacteristics 与 AOSP 相反——
            // AOSP 要求 EXTRA_COLORIZED=true，小米要求【不能】colorized，
            // 设置 colorized 会导致永远无法上屏，故不设置
            val builder = Notification.Builder(this, LIVE_CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_stat_notifications)
                // 大图标用彩色应用图标，卡片左侧显示软件图标
                .setLargeIcon(
                    android.graphics.BitmapFactory.decodeResource(
                        resources, R.mipmap.ic_launcher
                    )
                )
                .setContentTitle(title)
                .setContentText(text)
                .setContentIntent(liveContentIntent())
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setCategory(Notification.CATEGORY_PROGRESS)
            val style = Notification.ProgressStyle()
            style.setProgressIndeterminate(total <= 0 || done < 0)
            if (total > 0 && done >= 0) {
                // 用 0..10000 的相对刻度，避免超大文件 int 溢出
                val max = 10000
                val cur = ((done * max) / total).toInt().coerceIn(0, max)
                style.setProgress(cur)
                style.addProgressSegment(
                    Notification.ProgressStyle.Segment(max)
                        .setColor(Color.parseColor("#3D7BFE"))
                )
                style.setStyledByProgress(true)
            }
            builder.setStyle(style)
            if (chip.isNotBlank()) {
                builder.setShortCriticalText(chip)
            }
            val notification = builder.build()
            // setRequestPromotedOngoing 是 androidx 专属 API，
            // 框架侧手动写入等价 extra（值见 androidx.core 源码）
            notification.extras.putBoolean("android.requestPromotedOngoing", true)
            // 常驻任务不可划掉（部分 ROM 对不可清除的常驻通知才上屏）
            notification.flags = notification.flags or Notification.FLAG_NO_CLEAR
            return notification
        }
        // 低版本回退为常驻进度通知
        val builder = NotificationCompat.Builder(this, LIVE_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_notifications)
            .setLargeIcon(
                android.graphics.BitmapFactory.decodeResource(
                    resources, R.mipmap.ic_launcher
                )
            )
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(liveContentIntent())
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
        if (total > 0) {
            val progress = (done * 100 / total).toInt().coerceIn(0, 100)
            builder.setProgress(100, progress, false)
        } else {
            builder.setProgress(0, 0, true)
        }
        return builder.build()
    }

    @Suppress("DEPRECATION")
    private fun showLiveUpdate(
        title: String,
        text: String,
        done: Long,
        total: Long,
        chip: String,
    ) {
        ensureLiveChannel()
        val nm = getSystemService(NotificationManager::class.java)
        nm.notify(LIVE_NOTIF_ID, buildLiveUpdateNotification(title, text, done, total, chip))
    }

    private fun cancelLiveUpdate() {
        getSystemService(NotificationManager::class.java).cancel(LIVE_NOTIF_ID)
    }

    /// 诊断实时动态在当前设备/系统上的可用性（全部使用公开 API，结果可靠）
    private fun checkLiveUpdate(): Map<String, Any> {
        val nm = getSystemService(NotificationManager::class.java)
        val sdk = Build.VERSION.SDK_INT
        val promotedSupported = sdk >= 36
        val canPost = if (promotedSupported) {
            nm.canPostPromotedNotifications()
        } else {
            false
        }
        var promotable = false
        var promoteReason = ""
        if (promotedSupported) {
            val sample = buildLiveUpdateNotification(
                "下载中 1 个任务  ·  50%",
                "1.0 MB/s  ·  已下载 1.0 GB",
                5000L, 10000L, ""
            )
            promotable = sample.hasPromotableCharacteristics()
            val channel = nm.getNotificationChannel(LIVE_CHANNEL_ID)
            val title = sample.extras.getString(Notification.EXTRA_TITLE)
            val groupSummary =
                (sample.flags and Notification.FLAG_GROUP_SUMMARY) != 0
            val customView = sample.contentView != null ||
                sample.bigContentView != null ||
                sample.headsUpContentView != null
            promoteReason = "flags=${sample.flags} " +
                "ongoingFlag=${(sample.flags and Notification.FLAG_ONGOING_EVENT) != 0} " +
                "title=[$title] " +
                "template=${sample.extras.getString(Notification.EXTRA_TEMPLATE)} " +
                "colorized=${sample.extras.getBoolean(Notification.EXTRA_COLORIZED)} " +
                "promoExtra=${sample.extras.getBoolean("android.requestPromotedOngoing")} " +
                "groupSummary=$groupSummary customView=$customView " +
                "channelImportance=${channel?.importance}"
        }
        return mapOf(
            "sdk" to sdk,
            "promotedSupported" to promotedSupported,
            "canPost" to canPost,
            "promotable" to promotable,
            "reason" to promoteReason,
        )
    }

    /// 热启动：用户从浏览器「分享」时，singleTask 会走 onNewIntent
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureShared(intent)
    }

    /// 记录 ACTION_SEND(text/plain) 分享进来的文本，等 Dart 侧 takeSharedText 取走
    private fun captureShared(intent: Intent?) {
        if (intent == null) return
        if (intent.action != Intent.ACTION_SEND) return
        if (intent.type?.startsWith("text/") != true) return
        val text = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim().orEmpty()
        if (text.isNotEmpty()) pendingSharedText = text
    }

    /// 用系统安装器打开 APK；未授予「安装未知应用」时跳转授权页并返回 needPermission
    private fun installApk(path: String): String {
        val file = File(path)
        if (!file.exists()) return "文件不存在: $path"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES)
                    .setData(Uri.parse("package:$packageName"))
            )
            return "needPermission"
        }
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        startActivity(
            Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
        )
        return "started"
    }

    private fun canWriteDownload(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            val dir = File("/storage/emulated/0/Download")
            dir.exists() && dir.canWrite()
        }
    }

    private fun requestIgnoreBatteryOptimizations(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        val pm = getSystemService(PowerManager::class.java)
        if (pm?.isIgnoringBatteryOptimizations(packageName) == true) return true
        return try {
            val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
            intent.data = Uri.parse("package:$packageName")
            startActivity(intent)
            true
        } catch (e: Exception) {
            try {
                startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                true
            } catch (_: Exception) {
                false
            }
        }
    }

    private fun openAllFilesAccess() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                val intent = Intent(
                    android.provider.Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION
                )
                intent.data = Uri.parse("package:$packageName")
                startActivity(intent)
            } catch (e: Exception) {
                startActivity(
                    Intent(android.provider.Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION)
                )
            }
        } else {
            requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), 0)
        }
    }
}
