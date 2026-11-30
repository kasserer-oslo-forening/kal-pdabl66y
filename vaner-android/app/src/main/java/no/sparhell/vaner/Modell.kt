package no.sparhell.vaner

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.LocalTime
import java.time.temporal.TemporalAdjusters
import java.util.UUID

enum class Tid(val tekst: String) { MORGEN("Morgen"), DAG("Dag"), KVELD("Kveld"), NAAR("Når som helst") }

enum class Frekvens { HVER_DAG, DAGER, PER_UKE }

/** Kryss = krysses av én gang. Tell = telles opp til et antall (f.eks. 8 glass). */
enum class Type { KRYSS, TELL }

data class Vane(
    val id: String = UUID.randomUUID().toString(),
    val navn: String,
    val ikon: String = "spa",
    val farge: Int = 0,
    val tid: Tid = Tid.NAAR,
    val frekvens: Frekvens = Frekvens.HVER_DAG,
    val dager: Set<DayOfWeek> = DayOfWeek.entries.toSet(),
    val perUke: Int = 3,
    val type: Type = Type.KRYSS,
    val maal: Int = 1,
    val enhet: String = "",
    val maalTekst: String = "",
    val paminnelse: LocalTime? = null,
    val hvorfor: String = "",
    val opprettet: LocalDate = LocalDate.now(),
    val rekkefolge: Int = 0,
) {
    val antallMaal: Int get() = if (type == Type.TELL) maal.coerceAtLeast(1) else 1
}

/** Rutine: en samling vaner som gjøres samlet på et fast klokkeslett (f.eks. Morgenrutine kl. 07:00). */
data class Rutine(
    val id: String = UUID.randomUUID().toString(),
    val navn: String,
    val tid: LocalTime = LocalTime.of(7, 0),
    val vaner: List<String> = emptyList(),
    val paminnelse: Boolean = true,
)

/** Verdier per dag: tall ≥ 0 = antall gjort, HOPPET = hoppet over. */
const val HOPPET = -1

