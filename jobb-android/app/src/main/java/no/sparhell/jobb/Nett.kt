package no.sparhell.jobb

import android.annotation.SuppressLint
import android.content.Context
import android.util.Log
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.WebChromeClient
import android.webkit.WebView
import android.webkit.WebViewClient
import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature

/**
 * Ett nettvindu per side. Alle deler informasjonskapsler (innlogging), som i iPhone-appen.
 * Skriptene får `window.webkit.messageHandlers.jobb.postMessage`, så de samme JS-filene virker på begge.
 */
object Nett {
    private val vinduer = mutableMapOf<Side, WebView>()

    fun vindu(ctx: Context, side: Side): WebView = vinduer.getOrPut(side) { lag(ctx.applicationContext, side) }

    private val hoved = Handler(Looper.getMainLooper())
    private val autoLogin = mutableMapOf<String, Long>()

    /** Interne adresser er endret: legg skriptene inn på nytt og last sidene som bruker dem. */
    fun oppsettEndret(ctx: Context) {
        for (side in listOf(Side.SHAREPOINT, Side.DAGSVERK, Side.TOG, Side.SIRKULAERER)) {
            val v = vinduer.remove(side) ?: continue
            (v.parent as? android.view.ViewGroup)?.removeView(v)
            v.destroy()
        }
    }

    /** «Slett alt»: glem alle vinduer og innlogginger på telefonen. */
    fun nullstill() {
        vinduer.values.forEach { (it.parent as? android.view.ViewGroup)?.removeView(it); it.destroy() }
        vinduer.clear()
        CookieManager.getInstance().removeAllCookies(null)
        android.webkit.WebStorage.getInstance().deleteAllData()
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun lag(ctx: Context, side: Side): WebView {
        val v = WebView(ctx)
        v.settings.javaScriptEnabled = true
        v.settings.domStorageEnabled = true
        v.settings.loadWithOverviewMode = true
        v.settings.useWideViewPort = true
        v.settings.builtInZoomControls = true
        v.settings.displayZoomControls = false
        CookieManager.getInstance().setAcceptCookie(true)
        CookieManager.getInstance().setAcceptThirdPartyCookies(v, true)
        v.webViewClient = WebViewClient()
        v.webChromeClient = WebChromeClient()
        v.addJavascriptInterface(Bro(side), "JobbAndroid")
        leggInnSkript(ctx, v, side)
        v.loadUrl(if (side == Side.SHAREPOINT) Oppsett.spUrl else side.hjem)
        return v
    }

    private fun leggInnSkript(ctx: Context, v: WebView, side: Side) {
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
            Log.w("Jobb", "Android System WebView er for gammel – skriptene kan ikke legges inn")
            return
        }
        val alle = setOf("*")
        fun legg(js: String) = WebViewCompat.addDocumentStartJavaScript(v, js, alle)

        // Samme meldingsvei som WKWebView
        legg("""
            window.webkit = window.webkit || { messageHandlers: {} };
            window.webkit.messageHandlers.jobb = { postMessage: function (m) { JobbAndroid.post(JSON.stringify(m)); } };
        """.trimIndent() + "\n" + Oppsett.js)

        side.topasVisning?.let { vis ->
            legg("""
                if (location.hostname === 'tog.personell.vy.no') {
                  window.__jobbView = '$vis';
                  if (!/^\/login/.test(location.pathname) && !sessionStorage.getItem('topas-skall-av')) {
                    var st = document.createElement('style'); st.id = 'jobb-skjul';
                    st.textContent = 'body{visibility:hidden!important}';
                    document.documentElement.appendChild(st);
                  }
                }
            """.trimIndent())
        }

        for (s in sideskript) {
            val js = runCatching { ctx.assets.open("${s.fil}.js").bufferedReader().readText() }.getOrNull() ?: continue
            val kropp = "if (${s.vakt}) {\n$js\n}"
            legg(if (s.vedStart) kropp else "(function(){ var f = function(){ $kropp }; if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', f); else f(); })();")
        }
    }

    /** Meldinger fra skriptene (samme som WebStore.handle på iPhone). Flere kobles til i senere steg. */
    private class Bro(val side: Side) {
        @JavascriptInterface
        fun post(json: String) {
            val m = runCatching { JSONObject(json) }.getOrNull() ?: return
            hoved.post {
                m.optJSONObject("innlogging")?.let { innlogging(it) } ?: Log.d("Jobb", "${side.name}: $json")
            }
        }
    }

    /** Husker innlogginger og fyller dem inn igjen (som WebStore.innlogging på iPhone). */
    private fun innlogging(d: JSONObject) {
        val host = d.optString("host").ifEmpty { return }
        if (d.optBoolean("lagre")) {
            Innlogginger.lagre(host, d.optString("user"), if (d.has("pass")) d.optString("pass") else null)
            return
        }
        if (!d.optBoolean("trenger")) return
        val k = Innlogginger.hent(host) ?: return
        val harPassordfelt = d.optBoolean("harPassordfelt")
        if (harPassordfelt && k.pass == null) return
        var send = Innlogginger.automatisk
        val sist = autoLogin[host]
        if (sist != null && System.currentTimeMillis() - sist < 120_000) send = false   // feilet nettopp
        if (send) autoLogin[host] = System.currentTimeMillis()
        val args = JSONArray().put(k.user).put(if (harPassordfelt) k.pass ?: "" else "").put(send).toString()
        for (v in vinduer.values) {
            if (android.net.Uri.parse(v.url ?: "").host == host) {
                v.evaluateJavascript("window.__jobbFyllInn && window.__jobbFyllInn(...$args)", null)
            }
        }
    }
}
