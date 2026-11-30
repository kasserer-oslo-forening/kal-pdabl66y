package no.sparhell.vaner

import android.Manifest
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId

/**
 * Påminnelser: én alarm per vane med klokkeslett. Når alarmen går, sjekkes det om vanen
 * skal gjøres i dag og ikke er gjort. Bare da kommer varselet, med knappen «Gjort».
 * Alarmen settes så på nytt for neste dag.
 */
object Paminnelser {
    private const val KANAL = "paminnelser"
    const val EKSTRA_ID = "vane_id"
    const val EKSTRA_RUTINE = "rutine_id"

    fun lagKanal(ctx: Context) {
        val kanal = NotificationChannel(KANAL, "Påminnelser", NotificationManager.IMPORTANCE_DEFAULT).apply {
            description = "Påminnelser om vaner som ikke er gjort ennå"
        }
        ctx.getSystemService(NotificationManager::class.java).createNotificationChannel(kanal)
    }

    private fun alarmIntent(ctx: Context, id: String): PendingIntent =
        PendingIntent.getBroadcast(
            ctx, id.hashCode(),
            Intent(ctx, PaminnelseMottaker::class.java).putExtra(EKSTRA_ID, id),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

    private fun rutineIntent(ctx: Context, id: String): PendingIntent =
        PendingIntent.getBroadcast(
            ctx, "rutine:$id".hashCode(),
            Intent(ctx, RutineMottaker::class.java).putExtra(EKSTRA_RUTINE, id),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

    /** Setter (eller fjerner) alarmene for alle vanene og rutinene. */
    fun planleggAlle(ctx: Context, fjernet: Collection<String> = emptyList()) {
        val am = ctx.getSystemService(AlarmManager::class.java)
        fjernet.forEach { am.cancel(alarmIntent(ctx, it)) }
        val d = Lager.last(ctx)
        d.vaner.forEach { planlegg(ctx, it) }
        d.rutiner.forEach { planleggRutine(ctx, it) }
    }

    /** Én påminnelse per rutine på klokkeslettet, hvis påminnelsen er på. */
    fun planleggRutine(ctx: Context, r: Rutine) {
        val am = ctx.getSystemService(AlarmManager::class.java)
        val pi = rutineIntent(ctx, r.id)
        if (!r.paminnelse) { am.cancel(pi); return }
        var neste = LocalDateTime.of(LocalDate.now(), r.tid)
        if (!neste.isAfter(LocalDateTime.now())) neste = neste.plusDays(1)
        am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, neste.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli(), pi)
    }

    fun avbrytRutine(ctx: Context, id: String) {
        ctx.getSystemService(AlarmManager::class.java).cancel(rutineIntent(ctx, id))
        NotificationManagerCompat.from(ctx).cancel("rutine:$id".hashCode())
    }

    /** Varsel for rutinen: bare hvis noen av vanene i den skal gjøres i dag og ikke er gjort. */
    fun visRutineVarsel(ctx: Context, r: Rutine) {
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return
        val d = Lager.last(ctx)
        val idag = LocalDate.now()
        val dagens = d.vanerI(r).filter { d.forfaller(it, idag) && !d.hoppet(it, idag) }
        val igjen = dagens.filterNot { d.gjort(it, idag) }
        if (igjen.isEmpty()) return
        lagKanal(ctx)
        val apne = PendingIntent.getActivity(
            ctx, 0, Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val tekst = igjen.joinToString(", ") { it.navn }
        val varsel = NotificationCompat.Builder(ctx, KANAL)
            .setSmallIcon(R.drawable.ic_varsel)
            .setContentTitle("${r.navn} · ${igjen.size} ${if (igjen.size == 1) "vane" else "vaner"} igjen")
            .setContentText(tekst)
            .setStyle(NotificationCompat.BigTextStyle().bigText(tekst))
            .setContentIntent(apne)
            .setAutoCancel(true)
            .build()
        NotificationManagerCompat.from(ctx).notify("rutine:${r.id}".hashCode(), varsel)
    }

    fun avbrytAlle(ctx: Context, ider: Collection<String>) {
        val am = ctx.getSystemService(AlarmManager::class.java)
        ider.forEach { am.cancel(alarmIntent(ctx, it)); NotificationManagerCompat.from(ctx).cancel(it.hashCode()) }
    }

    fun planlegg(ctx: Context, v: Vane) {
        val am = ctx.getSystemService(AlarmManager::class.java)
        val pi = alarmIntent(ctx, v.id)
        val tid = v.paminnelse
        if (tid == null) { am.cancel(pi); return }
        var neste = LocalDateTime.of(LocalDate.now(), tid)
        if (!neste.isAfter(LocalDateTime.now())) neste = neste.plusDays(1)
        val ms = neste.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
        // Ikke eksakt alarm (krever ekstra tillatelse), men den går også når telefonen hviler.
        am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, ms, pi)
    }

    fun visVarsel(ctx: Context, v: Vane) {
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return
        lagKanal(ctx)
        val apne = PendingIntent.getActivity(
            ctx, 0, Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val gjort = PendingIntent.getBroadcast(
            ctx, v.id.hashCode() + 1,
            Intent(ctx, GjortMottaker::class.java).putExtra(EKSTRA_ID, v.id),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val tekst = when {
            v.type == Type.TELL -> "${Lager.last(ctx).verdi(v.id, LocalDate.now()).coerceAtLeast(0)} av ${v.maal} ${v.enhet}".trim()
            v.maalTekst.isNotBlank() -> v.maalTekst
            else -> "Ikke krysset av i dag ennå"
        }
        val varsel = NotificationCompat.Builder(ctx, KANAL)
            .setSmallIcon(R.drawable.ic_varsel)
            .setContentTitle(v.navn)
            .setContentText(tekst)
            .setContentIntent(apne)
            .setAutoCancel(true)
            .addAction(0, if (v.type == Type.TELL) "+1" else "Gjort", gjort)
            .build()
        NotificationManagerCompat.from(ctx).notify(v.id.hashCode(), varsel)
    }
}

class PaminnelseMottaker : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        val id = intent.getStringExtra(Paminnelser.EKSTRA_ID) ?: return
        if (Konto.id(ctx) == null) return
        val data = Lager.last(ctx)
        val v = data.vaner.firstOrNull { it.id == id } ?: return
        val idag = LocalDate.now()
        if (data.forfaller(v, idag) && !data.gjort(v, idag) && !data.hoppet(v, idag)) Paminnelser.visVarsel(ctx, v)
        Paminnelser.planlegg(ctx, v)
    }
}

class RutineMottaker : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        val id = intent.getStringExtra(Paminnelser.EKSTRA_RUTINE) ?: return
        if (Konto.id(ctx) == null) return
        val r = Lager.last(ctx).rutiner.firstOrNull { it.id == id } ?: return
        Paminnelser.visRutineVarsel(ctx, r)
        Paminnelser.planleggRutine(ctx, r)
    }
}

class GjortMottaker : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        val id = intent.getStringExtra(Paminnelser.EKSTRA_ID) ?: return
        val data = Lager.last(ctx)
        val v = data.vaner.firstOrNull { it.id == id } ?: return
        val idag = LocalDate.now()
        val ny = (data.verdi(id, idag).coerceAtLeast(0) + 1).coerceAtMost(v.antallMaal)
        Lager.settVerdi(ctx, id, idag, ny)
        Sky.pushNaa(ctx.applicationContext, goAsync())
        if (ny >= v.antallMaal) NotificationManagerCompat.from(ctx).cancel(id.hashCode())
        else Paminnelser.visVarsel(ctx, v)
    }
}

class OppstartMottaker : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        Paminnelser.planleggAlle(ctx)
    }
}
