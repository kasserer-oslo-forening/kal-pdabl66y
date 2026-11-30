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

private enum class Modus { LOGG_INN, NY_KONTO }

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
    var visGlemt by remember { mutableStateOf(false) }
    var feil by remember { mutableStateOf<String?>(null) }
    var jobber by remember { mutableStateOf(false) }
    var kode by remember { mutableStateOf("") }

    fun kjor(blokk: suspend () -> String?) {
        feil = null; jobber = true
        scope.launch { feil = blokk(); jobber = false }
    }
    val epostOk = epost.contains("@") && epost.contains(".")
    val passordOk = passord.length >= 8
    val kanSende = !jobber && epostOk && when (modus) {
        Modus.LOGG_INN -> passord.isNotEmpty()
        Modus.NY_KONTO -> passordOk && passord == passord2 && kode.isNotBlank()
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
                },
                style = MaterialTheme.typography.headlineSmall,
            )
            Surface(shape = RoundedCornerShape(16.dp), color = MaterialTheme.colorScheme.secondaryContainer) {
                Row(Modifier.padding(14.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Icon(Icons.Outlined.Lock, null)
                    Text(
                        "Vanene dine låses til kontoen din. Bare den som har passordet ditt kan se dem. De lagres i skyen, så du mister dem ikke om du bytter telefon.",
                        style = MaterialTheme.typography.bodyMedium,
                    )
                }
            }

            OutlinedTextField(
                value = epost, onValueChange = { epost = it.trim() }, label = { Text("E-post") }, singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email), modifier = Modifier.fillMaxWidth(),
            )
            PassordFelt(passord, { passord = it }, if (modus == Modus.LOGG_INN) "Passord" else "Velg et passord")
            if (modus != Modus.LOGG_INN) {
                PassordFelt(passord2, { passord2 = it }, "Skriv passordet en gang til")
                OutlinedTextField(
                    value = kode, onValueChange = { kode = it.uppercase() }, label = { Text("Invitasjonskode fra Tor") }, singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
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
                        Modus.NY_KONTO -> kjor { Konto.opprett(ctx, epost, passord, kode) }
                    }
                },
                modifier = Modifier.fillMaxWidth().height(52.dp),
            ) {
                if (jobber) CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp, color = MaterialTheme.colorScheme.onPrimary)
                else Text(when (modus) { Modus.LOGG_INN -> "Logg inn"; Modus.NY_KONTO -> "Lag konto" })
            }

            when (modus) {
                Modus.NY_KONTO -> TextButton(onClick = { modus = Modus.LOGG_INN; feil = null }, modifier = Modifier.fillMaxWidth()) { Text("Har du allerede en konto? Logg inn") }
                Modus.LOGG_INN -> {
                    TextButton(onClick = { visGlemt = true }, modifier = Modifier.fillMaxWidth()) { Text("Glemt passordet?") }
                    TextButton(onClick = { modus = Modus.NY_KONTO; feil = null }, modifier = Modifier.fillMaxWidth()) { Text("Lag ny konto") }
                }
            }
        }
    }
    if (visGlemt) AlertDialog(
        onDismissRequest = { visGlemt = false },
        title = { Text("Glemt passordet?") },
        text = {
            Text("Nytt passord kan bestilles via Claude. Si fra til Tor, så får du et midlertidig passord. Første gang du logger inn med det, velger du et nytt passord selv.")
        },
        confirmButton = { TextButton(onClick = { visGlemt = false }) { Text("OK") } },
    )
}

/** Vises etter innlogging med et midlertidig passord fra Claude: hun må velge sitt eget. */
@Composable
fun NyttPassordSkjerm() {
    val ctx = LocalContext.current.applicationContext
    val scope = rememberCoroutineScope()
    var p1 by remember { mutableStateOf("") }
    var p2 by remember { mutableStateOf("") }
    var feil by remember { mutableStateOf<String?>(null) }
    var jobber by remember { mutableStateOf(false) }
    Scaffold { innrykk ->
        Column(
            Modifier.padding(innrykk).fillMaxSize().imePadding().verticalScroll(rememberScrollState()).padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Text("Velg et nytt passord", style = MaterialTheme.typography.headlineSmall)
            Text("Du logget inn med et midlertidig passord. Velg et nytt som bare du vet.", style = MaterialTheme.typography.bodyLarge)
            PassordFelt(p1, { p1 = it }, "Nytt passord")
            PassordFelt(p2, { p2 = it }, "Skriv det en gang til")
            val hint = when {
                p1.isNotEmpty() && p1.length < 8 -> "Passordet må ha minst 8 tegn."
                p2.isNotEmpty() && p1 != p2 -> "Passordene er ikke like."
                else -> feil
            }
            hint?.let { Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodyMedium) }
            Button(
                enabled = !jobber && p1.length >= 8 && p1 == p2,
                onClick = { jobber = true; scope.launch { feil = Konto.byttPassord(ctx, p1); jobber = false } },
                modifier = Modifier.fillMaxWidth().height(52.dp),
            ) { Text("Lagre passordet") }
        }
    }
}
