package no.sparhell.hjem

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant

class HjemModell : ViewModel() {
    var innlogget by mutableStateOf(Api.innlogget)
    var liste by mutableStateOf(listOf<ListeRad>())
    var beskjeder by mutableStateOf(listOf<Beskjed>())
    var sted by mutableStateOf<Sted?>(null)
    var vaer by mutableStateOf<Vaer?>(null)
    var feil by mutableStateOf<String?>(null)
    var lastet by mutableStateOf(false)
    /** Satt når siste henting feilet: «Uten nett» eller «Får ikke kontakt». */
    var frakoblet by mutableStateOf<String?>(null)
    /** Når siste vellykkede henting var (millisekunder). */
    var oppdatert by mutableStateOf(Api.prefs.getLong("cache-tid", 0L))
    var antallVentende by mutableStateOf(0)

    init { lesCache() }

    // ---------- uten nett (30.11.2026) ----------
    // Siste kjente lister og beskjeder ligger på enheten. Endringer uten nett legges i en kø og sendes når nettet er tilbake.

    private fun lesCache() {
        runCatching {
            Api.prefs.getString("cache-liste", null)?.let { t -> val a = JSONArray(t); liste = (0 until a.length()).map { ListeRad(a.getJSONObject(it)) } }
            Api.prefs.getString("cache-beskjed", null)?.let { t -> val a = JSONArray(t); beskjeder = (0 until a.length()).map { Beskjed(a.getJSONObject(it)) } }
            Api.prefs.getString("cache-sted", null)?.let { t -> val d = JSONObject(t); sted = Sted(d.getDouble("lat"), d.getDouble("lon"), d.str("navn")) }
            if (Api.prefs.contains("cache-liste")) lastet = true
        }
        antallVentende = ventende().length()
    }

    private fun lagreCache() {
        val e = Api.prefs.edit()
            .putString("cache-liste", JSONArray(liste.map { it.tilJson() }).toString())
            .putString("cache-beskjed", JSONArray(beskjeder.map { it.tilJson() }).toString())
            .putLong("cache-tid", oppdatert)
        sted?.let { e.putString("cache-sted", JSONObject().put("lat", it.lat).put("lon", it.lon).put("navn", it.navn ?: JSONObject.NULL).toString()) }
        e.apply()
    }

    private fun ventende(): JSONArray = runCatching { JSONArray(Api.prefs.getString("ventende", "[]")) }.getOrElse { JSONArray() }
    private fun lagreVentende(a: JSONArray) { Api.prefs.edit().putString("ventende", a.toString()).apply(); antallVentende = a.length() }

    private fun iKo(art: String, tabell: String, id: String, felter: JSONObject? = null) = viewModelScope.launch {
        val a = ventende()
        a.put(JSONObject().put("art", art).put("tabell", tabell).put("id", id).put("felter", felter ?: JSONObject.NULL))
        lagreVentende(a)
        lagreCache()
        sendVentende()
    }

    private var sender = false

    /** Sender køen i rekkefølge. Stopper ved første nettfeil; andre feil hoppes over så køen ikke låser seg. */
    suspend fun sendVentende() {
        if (sender) return
        sender = true
        try {
            while (true) {
                val a = ventende()
                if (a.length() == 0) break
                val e = a.getJSONObject(0)
                val tabell = e.getString("tabell"); val id = e.getString("id")
                try {
                    when (e.getString("art")) {
                        "settInn" -> Api.rest("POST", tabell, Api.q("on_conflict" to "id"), e.getJSONObject("felter").toString(), "resolution=ignore-duplicates,return=minimal")
                        "oppdater" -> Api.oppdater(tabell, id, e.getJSONObject("felter"))
                        "slett" -> Api.slett(tabell, id)
                    }
                } catch (x: ApiFeil) {
                    if (x.kode == 401 || !Api.innlogget) { innlogget = false; return }
                    feil = "En endring kunne ikke lagres: ${x.message}"
                } catch (x: java.io.IOException) {
                    frakoblet = frakobletTekst(x); return
                } catch (x: Exception) {
                    feil = "En endring kunne ikke lagres: ${x.message}"
                }
                val ny = ventende(); val rest = JSONArray()
                for (n in 0 until ny.length()) if (n > 0 || ny.getJSONObject(0).getString("id") != id) rest.put(ny.getJSONObject(n))
                lagreVentende(rest)
            }
        } finally { sender = false }
    }

