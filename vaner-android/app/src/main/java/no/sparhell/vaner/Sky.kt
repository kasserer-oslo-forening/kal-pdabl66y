package no.sparhell.vaner

import android.content.BroadcastReceiver
import android.content.Context
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/** Supabase-prosjektet «gjoreliste». Nøkkelen er den offentlige publishable-nøkkelen; dataene beskyttes av radtilgang per bruker. */
private const val BASE = "https://oqdjxiokzjepznvhbvkn.supabase.co"
private const val NOKKEL = "sb_publishable_PxQBW9-6M1Xm3YKiSWI6ow_1XNsT0YH"

private data class Svar(val kode: Int, val tekst: String) {
    val ok get() = kode in 200..299
    fun json(): JSONObject = runCatching { JSONObject(tekst) }.getOrElse { JSONObject() }
}

private suspend fun http(metode: String, sti: String, body: String? = null, token: String? = null, ekstra: Map<String, String> = emptyMap()): Svar =
    withContext(Dispatchers.IO) {
        runCatching {
            val c = URL(BASE + sti).openConnection() as HttpURLConnection
            c.requestMethod = metode
            c.connectTimeout = 15000; c.readTimeout = 90000
            c.setRequestProperty("apikey", NOKKEL)
            c.setRequestProperty("Content-Type", "application/json")
            if (token != null) c.setRequestProperty("Authorization", "Bearer $token")
            ekstra.forEach { (k, v) -> c.setRequestProperty(k, v) }
            if (body != null) { c.doOutput = true; c.outputStream.use { it.write(body.toByteArray()) } }
            val kode = c.responseCode
            val tekst = (if (kode in 200..299) c.inputStream else c.errorStream)?.bufferedReader()?.use { it.readText() } ?: ""
            Svar(kode, tekst)
        }.getOrElse { Svar(-1, "") }
    }

private const val INGEN_NETT = "Får ikke kontakt. Sjekk at du er på nett, og prøv igjen."

data class Okt(val id: String, val epost: String)

/** Innlogging. Øktene (tokens) ligger i appens private innstillinger på telefonen. */
object Konto {
    val innlogget = MutableStateFlow<Okt?>(null)
    /** Sann når Claude har satt et midlertidig passord: hun må velge et nytt før hun kommer videre. */
    val maaByttePassord = MutableStateFlow(false)

    private fun prefs(ctx: Context) = ctx.getSharedPreferences("konto", Context.MODE_PRIVATE)
    fun id(ctx: Context): String? = prefs(ctx).getString("id", null)

    fun init(ctx: Context) {
        val p = prefs(ctx)
        val id = p.getString("id", null); val epost = p.getString("epost", null)
        innlogget.value = if (id != null && epost != null) Okt(id, epost) else null
        maaByttePassord.value = p.getBoolean("bytt_passord", false)
    }

    private fun lagreOkt(ctx: Context, j: JSONObject) {
        val user = j.optJSONObject("user")
        val e = prefs(ctx).edit()
            .putString("access", j.getString("access_token"))
            .putString("refresh", j.getString("refresh_token"))
            .putLong("utloper", System.currentTimeMillis() + j.optLong("expires_in", 3600) * 1000)
        if (user != null) {
            e.putString("id", user.getString("id")).putString("epost", user.optString("email"))
            e.putBoolean("bytt_passord", user.optJSONObject("user_metadata")?.optBoolean("bytt_passord", false) ?: false)
        }
        e.commit()
    }

    /** Logger inn. Gir feilmelding, eller null når det gikk bra. */
    suspend fun loggInn(ctx: Context, epost: String, passord: String): String? {
        val s = http("POST", "/auth/v1/token?grant_type=password", JSONObject().put("email", epost.trim()).put("password", passord).toString())
        if (s.kode == -1) return INGEN_NETT
        if (!s.ok) return "Feil e-post eller passord."
        val gammel = id(ctx)
        lagreOkt(ctx, s.json())
        val ny = id(ctx)!!
        if (gammel != ny) Lager.nullstill()
        Lager.flyttGammelFil(ctx, ny)
        init(ctx)
        return null
    }

