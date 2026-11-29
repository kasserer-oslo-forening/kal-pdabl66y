package no.sparhell.vaner

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector

private val Lyst = lightColorScheme(
    primary = Color(0xFF3B6939), onPrimary = Color.White,
    primaryContainer = Color(0xFFBCF0B4), onPrimaryContainer = Color(0xFF002204),
    secondary = Color(0xFF53634F), onSecondary = Color.White,
    secondaryContainer = Color(0xFFD3E8CF), onSecondaryContainer = Color(0xFF0F1F0F),
    tertiary = Color(0xFF39656B), onTertiary = Color.White,
    tertiaryContainer = Color(0xFFBCEBF1), onTertiaryContainer = Color(0xFF001F23),
    background = Color(0xFFF7FBF1), onBackground = Color(0xFF181D17),
    surface = Color(0xFFF7FBF1), onSurface = Color(0xFF181D17),
    surfaceVariant = Color(0xFFDEE5D8), onSurfaceVariant = Color(0xFF424940),
    surfaceContainerLowest = Color.White,
    surfaceContainerLow = Color(0xFFF1F5EB),
    surfaceContainer = Color(0xFFEBEFE6),
    surfaceContainerHigh = Color(0xFFE5EADF),
    surfaceContainerHighest = Color(0xFFE0E4DA),
    outline = Color(0xFF72796F), outlineVariant = Color(0xFFC2C9BD),
)

private val Morkt = darkColorScheme(
    primary = Color(0xFFA1D39A), onPrimary = Color(0xFF0A390F),
    primaryContainer = Color(0xFF235023), onPrimaryContainer = Color(0xFFBCF0B4),
    secondary = Color(0xFFB9CCB4), onSecondary = Color(0xFF253423),
    secondaryContainer = Color(0xFF3B4B39), onSecondaryContainer = Color(0xFFD3E8CF),
    tertiary = Color(0xFFA1CED5), onTertiary = Color(0xFF00363C),
    tertiaryContainer = Color(0xFF1F4D53), onTertiaryContainer = Color(0xFFBCEBF1),
    background = Color(0xFF10140F), onBackground = Color(0xFFE0E4DA),
    surface = Color(0xFF10140F), onSurface = Color(0xFFE0E4DA),
    surfaceVariant = Color(0xFF424940), onSurfaceVariant = Color(0xFFC2C9BD),
    surfaceContainerLowest = Color(0xFF0B0F0A),
    surfaceContainerLow = Color(0xFF181D17),
    surfaceContainer = Color(0xFF1C211B),
    surfaceContainerHigh = Color(0xFF272B25),
    surfaceContainerHighest = Color(0xFF313630),
    outline = Color(0xFF8C9388), outlineVariant = Color(0xFF424940),
)

@Composable
fun VanerTema(innhold: @Composable () -> Unit) {
    MaterialTheme(colorScheme = if (isSystemInDarkTheme()) Morkt else Lyst, content = innhold)
}

/** Fargene på ikonflisene: lys og mørk variant. */
val Farger: List<Pair<Color, Color>> = listOf(
    Color(0xFFD3E8CF) to Color(0xFF2F4A2D), // grønn
    Color(0xFFCFE6F2) to Color(0xFF21404F), // blå
    Color(0xFFF6DFC9) to Color(0xFF4E3A26), // oransje
    Color(0xFFE3DFF4) to Color(0xFF3C3752), // lilla
    Color(0xFFF2DDE3) to Color(0xFF4F3540), // rosa
    Color(0xFFD7E3EC) to Color(0xFF2E3D49), // grå-blå
    Color(0xFFF1E7B8) to Color(0xFF4A4220), // gul
)

@Composable
fun flisFarge(indeks: Int): Color {
    val (lys, mork) = Farger[indeks.mod(Farger.size)]
    return if (isSystemInDarkTheme()) mork else lys
}

val Ikoner: List<Pair<String, ImageVector>> = listOf(
    "spa" to Icons.Outlined.Spa,
    "vann" to Icons.Outlined.WaterDrop,
    "strekk" to Icons.Outlined.SelfImprovement,
    "piller" to Icons.Outlined.Medication,
    "gaa" to Icons.Outlined.DirectionsWalk,
    "lop" to Icons.Outlined.DirectionsRun,
    "trening" to Icons.Outlined.FitnessCenter,
    "bok" to Icons.Outlined.MenuBook,
    "maane" to Icons.Outlined.Bedtime,
    "sol" to Icons.Outlined.WbSunny,
    "hjerte" to Icons.Outlined.FavoriteBorder,
    "mat" to Icons.Outlined.Restaurant,
    "eple" to Icons.Outlined.Eco,
    "tann" to Icons.Outlined.CleanHands,
    "skrive" to Icons.Outlined.EditNote,
    "musikk" to Icons.Outlined.MusicNote,
    "telefon" to Icons.Outlined.PhonelinkErase,
    "hus" to Icons.Outlined.Home,
    "penger" to Icons.Outlined.Savings,
    "venner" to Icons.Outlined.People,
    "blomst" to Icons.Outlined.LocalFlorist,
    "kaffe" to Icons.Outlined.LocalCafe,
    "sykkel" to Icons.Outlined.DirectionsBike,
    "pust" to Icons.Outlined.Air,
)

fun ikon(navn: String): ImageVector = Ikoner.firstOrNull { it.first == navn }?.second ?: Icons.Outlined.Spa
