@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)

package no.sparhell.vaner

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import java.time.DayOfWeek
import java.time.LocalTime
import java.time.format.DateTimeFormatter

@Composable
fun RedigerSkjerm(eksisterende: Vane?, onAvbryt: () -> Unit, onLagre: (Vane) -> Unit) {
    val ctx = LocalContext.current
    val start = eksisterende ?: Vane(navn = "")
    var navn by remember { mutableStateOf(start.navn) }
    var ikonNavn by remember { mutableStateOf(start.ikon) }
    var farge by remember { mutableStateOf(start.farge) }
    var frekvens by remember { mutableStateOf(start.frekvens) }
    var dager by remember { mutableStateOf(start.dager) }
    var perUke by remember { mutableStateOf(start.perUke) }
    var tid by remember { mutableStateOf(start.tid) }
    var type by remember { mutableStateOf(start.type) }
    var maal by remember { mutableStateOf(if (start.type == Type.TELL) start.maal else 8) }
    var enhet by remember { mutableStateOf(start.enhet.ifBlank { "glass" }) }
    var maalTekst by remember { mutableStateOf(start.maalTekst) }
    var paminnelse by remember { mutableStateOf(start.paminnelse) }
    var hvorfor by remember { mutableStateOf(start.hvorfor) }
    var visTid by remember { mutableStateOf(false) }
    var alleIkoner by remember { mutableStateOf(false) }

    val tillatelse = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { }
    fun slaPaPaminnelse() {
        if (paminnelse == null) paminnelse = when (tid) {
            Tid.MORGEN -> LocalTime.of(8, 0); Tid.DAG -> LocalTime.of(12, 0)
            Tid.KVELD -> LocalTime.of(20, 0); Tid.NAAR -> LocalTime.of(18, 0)
        }
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) tillatelse.launch(Manifest.permission.POST_NOTIFICATIONS)
    }

    val kanLagre = navn.isNotBlank() && (frekvens != Frekvens.DAGER || dager.isNotEmpty())

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(if (eksisterende == null) "Ny vane" else "Rediger vane") },
                navigationIcon = { IconButton(onClick = onAvbryt) { Icon(Icons.Filled.Close, "Avbryt") } },
                actions = {
                    ClaudeIkon(if (eksisterende == null) "Ny vane" else "Rediger vane")
                    Button(
                        enabled = kanLagre,
                        onClick = {
                            onLagre(
                                start.copy(
                                    navn = navn.trim(), ikon = ikonNavn, farge = farge, frekvens = frekvens,
                                    dager = dager, perUke = perUke, tid = tid, type = type,
                                    maal = if (type == Type.TELL) maal else 1,
                                    enhet = if (type == Type.TELL) enhet.trim() else "",
                                    maalTekst = if (type == Type.KRYSS) maalTekst.trim() else "",
                                    paminnelse = paminnelse, hvorfor = hvorfor.trim(),
                                )
                            )
                        },
                        modifier = Modifier.padding(end = 8.dp),
                    ) { Text("Lagre") }
                },
            )
        },
    ) { innrykk ->
        Column(
            Modifier.padding(innrykk).fillMaxSize().imePadding().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            OutlinedTextField(
                value = navn, onValueChange = { navn = it }, label = { Text("Navn på vanen") },
                singleLine = true, modifier = Modifier.fillMaxWidth(),
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
            )

            Del("Ikon og farge") {
                val synlige = if (alleIkoner) Ikoner else Ikoner.take(11)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    synlige.forEach { (n, bilde) ->
                        val valgt = n == ikonNavn
                        Box(
                            Modifier.size(48.dp).clip(RoundedCornerShape(14.dp)).background(flisFarge(farge))
                                .then(if (valgt) Modifier.border(3.dp, MaterialTheme.colorScheme.primary, RoundedCornerShape(14.dp)) else Modifier)
                                .clickable(onClickLabel = "Velg ikon") { ikonNavn = n },
                            contentAlignment = Alignment.Center,
                        ) { Icon(bilde, contentDescription = n) }
                    }
                    if (!alleIkoner) Box(
                        Modifier.size(48.dp).clip(RoundedCornerShape(14.dp)).border(1.dp, MaterialTheme.colorScheme.outline, RoundedCornerShape(14.dp))
                            .clickable { alleIkoner = true },
                        contentAlignment = Alignment.Center,
                    ) { Icon(Icons.Filled.Add, "Flere ikoner") }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.padding(top = 4.dp)) {
                    Farger.indices.forEach { i ->
                        Box(
                            Modifier.size(36.dp).clip(CircleShape).background(flisFarge(i))
                                .then(if (i == farge) Modifier.border(3.dp, MaterialTheme.colorScheme.primary, CircleShape) else Modifier)
                                .clickable(onClickLabel = "Velg farge") { farge = i },
                        )
                    }
                }
            }

            Del("Hvor ofte") {
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf(Frekvens.HVER_DAG to "Hver dag", Frekvens.DAGER to "Bestemte dager", Frekvens.PER_UKE to "X ganger i uka").forEach { (f, t) ->
                        FilterChip(selected = frekvens == f, onClick = { frekvens = f }, label = { Text(t) })
                    }
                }
                if (frekvens == Frekvens.DAGER) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        DayOfWeek.entries.forEachIndexed { i, dag ->
                            val valgt = dag in dager
                            Box(
                                Modifier.size(44.dp).clip(CircleShape)
                                    .background(if (valgt) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.surface)
                                    .then(if (!valgt) Modifier.border(1.dp, MaterialTheme.colorScheme.outline, CircleShape) else Modifier)
                                    .clickable { dager = if (valgt) dager - dag else dager + dag },
                                contentAlignment = Alignment.Center,
                            ) {
                                Text(Ukedager[i], color = if (valgt) MaterialTheme.colorScheme.onPrimary else MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                    }
                }
                if (frekvens == Frekvens.PER_UKE) {
                    Stepper(perUke, 1, 7, "ganger i uka") { perUke = it }
                }
            }

            Del("Tid på dagen") {
                SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                    Tid.entries.forEachIndexed { i, t ->
                        SegmentedButton(
                            selected = tid == t, onClick = { tid = t },
                            shape = SegmentedButtonDefaults.itemShape(i, Tid.entries.size),
                            icon = {},
                        ) { Text(if (t == Tid.NAAR) "Når som helst" else t.tekst, maxLines = 1) }
                    }
                }
            }

            Del("Mål") {
                SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                    SegmentedButton(selected = type == Type.KRYSS, onClick = { type = Type.KRYSS }, shape = SegmentedButtonDefaults.itemShape(0, 2)) { Text("Kryss av") }
                    SegmentedButton(selected = type == Type.TELL, onClick = { type = Type.TELL }, shape = SegmentedButtonDefaults.itemShape(1, 2)) { Text("Tell opp") }
                }
                if (type == Type.KRYSS) {
                    OutlinedTextField(
                        value = maalTekst, onValueChange = { maalTekst = it }, singleLine = true,
                        label = { Text("Mål (valgfritt)") }, placeholder = { Text("f.eks. 20 minutter") },
                        modifier = Modifier.fillMaxWidth(),
                    )
                } else {
                    Stepper(maal, 2, 100, null) { maal = it }
                    OutlinedTextField(
                        value = enhet, onValueChange = { enhet = it }, singleLine = true,
                        label = { Text("Hva telles") }, placeholder = { Text("glass, sider, ganger …") },
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }

            Surface(shape = RoundedCornerShape(16.dp), color = MaterialTheme.colorScheme.surfaceContainerLowest) {
                Row(Modifier.fillMaxWidth().clickable(enabled = paminnelse != null) { visTid = true }.padding(horizontal = 16.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Påminnelse", style = MaterialTheme.typography.bodyLarge)
                        Text(
                            paminnelse?.let { "kl. ${it.format(DateTimeFormatter.ofPattern("HH:mm"))} · bare hvis ikke gjort" } ?: "Av",
                            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                    Switch(checked = paminnelse != null, onCheckedChange = { pa -> if (pa) slaPaPaminnelse() else paminnelse = null })
                }
            }

            OutlinedTextField(
                value = hvorfor, onValueChange = { hvorfor = it }, minLines = 2,
                label = { Text("Hvorfor jeg gjør dette (valgfritt)") }, modifier = Modifier.fillMaxWidth(),
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
            )
            Spacer(Modifier.height(24.dp))
        }
    }

    if (visTid) {
        val p = paminnelse ?: LocalTime.of(18, 0)
        val state = rememberTimePickerState(p.hour, p.minute, is24Hour = true)
        AlertDialog(
            onDismissRequest = { visTid = false },
            confirmButton = { TextButton(onClick = { paminnelse = LocalTime.of(state.hour, state.minute); visTid = false }) { Text("OK") } },
            dismissButton = { TextButton(onClick = { visTid = false }) { Text("Avbryt") } },
            text = { TimePicker(state = state) },
        )
    }
}

@Composable
private fun Del(tittel: String, innhold: @Composable ColumnScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(tittel, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        innhold()
    }
}

@Composable
private fun Stepper(verdi: Int, min: Int, maks: Int, tekst: String?, onEndre: (Int) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        OutlinedIconButton(onClick = { onEndre((verdi - 1).coerceAtLeast(min)) }, enabled = verdi > min) { Icon(Icons.Filled.Remove, "Mindre") }
        Text("$verdi", style = MaterialTheme.typography.titleLarge)
        OutlinedIconButton(onClick = { onEndre((verdi + 1).coerceAtMost(maks)) }, enabled = verdi < maks) { Icon(Icons.Filled.Add, "Mer") }
        if (tekst != null) Text(tekst, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}