    suspend fun opprett(ctx: Context, epost: String, passord: String, kode: String): String? {
        val s = http("POST", "/functions/v1/vaner-konto", JSONObject().put("handling", "opprett").put("epost", epost.trim()).put("passord", passord).put("kode", kode.trim()).toString())
        if (s.kode == -1) return INGEN_NETT
        if (!s.ok) return s.json().optString("feil", "Noe gikk galt. Prøv igjen.")
        return loggInn(ctx, epost, passord)
    }

    suspend fun byttPassord(ctx: Context, nytt: String): String? {
        val t = token(ctx) ?: return INGEN_NETT
        val body = JSONObject().put("password", nytt).put("data", JSONObject().put("bytt_passord", false))
        val s = http("PUT", "/auth/v1/user", body.toString(), t)
        if (s.kode == -1) return INGEN_NETT
        if (s.ok) { prefs(ctx).edit().putBoolean("bytt_passord", false).apply(); maaByttePassord.value = false }
        return if (s.ok) null else s.json().optString("msg", "Kunne ikke bytte passordet.").let {
            if (it.contains("different", true)) "Det nye passordet må være forskjellig fra det gamle." else "Kunne ikke bytte passordet."
        }
    }

    /** Gyldig tilgangsnøkkel, fornyet ved behov. Null hvis det ikke går (uten nett eller utlogget). */
    suspend fun token(ctx: Context): String? {
        val p = prefs(ctx)
        val access = p.getString("access", null) ?: return null
        if (p.getLong("utloper", 0) - System.currentTimeMillis() > 60_000) return access
        val refresh = p.getString("refresh", null) ?: return null
        val s = http("POST", "/auth/v1/token?grant_type=refresh_token", JSONObject().put("refresh_token", refresh).toString())
        if (s.ok) { lagreOkt(ctx, s.json()); return p.getString("access", null) }
        // 400/401: økta er ugyldig (f.eks. passordet er byttet på en annen telefon). Logg ut.
        if (s.kode in 400..401) withContext(Dispatchers.Main) { loggUt(ctx) }
        return null
    }

    /** Logger ut og fjerner vanene fra telefonen. De ligger trygt i kontoen. */
    fun loggUt(ctx: Context) {
        val id = id(ctx)
        val vaner = Lager.data.value?.vaner?.map { it.id } ?: emptyList()
        Paminnelser.avbrytAlle(ctx, vaner)
        SvarSjekk.stopp(ctx)
        Sky.meldinger.value = emptyList()
        val token = prefs(ctx).getString("access", null)
        if (token != null) Sky.scope.launch { http("POST", "/auth/v1/logout", "{}", token) }
        prefs(ctx).edit().clear().commit()
        Sky.glem(ctx, id)
        if (id != null) File(ctx.filesDir, "vaner-$id.json").delete()
        Lager.nullstill()
        innlogget.value = null
    }
}

data class Melding(
    val id: String, val rolle: String, val tekst: String, val harBilde: Boolean,
    val status: String, val lest: Boolean, val opprettet: Instant,
    /** «oppdater»: vis knappen «Hent oppdateringen» under meldingen (03.12.2026). */
    val knapp: String? = null,
) { val fraClaude get() = rolle == "claude" }

/** Lagrer vanene i kontoen i skyen, og sender ønsker. Telefonen har en kopi, så appen virker uten nett. */
object Sky {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    val status = MutableStateFlow("")
    val meldinger = MutableStateFlow<List<Melding>>(emptyList())
    /** Skjermbilder hun har sendt fra denne telefonen, så de kan vises i chatten uten å lastes ned igjen. */
    val lokaleBilder = mutableMapOf<String, android.graphics.Bitmap>()
    private var ventende: Job? = null
    private val klokke = DateTimeFormatter.ofPattern("HH:mm")

    private fun prefs(ctx: Context) = ctx.getSharedPreferences("synk", Context.MODE_PRIVATE)
    private fun ulagret(ctx: Context) = prefs(ctx).getBoolean("ulagret-${Konto.id(ctx)}", false)
    private fun settUlagret(ctx: Context, v: Boolean) = prefs(ctx).edit().putBoolean("ulagret-${Konto.id(ctx)}", v).apply()
    fun glem(ctx: Context, id: String?) { if (id != null) prefs(ctx).edit().remove("ulagret-$id").remove("sist-$id").apply() }

    private fun lagretKl() = "Lagret i kontoen din kl. ${Instant.now().atZone(ZoneId.systemDefault()).format(klokke)}"

