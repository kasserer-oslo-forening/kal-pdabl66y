@file:OptIn(ExperimentalMaterial3Api::class)

package no.sparhell.vaner

import android.app.Activity
import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.view.PixelCopy
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.ArrowUpward
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.io.ByteArrayOutputStream
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/** Åpner chatten med Claude, med skjermbilde av skjermen med dette navnet. Gis fra VanerApp. */
val LocalClaude = staticCompositionLocalOf<(String) -> Unit> { {} }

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

/** Knappen «Claude» øverst på hovedskjermene. Rød prikk når Claude har svart eller en ny versjon er klar. */
@Composable
fun ClaudeKnapp(skjerm: String, modifier: Modifier = Modifier) {
    val ctx = LocalContext.current.applicationContext
    val apne = LocalClaude.current
    val meldinger by Sky.meldinger.collectAsStateWithLifecycle()
    val nyVersjon by Oppdatering.nyVersjon.collectAsStateWithLifecycle()
    val ulest = meldinger.any { it.fraClaude && !it.lest }
    var boble by remember { mutableStateOf(false) }
    val avstand = with(androidx.compose.ui.platform.LocalDensity.current) { 52.dp.roundToPx() }
    Box(modifier) {
        BadgedBox(badge = { if (ulest || nyVersjon != null) Badge() }) {
            FilledTonalButton(
                onClick = { if (nyVersjon != null) boble = true else apne(skjerm) },
                contentPadding = PaddingValues(horizontal = 14.dp, vertical = 8.dp),
                modifier = Modifier.heightIn(min = 40.dp),
            ) {
                Icon(Icons.Filled.AutoAwesome, null, Modifier.size(18.dp))
                Spacer(Modifier.width(6.dp))
                Text("Claude")
            }
        }
        if (boble && nyVersjon != null) {
            androidx.compose.ui.window.Popup(
                alignment = Alignment.TopEnd,
                offset = androidx.compose.ui.unit.IntOffset(0, avstand),
                onDismissRequest = { boble = false },
                properties = androidx.compose.ui.window.PopupProperties(focusable = true),
            ) {
                NyVersjonBoble(
                    onLastNed = { boble = false; Oppdatering.apnePlay(ctx) },
                    onLukk = { boble = false; Oppdatering.avvis(ctx) },
                    onChat = { boble = false; apne(skjerm) },
                )
            }
        }
    }
}

/** Boblen som vises når Claude-knappen trykkes og en ny versjon er klar i Play Butikk. */
@Composable
fun NyVersjonBoble(onLastNed: () -> Unit, onLukk: () -> Unit, onChat: () -> Unit) {
    Surface(
        onClick = onLastNed,
        shape = RoundedCornerShape(18.dp),
        color = MaterialTheme.colorScheme.inverseSurface,
        contentColor = MaterialTheme.colorScheme.inverseOnSurface,
        shadowElevation = 6.dp,
        modifier = Modifier.widthIn(max = 290.dp),
    ) {
        Column(Modifier.padding(start = 16.dp, end = 4.dp, top = 4.dp, bottom = 4.dp)) {
            Row(verticalAlignment = Alignment.Top) {
                Icon(Icons.Filled.AutoAwesome, null, Modifier.padding(top = 14.dp).size(18.dp), tint = MaterialTheme.colorScheme.inversePrimary)
                Spacer(Modifier.width(10.dp))
                Text(
                    "Din nye versjon av Vaner er klar! Trykk her for å laste den ned.",
                    style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f).padding(top = 12.dp),
                )
                IconButton(onClick = onLukk) { Icon(Icons.Filled.Close, "Lukk", tint = MaterialTheme.colorScheme.inverseOnSurface) }
            }
            Row {
                TextButton(onClick = onLastNed) { Text("Last ned", color = MaterialTheme.colorScheme.inversePrimary) }
                TextButton(onClick = onChat) { Text("Åpne chatten", color = MaterialTheme.colorScheme.inverseOnSurface) }
            }
        }
    }
}