    private fun frakobletTekst(e: Exception): String =
        if (e is java.net.UnknownHostException || e is java.net.ConnectException || e is java.net.NoRouteToHostException) "Uten nett" else "Får ikke kontakt"

    /** Det som fortsatt venter på å bli sendt, skal ikke forsvinne fra skjermen når listene hentes på nytt. */
    private fun medVentende(l0: List<ListeRad>, b0: List<Beskjed>): Pair<List<ListeRad>, List<Beskjed>> {
        var l = l0; var b = b0
        val a = ventende()
        for (n in 0 until a.length()) {
            val e = a.getJSONObject(n); val id = e.getString("id")
            when (e.getString("art") + ":" + e.getString("tabell")) {
                "settInn:hjem_liste" -> if (l.none { it.id == id }) liste.firstOrNull { it.id == id }?.let { l = l + it }
                "settInn:hjem_beskjed" -> if (b.none { it.id == id }) beskjeder.firstOrNull { it.id == id }?.let { b = listOf(it) + b }
                "oppdater:hjem_liste" -> liste.firstOrNull { it.id == id }?.let { r -> l = l.map { if (it.id == id) r else it } }
                "slett:hjem_liste" -> l = l.filter { it.id != id }
                "oppdater:hjem_beskjed" -> b = b.filter { it.id != id }
            }
        }
        return l to b
    }

    /** Hvem som bruker enheten: «Tor» eller «Elisabeth». */
    var hvem by mutableStateOf(Api.prefs.getString("hvem", "Elisabeth") ?: "Elisabeth")
        private set
    /** «auto», «vegg» eller «eink». */
    var visning by mutableStateOf(Api.prefs.getString("visning", "auto") ?: "auto")
        private set

    val erVegg get() = visning != "auto"
    val erEink get() = visning == "eink"

    fun settHvem(v: String) { hvem = v; Api.prefs.edit().putString("hvem", v).apply() }
    fun settVisning(v: String) { visning = v; Api.prefs.edit().putString("visning", v).apply() }
    var varsler by mutableStateOf(Varsler.pa)
    fun settVarsler(ctx: android.content.Context, på: Boolean) { varsler = på; Varsler.sett(ctx, på) }

    suspend fun last() {
        if (!innlogget) return
        sendVentende()
        try {
            val seksTimer = Instant.now().minusSeconds(6 * 3600).toString()
            val l = viewModelScope.async {
                Api.rest("GET", "hjem_liste", Api.q("select" to "*", "or" to "(done.eq.false,done_at.gte.$seksTimer)", "order" to "created_at"))
            }
            val b = viewModelScope.async {
                Api.rest("GET", "hjem_beskjed", Api.q("select" to "*", "arkivert" to "eq.false", "order" to "created_at.desc", "limit" to "20"))
            }
            val i = viewModelScope.async { Api.rest("GET", "hjem_innstillinger", Api.q("select" to "*")) }
            val la = JSONArray(l.await())
            val ba = JSONArray(b.await())
            val (nyL, nyB) = medVentende((0 until la.length()).map { ListeRad(la.getJSONObject(it)) }, (0 until ba.length()).map { Beskjed(ba.getJSONObject(it)) })
            liste = nyL
            beskjeder = nyB
            val ia = JSONArray(i.await())
            for (n in 0 until ia.length()) {
                val o = ia.getJSONObject(n)
                if (o.getString("id") == "sted") {
                    val d = o.getJSONObject("data")
                    sted = Sted(d.getDouble("lat"), d.getDouble("lon"), d.str("navn"))
                }
            }
            lastet = true
            frakoblet = null
            oppdatert = System.currentTimeMillis()
            lagreCache()
            hentVaer()
            markerSett()
        } catch (e: ApiFeil) {
            if (e.kode == 401 || !Api.innlogget) innlogget = false else { frakoblet = "Får ikke kontakt"; if (!lastet) feil = e.message }
        } catch (e: java.io.IOException) {
            frakoblet = frakobletTekst(e)
        } catch (e: Exception) {
            frakoblet = "Får ikke kontakt"
            if (!lastet) feil = e.message ?: "Får ikke kontakt."
        }
    }