    /** Kalles etter hver endring: lagrer i skyen litt etter, så flere raske trykk blir én lagring. */
    fun planleggPush(ctx: Context) {
        if (Konto.id(ctx) == null) return
        settUlagret(ctx, true)
        SkySynk.planlegg(ctx)
        status.value = "Lagrer …"
        ventende?.cancel()
        ventende = scope.launch { delay(1500); push(ctx) }
    }

    /** For varselknappene: lagre med en gang, og hold mottakeren i live til det er gjort. */
    fun pushNaa(ctx: Context, p: BroadcastReceiver.PendingResult) {
        ventende?.cancel()
        scope.launch { try { push(ctx) } finally { p.finish() } }
    }

    /** Siste versjon som både telefonen og kontoen var enige om (grunnlaget for sammenslåing mellom to telefoner). */
    private fun grunnFil(ctx: Context, id: String) = File(ctx.filesDir, "vaner-$id.grunnlag.json")
    private fun lesGrunn(ctx: Context, id: String): Data? =
        grunnFil(ctx, id).takeIf { it.exists() }?.let { f -> runCatching { Lager.fraJson(JSONObject(f.readText())) }.getOrNull() }
    private fun skrivGrunn(ctx: Context, id: String, d: Data) = runCatching { grunnFil(ctx, id).writeText(Lager.tilJson(d).toString()) }

    /**
     * Lagrer i kontoen. Har en annen telefon lagret noe siden sist, slås endringene sammen først
     * (per vane, per rutine og per dag), så ingenting fra noen av telefonene går tapt.
     * Er det ikke nett, prøver WorkManager igjen av seg selv så snart det er nett.
     */
    private val pushLaas = kotlinx.coroutines.sync.Mutex()

    suspend fun push(ctx: Context): Boolean = pushLaas.withLock { pushInne(ctx) }

    private suspend fun pushInne(ctx: Context): Boolean {
        val id = Konto.id(ctx) ?: return false
        val t = Konto.token(ctx)
        if (t == null) { status.value = "Ikke lagret i kontoen ennå – venter på nett"; return false }
        var d = Lager.data.value ?: Lager.last(ctx)
        val sist = prefs(ctx).getString("sist-$id", null)
        if (sist != null) {
            val s0 = http("GET", "/rest/v1/vaner_data?select=data,oppdatert", token = t)
            if (!s0.ok) { status.value = "Ikke lagret i kontoen ennå – venter på nett"; return false }
            val rad = runCatching { JSONArray(s0.tekst).getJSONObject(0) }.getOrNull()
            val serverTid = rad?.optString("oppdatert")
            if (rad != null && serverTid != null && runCatching { Instant.parse(serverTid).isAfter(Instant.parse(sist)) }.getOrDefault(false)) {
                val fjern = Lager.fraJson(rad.getJSONObject("data"))
                val grunn = lesGrunn(ctx, id) ?: fjern
                d = Flett.flett(grunn, d, fjern)
                Lager.erstatt(ctx, d)
                withContext(Dispatchers.Main) { Paminnelser.planleggAlle(ctx) }
            }
        }
        val naa = Instant.now().toString()
        val body = JSONObject().put("user_id", id).put("data", Lager.tilJson(d)).put("oppdatert", naa).toString()
        val s = http("POST", "/rest/v1/vaner_data?on_conflict=user_id", body, t, mapOf("Prefer" to "resolution=merge-duplicates,return=minimal"))
        return if (s.ok) {
            settUlagret(ctx, false)
            prefs(ctx).edit().putString("sist-$id", naa).apply()
            skrivGrunn(ctx, id, d)
            status.value = lagretKl()
            true
        } else { status.value = "Ikke lagret i kontoen ennå – venter på nett"; false }
    }

