package lt.vakaris.ten

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.TrafficStats
import android.os.Process
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** Addresses of the stations on the home PC (Tailscale Funnel, public HTTPS). */
object Ten {
    const val BASE = "https://desktop-vo10fn0.tailca3915.ts.net"
    const val RADIO_STREAM = "$BASE/stream"
    const val RADIO_NOW = "$BASE/api/now"
    const val TV_BASE = "$BASE:8443"
    const val TV_STREAM = "$TV_BASE/live.m3u8"
    const val TV_STATUS = "$TV_BASE/status.json"
    const val PC_DEFAULT = "http://desktop-vo10fn0.tailca3915.ts.net:8650"

    /** 10 TV: 2200k video + 128k audio ≈ 1 GB per hour. */
    const val TV_MB_PER_HOUR = 1050
}

object Net {
    suspend fun getJson(url: String): JSONObject? = withContext(Dispatchers.IO) {
        try {
            val c = URL(url).openConnection() as HttpURLConnection
            c.connectTimeout = 7000; c.readTimeout = 7000
            c.useCaches = false
            c.setRequestProperty("Accept-Encoding", "gzip")
            try {
                if (c.responseCode != 200) return@withContext null
                val input = if (c.contentEncoding == "gzip") java.util.zip.GZIPInputStream(c.inputStream) else c.inputStream
                JSONObject(input.bufferedReader().readText())
            } finally { c.disconnect() }
        } catch (_: Exception) { null }
    }

    /** POST JSON, returns HTTP status or -1. */
    suspend fun postJson(url: String, body: JSONObject): Int = withContext(Dispatchers.IO) {
        try {
            val c = URL(url).openConnection() as HttpURLConnection
            c.requestMethod = "POST"; c.doOutput = true
            c.connectTimeout = 8000; c.readTimeout = 8000
            c.setRequestProperty("Content-Type", "application/json")
            c.outputStream.use { it.write(body.toString().toByteArray()) }
            val code = c.responseCode
            c.disconnect(); code
        } catch (_: Exception) { -1 }
    }

    /** True on mobile data (or any network that costs money). */
    fun isMetered(ctx: Context): Boolean {
        val cm = ctx.getSystemService(ConnectivityManager::class.java) ?: return false
        val caps = cm.getNetworkCapabilities(cm.activeNetwork) ?: return false
        return !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
    }

    fun online(ctx: Context): Boolean {
        val cm = ctx.getSystemService(ConnectivityManager::class.java) ?: return true
        return cm.getNetworkCapabilities(cm.activeNetwork)
            ?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true
    }
}

/** Counts how much internet this app used this month (received + sent bytes). */
object DataMeter {
    private const val P = "data"

    @Synchronized
    fun tick(ctx: Context): Long {
        val now = TrafficStats.getUidRxBytes(Process.myUid()).coerceAtLeast(0) +
                TrafficStats.getUidTxBytes(Process.myUid()).coerceAtLeast(0)
        val sp = ctx.getSharedPreferences(P, Context.MODE_PRIVATE)
        val month = SimpleDateFormat("yyyy-MM", Locale.US).format(Date())
        var total = if (sp.getString("month", "") == month) sp.getLong("total", 0) else 0L
        val last = sp.getLong("last", -1)
        if (last in 0..now) total += now - last else if (last > now) total += now // phone restarted
        sp.edit().putString("month", month).putLong("total", total).putLong("last", now).apply()
        return total
    }

    fun pretty(bytes: Long): String {
        val mb = bytes / 1048576.0
        return if (mb >= 1024) String.format(Locale("lt"), "%.2f GB", mb / 1024) else String.format(Locale("lt"), "%.0f MB", mb)
    }
}

object Prefs {
    fun sp(ctx: Context) = ctx.getSharedPreferences("settings", Context.MODE_PRIVATE)
    fun saver(ctx: Context) = sp(ctx).getBoolean("saver", true)
    fun pcUrl(ctx: Context) = sp(ctx).getString("pc", Ten.PC_DEFAULT) ?: Ten.PC_DEFAULT
}
