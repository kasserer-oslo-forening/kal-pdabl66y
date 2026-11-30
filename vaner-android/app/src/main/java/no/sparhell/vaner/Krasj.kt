package no.sparhell.vaner

import android.content.Context
import android.os.Build
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import kotlin.concurrent.thread

/**
 * Krasjrapporter (01.12.2026): et krasj lagres som fil på telefonen og sendes til Supabase-tabellen
 * «krasjrapporter» neste gang appen starter. Bare stakkspor, appversjon og telefonmodell – ingen innhold fra appen.
 */
object Krasj {
    private const val URL_ = "https://oqdjxiokzjepznvhbvkn.supabase.co/rest/v1/krasjrapporter"
    private const val NOKKEL = "sb_publishable_PxQBW9-6M1Xm3YKiSWI6ow_1XNsT0YH"

    fun start(ctx: Context) {
        val app = ctx.applicationContext
        val mappe = File(app.filesDir, "krasj").apply { mkdirs() }
        val forrige = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { t, e ->
            runCatching {
                val pi = app.packageManager.getPackageInfo(app.packageName, 0)
                @Suppress("DEPRECATION") val bygg = if (Build.VERSION.SDK_INT >= 28) pi.longVersionCode else pi.versionCode.toLong()
                val versjon = "${pi.versionName} ($bygg)"
                val rad = JSONObject().put("app", "vaner").put("plattform", "android").put("versjon", versjon)
                    .put("enhet", "${Build.MANUFACTURER} ${Build.MODEL} (Android ${Build.VERSION.RELEASE})")
                    .put("data", JSONObject().put("trad", t.name).put("feil", e.toString()).put("stakk", e.stackTraceToString().take(60000)))
                File(mappe, "${System.currentTimeMillis()}.json").writeText(rad.toString())
            }
            forrige?.uncaughtException(t, e)
        }
        thread(name = "krasj-send") { sendLagrede(mappe) }
    }

    private fun sendLagrede(mappe: File) {
        mappe.listFiles()?.sortedBy { it.name }?.forEach { f ->
            val ok = runCatching {
                val c = URL(URL_).openConnection() as HttpURLConnection
                c.requestMethod = "POST"; c.doOutput = true; c.connectTimeout = 15000; c.readTimeout = 15000
                c.setRequestProperty("apikey", NOKKEL); c.setRequestProperty("Content-Type", "application/json")
                c.setRequestProperty("Prefer", "return=minimal")
                c.outputStream.use { it.write(f.readBytes()) }
                val kode = c.responseCode; c.disconnect()
                kode in 200..499
            }.getOrDefault(false)
            if (ok) f.delete() else return
        }
    }
}
