package no.sparhell.hjem

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import org.json.JSONArray
import java.time.Instant
import java.util.concurrent.TimeUnit

/**
 * Varsel ved nye beskjeder og ting på listene (0.3, Tor 2.12.2026).
 * Android-appen har ikke push fra serveren, så den sjekker hvert 15. minutt i bakgrunnen (WorkManager)
 * og varsler om det som er nytt siden sist: beskjeder til deg (eller til alle, fra noen andre) og
 * ting andre har lagt på handle- eller huskelista. Veggskjerm og e-ink varsler ikke.
 */
object Varsler {
    const val KANAL = "hjem-nytt"
    private const val JOBB = "hjem-varsler"

    val pa: Boolean get() = Api.prefs.getBoolean("varsler", true)

    fun sett(ctx: Context, på: Boolean) {
        Api.prefs.edit().putBoolean("varsler", på).apply()
        planlegg(ctx)
    }

    fun planlegg(ctx: Context) {
        val wm = WorkManager.getInstance(ctx)
        val vegg = (Api.prefs.getString("visning", "auto") ?: "auto") != "auto"
        if (!pa || vegg) { wm.cancelUniqueWork(JOBB); return }
        if (Api.prefs.getString("varslerSist", null) == null) {
            Api.prefs.edit().putString("varslerSist", Instant.now().toString()).apply()
        }
        val jobb = PeriodicWorkRequestBuilder<VarselJobb>(15, TimeUnit.MINUTES)
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .build()
        wm.enqueueUniquePeriodicWork(JOBB, ExistingPeriodicWorkPolicy.KEEP, jobb)
    }

    fun lagKanal(ctx: Context) {
        if (Build.VERSION.SDK_INT >= 26) {
            val k = NotificationChannel(KANAL, "Beskjeder og lister", NotificationManager.IMPORTANCE_DEFAULT)
            ctx.getSystemService(NotificationManager::class.java).createNotificationChannel(k)
        }
    }
}

class VarselJobb(ctx: Context, params: WorkerParameters) : CoroutineWorker(ctx, params) {
    override suspend fun doWork(): Result {
        Api.init(applicationContext)
        if (!Api.innlogget || !Varsler.pa) return Result.success()
        val hvem = Api.prefs.getString("hvem", "Elisabeth") ?: "Elisabeth"
        val sist = Api.prefs.getString("varslerSist", null) ?: Instant.now().toString()
        val nå = Instant.now().toString()
        return try {
            val beskjeder = JSONArray(Api.rest("GET", "hjem_beskjed", Api.q(
                "select" to "id,fra,til,tekst,created_at", "created_at" to "gt.$sist", "arkivert" to "eq.false", "order" to "created_at")))
            val liste = JSONArray(Api.rest("GET", "hjem_liste", Api.q(
                "select" to "id,liste,tekst,laget_av,created_at", "created_at" to "gt.$sist", "done" to "eq.false", "order" to "created_at")))
            Varsler.lagKanal(applicationContext)
            for (i in 0 until beskjeder.length()) {
                val b = beskjeder.getJSONObject(i)
                val fra = b.optString("fra"); val til = b.optString("til")
                if (til == hvem || (til == "Alle" && fra != hvem)) {
                    vis(b.optString("id"), "Beskjed fra $fra", b.optString("tekst").ifBlank { "Ny tegning" })
                }
            }
            for (i in 0 until liste.length()) {
                val r = liste.getJSONObject(i)
                val av = r.optString("laget_av")
                if (av != hvem) {
                    val tittel = if (r.optString("liste") == "handle") "Handlelista" else "Huskelista"
                    vis(r.optString("id"), tittel, "${av.ifBlank { "Noen" }} la til: ${r.optString("tekst")}")
                }
            }
            Api.prefs.edit().putString("varslerSist", nå).apply()
            Result.success()
        } catch (e: Exception) {
            Result.retry()
        }
    }

    private fun vis(id: String, tittel: String, tekst: String) {
        val ctx = applicationContext
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        val åpne = PendingIntent.getActivity(ctx, 0, Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val n = NotificationCompat.Builder(ctx, Varsler.KANAL)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(tittel)
            .setContentText(tekst)
            .setStyle(NotificationCompat.BigTextStyle().bigText(tekst))
            .setContentIntent(åpne)
            .setAutoCancel(true)
            .build()
        NotificationManagerCompat.from(ctx).notify(id.hashCode(), n)
    }
}