data class Data(
    val vaner: List<Vane> = emptyList(),
    val logg: Map<String, Map<LocalDate, Int>> = emptyMap(),
    val rutiner: List<Rutine> = emptyList(),
    /** Når hver vane («v:<id>»), rutine («r:<id>») og dag («l:<id>:<dato>») sist ble endret på en av telefonene.
     *  Brukes når to telefoner har endret det samme: den nyeste endringen vinner. */
    val tider: Map<String, String> = emptyMap(),
) {
    /** Rutinene sortert etter klokkeslett. */
    val rutinerSortert: List<Rutine> get() = rutiner.sortedBy { it.tid }

    /** Rutinen en vane er med i (en vane kan bare være med i én rutine). */
    fun rutineFor(vaneId: String): Rutine? = rutinerSortert.firstOrNull { vaneId in it.vaner }

    /** Vanene i en rutine, i den rekkefølgen de ble lagt til, uten slettede vaner. */
    fun vanerI(r: Rutine): List<Vane> = r.vaner.mapNotNull { id -> vaner.firstOrNull { it.id == id } }

    fun verdi(id: String, dato: LocalDate): Int = logg[id]?.get(dato) ?: 0
    fun gjort(v: Vane, dato: LocalDate): Boolean = verdi(v.id, dato) >= v.antallMaal
    fun hoppet(v: Vane, dato: LocalDate): Boolean = verdi(v.id, dato) == HOPPET

    fun ukeStart(dato: LocalDate): LocalDate = dato.with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY))

    fun gjortIUka(v: Vane, dato: LocalDate): Int {
        val start = ukeStart(dato)
        return (0..6).count { gjort(v, start.plusDays(it.toLong())) }
    }

    /** Skal vanen vises og telles denne dagen? */
    fun forfaller(v: Vane, dato: LocalDate): Boolean {
        if (dato.isBefore(v.opprettet)) return false
        return when (v.frekvens) {
            Frekvens.HVER_DAG -> true
            Frekvens.DAGER -> dato.dayOfWeek in v.dager
            // «X ganger i uka»: vises hver dag. Den teller med en dag når den er gjort,
            // eller så lenge ukemålet ikke er nådd.
            Frekvens.PER_UKE -> gjort(v, dato) || gjortIUka(v, dato) < v.perUke
        }
    }

    fun dagensVaner(dato: LocalDate): List<Vane> = vaner.filter { forfaller(it, dato) || gjort(it, dato) }

    /** Andel (0–1) av vanene som ble gjort en dag, eller null hvis ingen forfalt. */
    fun andel(dato: LocalDate): Float? {
        val liste = dagensVaner(dato).filterNot { hoppet(it, dato) }
        if (liste.isEmpty()) return null
        return liste.count { gjort(it, dato) }.toFloat() / liste.size
    }

    /** Rekke: dager på rad (eller uker på rad for «X ganger i uka»). Hoppet over bryter ikke rekka. */
    fun rekke(v: Vane, idag: LocalDate = LocalDate.now()): Int {
        if (v.frekvens == Frekvens.PER_UKE) {
            var uke = ukeStart(idag)
            var n = 0
            if (gjortIUka(v, uke) < v.perUke) uke = uke.minusWeeks(1)
            while (!uke.isBefore(ukeStart(v.opprettet)) && gjortIUka(v, uke) >= v.perUke) { n++; uke = uke.minusWeeks(1) }
            return n
        }
        var d = if (gjort(v, idag)) idag else idag.minusDays(1)
        var n = 0
        while (!d.isBefore(v.opprettet)) {
            val skal = v.frekvens == Frekvens.HVER_DAG || d.dayOfWeek in v.dager
            if (skal) {
                if (gjort(v, d)) n++ else if (!hoppet(v, d)) break
            }
            d = d.minusDays(1)
        }
        return n
    }

    fun besteRekke(v: Vane, idag: LocalDate = LocalDate.now()): Int {
        if (v.frekvens == Frekvens.PER_UKE) {
            var uke = ukeStart(v.opprettet); var n = 0; var best = 0
            while (!uke.isAfter(idag)) {
                if (gjortIUka(v, uke) >= v.perUke) { n++; best = maxOf(best, n) } else if (uke != ukeStart(idag)) n = 0
                uke = uke.plusWeeks(1)
            }
            return best
        }
        var d = v.opprettet; var n = 0; var best = 0
        while (!d.isAfter(idag)) {
            val skal = v.frekvens == Frekvens.HVER_DAG || d.dayOfWeek in v.dager
            if (skal) {
                if (gjort(v, d)) { n++; best = maxOf(best, n) } else if (!hoppet(v, d) && d != idag) n = 0
            }
            d = d.plusDays(1)
        }
        return best
    }

    /** Andel gjort i en periode, av dagene vanen skulle gjøres (uten hoppet over). */
    fun andelPeriode(v: Vane, fra: LocalDate, til: LocalDate): Float? {
        var skal = 0; var gjorte = 0
        var d = maxOf(fra, v.opprettet)
        val slutt = minOf(til, LocalDate.now())
        while (!d.isAfter(slutt)) {
            val forfalt = when (v.frekvens) {
                Frekvens.HVER_DAG -> true
                Frekvens.DAGER -> d.dayOfWeek in v.dager
                Frekvens.PER_UKE -> false
            }
            if (forfalt && !hoppet(v, d)) { skal++; if (gjort(v, d)) gjorte++ }
            d = d.plusDays(1)
        }
        if (v.frekvens == Frekvens.PER_UKE) {
            // Uker: mål = perUke per uke i perioden.
            var uke = ukeStart(maxOf(fra, v.opprettet)); var maal = 0; var oppnadd = 0
            while (!uke.isAfter(slutt)) {
                maal += v.perUke; oppnadd += minOf(v.perUke, gjortIUka(v, uke)); uke = uke.plusWeeks(1)
            }
            return if (maal == 0) null else oppnadd.toFloat() / maal
        }
        return if (skal == 0) null else gjorte.toFloat() / skal
    }

    fun totaltGjort(): Int = vaner.sumOf { v -> logg[v.id]?.count { (_, n) -> n >= v.antallMaal } ?: 0 }
}

/** Lagrer alt i én JSON-fil i appens private mappe. Brukes av både appen og varslene. */
object Lager {
    private val _data = MutableStateFlow<Data?>(null)
    val data: StateFlow<Data?> = _data

    /** Én fil per konto. Uten innlogging finnes ingen vaner på telefonen. */
    private fun fil(ctx: Context): File? = Konto.id(ctx)?.let { File(ctx.filesDir, "vaner-$it.json") }

    @Synchronized
    fun nullstill() { _data.value = null }

