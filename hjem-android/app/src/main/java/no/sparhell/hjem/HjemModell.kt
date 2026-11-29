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

    suspend fun last() {
        if (!innlogget) return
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
            liste = (0 until la.length()).map { ListeRad(la.getJSONObject(it)) }
            val ba = JSONArray(b.await())
            beskjeder = (0 until ba.length()).map { Beskjed(ba.getJSONObject(it)) }
            val ia = JSONArray(i.await())
            for (n in 0 until ia.length()) {
                val o = ia.getJSONObject(n)
                if (o.getString("id") == "sted") {
                    val d = o.getJSONObject("data")
                    sted = Sted(d.getDouble("lat"), d.getDouble("lon"), d.str("navn"))
                }
            }
            lastet = true
            hentVaer()
            markerSett()
        } catch (e: ApiFeil) {
            if (e.kode == 401 || !Api.innlogget) innlogget = false else if (!lastet) feil = e.message
        } catch (e: Exception) {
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
    }

    // Lister

    fun leggTil(tekst: String, type: String, frist: String?) = viewModelScope.launch {
        val t = tekst.trim()
        if (t.isEmpty()) return@launch
        try {
            val body = JSONObject().put("liste", type).put("tekst", t).put("laget_av", hvem)
                .put("frist", if (type == "huske" && frist != null) frist else JSONObject.NULL)
            val svar = JSONArray(Api.rest("POST", "hjem_liste", body = body.toString(), prefer = "return=representation"))
            liste = liste + ListeRad(svar.getJSONObject(0))
        } catch (e: Exception) { feil = e.message }
    }

    fun veksle(r: ListeRad) = viewModelScope.launch {
        val ny = !r.done
        val tid = if (ny) Dato.iso() else null
        liste = liste.map { if (it.id == r.id) it.copy(done = ny, doneAt = tid) else it }
        try {
            Api.oppdater("hjem_liste", r.id, JSONObject().put("done", ny).put("done_at", tid ?: JSONObject.NULL).put("updated_at", Dato.iso()))
        } catch (e: Exception) { feil = e.message }
    }

    fun slett(r: ListeRad) = viewModelScope.launch {
        liste = liste.filter { it.id != r.id }
        try { Api.slett("hjem_liste", r.id) } catch (e: Exception) { feil = e.message }
    }

    // Beskjeder

    fun send(fra: String, til: String, tekst: String?, tegning: Tegning?, ferdig: (Boolean) -> Unit) = viewModelScope.launch {
        try {
            val body = JSONObject().put("fra", fra).put("til", til)
                .put("tekst", tekst ?: JSONObject.NULL)
                .put("tegning", tegning?.tilJson() ?: JSONObject.NULL)
            val svar = JSONArray(Api.rest("POST", "hjem_beskjed", body = body.toString(), prefer = "return=representation"))
            beskjeder = listOf(Beskjed(svar.getJSONObject(0))) + beskjeder
            ferdig(true)
        } catch (e: Exception) {
            feil = e.message
            ferdig(false)
        }
    }

    fun fjern(b: Beskjed) = viewModelScope.launch {
        beskjeder = beskjeder.filter { it.id != b.id }
        try { Api.oppdater("hjem_beskjed", b.id, JSONObject().put("arkivert", true).put("updated_at", Dato.iso())) } catch (e: Exception) { feil = e.message }
    }
}
