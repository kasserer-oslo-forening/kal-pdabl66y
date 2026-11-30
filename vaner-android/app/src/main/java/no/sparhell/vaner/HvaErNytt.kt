@file:OptIn(ExperimentalMaterial3Api::class)

package no.sparhell.vaner

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.outlined.NewReleases
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle

/**
 * «Ny versjon installert»-boblen under Claude-knappen. Vises første gang appen åpnes etter en oppdatering.
 * Lukkes med X eller ved å sveipe den bort. Trykk åpner hva som er nytt.
 */
@Composable
fun NyttBoble(modifier: Modifier = Modifier) {
    val nytt by Oppdatering.nytt.collectAsStateWithLifecycle()
    var lukket by remember { mutableStateOf(false) }
    var ark by remember { mutableStateOf(false) }
    if (nytt.isEmpty()) return

    if (!lukket) {
        val sveip = rememberSwipeToDismissBoxState()
        LaunchedEffect(sveip.currentValue) { if (sveip.currentValue != SwipeToDismissBoxValue.Settled) lukket = true }
        SwipeToDismissBox(state = sveip, backgroundContent = {}, modifier = modifier.widthIn(max = 270.dp)) {
            Surface(
                onClick = { ark = true; lukket = true },
                shape = RoundedCornerShape(18.dp),
                color = MaterialTheme.colorScheme.primaryContainer,
                contentColor = MaterialTheme.colorScheme.onPrimaryContainer,
                shadowElevation = 4.dp,
            ) {
                Row(Modifier.padding(start = 14.dp, top = 4.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Outlined.NewReleases, null, Modifier.size(20.dp))
                    Spacer(Modifier.width(10.dp))
                    Column(Modifier.weight(1f).padding(vertical = 8.dp)) {
                        Text("Ny versjon installert", style = MaterialTheme.typography.titleSmall)
                        Text("Trykk for å se hva som er nytt", style = MaterialTheme.typography.bodySmall)
                    }
                    IconButton(onClick = { lukket = true }) { Icon(Icons.Filled.Close, "Lukk") }
                }
            }
        }
    }
    if (ark) HvaErNyttArk(nytt, visAldri = true) { ark = false }
}

/** Arket med hva som er nytt. «Ikke vis dette igjen» slår av boblen for godt (kan slås på igjen i Innstillinger). */
@Composable
fun HvaErNyttArk(notater: List<Oppdatering.Notat>, visAldri: Boolean, onLukk: () -> Unit) {
    val ctx = LocalContext.current.applicationContext
    ModalBottomSheet(onDismissRequest = onLukk, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(start = 24.dp, end = 24.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Text("Hva er nytt", style = MaterialTheme.typography.headlineSmall)
            notater.forEach { n ->
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("Versjon ${n.versjon}", style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary)
                    n.punkter.forEach { p ->
                        Row {
                            Text("•", Modifier.width(18.dp), style = MaterialTheme.typography.bodyLarge)
                            Text(p, style = MaterialTheme.typography.bodyLarge)
                        }
                    }
                }
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                if (visAldri) TextButton(onClick = { Oppdatering.settVisHvaErNytt(ctx, false); onLukk() }) { Text("Ikke vis dette igjen") }
                Spacer(Modifier.weight(1f))
                Button(onClick = onLukk) { Text("Lukk") }
            }
        }
    }
}
