package no.sparhell.vaner

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import com.google.android.play.core.appupdate.AppUpdateManagerFactory
import com.google.android.play.core.install.model.UpdateAvailability
import kotlinx.coroutines.flow.MutableStateFlow
import org.json.JSONArray

/**
 * Ny versjon og hva som er nytt.
 * - Ved oppstart spør appen Google Play om en nyere versjon er klar. Da får Claude-knappen en rød prikk,
 *   og et trykk viser en boble med «Din nye versjon av Vaner er klar» som åpner Play Butikk.
 * - Første gang appen åpnes etter en oppdatering, vises en boble under Claude-knappen med hva som er nytt
 *   (fra assets/patchnotes.json). Den kan lukkes, sveipes bort, eller slås av helt («Ikke vis dette igjen»).
 */
object Oppdatering {
    data class Notat(val versjon: String, val dato: String, val punkter: List<String>)

    /** Versjonskoden Play har klar, eller null. */
    val nyVersjon = MutableStateFlow<Int?>(null)
    /** Sann når Play har en nyere versjon klar, også om hun har lukket boblen (for «Hent oppdateringen» i chatten). */
    val oppdateringKlar = MutableStateFlow(false)
    /** Notatene som skal vises i «ny versjon installert»-boblen. Tom = ingen boble. */
    val nytt = MutableStateFlow<List<Notat>>(emptyList())

    private fun prefs(ctx: Context) = ctx.getSharedPreferences("oppdatering", Context.MODE_PRIVATE)

    fun versjon(ctx: Context): String =
        runCatching { ctx.packageManager.getPackageInfo(ctx.packageName, 0).versionName }.getOrNull() ?: "0"

    fun alleNotater(ctx: Context): List<Notat> = runCatching {
        val a = JSONArray(ctx.assets.open("patchnotes.json").bufferedReader().use { it.readText() })
        (0 until a.length()).map { i ->
            val o = a.getJSONObject(i)
            val p = o.getJSONArray("punkter")
            Notat(o.getString("versjon"), o.optString("dato"), (0 until p.length()).map { p.getString(it) })
        }.sortedWith { x, y -> sammenlign(y.versjon, x.versjon) }
    }.getOrDefault(emptyList())

    /** Sammenligner versjoner som «0.10» og «0.9» tall for tall. */
    fun sammenlign(a: String, b: String): Int {
        val x = a.split('.').map { it.toIntOrNull() ?: 0 }
        val y = b.split('.').map { it.toIntOrNull() ?: 0 }
        for (i in 0 until maxOf(x.size, y.size)) {
            val c = (x.getOrElse(i) { 0 }).compareTo(y.getOrElse(i) { 0 })
            if (c != 0) return c
        }
        return 0
    }

    fun visHvaErNytt(ctx: Context) = !prefs(ctx).getBoolean("aldri_vis", false)
    fun settVisHvaErNytt(ctx: Context, vis: Boolean) {
        prefs(ctx).edit().putBoolean("aldri_vis", !vis).apply()
        if (!vis) nytt.value = emptyList()
    }

    /** Kalles ved oppstart: er dette første åpning etter en oppdatering, vises hva som er nytt. */
    fun sjekkInstallert(ctx: Context) {
        val p = prefs(ctx)
        val naa = versjon(ctx)
        // Har hun brukt appen før denne funksjonen kom (0.5), regnes det som en oppdatering fra 0.5.
        val sist = p.getString("sist_sett", null) ?: if (Konto.id(ctx) != null) "0.5" else naa
        p.edit().putString("sist_sett", naa).apply()
        if (sammenlign(naa, sist) <= 0 || !visHvaErNytt(ctx)) return
        nytt.value = alleNotater(ctx).filter { sammenlign(it.versjon, sist) > 0 && sammenlign(it.versjon, naa) <= 0 }
            .ifEmpty { listOf(Notat(naa, "", listOf("Små forbedringer og rettelser."))) }
    }

    /** Spør Google Play om en nyere versjon er klar. Virker bare når appen er installert fra Play. */
    fun sjekkPlay(ctx: Context) {
        runCatching {
            AppUpdateManagerFactory.create(ctx).appUpdateInfo.addOnSuccessListener { info ->
                val klar = info.updateAvailability() == UpdateAvailability.UPDATE_AVAILABLE
                oppdateringKlar.value = klar
                nyVersjon.value = if (klar && info.availableVersionCode() != prefs(ctx).getInt("avvist", -1)) info.availableVersionCode() else null
            }
        }
    }

    /** Hun lukket boblen: ingen prikk for denne versjonen før neste gang en ny er klar. */
    fun avvis(ctx: Context) {
        nyVersjon.value?.let { prefs(ctx).edit().putInt("avvist", it).apply() }
        nyVersjon.value = null
    }

    fun apnePlay(ctx: Context) {
        val pk = ctx.packageName
        val play = Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=$pk")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try { ctx.startActivity(play) } catch (_: ActivityNotFoundException) {
            ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/apps/details?id=$pk")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }
}
