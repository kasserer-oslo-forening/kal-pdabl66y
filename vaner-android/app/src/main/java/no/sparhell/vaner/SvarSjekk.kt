package no.sparhell.vaner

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
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import java.util.concurrent.TimeUnit

/** Sjekker hvert kvarter om Claude har svart, og gir et varsel om nye svar. */
class SvarSjekk(ctx: Context, p: WorkerParameters) : CoroutineWorker(ctx, p) {
    override suspend fun doWork(): Result {
        val ctx = applicationContext
        if (Konto.id(ctx) == null) return Result.success()
        val uleste = Sky.uleste(ctx) ?: return Result.success()
        val prefs = ctx.getSharedPreferences("svar", Context.MODE_PRIVATE)
        val varslet = prefs.getStringSet("varslet", emptySet()) ?: emptySet()
        val nye = uleste.filterNot { it in varslet }
        if (nye.isNotEmpty()) visVarsel(ctx)
        prefs.edit().putStringSet("varslet", uleste.toSet()).apply()
        return Result.success()
    }

    companion object {
        private const val KANAL = "claude"

        fun planlegg(ctx: Context) {
            WorkManager.getInstance(ctx).enqueueUniquePeriodicWork(
                "svar-sjekk", ExistingPeriodicWorkPolicy.KEEP,
                PeriodicWorkRequestBuilder<SvarSjekk>(15, TimeUnit.MINUTES).build(),
            )
        }

        fun stopp(ctx: Context) = WorkManager.getInstance(ctx).cancelUniqueWork("svar-sjekk")

        fun visVarsel(ctx: Context) {
            if (Build.VERSION.SDK_INT >= 33 &&
                ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
            ) return
            ctx.getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(KANAL, "Svar fra Claude", NotificationManager.IMPORTANCE_DEFAULT),
            )
            val apne = PendingIntent.getActivity(
                ctx, 7, Intent(ctx, MainActivity::class.java).putExtra("apne_claude", true)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val v = NotificationCompat.Builder(ctx, KANAL)
                .setSmallIcon(R.drawable.ic_varsel)
                .setContentTitle("Claude har svart")
                .setContentText("Trykk for å lese svaret i Vaner.")
                .setContentIntent(apne)
                .setAutoCancel(true)
                .build()
            NotificationManagerCompat.from(ctx).notify(4242, v)
        }
    }
}