    private suspend fun hentVaer() {
        val s = sted ?: return
        val v = vaer
        if (v != null && v.lat == s.lat && v.lon == s.lon && System.currentTimeMillis() - v.hentet < 15 * 60_000) return
        runCatching { VaerTjeneste.hent(s.lat, s.lon) }.onSuccess { vaer = it }
    }

    fun erTilMeg(b: Beskjed): Boolean =
        !erVegg && (b.til == hvem || (b.til == "Alle" && b.fra != hvem))

    private suspend fun markerSett() {
        val ids = beskjeder.filter { it.settAt == null && erTilMeg(it) }.map { it.id }
        if (ids.isEmpty()) return
        delay(4000)
        val naa = Dato.iso()
        ids.forEach { id -> runCatching { Api.oppdater("hjem_beskjed", id, JSONObject().put("sett_at", naa).put("updated_at", naa)) } }
    }

    fun loggInn(epost: String, passord: String, ferdig: (String?) -> Unit) = viewModelScope.launch {
        try {
            Api.loggInn(epost.trim().lowercase(), passord)
            innlogget = true
            ferdig(null)
            last()
        } catch (e: Exception) {
            ferdig(e.message ?: "Kunne ikke logge inn.")
        }
    }

    fun loggUt() {
        Api.loggUt()
        innlogget = false
        liste = emptyList(); beskjeder = emptyList()
        Api.prefs.edit().remove("cache-liste").remove("cache-beskjed").remove("cache-sted").remove("cache-tid").remove("ventende").apply()
        antallVentende = 0
    }

    // Lister

    fun leggTil(tekst: String, type: String, frist: String?) {
        val t = tekst.trim()
        if (t.isEmpty()) return
        val id = java.util.UUID.randomUUID().toString()
        val body = JSONObject().put("id", id).put("liste", type).put("tekst", t).put("laget_av", hvem)
            .put("frist", if (type == "huske" && frist != null) frist else JSONObject.NULL)
        liste = liste + ListeRad(JSONObject(body.toString()).put("done", false).put("created_at", Dato.iso()))
        iKo("settInn", "hjem_liste", id, body)
    }

    fun veksle(r: ListeRad) {
        val ny = !r.done
        val tid = if (ny) Dato.iso() else null
        liste = liste.map { if (it.id == r.id) it.copy(done = ny, doneAt = tid) else it }
        iKo("oppdater", "hjem_liste", r.id, JSONObject().put("done", ny).put("done_at", tid ?: JSONObject.NULL).put("updated_at", Dato.iso()))
    }

    fun slett(r: ListeRad) {
        liste = liste.filter { it.id != r.id }
        iKo("slett", "hjem_liste", r.id)
    }

    // Beskjeder

    fun send(fra: String, til: String, tekst: String?, tegning: Tegning?, ferdig: (Boolean) -> Unit) {
        val id = java.util.UUID.randomUUID().toString()
        val body = JSONObject().put("id", id).put("fra", fra).put("til", til)
            .put("tekst", tekst ?: JSONObject.NULL)
            .put("tegning", tegning?.tilJson() ?: JSONObject.NULL)
        beskjeder = listOf(Beskjed(JSONObject(body.toString()).put("created_at", Dato.iso()))) + beskjeder
        iKo("settInn", "hjem_beskjed", id, body)
        ferdig(true)
    }

    fun fjern(b: Beskjed) {
        beskjeder = beskjeder.filter { it.id != b.id }
        iKo("oppdater", "hjem_beskjed", b.id, JSONObject().put("arkivert", true).put("updated_at", Dato.iso()))
    }
}
