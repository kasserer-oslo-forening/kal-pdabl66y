package no.sparhell.hjem

import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.TextStyle
import java.time.temporal.ChronoUnit
import java.util.Locale

data class ListeRad(
    val id: String,
    val liste: String,
    val tekst: String,
    val frist: String?,
    val done: Boolean,
    val doneAt: String?,
    val createdAt: String,
)

/** Punkt = [x, y, trykk], x og y fra 0 til 1. Samme format som iPhone-appen og nettsiden. */
data class Strek(val c: String, val w: Double, val p: List<DoubleArray>)

data class Tegning(val w: Double, val h: Double, val strokes: List<Strek>)

data class Beskjed(
    val id: String,
    val fra: String?,
    val til: String?,
    val tekst: String?,
    val tegning: Tegning?,
    val settAt: String?,
    val createdAt: String,
)

data class Sted(val lat: Double, val lon: Double, val navn: String?)

fun JSONObject.str(k: String): String? = if (!has(k) || isNull(k)) null else getString(k)

fun ListeRad(j: JSONObject) = ListeRad(
    id = j.getString("id"),
    liste = j.getString("liste"),
    tekst = j.getString("tekst"),
    frist = j.str("frist"),
    done = j.optBoolean("done"),
    doneAt = j.str("done_at"),
    createdAt = j.getString("created_at"),
)

fun ListeRad.tilJson(): JSONObject = JSONObject().put("id", id).put("liste", liste).put("tekst", tekst)
    .put("frist", frist ?: JSONObject.NULL).put("done", done).put("done_at", doneAt ?: JSONObject.NULL).put("created_at", createdAt)

fun Beskjed.tilJson(): JSONObject = JSONObject().put("id", id).put("fra", fra ?: JSONObject.NULL).put("til", til ?: JSONObject.NULL)
    .put("tekst", tekst ?: JSONObject.NULL).put("tegning", tegning?.tilJson() ?: JSONObject.NULL)
    .put("sett_at", settAt ?: JSONObject.NULL).put("arkivert", false).put("created_at", createdAt)

fun Beskjed(j: JSONObject) = Beskjed(
    id = j.getString("id"),
    fra = j.str("fra"),
    til = j.str("til"),
    tekst = j.str("tekst"),
    tegning = j.optJSONObject("tegning")?.let { tegningFra(it) },
    settAt = j.str("sett_at"),
    createdAt = j.getString("created_at"),
)

fun tegningFra(j: JSONObject): Tegning {
    val s = j.optJSONArray("strokes") ?: JSONArray()
    val streker = (0 until s.length()).map { i ->
        val o = s.getJSONObject(i)
        val p = o.optJSONArray("p") ?: JSONArray()
        Strek(
            c = o.optString("c", "#ff2d55"),
            w = o.optDouble("w", 6.0),
            p = (0 until p.length()).map { k ->
                val a = p.getJSONArray(k)
                DoubleArray(3) { n -> if (n < a.length()) a.getDouble(n) else 0.5 }
            },
        )
    }
    return Tegning(j.optDouble("w", 4.0), j.optDouble("h", 3.0), streker)
}

fun Tegning.tilJson(): JSONObject = JSONObject()
    .put("w", w).put("h", h)
    .put("strokes", JSONArray(strokes.map { s ->
        JSONObject().put("c", s.c).put("w", s.w).put("p", JSONArray(s.p.map { pt ->
            JSONArray(listOf(rund(pt[0], 4), rund(pt[1], 4), rund(pt[2], 2)))
        }))
    }))

private fun rund(x: Double, d: Int): Double {
    val f = Math.pow(10.0, d.toDouble())
    return Math.round(x * f) / f
}

object Dato {
    val norsk: Locale = Locale.forLanguageTag("nb-NO")
    val idag: String get() = LocalDate.now().toString()
    val imorgen: String get() = LocalDate.now().plusDays(1).toString()

    fun fristTekst(f: String): String {
        if (f <= idag) return "I dag"
        if (f == imorgen) return "I morgen"
        val d = runCatching { LocalDate.parse(f) }.getOrNull() ?: return f
        val dager = ChronoUnit.DAYS.between(LocalDate.now(), d)
        if (dager < 7) return d.dayOfWeek.getDisplayName(TextStyle.FULL, norsk).replaceFirstChar { it.uppercase() }
        return d.format(DateTimeFormatter.ofPattern("d. MMM", norsk))
    }

    fun naar(s: String): String {
        val t = runCatching { Instant.parse(s) }.getOrNull()
            ?: runCatching { java.time.OffsetDateTime.parse(s).toInstant() }.getOrNull() ?: return ""
        val z = t.atZone(ZoneId.systemDefault())
        val kl = z.format(DateTimeFormatter.ofPattern("HH:mm"))
        return when (z.toLocalDate()) {
            LocalDate.now() -> "i dag $kl"
            LocalDate.now().minusDays(1) -> "i går $kl"
            else -> z.format(DateTimeFormatter.ofPattern("EEE d. MMM", norsk))
        }
    }

    fun overskrift(): String {
        val s = LocalDate.now().format(DateTimeFormatter.ofPattern("EEEE d. MMMM", norsk))
        return s.replaceFirstChar { it.uppercase() }
    }

    fun iso(): String = Instant.now().toString()
}
