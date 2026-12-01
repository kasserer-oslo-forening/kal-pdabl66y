package no.sparhell.jobb

import android.os.Bundle
import android.view.ViewGroup
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Article
import androidx.compose.material.icons.outlined.Assignment
import androidx.compose.material.icons.outlined.Checklist
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.LocalParking
import androidx.compose.material.icons.outlined.Map
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.People
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.Train
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.viewinterop.AndroidView
import android.os.Build

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        Lager.start(this)
        setContent { Tema { JobbApp() } }
    }
}

@Composable
private fun Tema(innhold: @Composable () -> Unit) {
    val ctx = LocalContext.current
    val mork = isSystemInDarkTheme()
    val farger = when {
        Build.VERSION.SDK_INT >= 31 -> if (mork) dynamicDarkColorScheme(ctx) else dynamicLightColorScheme(ctx)
        mork -> darkColorScheme()
        else -> lightColorScheme()
    }
    MaterialTheme(colorScheme = farger, content = innhold)
}

private val Side.ikon: ImageVector
    get() = when (this) {
        Side.DAGSVERK -> Icons.Outlined.Assignment
        Side.TOG -> Icons.Outlined.Train
        Side.FIDO -> Icons.Outlined.Checklist
        Side.TPO -> Icons.Outlined.People
        Side.SHAREPOINT -> Icons.Outlined.Folder
        Side.GTPS -> Icons.Outlined.Map
        Side.LOK -> Icons.Outlined.LocalParking
        Side.SIRKULAERER -> Icons.Outlined.Article
    }

/** Fire faner nederst (Material-retningslinjene sier 3–5), resten under «Mer». */
private val hovedfaner = listOf(Side.DAGSVERK, Side.TOG, Side.FIDO, Side.TPO)
private val merSider = listOf(Side.SHAREPOINT, Side.GTPS, Side.LOK, Side.SIRKULAERER)

@Composable
private fun JobbApp() {
    var valgt by rememberSaveable { mutableStateOf(Side.DAGSVERK) }
    var visMer by rememberSaveable { mutableStateOf(false) }
    var innstillinger by rememberSaveable { mutableStateOf(false) }
    val ctx = LocalContext.current

    BackHandler(enabled = !innstillinger) { Nett.vindu(ctx, valgt).let { if (it.canGoBack()) it.goBack() } }

    Scaffold(
        bottomBar = {
            NavigationBar {
                hovedfaner.forEach { s ->
                    NavigationBarItem(
                        selected = !innstillinger && valgt == s,
                        onClick = { if (!innstillinger && valgt == s) Nett.vindu(ctx, s).loadUrl(s.hjem) else valgt = s; innstillinger = false },
                        icon = { Icon(s.ikon, contentDescription = null) },
                        label = { Text(s.tittel) },
                    )
                }
                NavigationBarItem(
                    selected = innstillinger || valgt in merSider,
                    onClick = { visMer = true },
                    icon = {
                        Box {
                            Icon(when { innstillinger -> Icons.Outlined.Settings; valgt in merSider -> valgt.ikon; else -> Icons.Outlined.MoreHoriz }, contentDescription = null)
                            DropdownMenu(expanded = visMer, onDismissRequest = { visMer = false }) {
                                merSider.forEach { s ->
                                    DropdownMenuItem(
                                        text = { Text(s.tittel) },
                                        leadingIcon = { Icon(s.ikon, contentDescription = null) },
                                        onClick = { valgt = s; innstillinger = false; visMer = false },
                                    )
                                }
                                DropdownMenuItem(
                                    text = { Text("Innstillinger") },
                                    leadingIcon = { Icon(Icons.Outlined.Settings, contentDescription = null) },
                                    onClick = { innstillinger = true; visMer = false },
                                )
                            }
                        }
                    },
                    label = { Text(when { innstillinger -> "Innstillinger"; valgt in merSider -> valgt.tittel; else -> "Mer" }) },
                )
            }
        },
    ) { innrykk ->
        if (innstillinger) {
            BackHandler { innstillinger = false }
            InnstillingerSide(Modifier.padding(innrykk))
            return@Scaffold
        }
        AndroidView(
            modifier = Modifier.fillMaxSize().padding(innrykk),
            factory = { c -> android.widget.FrameLayout(c) },
            update = { ramme ->
                val v = Nett.vindu(ctx, valgt)
                if (ramme.getChildAt(0) !== v) {
                    ramme.removeAllViews()
                    (v.parent as? ViewGroup)?.removeView(v)
                    ramme.addView(v, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
                }
            },
        )
    }
}
