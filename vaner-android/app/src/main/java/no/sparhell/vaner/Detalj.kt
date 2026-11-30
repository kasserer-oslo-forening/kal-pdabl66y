@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)

package no.sparhell.vaner

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.ChevronLeft
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import java.time.LocalDate
import java.time.YearMonth
import java.time.format.DateTimeFormatter

private val MaanedFormat = DateTimeFormatter.ofPattern("LLLL yyyy", Norsk)

@Composable
fun DetaljSkjerm(d: Data, v: Vane, idag: LocalDate, onTilbake: () -> Unit, onRediger: () -> Unit, onSlett: () -> Unit) {
    val ctx = LocalContext.current.applicationContext
    val view = LocalView.current
    var meny by remember { mutableStateOf(false) }
    var sporSlett by remember { mutableStateOf(false) }
    var maaned by remember { mutableStateOf(YearMonth.from(idag)) }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(v.navn, maxLines = 1) },
                navigationIcon = { IconButton(onClick = onTilbake) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Tilbake") } },
                actions = {
                    ClaudeIkon("Vane: ${v.navn}")
                    IconButton(onClick = onRediger) { Icon(Icons.Outlined.Edit, "Rediger") }
                    IconButton(onClick = { meny = true }) { Icon(Icons.Filled.MoreVert, "Mer") }
                    DropdownMenu(expanded = meny, onDismissRequest = { meny = false }) {
                        DropdownMenuItem(text = { Text("Slett vanen") }, onClick = { meny = false; sporSlett = true })
                    }
                },
            )
        },
    ) { innrykk ->
        Column(
            Modifier.padding(innrykk).fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                IkonFlis(v, 36)
                AssistChip(onClick = onRediger, label = { Text(frekvensTekst(v)) })
                AssistChip(onClick = onRediger, label = { Text(v.tid.tekst) })
                v.paminnelse?.let { AssistChip(onClick = onRediger, label = { Text("kl. ${it.format(DateTimeFormatter.ofPattern("HH:mm"))}") }) }
            }

            val perUke = v.frekvens == Frekvens.PER_UKE
            val maanedAndel = d.andelPeriode(v, idag.withDayOfMonth(1), idag)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Tall(Modifier.weight(1f), "${d.rekke(v, idag)}", if (perUke) "uker på rad" else "dager på rad", fremhevet = true)
                Tall(Modifier.weight(1f), "${d.besteRekke(v, idag)}", "beste rekke")
                Tall(Modifier.weight(1f), maanedAndel?.let { "${(it * 100).toInt()} %" } ?: "–", "denne måneden")
            }

            Surface(shape = RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surfaceContainerLowest) {
                Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        IconButton(onClick = { maaned = maaned.minusMonths(1) }) { Icon(Icons.Filled.ChevronLeft, "Forrige måned") }
                        Text(maaned.format(MaanedFormat).stor(), Modifier.weight(1f), textAlign = TextAlign.Center, style = MaterialTheme.typography.titleMedium)
                        IconButton(onClick = { maaned = maaned.plusMonths(1) }, enabled = maaned.isBefore(YearMonth.from(idag))) {
                            Icon(Icons.Filled.ChevronRight, "Neste måned")
                        }
                    }
                    Row(Modifier.fillMaxWidth()) {
                        Ukedager.forEach { Text(it, Modifier.weight(1f), textAlign = TextAlign.Center, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                    }
                    Kalender(d, v, maaned, idag)
                    Text(
                        "Trykk på en dag for å krysse av eller fjerne. Hold inne for å hoppe over.",
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }

            if (v.hvorfor.isNotBlank()) {
                Surface(shape = RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surfaceContainer) {
                    Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text("Hvorfor jeg gjør dette", style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary)
                        Text(v.hvorfor, style = MaterialTheme.typography.bodyLarge)
                    }
                }
            }

            if (d.forfaller(v, idag) || d.gjort(v, idag) || d.hoppet(v, idag)) {
                val gjort = d.gjort(v, idag)
                val hoppet = d.hoppet(v, idag)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(
                        onClick = { Lager.settVerdi(ctx, v.id, idag, if (hoppet) 0 else HOPPET) },
                        modifier = Modifier.weight(1f).height(48.dp),
                    ) { Text(if (hoppet) "Angre hopp over" else "Hopp over i dag") }
                    Button(
                        onClick = {
                            if (!gjort) bekreftHaptikk(view)
                            Lager.settVerdi(ctx, v.id, idag, if (gjort) 0 else v.antallMaal)
                        },
                        modifier = Modifier.weight(1f).height(48.dp),
                    ) { Text(if (gjort) "Angre" else "Merk som gjort") }
                }
            }
            Spacer(Modifier.height(16.dp))
        }
    }

    if (sporSlett) AlertDialog(
        onDismissRequest = { sporSlett = false },
        title = { Text("Slette «${v.navn}»?") },
        text = { Text("Vanen og alt du har krysset av for den, blir borte. Dette kan ikke angres.") },
        confirmButton = { TextButton(onClick = { sporSlett = false; onSlett() }) { Text("Slett") } },
        dismissButton = { TextButton(onClick = { sporSlett = false }) { Text("Avbryt") } },
    )
}

