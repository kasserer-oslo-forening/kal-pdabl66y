package no.sparhell.hjem

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.Request
import org.json.JSONObject
import java.time.Instant

/** Værvarsel fra MET Norway (yr). */
data class VaerTime(val tid: Instant, val temp: Double, val vind: Double, val symbol: String?, val nedbor: Double?)

data class Vaer(val hentet: Long, val lat: Double, val lon: Double, val timer: List<VaerTime>)

object VaerTjeneste {
    suspend fun hent(lat: Double, lon: Double): Vaer = withContext(Dispatchers.IO) {
        val url = "https://api.met.no/weatherapi/locationforecast/2.0/compact?lat=%.4f&lon=%.4f".format(java.util.Locale.ROOT, lat, lon)
        val req = Request.Builder().url(url).header("User-Agent", "Hjem-Android/0.1 github.com/torsparhell/kal-pdabl66y").build()
        Api.http.newCall(req).execute().use { r ->
            if (!r.isSuccessful) throw ApiFeil(r.code, "Fikk ikke hentet været")
            val ts = JSONObject(r.body!!.string()).getJSONObject("properties").getJSONArray("timeseries")
            val timer = (0 until minOf(60, ts.length())).map { i ->
                val t = ts.getJSONObject(i)
                val d = t.getJSONObject("data")
                val det = d.getJSONObject("instant").getJSONObject("details")
                val neste = d.optJSONObject("next_1_hours") ?: d.optJSONObject("next_6_hours")
                VaerTime(
                    tid = Instant.parse(t.getString("time")),
                    temp = det.getDouble("air_temperature"),
                    vind = det.optDouble("wind_speed", 0.0),
                    symbol = neste?.optJSONObject("summary")?.optString("symbol_code"),
                    nedbor = d.optJSONObject("next_1_hours")?.optJSONObject("details")?.optDouble("precipitation_amount"),
                )
            }
            Vaer(System.currentTimeMillis(), lat, lon, timer)
        }
    }

    private fun base(kode: String) = kode.replace("_day", "").replace("_night", "").replace("_polartwilight", "")

    fun ikon(kode: String?): String {
        if (kode == null) return "☁️"
        val natt = kode.endsWith("_night")
        val b = base(kode)
        if (b.contains("thunder")) return "⛈️"
        return when (b) {
            "clearsky" -> if (natt) "🌙" else "☀️"
            "fair" -> if (natt) "☁️" else "🌤️"
            "partlycloudy" -> if (natt) "☁️" else "⛅"
            "cloudy" -> "☁️"
            "fog" -> "🌫️"
            "lightrain", "lightrainshowers", "rainshowers" -> "🌦️"
            "rain", "heavyrain", "heavyrainshowers" -> "🌧️"
            "snow", "heavysnow", "heavysnowshowers" -> "❄️"
            else -> if (b.contains("sleet") || b.contains("snow")) "🌨️" else "☁️"
        }
    }

    fun navn(kode: String?): String {
        if (kode == null) return ""
        val b = base(kode)
        val torden = b.endsWith("andthunder")
        val n = mapOf(
            "clearsky" to "Klarvær", "fair" to "Lettskyet", "partlycloudy" to "Delvis skyet", "cloudy" to "Skyet", "fog" to "Tåke",
            "lightrain" to "Lett regn", "rain" to "Regn", "heavyrain" to "Kraftig regn",
            "lightrainshowers" to "Lette regnbyger", "rainshowers" to "Regnbyger", "heavyrainshowers" to "Kraftige regnbyger",
            "lightsleet" to "Lett sludd", "sleet" to "Sludd", "heavysleet" to "Kraftig sludd",
            "lightsleetshowers" to "Lette sluddbyger", "sleetshowers" to "Sluddbyger", "heavysleetshowers" to "Kraftige sluddbyger",
            "lightsnow" to "Lett snø", "snow" to "Snø", "heavysnow" to "Kraftig snø",
            "lightsnowshowers" to "Lette snøbyger", "snowshowers" to "Snøbyger", "heavysnowshowers" to "Kraftige snøbyger",
        )
        return (n[b.removeSuffix("andthunder")] ?: "") + if (torden) " og torden" else ""
    }
}
