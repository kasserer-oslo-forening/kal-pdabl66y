@file:OptIn(ExperimentalMaterial3Api::class)

package no.sparhell.vaner

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch

private enum class Modus { LOGG_INN, NY_KONTO, GLEMT }

@Composable
fun PassordFelt(verdi: String, onEndre: (String) -> Unit, etikett: String, modifier: Modifier = Modifier) {
    var vis by remember { mutableStateOf(false) }
    OutlinedTextField(
        value = verdi, onValueChange = onEndre, label = { Text(etikett) }, singleLine = true,
        visualTransformation = if (vis) VisualTransformation.None else PasswordVisualTransformation(),
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
        trailingIcon = {
            IconButton(onClick = { vis = !vis }) {
                Icon(if (vis) Icons.Outlined.VisibilityOff else Icons.Outlined.Visibility, if (vis) "Skjul passordet" else "Vis passordet")
            }
        },
        modifier = modifier.fillMaxWidth(),
    )
}

/** Første skjerm: logg inn, lag konto eller glemt passord. Vanene vises først når hun er logget inn. */
@Composable
fun InnloggingSkjerm() {
    val ctx = LocalContext.current.applicationContext
    val scope = rememberCoroutineScope()
    var modus by rememberSaveable { mutableStateOf(Modus.NY_KONTO) }
    var epost by rememberSaveable { mutableStateOf("") }
    var passord by remember { mutableStateOf("") }
    var passord2 by remember { mutableStateOf("") }
    var kode by remember { mutableStateOf("") }
    var feil by remember { mutableStateOf<String?>(null) }
    var jobber by remember { mutableStateOf(false) }

    fun kjor(blokk: suspend () -> String?) {
        feil = null; jobber = true
        scope.launch { feil = blokk(); jobber = false }
    }
    val epostOk = epost.contains("@") && epost.contains(".")
    val passordOk = passord.length >= 8
    val kanSende = !jobber && epostOk && when (modus) {
        Modus.LOGG_INN -> passord.isNotEmpty()
        Modus.NY_KONTO -> passordOk && passord == passord2
        Modus.GLEMT -> kode.isNotBlank() && passordOk && passord == passord2
    }

    Scaffold { innrykk ->
        Column(
            Modifier.padding(innrykk).fillMaxSize().imePadding().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp, vertical = 32.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Text("Vaner", style = MaterialTheme.typography.displaySmall, color = MaterialTheme.colorScheme.primary)
            Text(
                when (modus) {
                    Modus.NY_KONTO -> "Lag din egen konto"
                    Modus.LOGG_INN -> "Logg inn"
                    Modus.GLEMT -> "Glemt passordet"
                },
                style = MaterialTheme.typography.headlineSmall,
            )
            Surface(shape = RoundedCornerShape(16.dp), color = MaterialTheme.colorScheme.secondaryContainer) {
                Row(Modifier.padding(14.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Icon(Icons.Outlined.Lock, null)
                    Text(
                        when (modus) {
                            Modus.GLEMT -> "Skriv inn gjenopprettingskoden du fikk da du laget kontoen, og velg et nytt passord."
                            else -> "Vanene dine låses til kontoen din. Bare den som har passordet ditt kan se dem. De lagres i skyen, så du mister dem ikke om du bytter telefon."
                        },
                        style = MaterialTheme.typography.bodyMedium,
                    )
                }
            }

            OutlinedTextField(
                value = epost, onValueChange = { epost = it.trim() }, label = { Text("E-post") }, singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email), modifier = Modifier.fillMaxWidth(),
            )
            if (modus == Modus.GLEMT) OutlinedTextField(
                value = kode, onValueChange = { kode = it.uppercase() }, label = { Text("Gjenopprettingskode") },
                placeholder = { Text("XXXX-XXXX-XXXX-XXXX") }, singleLine = true, modifier = Modifier.fillMaxWidth(),
            )
            PassordFelt(passord, { passord = it }, if (modus == Modus.LOGG_INN) "Passord" else if (modus == Modus.GLEMT) "Nytt passord" else "Velg et passord")
            if (modus != Modus.LOGG_INN) {
                PassordFelt(passord2, { passord2 = it }, "Skriv passordet en gang til")
                val hint = when {
                    passord.isNotEmpty() && !passordOk -> "Passordet må ha minst 8 tegn."
                    passord2.isNotEmpty() && passord != passord2 -> "Passordene er ikke like."
                    else -> null
                }
                if (hint != null) Text(hint, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
            }
            feil?.let { Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodyMedium) }

            Button(
                enabled = kanSende,
                onClick = {
                    when (modus) {
                        Modus.LOGG_INN -> kjor { Konto.loggInn(ctx, epost, passord) }
                        Modus.NY_KONTO -> kjor { Konto.opprett(ctx, epost, passord) }
                        Modus.GLEMT -> kjor { Konto.gjenopprett(ctx, epost, kode, passord) }
                    }
                },
                modifier = Modifier.fillMaxWidth().height(52.dp),
            ) {
                if (jobber) CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp, color = MaterialTheme.colorScheme.onPrimary)
                else Text(when (modus) { Modus.LOGG_INN -> "Logg inn"; Modus.NY_KONTO -> "Lag konto"; Modus.GLEMT -> "Bytt passord og logg inn" })
            }

            when (modus) {
                Modus.NY_KONTO -> TextButton(onClick = { modus = Modus.LOGG_INN; feil = null }, modifier = Modifier.fillMaxWidth()) { Text("Har du allerede en konto? Logg inn") }
                Modus.LOGG_INN -> {
                    TextButton(onClick = { modus = Modus.GLEMT; feil = null }, modifier = Modifier.fillMaxWidth()) { Text("Glemt passordet?") }
                    TextButton(onClick = { modus = Modus.NY_KONTO; feil = null }, modifier = Modifier.fillMaxWidth()) { Text("Lag ny konto") }
                }
                Modus.GLEMT -> {
                    TextButton(onClick = { modus = Modus.LOGG_INN; feil = null }, modifier = Modifier.fillMaxWidth()) { Text("Tilbake til innlogging") }
                    Text(
                        "Har du mistet koden også? Spør Tor, så kan han få satt et nytt passord for deg.",
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
        }
    }
}

/** Viser gjenopprettingskoden én gang, med kopier og del, og krever at hun bekrefter at den er lagret. */
@Composable
fun KodeSkjerm(kode: String, onFerdig: () -> Unit) {
    val ctx = LocalContext.current
    var lagret by remember { mutableStateOf(false) }
    var kopiert by remember { mutableStateOf(false) }
    Scaffold { innrykk ->
        Column(
            Modifier.padding(innrykk).fillMaxSize().verticalScroll(rememberScrollState()).padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Text("Din gjenopprettingskode", style = MaterialTheme.typography.headlineSmall)
            Text(
                "Glemmer du passordet, bruker du denne koden for å lage et nytt. Lagre den et trygt sted, for eksempel i Notater, i en passordapp eller på et ark. Koden vises bare nå.",
                style = MaterialTheme.typography.bodyLarge,
            )
            Surface(shape = RoundedCornerShape(16.dp), color = MaterialTheme.colorScheme.surfaceContainerHigh) {
                Text(
                    kode, fontFamily = FontFamily.Monospace, fontSize = 26.sp, letterSpacing = 1.sp,
                    textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth().padding(vertical = 24.dp, horizontal = 8.dp),
                )
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(onClick = {
                    ctx.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Gjenopprettingskode for Vaner", kode))
                    kopiert = true
                }, modifier = Modifier.weight(1f)) { Text(if (kopiert) "Kopiert" else "Kopier") }
                OutlinedButton(onClick = {
                    val i = Intent(Intent.ACTION_SEND).setType("text/plain")
                        .putExtra(Intent.EXTRA_SUBJECT, "Gjenopprettingskode for Vaner")
                        .putExtra(Intent.EXTRA_TEXT, "Gjenopprettingskode for Vaner: $kode")
                    ctx.startActivity(Intent.createChooser(i, "Lagre koden"))
                }, modifier = Modifier.weight(1f)) { Text("Del / lagre") }
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Checkbox(checked = lagret, onCheckedChange = { lagret = it })
                Text("Jeg har lagret koden", style = MaterialTheme.typography.bodyLarge)
            }
            Button(enabled = lagret, onClick = onFerdig, modifier = Modifier.fillMaxWidth().height(52.dp)) { Text("Fortsett") }
        }
    }
}