    /** Vaner laget før kontoer fantes (vaner.json) flyttes til kontoen første gang hun logger inn. */
    @Synchronized
    fun flyttGammelFil(ctx: Context, id: String) {
        val gammel = File(ctx.filesDir, "vaner.json")
        val ny = File(ctx.filesDir, "vaner-$id.json")
        if (gammel.exists() && !ny.exists()) gammel.renameTo(ny) else if (gammel.exists()) gammel.delete()
    }

    @Synchronized
    fun last(ctx: Context): Data {
        _data.value?.let { return it }
        val f = fil(ctx) ?: return Data()
        val d = if (f.exists()) runCatching { fraJson(JSONObject(f.readText())) }.getOrElse { Data() } else Data()
        _data.value = d
        return d
    }

    @Synchronized
    private fun skriv(ctx: Context, d: Data) {
        _data.value = d
        val f = fil(ctx) ?: return
        val tmp = File(ctx.filesDir, f.name + ".tmp")
        tmp.writeText(tilJson(d).toString())
        tmp.renameTo(f)
    }

    fun endre(ctx: Context, endring: (Data) -> Data) {
        synchronized(this) { val gammel = last(ctx); skriv(ctx, stemple(gammel, endring(gammel))) }
        Sky.planleggPush(ctx)
    }

    /** Setter tidspunkt på det som er endret (også slettet), så sammenslåing mellom telefoner vet hva som er nyest. */
    fun stemple(gammel: Data, ny: Data): Data {
        val naa = java.time.Instant.now().toString()
        val t = ny.tider.toMutableMap()
        val gv = gammel.vaner.associateBy { it.id }; val nv = ny.vaner.associateBy { it.id }
        (gv.keys + nv.keys).forEach { if (gv[it] != nv[it]) t["v:$it"] = naa }
        val gr = gammel.rutiner.associateBy { it.id }; val nr = ny.rutiner.associateBy { it.id }
        (gr.keys + nr.keys).forEach { if (gr[it] != nr[it]) t["r:$it"] = naa }
        (gammel.logg.keys + ny.logg.keys).forEach { id ->
            val a = gammel.logg[id] ?: emptyMap(); val b = ny.logg[id] ?: emptyMap()
            (a.keys + b.keys).forEach { d -> if (a[d] != b[d]) t["l:$id:$d"] = naa }
        }
        return ny.copy(tider = t)
    }

    /** Erstatter alt med det som ligger i kontoen (uten å sende det tilbake). */
    fun erstatt(ctx: Context, d: Data) = skriv(ctx, d)

    fun settVerdi(ctx: Context, id: String, dato: LocalDate, verdi: Int) = endre(ctx) { d ->
        val dager = (d.logg[id] ?: emptyMap()).toMutableMap()
        if (verdi == 0) dager.remove(dato) else dager[dato] = verdi
        d.copy(logg = d.logg + (id to dager))
    }

    fun lagreVane(ctx: Context, v: Vane) = endre(ctx) { d ->
        val finnes = d.vaner.any { it.id == v.id }
        val ny = if (finnes) d.vaner.map { if (it.id == v.id) v else it }
        else d.vaner + v.copy(rekkefolge = (d.vaner.maxOfOrNull { it.rekkefolge } ?: 0) + 1)
        d.copy(vaner = ny)
    }

    fun slettVane(ctx: Context, id: String) = endre(ctx) { d ->
        d.copy(
            vaner = d.vaner.filterNot { it.id == id }, logg = d.logg - id,
            rutiner = d.rutiner.map { r -> r.copy(vaner = r.vaner - id) },
        )
    }

    /** Lagrer en rutine. Vaner som legges i den, tas ut av andre rutiner. */
    fun lagreRutine(ctx: Context, r: Rutine) = endre(ctx) { d ->
        val andre = d.rutiner.filterNot { it.id == r.id }.map { a -> a.copy(vaner = a.vaner.filterNot { it in r.vaner }) }
        val finnes = d.rutiner.any { it.id == r.id }
        d.copy(rutiner = if (finnes) d.rutiner.map { if (it.id == r.id) r else andre.first { a -> a.id == it.id } } else andre + r)
    }

    fun slettRutine(ctx: Context, id: String) = endre(ctx) { d -> d.copy(rutiner = d.rutiner.filterNot { it.id == id }) }

