@file:OptIn(ExperimentalMaterial3Api::class)

package no.sparhell.vaner

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import java.time.LocalDate
import java.time.YearMonth
import java.time.format.DateTimeFormatter

@Composable
private fun Overskrift(tekst: String) {
    Text(tekst, style = MaterialTheme.typography.headlineMedium, modifier = Modifier.padding(start = 20.dp, top = 32.dp, bottom = 12.dp))
}

@Composable
fun VanerSkjerm(d: Data, idag: LocalDate, modifier: Modifier, onApne: (String) -> Unit, onNy: () -> Unit) {
    Box(modifier.fillMaxSize()) {
        LazyColumn(contentPadding = PaddingValues(bottom = 96.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            item { Overskrift("Vaner") }
            if (d.vaner.isEmpty()) item { Box(Modifier.padding(horizontal = 16.dp)) { TomtForslag(onNy) } }
            items(d.vaner, key = { it.id }) { v ->
                Surface(
                    onClick = { onApne(v.id) }, shape = RoundedCornerShape(16.dp),
                    color = MaterialTheme.colorScheme.surfaceContainerLowest, modifier = Modifier.padding(horizontal = 16.dp),
                ) {
                    Row(Modifier.fillMaxWidth().padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        IkonFlis(v)
                        Spacer(Modifier.width(14.dp))
                        Column(Modifier.weight(1f)) {
                            Text(v.navn, style = MaterialTheme.typography.bodyLarge)
                            val rekke = d.rekke(v, idag)
                            Text(
                                "${frekvensTekst(v)} · ${v.tid.tekst.lowercase()}" + if (rekke >= 2) " · $rekke på rad" else "",
                                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                        Icon(Icons.Filled.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
        }
        ExtendedFloatingActionButton(
            onClick = onNy, icon = { Icon(Icons.Filled.Add, null) }, text = { Text("Ny vane") },
            modifier = Modifier.align(Alignment.BottomEnd).padding(16.dp),
        )
    }
}

private enum class Periode(val tekst: String) { UKE("Uke"), MAANED("Måned"), AAR("År") }

@Composable
fun StatistikkSkjerm(d: Data, idag: LocalDate, modifier: Modifier) {
    var periode by rememberSaveable { mutableStateOf(Periode.UKE) }
    val (fra, til) = when (periode) {
        Periode.UKE -> d.ukeStart(idag) to d.ukeStart(idag).plusDays(6)
        Periode.MAANED -> idag.withDayOfMonth(1) to YearMonth.from(idag).atEndOfMonth()
        Periode.AAR -> idag.withDayOfYear(1) to idag.withDayOfYear(idag.lengthOfYear())
    }
    // Stolper: dager (uke/måned) eller måneder (år). Verdi = snitt andel gjort.
    val stolper: List<Pair<String, Float?>> = when (periode) {
        Periode.UKE -> (0..6).map { i -> val dag = fra.plusDays(i.toLong()); Ukedager[i] to (if (dag.isAfter(idag)) null else d.andel(dag)) }
        Periode.MAANED -> (1..YearMonth.from(idag).lengthOfMonth()).map { n ->
            val dag = idag.withDayOfMonth(n)
            (if (n == 1 || n % 5 == 0) "$n" else "") to (if (dag.isAfter(idag)) null else d.andel(dag))
        }
        Periode.AAR -> (1..12).map { m ->
            val ym = YearMonth.of(idag.year, m)
            val dager = (1..ym.lengthOfMonth()).map { ym.atDay(it) }.filter { !it.isAfter(idag) }.mapNotNull { d.andel(it) }
            listOf("J", "F", "M", "A", "M", "J", "J", "A", "S", "O", "N", "D")[m - 1] to (if (dager.isEmpty()) null else dager.average().toFloat())
        }
    }
    val verdier = stolper.mapNotNull { it.second }
    val snitt = if (verdier.isEmpty()) null else verdier.average()

    Column(modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        Overskrift("Statistikk")
        Column(Modifier.padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                Periode.entries.forEachIndexed { i, p ->
                    SegmentedButton(selected = periode == p, onClick = { periode = p }, shape = SegmentedButtonDefaults.itemShape(i, Periode.entries.size)) { Text(p.tekst) }
                }
            }
            Surface(shape = RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surfaceContainerLowest) {
                Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    Row(verticalAlignment = Alignment.Bottom) {
                        Text(
                            when (periode) { Periode.UKE -> "Fullført denne uka"; Periode.MAANED -> "Fullført denne måneden"; Periode.AAR -> "Fullført i år" },
                            Modifier.weight(1f), style = MaterialTheme.typography.titleMedium,
                        )
                        Text(snitt?.let { "${(it * 100).toInt()} %" } ?: "–", style = MaterialTheme.typography.headlineSmall, color = MaterialTheme.colorScheme.primary)
                    }
                    Stolper(stolper)
                }
            }

            val besteNa = d.vaner.maxByOrNull { d.rekke(it, idag) }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Surface(Modifier.weight(1f), shape = RoundedCornerShape(16.dp), color = MaterialTheme.colorScheme.secondaryContainer) {
                    Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text("Lengste rekke nå", style = MaterialTheme.typography.bodySmall)
                        val n = besteNa?.let { d.rekke(it, idag) } ?: 0
                        Text(if (besteNa?.frekvens == Frekvens.PER_UKE) "$n uker" else "$n dager", style = MaterialTheme.typography.titleLarge)
                        Text(besteNa?.navn ?: "–", style = MaterialTheme.typography.bodySmall, maxLines = 2)
                    }
                }
                Surface(Modifier.weight(1f), shape = RoundedCornerShape(16.dp), color = MaterialTheme.colorScheme.surfaceContainerLowest) {
                    Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text("Gjort totalt", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Text("${d.totaltGjort()}", style = MaterialTheme.typography.titleLarge)
                        val forste = d.vaner.minOfOrNull { it.opprettet }
                        Text(forste?.let { "siden ${it.format(DateTimeFormatter.ofPattern("d. MMMM", Norsk))}" } ?: "–",
                            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }

            if (d.vaner.isNotEmpty()) Surface(shape = RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surfaceContainerLowest) {
                Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text("Per vane", style = MaterialTheme.typography.titleMedium)
                    d.vaner.map { it to d.andelPeriode(it, fra, til) }.sortedByDescending { it.second ?: -1f }.forEach { (v, a) ->
                        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Row {
                                Text(v.navn, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
                                Text(a?.let { "${(it * 100).toInt()} %" } ?: "–", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                            LinearProgressIndicator(
                                progress = { a ?: 0f },
                                modifier = Modifier.fillMaxWidth().height(8.dp).clip(RoundedCornerShape(4.dp)),
                                trackColor = MaterialTheme.colorScheme.surfaceContainerHigh, gapSize = 0.dp, drawStopIndicator = {},
                            )
                        }
                    }
                }
            }
            Spacer(Modifier.height(24.dp))
        }
    }
}

@Composable
private fun Stolper(stolper: List<Pair<String, Float?>>) {
    val hoyde = 120.dp
    Row(Modifier.fillMaxWidth().height(hoyde + 22.dp), horizontalArrangement = Arrangement.spacedBy(if (stolper.size > 12) 2.dp else 8.dp), verticalAlignment = Alignment.Bottom) {
        stolper.forEach { (etikett, verdi) ->
            Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                Box(Modifier.height(hoyde).fillMaxWidth(), contentAlignment = Alignment.BottomCenter) {
                    val v = verdi ?: 0f
                    Surface(
                        Modifier.fillMaxWidth().height((hoyde * v).coerceAtLeast(if (verdi == null) 0.dp else 3.dp)),
                        shape = RoundedCornerShape(topStart = 6.dp, topEnd = 6.dp, bottomStart = 2.dp, bottomEnd = 2.dp),
                        color = if (v >= 1f) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.primary.copy(alpha = 0.55f),
                    ) {}
                }
                Text(etikett, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center, maxLines = 1, softWrap = false)
            }
        }
    }
}

@Composable
fun InnstillingerSkjerm(modifier: Modifier) {
    val ctx = LocalContext.current
    var navn by remember { mutableStateOf(Innstillinger.navn(ctx)) }
    var varslerPa by remember { mutableStateOf(true) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) {
        varslerPa = Build.VERSION.SDK_INT < 33 ||
            ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
    }
    Column(modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        Overskrift("Innstillinger")
        Column(Modifier.padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            OutlinedTextField(
                value = navn, onValueChange = { navn = it; Innstillinger.settNavn(ctx, it.trim()) },
                label = { Text("Navnet ditt (brukes i hilsenen)") }, singleLine = true, modifier = Modifier.fillMaxWidth(),
            )
            Surface(shape = RoundedCornerShape(16.dp), color = MaterialTheme.colorScheme.surfaceContainerLowest, onClick = {
                ctx.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, ctx.packageName))
            }) {
                Row(Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Varsler", style = MaterialTheme.typography.bodyLarge)
                        Text(if (varslerPa) "På – påminnelser kommer bare når vanen ikke er gjort" else "Av – trykk for å slå på i Android-innstillingene",
                            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    Icon(Icons.Filled.ChevronRight, null)
                }
            }
            Surface(shape = RoundedCornerShape(16.dp), color = MaterialTheme.colorScheme.surfaceContainer) {
                Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("Om Vaner", style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary)
                    Text(
                        "Vanene dine lagres bare på telefonen. De blir med i Androids sikkerhetskopi til Google-kontoen, så de følger med til en ny telefon.",
                        style = MaterialTheme.typography.bodyMedium,
                    )
                    val versjon = runCatching { ctx.packageManager.getPackageInfo(ctx.packageName, 0).versionName }.getOrNull() ?: ""
                    Text("Versjon $versjon", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
    }
}
