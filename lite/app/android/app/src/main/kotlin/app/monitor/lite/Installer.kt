package app.monitor.lite

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build
import androidx.core.content.IntentCompat
import java.io.File

/**
 * Installs a downloaded update through Android's PackageInstaller, which
 * reports back how it went (2.0.1 to 2.3.0 handed the file to the system
 * viewer and never learned what happened). Every step lands in the device's
 * log.txt in the shared folder.
 */
object Installer {
    private const val ACTION = "app.monitor.lite.INSTALL_STATUS"
    const val EXTRA_AUTO = "app.monitor.lite.AUTO"
    const val EXTRA_FILE = "app.monitor.lite.FILE"
    private const val PREFS = "installer"

    /** Android's confirmation screen for an update nobody has tapped yet,
     *  while this process lives. */
    @Volatile var pendingConfirm: Intent? = null

    /**
     * An update that waits for one tap (notifications off, or nobody saw
     * the notification): remembered so the background job does not install
     * it again every 3 hours (the Pixel did, 2026-11-28/29, ten times), and
     * so it opens the next time Monitor App is opened.
     */
    fun markWaiting(ctx: Context, file: String) {
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString("waiting", file).apply()
    }

    fun waitingFile(ctx: Context): File? {
        val path = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString("waiting", null) ?: return null
        val f = File(path)
        // Gone, or already installed (monitor-app-2.7.4.apk while 2.7.4 runs).
        val v = f.name.removePrefix("monitor-app-").removeSuffix(".apk")
        if (!f.exists() || Updater.compare(v, BuildConfig.VERSION_NAME) <= 0) {
            clearWaiting(ctx)
            return null
        }
        return f
    }

    fun clearWaiting(ctx: Context) {
        pendingConfirm = null
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().remove("waiting").apply()
    }

    /** Called when the app's screen shows: opens a waiting confirmation, or
     *  starts the waiting install again now that a foreground screen can
     *  show Android's prompt. */
    fun resumeWaiting(act: MainActivity) {
        val confirm = pendingConfirm
        if (confirm != null) {
            pendingConfirm = null
            runCatching { act.startActivity(confirm) }
                .onSuccess { Collector.logToFolder(act, "install confirmation opened (it was waiting for the app to open)"); return }
                .onFailure { Collector.logToFolder(act, "install confirmation could not be reopened ($it); starting the install again") }
        }
        val f = waitingFile(act) ?: return
        // Asked at most every 6 hours, so a "Cancel" is not met with the
        // same prompt each time the app comes to the front.
        val prefs = act.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val now = System.currentTimeMillis()
        if (now - prefs.getLong("askedAt", 0L) < INSTALL_RETRY_MS) return
        prefs.edit().putLong("askedAt", now).apply()
        Thread {
            val r = runCatching { install(act.applicationContext, f) }.getOrElse { "ERROR $it" }
            Collector.logToFolder(act, "update: waiting ${f.name} started again with the app open: $r")
        }.start()
    }

    /** "permission": Install unknown apps is off for this app and its
     *  settings page was opened. "started": Android has the update. */
    @Synchronized
    fun install(ctx: Context, f: File, auto: Boolean = false): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !ctx.packageManager.canRequestPackageInstalls()) {
            Collector.logToFolder(ctx, "install needs Install unknown apps for Monitor App${if (auto) "" else "; opening that setting"}")
            return "permission"
        }
        val pi = ctx.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(ctx.packageName)
        // No tap when this app installed the running version (Android 12+).
        // Otherwise Android still asks once (STATUS_PENDING_USER_ACTION).
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
        }
        // Clean up before creating anything: older versions can already
        // have exhausted the tablet's session quota.
        val now = System.currentTimeMillis()
        for (old in pi.mySessions) {
            val age = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) now - old.createdMillis else null
            if (canRetireInstall(ctx.packageName, old.appPackageName, old.isActive, old.isSealed, age)) {
                runCatching { pi.abandonSession(old.sessionId) }
                    .onFailure { Collector.logToFolder(ctx, "update: could not retire old session: $it") }
            }
        }
        val id = pi.createSession(params)
        stageInstall(id, pi::abandonSession) {
            pi.openSession(id).use { s ->
                s.openWrite("update.apk", 0, f.length()).use { out ->
                    f.inputStream().use { it.copyTo(out) }
                    s.fsync(out)
                }
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                    (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
                val intent = Intent(ctx, InstallReceiver::class.java).setAction(ACTION).setPackage(ctx.packageName)
                    .putExtra(EXTRA_AUTO, auto)
                    .putExtra(EXTRA_FILE, f.absolutePath)
                val sender = PendingIntent.getBroadcast(ctx, id, intent, flags).intentSender
                ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putInt("session", id).apply()
                s.commit(sender)
            }
        }
        Collector.logToFolder(ctx, "install handed to Android (${f.length() / 1024} KB)")
        return "started"
    }

    // Abandoning an older install can deliver its failure after the new
    // confirmation has arrived. Never clear the newer prompt in that case.
    fun isCurrent(ctx: Context, intent: Intent): Boolean {
        val id = intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1)
        return ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getInt("session", id) == id
    }
}

class InstallReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        if (!Installer.isCurrent(ctx, intent)) return
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, Int.MIN_VALUE)
        val msg = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
        when (status) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                val confirm = IntentCompat.getParcelableExtra(intent, Intent.EXTRA_INTENT, Intent::class.java)
                if (confirm == null) {
                    Collector.logToFolder(ctx, "ERROR install wants a confirmation but Android gave none")
                    return
                }
                Collector.logToFolder(ctx, "install waiting for your confirmation")
                // Opened from the app's own screen when it is showing. From
                // here (a broadcast) Android 14+ silently blocks it: the Pixel
                // sat at "waiting for your confirmation" with a full bar on
                // 2026-11-27. Otherwise a notification opens it on a tap.
                val act = if (intent.getBooleanExtra(Installer.EXTRA_AUTO, false)) null else MainActivity.resumed?.get()
                if (act != null) {
                    act.runOnUiThread {
                        runCatching { act.startActivity(confirm) }
                            .onSuccess { Collector.logToFolder(ctx, "install confirmation opened") }
                            .onFailure {
                                Collector.logToFolder(ctx, "ERROR could not open the install confirmation: $it")
                                notifyConfirm(ctx, confirm)
                            }
                    }
                } else {
                    // Kept for the next time the app's screen shows, and
                    // offered as a notification meanwhile.
                    Installer.pendingConfirm = confirm
                    intent.getStringExtra(Installer.EXTRA_FILE)?.let { Installer.markWaiting(ctx, it) }
                    notifyConfirm(ctx, confirm)
                    Collector.logToFolder(ctx, "install will open the next time Monitor App is opened")
                }
            }
            PackageInstaller.STATUS_SUCCESS -> {
                Installer.clearWaiting(ctx)
                Collector.logToFolder(ctx, "install succeeded")
            }
            else -> {
                Installer.clearWaiting(ctx)
                Collector.logToFolder(ctx, "ERROR install failed: status=$status ${msg ?: ""}")
            }
        }
    }

    private fun notifyConfirm(ctx: Context, confirm: Intent) {
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val tap = PendingIntent.getActivity(ctx, 9, confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), flags)
        Alerts.post(ctx, "update", 9, Collector.deviceName(ctx), "Monitor App update ready",
            "Tap to install it. After this one, updates install on their own.", tap)
    }
}