    fun tilJson(d: Data): JSONObject = JSONObject().apply {
        put("versjon", 1)
        put("vaner", JSONArray().apply {
            d.vaner.forEach { v ->
                put(JSONObject().apply {
                    put("id", v.id); put("navn", v.navn); put("ikon", v.ikon); put("farge", v.farge)
                    put("tid", v.tid.name); put("frekvens", v.frekvens.name)
                    put("dager", JSONArray(v.dager.map { it.value }))
                    put("perUke", v.perUke); put("type", v.type.name); put("maal", v.maal)
                    put("enhet", v.enhet); put("maalTekst", v.maalTekst)
                    put("paminnelse", v.paminnelse?.toString() ?: "")
                    put("hvorfor", v.hvorfor); put("opprettet", v.opprettet.toString())
                    put("rekkefolge", v.rekkefolge)
                })
            }
        })
        put("rutiner", JSONArray().apply {
            d.rutiner.forEach { r ->
                put(JSONObject().apply {
                    put("id", r.id); put("navn", r.navn); put("tid", r.tid.toString())
                    put("vaner", JSONArray(r.vaner)); put("paminnelse", r.paminnelse)
                })
            }
        })
        put("logg", JSONObject().apply {
            d.logg.forEach { (id, dager) ->
                put(id, JSONObject().apply { dager.forEach { (dato, n) -> put(dato.toString(), n) } })
            }
        })
        put("tider", JSONObject().apply { d.tider.forEach { (k, v) -> put(k, v) } })
    }

    fun fraJson(o: JSONObject): Data {
        val vaner = mutableListOf<Vane>()
        val arr = o.optJSONArray("vaner") ?: JSONArray()
        for (i in 0 until arr.length()) {
            val v = arr.getJSONObject(i)
            val dagerArr = v.optJSONArray("dager") ?: JSONArray()
            val dager = (0 until dagerArr.length()).map { DayOfWeek.of(dagerArr.getInt(it)) }.toSet()
            vaner += Vane(
                id = v.getString("id"),
                navn = v.optString("navn"),
                ikon = v.optString("ikon", "spa"),
                farge = v.optInt("farge", 0),
                tid = runCatching { Tid.valueOf(v.optString("tid")) }.getOrDefault(Tid.NAAR),
                frekvens = runCatching { Frekvens.valueOf(v.optString("frekvens")) }.getOrDefault(Frekvens.HVER_DAG),
                dager = dager.ifEmpty { DayOfWeek.entries.toSet() },
                perUke = v.optInt("perUke", 3),
                type = runCatching { Type.valueOf(v.optString("type")) }.getOrDefault(Type.KRYSS),
                maal = v.optInt("maal", 1),
                enhet = v.optString("enhet"),
                maalTekst = v.optString("maalTekst"),
                paminnelse = v.optString("paminnelse").takeIf { it.isNotBlank() }?.let { runCatching { LocalTime.parse(it) }.getOrNull() },
                hvorfor = v.optString("hvorfor"),
                opprettet = runCatching { LocalDate.parse(v.optString("opprettet")) }.getOrDefault(LocalDate.now()),
                rekkefolge = v.optInt("rekkefolge", i),
            )
        }
        val logg = mutableMapOf<String, Map<LocalDate, Int>>()
        val lo = o.optJSONObject("logg") ?: JSONObject()
        lo.keys().forEach { id ->
            val dagerO = lo.getJSONObject(id)
            val m = mutableMapOf<LocalDate, Int>()
            dagerO.keys().forEach { k -> runCatching { m[LocalDate.parse(k)] = dagerO.getInt(k) } }
            logg[id] = m
        }
        val rutiner = mutableListOf<Rutine>()
        val ra = o.optJSONArray("rutiner") ?: JSONArray()
        for (i in 0 until ra.length()) {
            val r = ra.getJSONObject(i)
            val va = r.optJSONArray("vaner") ?: JSONArray()
            rutiner += Rutine(
                id = r.getString("id"),
                navn = r.optString("navn"),
                tid = runCatching { LocalTime.parse(r.optString("tid")) }.getOrDefault(LocalTime.of(7, 0)),
                vaner = (0 until va.length()).map { va.getString(it) },
                paminnelse = r.optBoolean("paminnelse", true),
            )
        }
        val tider = mutableMapOf<String, String>()
        o.optJSONObject("tider")?.let { to -> to.keys().forEach { k -> tider[k] = to.optString(k) } }
        return Data(vaner.sortedBy { it.rekkefolge }, logg, rutiner, tider)
    }
}