    /** Henter vanene fra kontoen. Ulagrede endringer på telefonen vinner og sendes opp. */
    suspend fun hent(ctx: Context) {
        val id = Konto.id(ctx) ?: return
        if (ulagret(ctx)) { push(ctx); return }
        val t = Konto.token(ctx) ?: run { status.value = "Ikke koblet til – viser vanene som ligger på telefonen"; return }
        val s = http("GET", "/rest/v1/vaner_data?select=data,oppdatert", token = t)
        if (!s.ok) { status.value = "Ikke koblet til – viser vanene som ligger på telefonen"; return }
        val rader = runCatching { JSONArray(s.tekst) }.getOrElse { JSONArray() }
        if (rader.length() == 0) {
            // Ny konto: send opp det som ligger på telefonen (også vaner laget før kontoen fantes).
            push(ctx); return
        }
        val rad = rader.getJSONObject(0)
        val serverTid = rad.optString("oppdatert")
        val sist = prefs(ctx).getString("sist-$id", null)
        if (sist == null || runCatching { Instant.parse(serverTid).isAfter(Instant.parse(sist)) }.getOrDefault(true)) {
            val fra = Lager.fraJson(rad.getJSONObject("data"))
            Lager.erstatt(ctx, fra)
            skrivGrunn(ctx, id, fra)
            prefs(ctx).edit().putString("sist-$id", runCatching { Instant.parse(serverTid).toString() }.getOrDefault(serverTid)).apply()
            withContext(Dispatchers.Main) { Paminnelser.planleggAlle(ctx) }
        }
        status.value = lagretKl()
    }

    suspend fun sendMelding(ctx: Context, tekst: String, bilde: android.graphics.Bitmap?, b64: String?, skjerm: String): Boolean {
        val t = Konto.token(ctx) ?: return false
        val versjon = runCatching { ctx.packageManager.getPackageInfo(ctx.packageName, 0).let { "${it.versionName} (${androidx.core.content.pm.PackageInfoCompat.getLongVersionCode(it)})" } }.getOrDefault("")
        val body = JSONObject().put("rolle", "bruker").put("tekst", tekst).put("skjerm", skjerm).put("versjon", versjon)
        if (b64 != null) body.put("bilde", b64)
        val s = http("POST", "/rest/v1/vaner_meldinger?select=id", body.toString(), t, mapOf("Prefer" to "return=representation"))
        if (!s.ok) return false
        runCatching { JSONArray(s.tekst).getJSONObject(0).getString("id") }.getOrNull()?.let { id -> if (bilde != null) lokaleBilder[id] = bilde }
        hentMeldinger(ctx)
        return true
    }

    suspend fun hentMeldinger(ctx: Context) {
        val t = Konto.token(ctx) ?: return
        val s = http("GET", "/rest/v1/vaner_meldinger?select=id,rolle,tekst,status,lest,opprettet,har_bilde,knapp&order=opprettet.desc&limit=200", token = t)
        if (!s.ok) return
        val a = runCatching { JSONArray(s.tekst) }.getOrElse { return }
        meldinger.value = (0 until a.length()).map { i ->
            val o = a.getJSONObject(i)
            Melding(
                o.getString("id"), o.optString("rolle"), o.optString("tekst"), o.optBoolean("har_bilde"),
                o.optString("status"), o.optBoolean("lest"),
                runCatching { java.time.OffsetDateTime.parse(o.optString("opprettet")).toInstant() }.getOrDefault(Instant.now()),
                o.optString("knapp").takeIf { it.isNotBlank() && it != "null" },
            )
        }.reversed()
    }

    /** Ber Claude svare med en gang (Edge-funksjonen vaner-claude). Gir sann når et svar ble lagret. */
    suspend fun liveSvar(ctx: Context): Boolean {
        val t = Konto.token(ctx) ?: return false
        val s = withContext(Dispatchers.IO) { http("POST", "/functions/v1/vaner-claude", "{}", t) }
        if (s.ok) hentMeldinger(ctx)
        return s.ok
    }

    /** Antall svar fra Claude hun ikke har sett (brukes av bakgrunnssjekken). */
    suspend fun uleste(ctx: Context): List<String>? {
        val t = Konto.token(ctx) ?: return null
        val s = http("GET", "/rest/v1/vaner_meldinger?select=id&rolle=eq.claude&lest=eq.false", token = t)
        if (!s.ok) return null
        val a = runCatching { JSONArray(s.tekst) }.getOrElse { return null }
        return (0 until a.length()).map { a.getJSONObject(it).getString("id") }
    }

    suspend fun markerLest(ctx: Context) {
        if (meldinger.value.none { it.fraClaude && !it.lest }) return
        val t = Konto.token(ctx) ?: return
        http("POST", "/rest/v1/rpc/vaner_marker_lest", "{}", t)
        meldinger.value = meldinger.value.map { if (it.fraClaude) it.copy(lest = true) else it }
    }
}


