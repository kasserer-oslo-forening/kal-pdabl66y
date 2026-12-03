@file:OptIn(ExperimentalMaterial3Api::class)

package no.sparhell.vaner

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import java.time.LocalTime
import java.time.format.DateTimeFormatter

/** Ny eller rediger rutine: navn, klokkeslett, påminnelse og hvilke vaner som er med. */
@Composable
fun RutineSkjerm(
    d: Data, eksisterende: Rutine?, onAvbryt: () -> Unit, onLagre: (Rutine) -> Unit, onSlett: (String) -> Unit,
    onNyVane: (Vane) -> Unit,
) {
    val ctx = LocalContext.current
    val start = eksisterende ?: Rutine(navn = "")
    var navn by remember { mutableStateOf(start.navn) }
    var tid by remember { mutableStateOf(start.tid) }
    var paminnelse by remember { mutableStateOf(start.paminnelse) }
    var valgte by remember { mutableStateOf(start.vaner.filter { id -> d.vaner.any { it.id == id } }) }
    var visTid by remember { mutableStateOf(false) }
    var bekreftSlett by remember { mutableStateOf(false) }
    var nyVane by remember { mutableStateOf(false) }

    val tillatelse = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { }
    val kanLagre = navn.isNotBlank()

    // «Ny vane i rutinen» (03.12.2026): lager vanen her og krysser den av i rutinen, uten å miste det som er skrevet inn.
    if (nyVane) {
        androidx.activity.compose.BackHandler { nyVane = false }
        RedigerSkjerm(
            eksisterende = null,
            onAvbryt = { nyVane = false },
            onLagre = { v -> onNyVane(v); valgte = valgte + v.id; nyVane = false },
        )
        return
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(if (eksisterende == null) "Ny rutine" else "Rediger rutine") },
                navigationIcon = { IconButton(onClick = onAvbryt) { Icon(Icons.Filled.Close, "Avbryt") } },
                actions = {
                    ClaudeIkon(if (eksisterende == null) "Ny rutine" else "Rediger rutine")
                    Button(
                        enabled = kanLagre,
                        onClick = {
                            if (paminnelse && Build.VERSION.SDK_INT >= 33 &&
                                ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                            ) tillatelse.launch(Manifest.permission.POST_NOTIFICATIONS)
                            onLagre(start.copy(navn = navn.trim(), tid = tid, paminnelse = paminnelse, vaner = valgte))
                        },
                        modifier = Modifier.padding(end = 8.dp),
                    ) { Text("Lagre") }
                },
            )
        },
    ) { innrykk ->
        Column(
            Modifier.padding(innrykk).fillMaxSize().imePadding().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            OutlinedTextField(
                value = navn, onValueChange = { navn = it }, label = { Text("Navn på rutinen") },
                placeholder = { Text("f.eks. Morgenrutine") },
                singleLine = true, modifier = Modifier.fillMaxWidth(),
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
            )

            Surface(shape = RoundedCornerShape(16.dp), color = MaterialTheme.colorScheme.surfaceContainerLowest) {
                Column {
                    Row(
                        Modifier.fillMaxWidth().clickable(onClickLabel = "Endre klokkeslett") { visTid = true }
                            .padding(horizontal = 16.dp, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text("Klokkeslett", style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
                        Text(tid.format(DateTimeFormatter.ofPattern("HH:mm")), style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.primary)
                    }
                    HorizontalDivider(Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.outlineVariant)
                    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text("Påminnelse", style = MaterialTheme.typography.bodyLarge)
                            Text(
                                if (paminnelse) "Én påminnelse for hele rutinen · bare hvis noe ikke er gjort" else "Av",
                                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                        Switch(checked = paminnelse, onCheckedChange = { paminnelse = it })
                    }
                }
            }

            Text("Vaner i rutinen", style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            if (d.vaner.isEmpty()) {
                Text("Du har ingen vaner ennå. Lag den første rett her.", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                d.vaner.forEach { v ->
                    val med = v.id in valgte
                    val annen = d.rutineFor(v.id)?.takeIf { it.id != start.id }
                    Surface(shape = RoundedCornerShape(16.dp), color = MaterialTheme.colorScheme.surfaceContainerLowest) {
                        Row(
                            Modifier.fillMaxWidth().clickable { valgte = if (med) valgte - v.id else valgte + v.id }
                                .padding(start = 12.dp, end = 4.dp, top = 6.dp, bottom = 6.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            IkonFlis(v)
                            Spacer(Modifier.width(14.dp))
                            Column(Modifier.weight(1f)) {
                                Text(v.navn, style = MaterialTheme.typography.bodyLarge)
                                Text(
                                    when {
                                        annen != null && med -> "Flyttes hit fra ${annen.navn}"
                                        annen != null -> "Er i ${annen.navn}"
                                        else -> "${frekvensTekst(v)} · ${v.tid.tekst.lowercase()}"
                                    },
                                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                            Checkbox(checked = med, onCheckedChange = { valgte = if (med) valgte - v.id else valgte + v.id })
                        }
                    }
                }
            }

            TextButton(onClick = { nyVane = true }) {
                Icon(Icons.Filled.Add, null, Modifier.size(18.dp)); Spacer(Modifier.width(6.dp)); Text("Ny vane i rutinen")
            }

            if (eksisterende != null) {
                TextButton(
                    onClick = { bekreftSlett = true },
                    colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error),
                    modifier = Modifier.align(Alignment.CenterHorizontally),
                ) { Text("Slett rutinen") }
            }
            Spacer(Modifier.height(24.dp))
        }
    }

    if (visTid) {
        val state = rememberTimePickerState(tid.hour, tid.minute, is24Hour = true)
        AlertDialog(
            onDismissRequest = { visTid = false },
            confirmButton = { TextButton(onClick = { tid = LocalTime.of(state.hour, state.minute); visTid = false }) { Text("OK") } },
            dismissButton = { TextButton(onClick = { visTid = false }) { Text("Avbryt") } },
            text = { TimePicker(state = state) },
        )
    }

    if (bekreftSlett && eksisterende != null) {
        AlertDialog(
            onDismissRequest = { bekreftSlett = false },
            title = { Text("Slette ${eksisterende.navn}?") },
            text = { Text("Vanene blir ikke slettet. De vises som før på I dag-skjermen.") },
            confirmButton = { TextButton(onClick = { bekreftSlett = false; onSlett(eksisterende.id) }) { Text("Slett") } },
            dismissButton = { TextButton(onClick = { bekreftSlett = false }) { Text("Avbryt") } },
        )
    }
}
