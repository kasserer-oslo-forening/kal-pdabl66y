package no.sparhell.jobb

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONObject
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Alt Jobb lagrer, ligger bare på denne telefonen, kryptert med en nøkkel i Android Keystore
 * (samme rolle som nøkkelringen på iPhone). Hver telefon er sin egen «bruker»: ingenting deles.
 */
object Lager {
    private const val ALIAS = "jobb-lager"
    private lateinit var prefs: android.content.SharedPreferences

    fun start(ctx: Context) {
        if (!::prefs.isInitialized) prefs = ctx.applicationContext.getSharedPreferences("jobb", Context.MODE_PRIVATE)
    }

    private fun nokkel(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .build())
        return gen.generateKey()
    }

    fun hent(key: String): String {
        val v = prefs.getString(key, null) ?: return ""
        return runCatching {
            val b = Base64.decode(v, Base64.NO_WRAP)
            val c = Cipher.getInstance("AES/GCM/NoPadding")
            c.init(Cipher.DECRYPT_MODE, nokkel(), GCMParameterSpec(128, b, 0, 12))
            String(c.doFinal(b, 12, b.size - 12), Charsets.UTF_8)
        }.getOrDefault("")
    }

    fun lagre(key: String, value: String) {
        if (value.isBlank()) { prefs.edit().remove(key).apply(); return }
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, nokkel())
        val ut = c.iv + c.doFinal(value.toByteArray(Charsets.UTF_8))
        prefs.edit().putString(key, Base64.encodeToString(ut, Base64.NO_WRAP)).apply()
    }

    fun nokler(prefiks: String) = prefs.all.keys.filter { it.startsWith(prefiks) }.sorted()

    fun slettAlt() { prefs.edit().clear().apply() }
}

/** Skjemalenke, SharePoint-område og vognopptak-mappe (som Oppsett.swift). Står aldri i koden. */
object Oppsett {
    var skjema: String get() = Lager.hent("oppsett.skjema"); set(v) = Lager.lagre("oppsett.skjema", v.trim())
    var spOmrade: String
        get() = Lager.hent("oppsett.sp")
        set(v) = Lager.lagre("oppsett.sp", v.replace("/sites/", "").trim(' ', '/'))
    var voMappe: String get() = Lager.hent("oppsett.vo"); set(v) = Lager.lagre("oppsett.vo", v.trim(' ', '/'))

    val komplett get() = skjema.startsWith("https://") && spOmrade.isNotEmpty() && voMappe.isNotEmpty()
    val spUrl get() = "https://nsbas.sharepoint.com" + if (spOmrade.isEmpty()) "/" else "/sites/$spOmrade"

    val js: String
        get() {
            val o = JSONObject()
            o.put("sp", if (spOmrade.isEmpty()) "" else "/sites/$spOmrade")
            o.put("spUrl", if (spOmrade.isEmpty()) "" else spUrl)
            o.put("vo", voMappe)
            return "window.__jobbOppsett = $o;"
        }
}

/** Innlogginger per nettsted, som Innlogging.swift. */
object Innlogginger {
    data class Kred(val user: String, val pass: String?)

    fun hent(host: String): Kred? {
        val s = Lager.hent("login.$host").ifEmpty { return null }
        val o = JSONObject(s)
        return Kred(o.optString("user"), o.optString("pass").ifEmpty { null })
    }

    fun lagre(host: String, user: String, pass: String?) {
        val gammel = hent(host)
        val o = JSONObject()
        o.put("user", user.ifEmpty { gammel?.user ?: "" })
        o.put("pass", pass?.ifEmpty { null } ?: gammel?.pass ?: "")
        Lager.lagre("login.$host", o.toString())
    }

    fun slett(host: String) = Lager.lagre("login.$host", "")
    fun alle() = Lager.nokler("login.").map { it.removePrefix("login.") }

    var automatisk: Boolean
        get() = Lager.hent("login.auto.av") != "1"
        set(v) = Lager.lagre("login.auto.av", if (v) "" else "1")
}
