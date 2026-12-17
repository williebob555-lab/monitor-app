package app.monitor.lite

import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Turns Tailscale back on when it goes off (Wilson 2026-12-17: "can the
 * monitor app tell tailscale to start on my phone/tablet if it turns off").
 *
 * Each collector run already knows whether this device has a Tailscale
 * address. When it has none, this sends the Tailscale app its documented
 * "connect" broadcast (com.tailscale.ipn.CONNECT_VPN to IPNReceiver, the same
 * one Tasker uses). Tailscale then starts its VPN if it is signed in and still
 * holds Android's VPN permission; if not, Tailscale itself posts a "Connection
 * failed, open Tailscale" notification. Attempts back off (now, 2, 5, 15, 30,
 * then every 60 minutes) and every step is written to the device's log.txt,
 * so whether it worked can be read from the synced Monitor folder.
 *
 * Off for every device with "tailscale": {"keepOn": false} in the Monitor
 * folder's settings.json (lite/FORMAT.md).
 */
object TailscaleKeeper {
    const val PKG = "com.tailscale.ipn"
    const val RECEIVER = "com.tailscale.ipn.IPNReceiver"
    const val ACTION_CONNECT = "com.tailscale.ipn.CONNECT_VPN"
    /** Seconds to wait after attempt n before attempt n+1. */
    private val WAIT_S = longArrayOf(0, 120, 300, 900, 1800, 3600)
    /** After an attempt, the next run comes this soon to see if it worked. */
    const val CHECK_AFTER_S = 30

    class Outcome(val reading: JSONObject, val checkSoon: Boolean)

    fun check(ctx: Context, root: File, dir: File, ip: String?, nowS: Long): Outcome {
        val p = Collector.prefs(ctx)
        val downSince = p.getLong("tsDownSince", 0)
        val attempts = p.getInt("tsAttempts", 0)
        val lastAttempt = p.getLong("tsLastAttempt", 0)
        val enabled = enabled(root)
        val installed = installed(ctx)
        fun reading(value: String, level: String? = null): JSONObject {
            val o = JSONObject().put("key", "ts.keeper").put("label", "Auto-reconnect").put("value", value).put("group", "Tailscale")
            p.getString("tsLastNote", null)?.let { o.put("note", it) }
            level?.let { o.put("level", it) }
            return o
        }

        if (ip != null) {
            if (downSince > 0) {
                val down = nowS - downSince
                val note = if (attempts > 0) {
                    val since = nowS - lastAttempt
                    Collector.log(dir, "tailscale: back up ($ip) ${since}s after connect attempt $attempts; was down ${down}s")
                    Collector.event(ctx, "tailscale.reconnected", detail = "after $attempts attempt(s), down ${down}s")
                    "Reconnected ${clock(nowS)} after $attempts attempt(s), down ${minutes(down)}"
                } else {
                    Collector.log(dir, "tailscale: back up ($ip) on its own; was down ${down}s")
                    "Came back on its own ${clock(nowS)}, down ${minutes(down)}"
                }
                p.edit().remove("tsDownSince").remove("tsAttempts").remove("tsLastAttempt").remove("tsSkip")
                    .putString("tsLastNote", note).apply()
            }
            return Outcome(reading(if (enabled) "On" else "Off (settings.json)"), false)
        }

        // No Tailscale address.
        if (downSince == 0L) {
            p.edit().putLong("tsDownSince", nowS).apply()
            Collector.log(dir, "tailscale: down (no Tailscale address)")
        }
        val skip = when {
            !installed -> "Tailscale app not installed"
            !enabled -> "Off (settings.json)"
            otherVpn(ctx) -> "Another VPN is on"
            else -> null
        }
        if (skip != null) {
            if (p.getString("tsSkip", null) != skip) {
                Collector.log(dir, "tailscale: not reconnecting: $skip")
                p.edit().putString("tsSkip", skip).apply()
            }
            return Outcome(reading(skip, if (enabled) "warn" else null), false)
        }
        val wait = WAIT_S[attempts.coerceAtMost(WAIT_S.size - 1)]
        if (attempts > 0 && nowS - lastAttempt < wait) {
            return Outcome(reading("Trying (attempt $attempts)", "fault"), false)
        }
        val n = attempts + 1
        val sent = runCatching {
            ctx.sendBroadcast(Intent(ACTION_CONNECT).setClassName(PKG, RECEIVER)
                .addFlags(Intent.FLAG_INCLUDE_STOPPED_PACKAGES or Intent.FLAG_RECEIVER_FOREGROUND))
        }
        val down = nowS - (if (downSince == 0L) nowS else downSince)
        val note: String
        if (sent.isSuccess) {
            val hint = if (n >= 3) "; still down after ${n - 1} tries: Tailscale may be signed out, force-stopped, or another app took the VPN slot (open Tailscale)" else ""
            Collector.log(dir, "tailscale: down ${down}s, sent connect to the Tailscale app (attempt $n)$hint")
            note = "Sent connect ${clock(nowS)} (attempt $n)"
        } else {
            Collector.log(dir, "ERROR tailscale: connect broadcast failed (attempt $n): ${sent.exceptionOrNull()}")
            note = "Connect failed ${clock(nowS)}: ${sent.exceptionOrNull()?.javaClass?.simpleName}"
        }
        if (n == 1) Collector.event(ctx, "tailscale.down", detail = "sent connect to the Tailscale app")
        p.edit().putInt("tsAttempts", n).putLong("tsLastAttempt", nowS).remove("tsSkip").putString("tsLastNote", note).apply()
        return Outcome(reading("Trying (attempt $n)", "fault"), sent.isSuccess)
    }

    /** settings.json "tailscale": {"keepOn": false} turns it off; anything else = on. */
    fun enabled(root: File): Boolean = runCatching {
        JSONObject(File(root, "settings.json").readText()).optJSONObject("tailscale")?.optBoolean("keepOn", true)
    }.getOrNull() ?: true

    fun installed(ctx: Context): Boolean = runCatching {
        ctx.packageManager.getPackageInfo(PKG, 0); true
    }.getOrDefault(false)

    /** A VPN is up but it isn't Tailscale (no Tailscale address): connecting
     *  Tailscale would take Android's one VPN slot from it, so leave it. */
    private fun otherVpn(ctx: Context): Boolean = runCatching {
        val cm = ctx.getSystemService(ConnectivityManager::class.java)
        cm.allNetworks.any { cm.getNetworkCapabilities(it)?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true }
    }.getOrDefault(false)

    private fun clock(nowS: Long) = SimpleDateFormat("MMM d HH:mm", Locale.US).format(Date(nowS * 1000))
    private fun minutes(s: Long) = if (s < 90) "${s}s" else "${(s + 30) / 60} min"
}
