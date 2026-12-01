package no.sparhell.jobb

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp

@Composable
fun InnstillingerSide(modifier: Modifier = Modifier) {
    var underside by remember { mutableStateOf<String?>(null) }
    if (underside == "adresser") {
        BackHandler { underside = null }
        InterneAdresser(modifier) { underside = null }
        return
    }
    val ctx = LocalContext.current
    var lagrede by remember { mutableStateOf(Innlogginger.alle()) }
    var auto by remember { mutableStateOf(Innlogginger.automatisk) }
    var bekreft by remember { mutableStateOf(false) }

    Column(modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
        Text("Innstillinger", style = MaterialTheme.typography.headlineMedium, modifier = Modifier.padding(16.dp))

        ListItem(
            headlineContent = { Text("Interne adresser") },
            supportingContent = { Text(if (Oppsett.komplett) "Lagt inn" else "Mangler – trengs for skjemaet og vognopptak") },
            modifier = Modifier.clickableRad { underside = "adresser" },
        )
        HorizontalDivider()

        Text("Innlogginger", style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary,
            modifier = Modifier.padding(start = 16.dp, top = 20.dp, bottom = 4.dp))
        ListItem(
            headlineContent = { Text("Logg inn automatisk") },
            trailingContent = { Switch(checked = auto, onCheckedChange = { auto = it; Innlogginger.automatisk = it }) },
        )
        lagrede.forEach { host ->
            ListItem(
                headlineContent = { Text(host) },
                supportingContent = { Text(Innlogginger.hent(host)?.user ?: "") },
                trailingContent = { TextButton(onClick = { Innlogginger.slett(host); lagrede = Innlogginger.alle() }) { Text("Glem") } },
            )
        }
        Text(
            "Appen husker brukernavn og passord du logger inn med på sidene, og fyller dem inn selv neste gang. " +
                "Alt lagres kryptert bare på denne telefonen, så hver som bruker appen har sin egen innlogging.",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
        )
        HorizontalDivider()

        Text("Personvern", style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary,
            modifier = Modifier.padding(start = 16.dp, top = 20.dp, bottom = 4.dp))
        TextButton(onClick = { bekreft = true }, modifier = Modifier.padding(horizontal = 8.dp)) {
            Text("Slett alt på denne telefonen", color = MaterialTheme.colorScheme.error)
        }
        Text(
            "Jobb sender ingenting til noen server. Sidene åpnes med din egen innlogging, akkurat som i en nettleser.",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(horizontal = 16.dp),
        )
    }

    if (bekreft) {
        AlertDialog(
            onDismissRequest = { bekreft = false },
            title = { Text("Slette alt Jobb har lagret?") },
            text = { Text("Innlogginger, interne adresser og innloggingen på jobbsidene fjernes. Du må logge inn på nytt.") },
            confirmButton = {
                TextButton(onClick = { Lager.slettAlt(); Nett.nullstill(); lagrede = Innlogginger.alle(); bekreft = false }) {
                    Text("Slett alt", color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = { TextButton(onClick = { bekreft = false }) { Text("Avbryt") } },
        )
    }
}

@Composable
private fun InterneAdresser(modifier: Modifier, ferdig: () -> Unit) {
    val ctx = LocalContext.current
    var skjema by remember { mutableStateOf(Oppsett.skjema) }
    var omrade by remember { mutableStateOf(Oppsett.spOmrade) }
    var mappe by remember { mutableStateOf(Oppsett.voMappe) }
    val tekst = KeyboardOptions(capitalization = KeyboardCapitalization.None, autoCorrectEnabled = false)

    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Text("Interne adresser", style = MaterialTheme.typography.headlineMedium)
        OutlinedTextField(skjema, { skjema = it }, label = { Text("Skjema «Lok til stamme» (hele lenken)") },
            keyboardOptions = tekst.copy(keyboardType = KeyboardType.Uri), modifier = Modifier.fillMaxWidth())
        OutlinedTextField(omrade, { omrade = it }, label = { Text("SharePoint-område (navnet etter /sites/)") },
            singleLine = true, keyboardOptions = tekst, modifier = Modifier.fillMaxWidth())
        OutlinedTextField(mappe, { mappe = it }, label = { Text("Mappe for vognopptak") },
            singleLine = true, keyboardOptions = tekst, modifier = Modifier.fillMaxWidth())
        Text("Lagres kryptert bare på denne telefonen.", style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
        Spacer(Modifier)
        Button(onClick = {
            Oppsett.skjema = skjema; Oppsett.spOmrade = omrade; Oppsett.voMappe = mappe
            Nett.oppsettEndret(ctx)
            ferdig()
        }, modifier = Modifier.fillMaxWidth()) { Text("Lagre") }
    }
}

private fun Modifier.clickableRad(onClick: () -> Unit) = this.clickable(onClick = onClick)
