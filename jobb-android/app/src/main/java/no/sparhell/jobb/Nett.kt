package no.sparhell.jobb

import android.annotation.SuppressLint
import android.content.Context
import android.util.Log
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.WebChromeClient
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature

/**
 * Ett nettvindu per side. Alle deler informasjonskapsler (innlogging), som i iPhone-appen.
 * Skriptene får `window.webkit.messageHandlers.jobb.postMessage`, så de samme JS-filene virker på begge.
 */
object Nett {
    private val vinduer = mutableMapOf<Side, WebView>()

    fun vindu(ctx: Context, side: Side): WebView = vinduer.getOrPut(side) { lag(ctx.applicationContext, side) }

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
        v.loadUrl(side.hjem)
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
            window.__jobbOppsett = window.__jobbOppsett || {};
        """.trimIndent())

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

    /** Meldinger fra skriptene (samme som WebStore.handle på iPhone). Kobles til i senere steg. */
    private class Bro(val side: Side) {
        @JavascriptInterface
        fun post(json: String) {
            Log.d("Jobb", "${side.name}: $json")
        }
    }
}
