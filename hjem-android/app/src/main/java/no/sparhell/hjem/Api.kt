package no.sparhell.hjem

import android.content.Context
import android.content.SharedPreferences
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject
import java.net.URLEncoder
import java.util.concurrent.TimeUnit

/** Feil fra Supabase med HTTP-kode. */
class ApiFeil(val kode: Int, melding: String) : Exception(melding)

/**
 * Snakker med Supabase-prosjektet «gjoreliste» (Auth og PostgREST).
 * Nøkkelen er den offentlige publishable-nøkkelen; tilgangen styres av innloggingen og RLS.
 */
object Api {
    private const val URL = "https://oqdjxiokzjepznvhbvkn.supabase.co"
    private const val KEY = "sb_publishable_PxQBW9-6M1Xm3YKiSWI6ow_1XNsT0YH"
    private val JSON = "application/json".toMediaType()
    val http: OkHttpClient = OkHttpClient.Builder().callTimeout(30, TimeUnit.SECONDS).build()
    lateinit var prefs: SharedPreferences
        private set

    fun init(c: Context) {
        if (!::prefs.isInitialized) prefs = c.getSharedPreferences("hjem", Context.MODE_PRIVATE)
    }

    val innlogget: Boolean get() = prefs.getString("refresh", null) != null
    val epost: String? get() = prefs.getString("epost", null)

    suspend fun loggInn(epost: String, passord: String) = withContext(Dispatchers.IO) {
        auth("password", JSONObject().put("email", epost).put("password", passord))
        prefs.edit().putString("epost", epost).apply()
    }

    fun loggUt() {
        prefs.edit().remove("access").remove("refresh").remove("utloper").apply()
    }

    private fun auth(grant: String, body: JSONObject) {
        val req = Request.Builder()
            .url("$URL/auth/v1/token?grant_type=$grant")
            .header("apikey", KEY)
            .post(body.toString().toRequestBody(JSON))
            .build()
        http.newCall(req).execute().use { r ->
            val t = r.body?.string() ?: ""
            if (!r.isSuccessful) throw ApiFeil(r.code, feiltekst(t, r.code))
            val j = JSONObject(t)
            prefs.edit()
                .putString("access", j.getString("access_token"))
                .putString("refresh", j.getString("refresh_token"))
                .putLong("utloper", System.currentTimeMillis() / 1000 + j.optLong("expires_in", 3600))
                .apply()
        }
    }

    private fun feiltekst(t: String, kode: Int): String = try {
        val j = JSONObject(t)
        listOf("msg", "message", "error_description").map { j.optString(it) }.firstOrNull { it.isNotEmpty() } ?: "Feil $kode"
    } catch (e: Exception) {
        "Feil $kode"
    }

    private fun forny() {
        val r = prefs.getString("refresh", null) ?: throw ApiFeil(401, "Du er ikke logget inn.")
        try {
            auth("refresh_token", JSONObject().put("refresh_token", r))
        } catch (e: ApiFeil) {
            if (e.kode == 400 || e.kode == 401) loggUt()
            throw e
        }
    }

    fun q(vararg par: Pair<String, String>): String =
        par.joinToString("&") { it.first + "=" + URLEncoder.encode(it.second, "UTF-8") }

    /** Ett kall mot PostgREST. */
    suspend fun rest(metode: String, tabell: String, query: String = "", body: String? = null, prefer: String? = null): String =
        withContext(Dispatchers.IO) {
            if (prefs.getLong("utloper", 0) - 60 < System.currentTimeMillis() / 1000) forny()
            var forsok = 0
            var svar: String? = null
            while (svar == null) {
                val b = Request.Builder()
                    .url("$URL/rest/v1/$tabell" + if (query.isEmpty()) "" else "?$query")
                    .header("apikey", KEY)
                    .header("Authorization", "Bearer " + prefs.getString("access", ""))
                if (prefer != null) b.header("Prefer", prefer)
                b.method(metode, if (metode == "GET") null else (body ?: "").toRequestBody(JSON))
                http.newCall(b.build()).execute().use { r ->
                    val t = r.body?.string() ?: ""
                    if (r.code == 401 && forsok == 0) {
                        forsok++
                        forny()
                    } else if (!r.isSuccessful) {
                        throw ApiFeil(r.code, feiltekst(t, r.code))
                    } else {
                        svar = t
                    }
                }
            }
            svar!!
        }

    suspend fun oppdater(tabell: String, id: String, felter: JSONObject) {
        rest("PATCH", tabell, q("id" to "eq.$id"), felter.toString(), "return=minimal")
    }

    suspend fun slett(tabell: String, id: String) {
        rest("DELETE", tabell, q("id" to "eq.$id"), null, "return=minimal")
    }
}
