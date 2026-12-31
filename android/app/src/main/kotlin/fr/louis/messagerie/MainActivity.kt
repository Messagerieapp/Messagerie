package fr.louis.messagerie

import android.app.AppOpsManager
import android.app.PictureInPictureParams
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.util.Rational
import androidx.annotation.RequiresApi
import android.content.ComponentName
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Process
import android.content.Intent
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

open class MainActivity : FlutterActivity() {
    companion object {
        /** Appli à l'écran : le push n'a rien à faire, l'appli est connectée en direct. */
        @Volatile var visible = false
    }

    /** Contenu partagé depuis une autre appli, ou contact d'un raccourci, en attente que l'appli le prenne. */
    private var pending: Intent? = null
    private var shareChannel: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        if (!inBubble) Demarrage.opened()
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) keep(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (keep(intent)) shareChannel?.invokeMethod("shared", null)
    }

    private fun keep(i: Intent?): Boolean {
        if (i == null) return false
        if (Share.isShare(i) || (i.getStringExtra(Share.OPEN) != null && (i.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) == 0)) {
            pending = i
            return true
        }
        return false
    }

    /** Vrai dans la mini-fenêtre (bulle) : ce n'est pas l'appli principale à l'écran. */
    protected open val inBubble = false
    protected var bubbleChannel: MethodChannel? = null

    override fun onStart() {
        super.onStart()
        if (inBubble) return
        visible = true
        AutoUpdate.onAppShown()
    }

    override fun onStop() {
        if (inBubble) return super.onStop()
        visible = false
        super.onStop()
        AutoUpdate.onAppHidden(this)
    }

    // ── Mini-fenêtre gardée quand on quitte l'appli (touche Accueil, autre appli) : mode « image dans
    // l'image » d'Android. Aucune autorisation à donner ; la fenêtre se déplace et s'agrandit d'elle-même.
    private var floatOn = false
    private var floatRatio = Rational(4, 3)
    private var pipAsked = false
    private var pipChannel: MethodChannel? = null

    @RequiresApi(Build.VERSION_CODES.O)
    private fun pipParams(): PictureInPictureParams {
        val b = PictureInPictureParams.Builder().setAspectRatio(floatRatio)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) b.setAutoEnterEnabled(floatOn).setSeamlessResizeEnabled(true)
        return b.build()
    }

    private fun pipSupported(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    /** « Image dans l'image » autorisé pour Messagerie (l'utilisateur peut l'avoir coupé dans les réglages). */
    private fun pipAllowed(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        return try {
            val ops = getSystemService(APP_OPS_SERVICE) as AppOpsManager
            @Suppress("DEPRECATION")
            val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q)
                ops.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_PICTURE_IN_PICTURE, Process.myUid(), packageName)
            else ops.checkOpNoThrow(AppOpsManager.OPSTR_PICTURE_IN_PICTURE, Process.myUid(), packageName)
            mode == AppOpsManager.MODE_ALLOWED || mode == AppOpsManager.MODE_DEFAULT
        } catch (_: Throwable) { true }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        // Android 12+ entre seul (setAutoEnterEnabled) ; avant, on le demande ici
        if (floatOn && pipSupported() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            pipAsked = try { enterPictureInPictureMode(pipParams()) } catch (_: Throwable) { false }
        }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        if (!isInPictureInPictureMode) pipAsked = false
        // fermée par la croix : activité déjà arrêtée (CREATED) ; agrandie : STARTED
        val closed = !isInPictureInPictureMode && !lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.STARTED)
        pipChannel?.invokeMethod("pip", mapOf("on" to isInPictureInPictureMode, "closed" to closed))
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        pipChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "fr.louis.messagerie/pip").also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "set" -> {
                        floatOn = call.argument<Boolean>("on") == true
                        val w = call.argument<Int>("w") ?: 4
                        val h = call.argument<Int>("h") ?: 3
                        // Android refuse un rapport plus étiré que 2,39:1
                        val r = (w.toDouble() / h.coerceAtLeast(1)).coerceIn(1 / 2.3, 2.3)
                        floatRatio = Rational((r * 1000).toInt(), 1000)
                        if (pipSupported() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            try { setPictureInPictureParams(pipParams()) } catch (_: Throwable) {}
                        }
                        result.success(mapOf("supported" to pipSupported(), "allowed" to (pipSupported() && pipAllowed())))
                    }
                    // réglage « Image dans l'image » de Messagerie (s'il a été coupé)
                    "settings" -> {
                        try {
                            startActivity(Intent("android.settings.PICTURE_IN_PICTURE_SETTINGS", Uri.parse("package:$packageName")))
                        } catch (_: Exception) {
                            try {
                                startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
                            } catch (_: Exception) {}
                        }
                        result.success(true)
                    }
                    // la fenêtre « image dans l'image » est-elle là (ou en train d'arriver) ?
                    "active" -> result.success(
                        pipAsked || (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode) ||
                            (floatOn && pipSupported() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S))
                    else -> result.notImplemented()
                }
            }
        }
        // vidéo trop lourde pour un réseau : version allégée
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "fr.louis.messagerie/video").also { ch ->
            ch.setMethodCallHandler { call, result ->
                if (call.method != "shrink") result.notImplemented()
                else VideoShrink.start(
                    applicationContext, call.argument<String>("path") ?: "", call.argument<Number>("max")?.toLong() ?: 0L,
                    { p -> try { ch.invokeMethod("progress", mapOf("id" to call.argument<String>("id"), "p" to p)) } catch (_: Throwable) {} },
                    { out -> try { result.success(out) } catch (_: Throwable) {} })
            }
        }
        // conversation en mini-fenêtre par-dessus toutes les applis (bulles d'Android)
        bubbleChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "fr.louis.messagerie/bulle").also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "state" -> result.success(Bubble.state(this, call.argument<String>("key")))
                    "show" -> {
                        val key = call.argument<String>("key")
                        if (key == null) result.success("erreur")
                        else result.success(Bubble.show(this, key, call.argument<String>("name") ?: "", call.argument<ByteArray>("icon")))
                    }
                    "hide" -> { call.argument<String>("key")?.let { Bubble.hide(this, it) }; result.success(true) }
                    "settings" -> { Bubble.openSettings(this, call.argument<Boolean>("notifs") == true); result.success(true) }
                    // dans la bulle : quelle conversation, et « ouvrir dans l'appli »
                    "key" -> result.success(intent?.getStringExtra(Bubble.KEY))
                    "expand" -> {
                        val key = intent?.getStringExtra(Bubble.KEY)
                        try {
                            startActivity(Intent(this, MainActivity::class.java)
                                .setAction(Intent.ACTION_VIEW)
                                .putExtra(Share.OPEN, key)
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        } catch (_: Throwable) {}
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "fr.louis.messagerie/share").also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "take" -> {
                        val i = pending
                        pending = null
                        if (i == null) result.success(null)
                        else if (!Share.isShare(i)) result.success(mapOf("open" to i.getStringExtra(Share.OPEN)))
                        else {
                            val app = applicationContext
                            Thread {
                                val out = try { Share.read(app, i) } catch (_: Throwable) { null }
                                runOnUiThread { result.success(out) }
                            }.start()
                        }
                    }
                    "shortcuts" -> {
                        val people = call.argument<List<Map<String, Any?>>>("people") ?: emptyList()
                        val app = applicationContext
                        Thread { Share.publish(app, people) }.start()
                        result.success(true)
                    }
                    "done" -> { moveTaskToBack(true); result.success(true) }
                    else -> result.notImplemented()
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "fr.louis.messagerie/snap").setMethodCallHandler { call, result ->
            when (call.method) {
                "enabled" -> {
                    val flat = Settings.Secure.getString(contentResolver, "enabled_notification_listeners") ?: ""
                    result.success(flat.contains(ComponentName(this, SnapListener::class.java).flattenToString()))
                }
                "openSettings" -> {
                    startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(true)
                }
                // Android 13+ : une appli installée hors Play Store a les « paramètres restreints » bloqués
                "restricted" -> result.success(restricted())
                "openAppDetails" -> {
                    startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(true)
                }
                // doubles notifications : applis installées, réglages de leurs notifications, effacement automatique
                "installed" -> {
                    val pkgs = call.argument<List<String>>("packages") ?: emptyList()
                    result.success(pkgs.filter { p ->
                        try { packageManager.getApplicationInfo(p, 0); true } catch (_: Exception) { false }
                    })
                }
                "openAppNotifications" -> {
                    val p = call.argument<String>("package") ?: ""
                    try {
                        startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                            .putExtra(Settings.EXTRA_APP_PACKAGE, p)
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    } catch (_: Exception) {
                        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$p")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    }
                    result.success(true)
                }
                "setAutoClear" -> {
                    SnapListener.setAutoClear(this, call.argument<List<String>>("packages") ?: emptyList())
                    result.success(true)
                }
                // écran « Autorisations » : état de chaque autorisation utile
                "permStatus" -> {
                    fun granted(p: String) = checkSelfPermission(p) == android.content.pm.PackageManager.PERMISSION_GRANTED
                    val pm = getSystemService(POWER_SERVICE) as android.os.PowerManager
                    val nm = getSystemService(NOTIFICATION_SERVICE) as android.app.NotificationManager
                    val flat = Settings.Secure.getString(contentResolver, "enabled_notification_listeners") ?: ""
                    result.success(mapOf(
                        "notifications" to nm.areNotificationsEnabled(),
                        "contacts" to granted(android.Manifest.permission.READ_CONTACTS),
                        "mic" to granted(android.Manifest.permission.RECORD_AUDIO),
                        "camera" to granted(android.Manifest.permission.CAMERA),
                        "calendar" to granted(android.Manifest.permission.READ_CALENDAR),
                        "battery" to pm.isIgnoringBatteryOptimizations(packageName),
                        "listener" to flat.contains(ComponentName(this, SnapListener::class.java).flattenToString()),
                        "restricted" to restricted(),
                        "sdk" to Build.VERSION.SDK_INT
                    ))
                }
                "openBattery" -> {
                    try {
                        startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    } catch (_: Exception) {
                        startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    }
                    result.success(true)
                }
                "shareText" -> {
                    val t = call.argument<String>("text") ?: ""
                    startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, t), null)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(true)
                }
                // « Ouvrir l'emplacement » : l'appli Fichiers (Téléchargements), sinon le gestionnaire de fichiers
                "openFolder" -> {
                    val ok = try {
                        startActivity(Intent(android.app.DownloadManager.ACTION_VIEW_DOWNLOADS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); true
                    } catch (_: Exception) {
                        val i = packageManager.getLaunchIntentForPackage("com.google.android.documentsui")
                            ?: packageManager.getLaunchIntentForPackage("com.android.documentsui")
                        if (i != null) { startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); true } else false
                    }
                    result.success(ok)
                }
                // « Ouvrir avec… » : Word, Excel, lecteur vidéo, archives… (copie dans le cache, lecture seule)
                "openFile" -> {
                    try {
                        val f = java.io.File(call.argument<String>("path") ?: "")
                        val uri = androidx.core.content.FileProvider.getUriForFile(this, "$packageName.fichiers", f)
                        val view = Intent(Intent.ACTION_VIEW)
                            .setDataAndType(uri, call.argument<String>("mime") ?: "*/*")
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        startActivity(Intent.createChooser(view, "Ouvrir avec").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION))
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("openFile", e.message, null)
                    }
                }
                // PDF (ou autre fichier) vers une autre appli : copie dans le cache, lien temporaire en lecture
                "shareFile" -> {
                    try {
                        val f = java.io.File(call.argument<String>("path") ?: "")
                        val uri = androidx.core.content.FileProvider.getUriForFile(this, "$packageName.fichiers", f)
                        val send = Intent(Intent.ACTION_SEND)
                            .setType(call.argument<String>("mime") ?: "application/octet-stream")
                            .putExtra(Intent.EXTRA_STREAM, uri)
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        startActivity(Intent.createChooser(send, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION))
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("shareFile", e.message, null)
                    }
                }
                "position" -> Position.get(this, result)
                "agendaGranted" -> result.success(Agenda.granted(this))
                "agendaAsk" -> Agenda.ask(this, result)
                "agendaCanWrite" -> result.success(Agenda.canWrite(this))
                "agendaAskWrite" -> Agenda.askWrite(this, result)
                "agendaBirthday" -> {
                    val id = call.argument<Number>("id")?.toLong()
                    val delete = call.argument<Boolean>("delete") == true
                    val title = call.argument<String>("title") ?: ""
                    val start = call.argument<Number>("start")?.toLong() ?: 0L
                    val rrule = call.argument<String>("rrule") ?: "FREQ=YEARLY"
                    Thread {
                        val r = if (delete) Agenda.deleteBirthday(this, id) else Agenda.saveBirthday(this, id, title, start, rrule)
                        runOnUiThread { result.success(r) }
                    }.start()
                }
                "agendaEvents" -> {
                    val from = call.argument<Number>("from")?.toLong() ?: 0L
                    val to = call.argument<Number>("to")?.toLong() ?: 0L
                    Thread { val l = Agenda.events(this, from, to); runOnUiThread { result.success(l) } }.start()
                }
                "agendaOpen" -> result.success(Agenda.open(this,
                    call.argument<Number>("id")?.toLong() ?: 0L,
                    call.argument<Number>("begin")?.toLong() ?: 0L,
                    call.argument<Number>("end")?.toLong() ?: 0L))
                "drain" -> result.success(SnapListener.drain(this))
                "reply" -> {
                    val conv = call.argument<String>("conversation") ?: ""
                    val text = call.argument<String>("text") ?: ""
                    val net = call.argument<String>("net") ?: "snapchat"
                    result.success(SnapListener.reply(this, conv, text, net))
                }
                "canReply" -> result.success(SnapListener.canReply(call.argument<String>("net") ?: "snapchat", call.argument<String>("conversation") ?: ""))
                "openSnapchat" -> {
                    val i = packageManager.getLaunchIntentForPackage(SnapListener.SNAP)
                    if (i != null) startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(i != null)
                }
                // ouvre Snapchat ou TikTok (la première version installée)
                "openNetApp" -> {
                    val i = SnapListener.packagesOf(call.argument<String>("net") ?: "snapchat")
                        .firstNotNullOfOrNull { p -> packageManager.getLaunchIntentForPackage(p) }
                    if (i != null) startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(i != null)
                }
                "netInstalled" -> result.success(SnapListener.packagesOf(call.argument<String>("net") ?: "snapchat").any { p ->
                    try { packageManager.getApplicationInfo(p, 0); true } catch (_: Exception) { false }
                })
                // SMS : Google Messages installé et appli SMS par défaut ?
                "smsDefault" -> result.success(try { android.provider.Telephony.Sms.getDefaultSmsPackage(this) } catch (_: Exception) { null })
                "openStore" -> {
                    val p = call.argument<String>("package") ?: ""
                    try {
                        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=$p")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    } catch (_: Exception) {
                        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/apps/details?id=$p")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    }
                    result.success(true)
                }
                "openDefaultApps" -> {
                    try {
                        startActivity(Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    } catch (_: Exception) {
                        startActivity(Intent(Settings.ACTION_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    }
                    result.success(true)
                }
                "openApp" -> {
                    val i = packageManager.getLaunchIntentForPackage(call.argument<String>("package") ?: "")
                    if (i != null) startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(i != null)
                }
                // « Ok Claude »
                "okClaudeStatus" -> result.success(mapOf(
                    "enabled" to WakeWordService.enabled(this),
                    "state" to WakeWordService.state,
                    "progress" to WakeWordService.progress,
                    "error" to WakeWordService.lastError,
                    "claude" to WakeWordService.claudeInstalled(this),
                    "assistant" to WakeWordService.claudeIsAssistant(this),
                    "saver" to WakeWordService.saver(this),
                    "overlay" to (Build.VERSION.SDK_INT < 23 || Settings.canDrawOverlays(this)),
                    "mic" to (checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) == android.content.pm.PackageManager.PERMISSION_GRANTED)
                ))
                "okClaudeStart" -> {
                    try { WakeWordService.start(this, call.argument<String>("server")); result.success(true) } catch (e: Exception) { result.success(false) }
                }
                "okClaudeStop" -> { WakeWordService.stop(this); result.success(true) }
                "pushInit" -> {
                    val cfg = call.argument<String>("config")
                    if (cfg == null) result.success(null)
                    else Push.configure(this, cfg) { t -> runOnUiThread { result.success(t) } }
                }
                "autoUpdateStatus" -> result.success(mapOf("allowed" to AutoUpdate.allowed(this), "silent" to AutoUpdate.silentSupported()))
                "autoUpdateAllow" -> {
                    try {
                        startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        result.success(true)
                    } catch (_: Exception) { result.success(false) }
                }
                "autoUpdateNetwork" -> { AutoUpdate.reschedule(this); result.success(true) }
                "autoUpdateInstallNow" -> {
                    Thread { AutoUpdate.log(applicationContext, "« Installer maintenant »"); AutoUpdate.run(applicationContext, now = true) }.start()
                    result.success(true)
                }
                "autoUpdateLog" -> result.success(AutoUpdate.journal(this))
                // vocal → texte, sur le téléphone (peut prendre quelques secondes)
                "transcribe" -> {
                    val path = call.argument<String>("path") ?: ""
                    val app = applicationContext
                    Thread {
                        try {
                            val t = Transcribe.run(app, path)
                            runOnUiThread { result.success(t) }
                        } catch (e: Throwable) {
                            runOnUiThread { result.error("transcribe", e.message ?: e.javaClass.simpleName, null) }
                        }
                    }.start()
                }
                // mesure de l'ouverture, depuis l'appui sur l'icône
                "sinceOpen" -> result.success(Demarrage.sinceOpen())
                "startInfo" -> result.success(Demarrage.info(this))
                "remind" -> {
                    Reminder.set(this, call.argument<Int>("id") ?: 0, (call.argument<Number>("at") ?: 0).toLong(),
                        call.argument<String>("title") ?: "Rappel", call.argument<String>("body") ?: "")
                    result.success(true)
                }
                "remindCancel" -> {
                    Reminder.cancel(this, call.argument<Int>("id") ?: 0)
                    result.success(true)
                }
                "widgetUpdate" -> {
                    try { HomeWidget.refresh(this) } catch (_: Throwable) {}
                    result.success(true)
                }
                // résumé d'un groupe : la conversation part dans l'appli Claude (sinon le menu de partage)
                "shareToClaude" -> {
                    val text = call.argument<String>("text") ?: ""
                    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
                    val claude = Intent(send).setPackage("com.anthropic.claude")
                    val ok = try {
                        startActivity(claude.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); true
                    } catch (_: Exception) {
                        try { startActivity(Intent.createChooser(send, "Résumer avec…").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); false } catch (_: Exception) { false }
                    }
                    result.success(ok)
                }
                "autoUpdateNow" -> { AutoUpdate.schedule(this, now = true); result.success(true) }
                "quietChannels" -> {
                    // catégories des notifications permanentes : null = n'existe pas, true = masquée, false = visible
                    val m = HashMap<String, Any?>()
                    if (Build.VERSION.SDK_INT >= 26) {
                        val nm = getSystemService(android.app.NotificationManager::class.java)
                        for (id in listOf("connexion", "ok_claude")) {
                            val c = nm.getNotificationChannel(id)
                            m[id] = if (c == null) null else c.importance == android.app.NotificationManager.IMPORTANCE_NONE
                        }
                    }
                    result.success(m)
                }
                "openChannel" -> {
                    val id = call.argument<String>("id") ?: ""
                    try {
                        val i = if (Build.VERSION.SDK_INT >= 26)
                            Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                                .putExtra(Settings.EXTRA_CHANNEL_ID, id)
                        else Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
                        startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        result.success(true)
                    } catch (_: Exception) { result.success(false) }
                }
                "watchQuiet" -> { Watch.keepServiceOnPhone(this); result.success(true) }
                "okClaudeSaver" -> { WakeWordService.setSaver(this, call.argument<Boolean>("on") == true); result.success(true) }
                "okClaudePause" -> { WakeWordService.pause(call.argument<Boolean>("pause") ?: false); result.success(true) }
                // vocal en cours d'enregistrement : l'écran ne se met pas en veille (sinon le micro est coupé)
                "keepScreenOn" -> {
                    try {
                        if (call.argument<Boolean>("on") == true) window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        else window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } catch (_: Exception) {}
                    result.success(true)
                }
                "openOverlay" -> {
                    try {
                        startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    } catch (_: Exception) {
                        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == Position.REQUEST) {
            Position.onPermission(this, grantResults.any { it == android.content.pm.PackageManager.PERMISSION_GRANTED })
        }
        if (requestCode == Agenda.REQUEST) {
            Agenda.onPermission(grantResults.any { it == android.content.pm.PackageManager.PERMISSION_GRANTED })
        }
    }

    private fun restricted(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return false
        try {
            val ops = getSystemService(APP_OPS_SERVICE) as AppOpsManager
            @Suppress("DEPRECATION")
            val mode = ops.unsafeCheckOpNoThrow("android:access_restricted_settings", Process.myUid(), packageName)
            return mode == AppOpsManager.MODE_ERRORED || mode == AppOpsManager.MODE_IGNORED
        } catch (_: Throwable) {}
        // pas lisible : l'appli le détecte au retour des réglages
        return false
    }
}