/** Slår sammen to versjoner av vanene (denne telefonen og kontoen) mot sist felles versjon. */
object Flett {
    private fun nyere(a: String?, b: String?): Boolean {
        if (a == null) return false
        if (b == null) return true
        return runCatching { Instant.parse(a).isAfter(Instant.parse(b)) }.getOrDefault(a > b)
    }

    /** Begge har endret: den nyeste endringen vinner (lik tid eller ukjent: denne telefonen). */
    private fun <T> velg(grunn: T?, lokal: T?, fjern: T?, tl: String?, tf: String?): T? = when {
        lokal == fjern -> lokal
        lokal == grunn -> fjern          // bare kontoen (den andre telefonen) har endret
        fjern == grunn -> lokal          // bare denne telefonen har endret
        nyere(tf, tl) -> fjern
        else -> lokal
    }

    private fun <T> perId(grunn: List<T>, lokal: List<T>, fjern: List<T>, pre: String, tl: Map<String, String>, tf: Map<String, String>, id: (T) -> String): List<T> {
        val g = grunn.associateBy(id); val l = lokal.associateBy(id); val f = fjern.associateBy(id)
        val rekkefolge = (lokal.map(id) + fjern.map(id) + grunn.map(id)).distinct()
        return rekkefolge.mapNotNull { k -> velg(g[k], l[k], f[k], tl["$pre:$k"], tf["$pre:$k"]) }
    }

    fun flett(grunn: Data, lokal: Data, fjern: Data): Data {
        val tl = lokal.tider; val tf = fjern.tider
        val vaner = perId(grunn.vaner, lokal.vaner, fjern.vaner, "v", tl, tf) { it.id }
        val ider = vaner.map { it.id }.toSet()
        val rutiner = perId(grunn.rutiner, lokal.rutiner, fjern.rutiner, "r", tl, tf) { it.id }
            .map { r -> r.copy(vaner = r.vaner.filter { it in ider }) }
        val logg = mutableMapOf<String, Map<java.time.LocalDate, Int>>()
        for (vid in ider) {
            val g = grunn.logg[vid] ?: emptyMap(); val l = lokal.logg[vid] ?: emptyMap(); val f = fjern.logg[vid] ?: emptyMap()
            val dager = mutableMapOf<java.time.LocalDate, Int>()
            for (dato in (l.keys + f.keys + g.keys)) velg(g[dato], l[dato], f[dato], tl["l:$vid:$dato"], tf["l:$vid:$dato"])?.let { dager[dato] = it }
            if (dager.isNotEmpty()) logg[vid] = dager
        }
        val tider = (tl.keys + tf.keys).associateWith { k -> listOfNotNull(tl[k], tf[k]).maxWithOrNull { x, y -> if (nyere(x, y)) 1 else if (nyere(y, x)) -1 else 0 }!! }
        return Data(vaner = vaner, logg = logg, rutiner = rutiner, tider = tider)
    }
}

/** Sender ulagrede endringer til kontoen så snart det er nett, også når appen er lukket. */
class SkySynk(ctx: Context, p: androidx.work.WorkerParameters) : androidx.work.CoroutineWorker(ctx, p) {
    override suspend fun doWork(): Result {
        val ctx = applicationContext
        if (Konto.id(ctx) == null) return Result.success()
        return if (Sky.push(ctx)) Result.success() else Result.retry()
    }

    companion object {
        fun planlegg(ctx: Context) {
            val krav = androidx.work.Constraints.Builder().setRequiredNetworkType(androidx.work.NetworkType.CONNECTED).build()
            val jobb = androidx.work.OneTimeWorkRequestBuilder<SkySynk>()
                .setConstraints(krav)
                .setInitialDelay(5, java.util.concurrent.TimeUnit.SECONDS)
                .setBackoffCriteria(androidx.work.BackoffPolicy.EXPONENTIAL, 30, java.util.concurrent.TimeUnit.SECONDS)
                .build()
            androidx.work.WorkManager.getInstance(ctx.applicationContext)
                .enqueueUniqueWork("vaner-synk", androidx.work.ExistingWorkPolicy.KEEP, jobb)
        }
    }
}