@Composable
private fun Tall(modifier: Modifier, verdi: String, tekst: String, fremhevet: Boolean = false) {
    Surface(
        modifier, shape = RoundedCornerShape(16.dp),
        color = if (fremhevet) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.surfaceContainerLowest,
        contentColor = if (fremhevet) MaterialTheme.colorScheme.onPrimary else MaterialTheme.colorScheme.onSurface,
    ) {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 14.dp)) {
            Text(verdi, style = MaterialTheme.typography.headlineMedium)
            Text(tekst, style = MaterialTheme.typography.bodySmall)
        }
    }
}

@Composable
private fun Kalender(d: Data, v: Vane, maaned: YearMonth, idag: LocalDate) {
    val ctx = LocalContext.current.applicationContext
    val forste = maaned.atDay(1)
    val tomme = forste.dayOfWeek.value - 1
    val celler = tomme + maaned.lengthOfMonth()
    val rader = (celler + 6) / 7
    val gronn = MaterialTheme.colorScheme.primary
    val hoppFarge = Farger[2].first
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        repeat(rader) { r ->
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                repeat(7) { k ->
                    val nr = r * 7 + k - tomme + 1
                    if (nr < 1 || nr > maaned.lengthOfMonth()) Spacer(Modifier.weight(1f).height(38.dp))
                    else {
                        val dato = maaned.atDay(nr)
                        val gjort = d.gjort(v, dato)
                        val hoppet = d.hoppet(v, dato)
                        val fremtid = dato.isAfter(idag)
                        val forTidlig = dato.isBefore(v.opprettet)
                        val skulle = !forTidlig && !fremtid && when (v.frekvens) {
                            Frekvens.DAGER -> dato.dayOfWeek in v.dager
                            else -> true
                        }
                        val bg = when {
                            gjort -> gronn
                            hoppet -> hoppFarge
                            skulle -> MaterialTheme.colorScheme.surfaceContainerHigh
                            else -> Color.Transparent
                        }
                        Box(
                            Modifier.weight(1f).height(38.dp).clip(RoundedCornerShape(10.dp)).background(bg)
                                .then(if (dato == idag) Modifier.border(2.dp, MaterialTheme.colorScheme.onSurface, RoundedCornerShape(10.dp)) else Modifier)
                                .combinedClickable(
                                    enabled = !fremtid,
                                    onClick = { Lager.settVerdi(ctx, v.id, dato, if (gjort) 0 else v.antallMaal) },
                                    onLongClick = { Lager.settVerdi(ctx, v.id, dato, if (hoppet) 0 else HOPPET) },
                                ),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                "$nr", style = MaterialTheme.typography.bodyMedium,
                                color = when {
                                    gjort -> MaterialTheme.colorScheme.onPrimary
                                    hoppet -> Color(0xFF3A2A1A)
                                    fremtid || forTidlig -> MaterialTheme.colorScheme.outline
                                    else -> MaterialTheme.colorScheme.onSurfaceVariant
                                },
                            )
                        }
                    }
                }
            }
        }
    }
}
