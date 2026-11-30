@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)

package no.sparhell.vaner

import android.os.Build
import android.view.HapticFeedbackConstants
import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import java.time.LocalDate
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.util.Locale

val Norsk: Locale = Locale.forLanguageTag("nb-NO")
val DagFormat: DateTimeFormatter = DateTimeFormatter.ofPattern("EEEE d. MMMM", Norsk)
val Ukedager = listOf("M", "T", "O", "T", "F", "L", "S")

fun String.stor() = replaceFirstChar { it.titlecase(Norsk) }

fun hilsen(): String = when (LocalTime.now().hour) {
    in 5..9 -> "God morgen"
    in 10..17 -> "God dag"
    else -> "God kveld"
}

/** Kort tekst under vanenavnet. */
fun metaTekst(d: Data, v: Vane, dato: LocalDate): String {
    val verdi = d.verdi(v.id, dato)
    if (verdi == HOPPET) return "Hoppet over"
    if (v.type == Type.TELL && verdi < v.antallMaal) return "${verdi.coerceAtLeast(0)} av ${v.maal} ${v.enhet}".trim()
    if (v.frekvens == Frekvens.PER_UKE) return "${d.gjortIUka(v, dato)} av ${v.perUke} denne uka"
    val rekke = d.rekke(v, dato)
    if (rekke >= 2) return "$rekke dager på rad"
    if (v.maalTekst.isNotBlank()) return v.maalTekst
    v.paminnelse?.let { return "Påminnelse kl. ${it.format(DateTimeFormatter.ofPattern("HH:mm"))}" }
    return frekvensTekst(v)
}

fun frekvensTekst(v: Vane): String = when (v.frekvens) {
    Frekvens.HVER_DAG -> "Hver dag"
    Frekvens.PER_UKE -> "${v.perUke} ganger i uka"
    Frekvens.DAGER -> {
        val navn = listOf("man", "tir", "ons", "tor", "fre", "lør", "søn")
        v.dager.sortedBy { it.value }.joinToString(", ") { navn[it.value - 1] }
    }
}