@Composable
fun ClaudeIkon(skjerm: String) {
    val apne = LocalClaude.current
    IconButton(onClick = { apne(skjerm) }) { Icon(Icons.Filled.AutoAwesome, "Skriv til Claude") }
}

private val Klokke = DateTimeFormatter.ofPattern("HH:mm")
private val DagKlokke = DateTimeFormatter.ofPattern("d. MMM HH:mm", Norsk)

/** Chatten: hennes meldinger til høyre i bobler, Claudes svar til venstre som vanlig tekst, skrivefelt nederst. */
@Composable
fun ClaudeChatSkjerm(skjermbilde: Bitmap?, skjerm: String, onTilbake: () -> Unit) {
    val ctx = LocalContext.current.applicationContext
    val scope = rememberCoroutineScope()
    val meldinger by Sky.meldinger.collectAsStateWithLifecycle()
    var tekst by rememberSaveable { mutableStateOf("") }
    var vedlegg by remember { mutableStateOf(skjermbilde) }
    var sender by remember { mutableStateOf(false) }
    var skriver by remember { mutableStateOf(false) }
    var feil by remember { mutableStateOf<String?>(null) }
    val liste = rememberLazyListState()

    // Hent nytt mens chatten er åpen, og marker svarene som lest.
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { scope.launch { Sky.hentMeldinger(ctx) } }
    LaunchedEffect(Unit) {
        while (true) { Sky.hentMeldinger(ctx); Sky.markerLest(ctx); delay(20_000) }
    }
    LaunchedEffect(meldinger.size, skriver) { if (meldinger.isNotEmpty()) liste.animateScrollToItem(meldinger.size) }

    val venter = meldinger.lastOrNull()?.let { !it.fraClaude } ?: false

    Scaffold(
        topBar = {
            CenterAlignedTopAppBar(
                title = {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Filled.AutoAwesome, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.primary)
                        Spacer(Modifier.width(8.dp))
                        Text("Claude")
                    }
                },
                navigationIcon = { IconButton(onClick = onTilbake) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Tilbake") } },
            )
        },
        bottomBar = {
            Surface(color = MaterialTheme.colorScheme.surface) {
                Column(Modifier.fillMaxWidth().navigationBarsPadding().imePadding().padding(horizontal = 12.dp, vertical = 8.dp)) {
                    feil?.let { Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall, modifier = Modifier.padding(bottom = 6.dp)) }
                    Surface(shape = RoundedCornerShape(24.dp), color = MaterialTheme.colorScheme.surfaceContainerHigh) {
                        Column(Modifier.fillMaxWidth().padding(8.dp)) {
                            vedlegg?.let { b ->
                                Box(Modifier.padding(start = 6.dp, top = 4.dp, bottom = 6.dp)) {
                                    Image(b.asImageBitmap(), "Skjermbilde av $skjerm", contentScale = ContentScale.Crop,
                                        modifier = Modifier.width(56.dp).height(100.dp).clip(RoundedCornerShape(10.dp)))
                                    Box(
                                        Modifier.align(Alignment.TopEnd).offset(x = 8.dp, y = (-8).dp).size(24.dp).clip(CircleShape)
                                            .background(MaterialTheme.colorScheme.inverseSurface),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        IconButton(onClick = { vedlegg = null }, modifier = Modifier.size(24.dp)) {
                                            Icon(Icons.Filled.Close, "Fjern skjermbildet", Modifier.size(14.dp), tint = MaterialTheme.colorScheme.inverseOnSurface)
                                        }
                                    }
                                }
                            }
                            Row(verticalAlignment = Alignment.Bottom) {
                                TextField(
                                    value = tekst, onValueChange = { tekst = it },
                                    placeholder = { Text("Skriv til Claude …") },
                                    maxLines = 6, modifier = Modifier.weight(1f),
                                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
                                    colors = TextFieldDefaults.colors(
                                        focusedContainerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
                                        unfocusedContainerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
                                        focusedIndicatorColor = androidx.compose.ui.graphics.Color.Transparent,
                                        unfocusedIndicatorColor = androidx.compose.ui.graphics.Color.Transparent,
                                    ),
                                )
                                FilledIconButton(
                                    enabled = tekst.isNotBlank() && !sender,
                                    onClick = {
                                        sender = true; feil = null
                                        val t = tekst.trim(); val b = vedlegg
                                        scope.launch {
                                            if (Sky.sendMelding(ctx, t, b, b?.let { tilBase64(it) }, skjerm)) {
                                                tekst = ""; vedlegg = null; sender = false
                                                skriver = true
                                                Sky.liveSvar(ctx)
                                                skriver = false
                                                Sky.markerLest(ctx)
                                            } else {
                                                feil = "Fikk ikke sendt. Sjekk at du er på nett, og prøv igjen."
                                                sender = false
                                            }
                                        }
                                    },
                                    modifier = Modifier.padding(start = 4.dp, bottom = 4.dp).size(44.dp),
                                ) {
                                    if (sender) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                                    else Icon(Icons.Filled.ArrowUpward, "Send")
                                }
                            }
                        }
                    }
                }
            }
        },
    ) { innrykk ->
        LazyColumn(
            state = liste,
            modifier = Modifier.padding(innrykk).fillMaxSize(),
            contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            if (meldinger.isEmpty()) item {
                Column(Modifier.fillMaxWidth().padding(top = 48.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Icon(Icons.Filled.AutoAwesome, null, Modifier.size(40.dp), tint = MaterialTheme.colorScheme.primary)
                    Text("Hva vil du endre i appen?", style = MaterialTheme.typography.headlineSmall)
                    Text(
                        "Skriv hva du savner, hva som er tungvint, eller hva du vil ha annerledes. Skjermbildet viser hvor du var. Claude lager en ny versjon og svarer deg her.",
                        style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
            items(meldinger, key = { it.id }) { m -> MeldingRad(m) }
            if (skriver) item {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                    Text("Claude skriver …", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            if (venter && !skriver) item {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(Icons.Filled.AutoAwesome, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.primary)
                    Text(
                        "Claude har fått meldingen og svarer her. Det tar vanligvis under en time.",
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }
    }
}

@Composable
private fun MeldingRad(m: Melding) {
    val tid = m.opprettet.atZone(ZoneId.systemDefault())
    val tidTekst = if (tid.toLocalDate() == java.time.LocalDate.now()) tid.format(Klokke) else tid.format(DagKlokke)
    if (m.fraClaude) {
        Column(Modifier.fillMaxWidth(0.92f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Icon(Icons.Filled.AutoAwesome, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.primary)
            Text(m.tekst, style = MaterialTheme.typography.bodyLarge)
            // «Hent oppdateringen» (Tor 03.12.2026): vises bare så lenge Play har en nyere versjon klar.
            val klar by Oppdatering.oppdateringKlar.collectAsStateWithLifecycle()
            if (m.knapp == "oppdater" && klar) {
                val ctx = androidx.compose.ui.platform.LocalContext.current
                FilledTonalButton(onClick = { Oppdatering.apnePlay(ctx) }) { Text("Hent oppdateringen") }
            }
            Text(tidTekst, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    } else {
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            val lokal = Sky.lokaleBilder[m.id]
            if (lokal != null) Image(lokal.asImageBitmap(), "Skjermbilde", contentScale = ContentScale.Crop,
                modifier = Modifier.width(90.dp).height(160.dp).clip(RoundedCornerShape(12.dp)))
            else if (m.harBilde) AssistChip(onClick = {}, label = { Text("Skjermbilde") }, leadingIcon = { Icon(Icons.Outlined.Image, null, Modifier.size(18.dp)) })
            Surface(shape = RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surfaceContainerHigh, modifier = Modifier.widthIn(max = 320.dp)) {
                Text(m.tekst, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp))
            }
            Text(tidTekst, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}
