package no.sparhell.hjem

import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    private val modell: HjemModell by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        Api.init(applicationContext)
        Krasj.start(applicationContext)
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        // Varsel ved nye beskjeder og ting på listene (0.3): spør om lov og start bakgrunnssjekken
        if (Build.VERSION.SDK_INT >= 33 && Varsler.pa) {
            registerForActivityResult(ActivityResultContracts.RequestPermission()) {}.launch(android.Manifest.permission.POST_NOTIFICATIONS)
        }
        Varsler.planlegg(applicationContext)
        setContent {
            HjemTema(eink = modell.erEink) { HjemApp(modell) }
        }
        // Henter nytt hvert 20. sekund mens appen er synlig.
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                while (true) {
                    modell.last()
                    delay(20_000)
                }
            }
        }
    }
}

/** Androids egne Material You-farger; e-ink får rent svart-hvitt. */
@Composable
fun HjemTema(eink: Boolean, innhold: @Composable () -> Unit) {
    val ctx = LocalContext.current
    val morkt = isSystemInDarkTheme()
    val farger = when {
        eink -> lightColorScheme(
            primary = Color.Black, onPrimary = Color.White,
            primaryContainer = Color.Black, onPrimaryContainer = Color.White,
            secondary = Color.Black, onSecondary = Color.White,
            secondaryContainer = Color.Black, onSecondaryContainer = Color.White,
            tertiary = Color.Black, error = Color.Black,
            background = Color.White, onBackground = Color.Black,
            surface = Color.White, onSurface = Color.Black,
            surfaceVariant = Color.White, onSurfaceVariant = Color.Black,
            surfaceContainerLowest = Color.White, surfaceContainerLow = Color.White,
            surfaceContainer = Color.White, surfaceContainerHigh = Color.White, surfaceContainerHighest = Color.White,
            outline = Color.Black, outlineVariant = Color.Black,
        )
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> if (morkt) dynamicDarkColorScheme(ctx) else dynamicLightColorScheme(ctx)
        morkt -> darkColorScheme()
        else -> lightColorScheme()
    }
    MaterialTheme(colorScheme = farger, content = innhold)
}