fun bekreftHaptikk(view: android.view.View) {
    view.performHapticFeedback(
        if (Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.CONFIRM else HapticFeedbackConstants.CONTEXT_CLICK
    )
}

/** Trykk på haken: kryss av / fjern, eller tell én opp. */
fun trykkHake(ctx: android.content.Context, d: Data, v: Vane, dato: LocalDate) {
    val verdi = d.verdi(v.id, dato).coerceAtLeast(0)
    val ny = when {
        v.type == Type.KRYSS -> if (verdi >= 1) 0 else 1
        verdi >= v.antallMaal -> 0
        else -> verdi + 1
    }
    Lager.settVerdi(ctx, v.id, dato, ny)
}

@Composable
fun IkonFlis(v: Vane, storrelse: Int = 40) {
    Box(
        Modifier.size(storrelse.dp).clip(RoundedCornerShape((storrelse * 0.3).dp)).background(flisFarge(v.farge)),
        contentAlignment = Alignment.Center,
    ) {
        Icon(ikon(v.ikon), contentDescription = null, modifier = Modifier.size((storrelse * 0.55).dp), tint = MaterialTheme.colorScheme.onSurface)
    }
}

@Composable
fun Hake(d: Data, v: Vane, dato: LocalDate, onTrykk: () -> Unit) {
    val gjort = d.gjort(v, dato)
    val hoppet = d.hoppet(v, dato)
    val farge by animateColorAsState(if (gjort) MaterialTheme.colorScheme.primary else Color.Transparent, label = "hake")
    val view = LocalView.current
    val andel = if (v.type == Type.TELL) d.verdi(v.id, dato).coerceAtLeast(0).toFloat() / v.antallMaal else 0f
    Box(
        Modifier
            .size(48.dp)
            .clip(CircleShape)
            .clickable(onClickLabel = if (gjort) "Fjern avkryssing" else "Kryss av") {
                if (!gjort) bekreftHaptikk(view)
                onTrykk()
            }
            .semantics { contentDescription = if (gjort) "${v.navn}, gjort" else v.navn },
        contentAlignment = Alignment.Center,
    ) {
        Box(
            Modifier.size(40.dp).clip(CircleShape).background(farge)
                .then(if (!gjort) Modifier.border(2.dp, if (hoppet) MaterialTheme.colorScheme.outlineVariant else MaterialTheme.colorScheme.outline, CircleShape) else Modifier),
            contentAlignment = Alignment.Center,
        ) {
            if (gjort) Icon(Icons.Filled.Check, null, tint = MaterialTheme.colorScheme.onPrimary)
            else if (v.type == Type.TELL && andel > 0f) {
                CircularProgressIndicator(progress = { andel }, modifier = Modifier.size(40.dp), strokeWidth = 3.dp, trackColor = Color.Transparent)
                Text("${d.verdi(v.id, dato)}", style = MaterialTheme.typography.labelLarge)
            } else if (hoppet) Text("–", color = MaterialTheme.colorScheme.outline)
        }
    }
}

@Composable
fun VaneRad(d: Data, v: Vane, dato: LocalDate, onApne: () -> Unit) {
    val ctx = LocalContext.current.applicationContext
    var meny by remember { mutableStateOf(false) }
    val gjort = d.gjort(v, dato)
    Surface(shape = RoundedCornerShape(16.dp), color = MaterialTheme.colorScheme.surfaceContainerLowest) {
        Row(
            Modifier.fillMaxWidth().combinedClickable(onClick = onApne, onLongClick = { meny = true })
                .padding(start = 12.dp, end = 4.dp, top = 6.dp, bottom = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IkonFlis(v)
            Spacer(Modifier.width(14.dp))
            Column(Modifier.weight(1f)) {
                Text(
                    v.navn, style = MaterialTheme.typography.bodyLarge, maxLines = 2, overflow = TextOverflow.Ellipsis,
                    color = if (gjort) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface,
                )
                Text(metaTekst(d, v, dato), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Hake(d, v, dato) { trykkHake(ctx, d, v, dato) }
            DropdownMenu(expanded = meny, onDismissRequest = { meny = false }) {
                if (!d.hoppet(v, dato)) DropdownMenuItem(text = { Text("Hopp over") }, onClick = { Lager.settVerdi(ctx, v.id, dato, HOPPET); meny = false })
                if (d.verdi(v.id, dato) != 0) DropdownMenuItem(text = { Text("Nullstill") }, onClick = { Lager.settVerdi(ctx, v.id, dato, 0); meny = false })
                DropdownMenuItem(text = { Text("Åpne") }, onClick = { meny = false; onApne() })
            }
        }
    }
}

@Composable
fun Ukestripe(d: Data, valgt: LocalDate, idag: LocalDate, onVelg: (LocalDate) -> Unit) {
    val start = d.ukeStart(idag)
    Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), horizontalArrangement = Arrangement.SpaceBetween) {
        (0..6).forEach { i ->
            val dato = start.plusDays(i.toLong())
            val andel = d.andel(dato)
            val fremtid = dato.isAfter(idag)
            val erValgt = dato == valgt
            Column(
                Modifier.width(48.dp).clip(RoundedCornerShape(12.dp)).clickable(enabled = !fremtid) { onVelg(dato) }.padding(vertical = 4.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(
                    Ukedager[i], style = MaterialTheme.typography.labelMedium,
                    color = if (erValgt) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
                    fontWeight = if (erValgt) FontWeight.Bold else FontWeight.Normal,
                )
                Spacer(Modifier.height(4.dp))
                Box(Modifier.size(38.dp), contentAlignment = Alignment.Center) {
                    val full = andel != null && andel >= 1f
                    if (full) Box(Modifier.size(38.dp).clip(CircleShape).background(MaterialTheme.colorScheme.primary))
                    else if (erValgt) Box(Modifier.size(38.dp).clip(CircleShape).background(MaterialTheme.colorScheme.primaryContainer))
                    if (!full && andel != null && !fremtid) CircularProgressIndicator(
                        progress = { andel }, modifier = Modifier.size(38.dp), strokeWidth = 3.dp,
                        trackColor = MaterialTheme.colorScheme.surfaceContainerHighest,
                    )
                    Text(
                        "${dato.dayOfMonth}", style = MaterialTheme.typography.bodyMedium,
                        fontWeight = if (erValgt) FontWeight.Bold else FontWeight.Normal,
                        color = when {
                            full -> MaterialTheme.colorScheme.onPrimary
                            fremtid -> MaterialTheme.colorScheme.outline
                            else -> MaterialTheme.colorScheme.onSurface
                        },
                    )
                }
            }
        }
    }
}

val Forslag = listOf(
    Vane(navn = "Drikk et glass vann", ikon = "vann", farge = 1, tid = Tid.MORGEN),
    Vane(navn = "Strekk ut i 5 minutter", ikon = "strekk", farge = 0, tid = Tid.MORGEN),
    Vane(navn = "Ta vitaminer", ikon = "piller", farge = 2, tid = Tid.MORGEN),
    Vane(navn = "Gå en tur", ikon = "gaa", farge = 3, tid = Tid.DAG, maalTekst = "20 minutter"),
    Vane(navn = "Les 15 minutter", ikon = "bok", farge = 4, tid = Tid.KVELD),
    Vane(navn = "Skjermfri siste timen", ikon = "maane", farge = 5, tid = Tid.KVELD),
)

@Composable
fun IDagSkjerm(d: Data, idag: LocalDate, modifier: Modifier, onApne: (String) -> Unit, onNy: () -> Unit) {
    val ctx = LocalContext.current.applicationContext
    var valgt by remember(idag) { mutableStateOf(idag) }
    val liste = d.dagensVaner(valgt)
    val telles = liste.filterNot { d.hoppet(it, valgt) }
    val gjorte = telles.count { d.gjort(it, valgt) }

    Box(modifier.fillMaxSize()) {
        LazyColumn(
            Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 96.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            item {
                Column(Modifier.padding(top = 24.dp, start = 4.dp, bottom = 8.dp, end = 104.dp)) {
                    Text(valgt.format(DagFormat).stor(), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    val navn = remember { Innstillinger.navn(ctx) }
                    Text(
                        if (valgt == idag) (if (navn.isBlank()) hilsen() else "${hilsen()}, $navn") else "Tilbake i tid",
                        style = MaterialTheme.typography.headlineMedium,
                    )
                }
            }
            item { Ukestripe(d, valgt, idag) { valgt = it } }
            if (d.vaner.isEmpty()) {
                item { TomtForslag(onNy) }
            } else {
                item {
                    Surface(shape = RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.secondaryContainer, modifier = Modifier.padding(top = 8.dp)) {
                        Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            Text(
                                if (telles.isEmpty()) "Ingen vaner denne dagen" else "$gjorte av ${telles.size} vaner ${if (valgt == idag) "i dag" else "denne dagen"}",
                                style = MaterialTheme.typography.titleMedium,
                            )
                            if (telles.isNotEmpty()) LinearProgressIndicator(
                                progress = { gjorte.toFloat() / telles.size },
                                modifier = Modifier.fillMaxWidth().height(8.dp).clip(RoundedCornerShape(4.dp)),
                                trackColor = MaterialTheme.colorScheme.surface,
                                gapSize = 0.dp, drawStopIndicator = {},
                            )
                        }
                    }
                }
                // Rutiner først, sortert etter klokkeslett, med vanene sine samlet under seg.
                val iRutine = mutableSetOf<String>()
                d.rutinerSortert.forEach { r ->
                    val gruppe = d.vanerI(r).filter { it in liste }
                    iRutine += r.vaner
                    if (gruppe.isNotEmpty()) {
                        item(key = "r-${r.id}") {
                            val tellende = gruppe.filterNot { d.hoppet(it, valgt) }
                            val ferdig = tellende.count { d.gjort(it, valgt) }
                            Row(
                                Modifier.fillMaxWidth().padding(start = 4.dp, end = 4.dp, top = 12.dp, bottom = 2.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Text(
                                    "${r.navn} · ${r.tid.format(DateTimeFormatter.ofPattern("HH:mm"))}",
                                    style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary,
                                    modifier = Modifier.weight(1f),
                                )
                                if (tellende.isNotEmpty()) Text(
                                    "$ferdig av ${tellende.size}", style = MaterialTheme.typography.labelMedium,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                        }
                        items(gruppe, key = { "r-${r.id}-${it.id}" }) { v ->
                            Box(Modifier.animateItem()) { VaneRad(d, v, valgt) { onApne(v.id) } }
                        }
                    }
                }
                Tid.entries.forEach { tid ->
                    val gruppe = liste.filter { it.tid == tid && it.id !in iRutine }
                    if (gruppe.isNotEmpty()) {
                        item(key = "h-$tid") {
                            Text(
                                tid.tekst, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary,
                                modifier = Modifier.padding(start = 4.dp, top = 12.dp, bottom = 2.dp),
                            )
                        }
                        items(gruppe, key = { it.id }) { v ->
                            Box(Modifier.animateItem()) { VaneRad(d, v, valgt) { onApne(v.id) } }
                        }
                    }
                }
            }
        }
        ExtendedFloatingActionButton(
            onClick = onNy,
            icon = { Icon(Icons.Filled.Add, null) },
            text = { Text("Ny vane") },
            modifier = Modifier.align(Alignment.BottomEnd).padding(16.dp),
        )
    }
}

@Composable
fun TomtForslag(onNy: () -> Unit) {
    val ctx = LocalContext.current.applicationContext
    Column(Modifier.fillMaxWidth().padding(top = 24.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text("Ingen vaner ennå", style = MaterialTheme.typography.titleLarge)
        Text(
            "Lag din første vane, eller trykk på et forslag for å legge det til.",
            style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Forslag.forEach { f ->
            Surface(shape = RoundedCornerShape(16.dp), color = MaterialTheme.colorScheme.surfaceContainerLowest,
                onClick = { Lager.lagreVane(ctx, f.copy(id = java.util.UUID.randomUUID().toString(), opprettet = LocalDate.now())) }) {
                Row(Modifier.fillMaxWidth().padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    IkonFlis(f)
                    Spacer(Modifier.width(14.dp))
                    Text(f.navn, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
                    Icon(Icons.Filled.Add, contentDescription = "Legg til")
                }
            }
        }
        OutlinedButton(onClick = onNy, modifier = Modifier.padding(top = 4.dp)) { Text("Lag en egen vane") }
    }
}
