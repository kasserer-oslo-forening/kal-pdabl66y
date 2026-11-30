@file:OptIn(ExperimentalMaterial3Api::class)

package no.sparhell.vaner

import android.app.Activity
import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.view.PixelCopy
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.RateReview
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import java.io.ByteArrayOutputStream
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/** Åpner ønske-arket for skjermen med dette navnet. Gis fra VanerApp. */
val LocalOnske = staticCompositionLocalOf<(String) -> Unit> { {} }

/** Tar et bilde av skjermen slik den ser ut akkurat nå. */
fun taSkjermbilde(activity: Activity, ferdig: (Bitmap?) -> Unit) {
    val v = activity.window.decorView
    if (v.width == 0 || v.height == 0) { ferdig(null); return }
    val bmp = Bitmap.createBitmap(v.width, v.height, Bitmap.Config.ARGB_8888)
    runCatching {
        PixelCopy.request(activity.window, bmp, { r -> ferdig(if (r == PixelCopy.SUCCESS) bmp else null) }, Handler(Looper.getMainLooper()))
    }.onFailure { ferdig(null) }
}

/** Skalerer ned til 600 px bredde og lager JPEG som base64-tekst. */
fun tilBase64(bmp: Bitmap): String {
    val bredde = 600
    val liten = if (bmp.width > bredde) Bitmap.createScaledBitmap(bmp, bredde, (bmp.height * bredde.toFloat() / bmp.width).toInt(), true) else bmp
    val ut = ByteArrayOutputStream()
    liten.compress(Bitmap.CompressFormat.JPEG, 72, ut)
    return Base64.encodeToString(ut.toByteArray(), Base64.NO_WRAP)
}

/** Knappen som finnes på skjermene: «Ønske». */
@Composable
fun OnskeKnapp(skjerm: String, modifier: Modifier = Modifier) {
    val apne = LocalOnske.current
    FilledTonalButton(
        onClick = { apne(skjerm) },
        contentPadding = PaddingValues(horizontal = 14.dp, vertical = 8.dp),
        modifier = modifier.heightIn(min = 40.dp),
    ) {
        Icon(Icons.Outlined.RateReview, null, Modifier.size(18.dp))
        Spacer(Modifier.width(6.dp))
        Text("Ønske")
    }
}

@Composable
fun OnskeIkon(skjerm: String) {
    val apne = LocalOnske.current
    IconButton(onClick = { apne(skjerm) }) { Icon(Icons.Outlined.RateReview, "Send et ønske om endring") }
}

@Composable
fun OnskeArk(bilde: Bitmap?, skjerm: String, onLukk: () -> Unit) {
    val ctx = LocalContext.current.applicationContext
    val scope = rememberCoroutineScope()
    val arkState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var tekst by remember { mutableStateOf("") }
    var medBilde by remember { mutableStateOf(bilde != null) }
    var sender by remember { mutableStateOf(false) }
    var sendt by remember { mutableStateOf(false) }
    var feil by remember { mutableStateOf<String?>(null) }

    ModalBottomSheet(onDismissRequest = onLukk, sheetState = arkState) {
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).imePadding().padding(start = 24.dp, end = 24.dp, bottom = 32.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            if (sendt) {
                Text("Takk!", style = MaterialTheme.typography.headlineSmall)
                Text(
                    "Ønsket ditt er sendt. Du får svar her i appen, under Innstillinger → Dine ønsker, og endringen kommer som en oppdatering i Play Butikk.",
                    style = MaterialTheme.typography.bodyLarge,
                )
                Button(onClick = onLukk, modifier = Modifier.fillMaxWidth()) { Text("Lukk") }
                return@Column
            }
            Text("Hva vil du endre?", style = MaterialTheme.typography.headlineSmall)
            Text(
                "Skriv hva du savner, hva som er tungvint, eller hva du vil ha annerledes. Skjermbildet viser hvor i appen du var.",
                style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            OutlinedTextField(
                value = tekst, onValueChange = { tekst = it }, minLines = 4, label = { Text("Ønsket ditt") },
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
                modifier = Modifier.fillMaxWidth(),
            )
            if (bilde != null) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    Image(
                        bilde.asImageBitmap(), contentDescription = "Skjermbilde av $skjerm",
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.width(90.dp).height(180.dp).clip(RoundedCornerShape(12.dp)),
                    )
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text("Ta med skjermbildet", style = MaterialTheme.typography.bodyLarge)
                        Switch(checked = medBilde, onCheckedChange = { medBilde = it })
                    }
                }
            }
            feil?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            Button(
                enabled = tekst.isNotBlank() && !sender,
                onClick = {
                    sender = true; feil = null
                    scope.launch {
                        val b64 = if (medBilde && bilde != null) tilBase64(bilde) else null
                        if (Sky.sendOnske(ctx, tekst.trim(), b64, skjerm)) sendt = true
                        else feil = "Fikk ikke sendt. Sjekk at du er på nett, og prøv igjen."
                        sender = false
                    }
                },
                modifier = Modifier.fillMaxWidth().height(52.dp),
            ) {
                if (sender) CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp, color = MaterialTheme.colorScheme.onPrimary)
                else Text("Send")
            }
        }
    }
}

private val OnskeDato = DateTimeFormatter.ofPattern("d. MMM", Norsk)

fun statusTekst(status: String) = when (status) {
    "ny" -> "Sendt"
    "under_arbeid" -> "Under arbeid"
    "ferdig" -> "Ferdig"
    "spurt" -> "Spørsmål til deg"
    "avvist" -> "Ikke gjort"
    else -> status
}

@Composable
fun OnskeListe(onsker: List<Onske>) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        onsker.forEach { o ->
            Surface(shape = RoundedCornerShape(16.dp), color = MaterialTheme.colorScheme.surfaceContainerLowest) {
                Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(o.opprettet.atZone(ZoneId.systemDefault()).format(OnskeDato), style = MaterialTheme.typography.labelMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.weight(1f))
                        Surface(shape = RoundedCornerShape(8.dp), color = if (o.status == "ferdig") MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceContainerHigh) {
                            Text(statusTekst(o.status), style = MaterialTheme.typography.labelMedium, modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp))
                        }
                    }
                    Text(o.tekst, style = MaterialTheme.typography.bodyMedium, maxLines = 4)
                    o.svar?.let {
                        Surface(shape = RoundedCornerShape(12.dp), color = MaterialTheme.colorScheme.secondaryContainer) {
                            Column(Modifier.fillMaxWidth().padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                Text("Svar", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
                                Text(it, style = MaterialTheme.typography.bodyMedium)
                            }
                        }
                    }
                }
            }
        }
    }
}

/** Vises når et ønske har fått svar hun ikke har lest. */
@Composable
fun SvarDialog(o: Onske, onLest: () -> Unit) {
    AlertDialog(
        onDismissRequest = onLest,
        title = { Text("Svar på ønsket ditt") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("«${o.tekst.take(200)}»", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(o.svar ?: "", style = MaterialTheme.typography.bodyLarge)
            }
        },
        confirmButton = { TextButton(onClick = onLest) { Text("OK") } },
    )
}
