package no.sparhell.vaner

import android.content.Context
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.BarChart
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.ViewList
import androidx.compose.material.icons.outlined.BarChart
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.ViewList
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import java.time.LocalDate

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        Lager.last(applicationContext)
        Paminnelser.lagKanal(applicationContext)
        Paminnelser.planleggAlle(applicationContext)
        setContent { VanerTema { VanerApp() } }
    }
}

enum class Fane(val tekst: String, val valgt: ImageVector, val ikkeValgt: ImageVector) {
    IDAG("I dag", Icons.Filled.CheckCircle, Icons.Outlined.CheckCircle),
    VANER("Vaner", Icons.Filled.ViewList, Icons.Outlined.ViewList),
    STATISTIKK("Statistikk", Icons.Filled.BarChart, Icons.Outlined.BarChart),
    INNSTILLINGER("Innstillinger", Icons.Filled.Settings, Icons.Outlined.Settings),
}

/** Hvilken skjerm som ligger øverst: hovedskjermen (med faner), en vane, eller redigering. */
sealed interface Side {
    data object Hoved : Side
    data class Detalj(val id: String) : Side
    data class Rediger(val id: String?) : Side
}

object Innstillinger {
    private fun prefs(ctx: Context) = ctx.getSharedPreferences("innstillinger", Context.MODE_PRIVATE)
    fun navn(ctx: Context): String = prefs(ctx).getString("navn", "Elisabeth") ?: ""
    fun settNavn(ctx: Context, navn: String) = prefs(ctx).edit().putString("navn", navn).apply()
}

@Composable
fun VanerApp() {
    val ctx = LocalContext.current.applicationContext
    val data by Lager.data.collectAsStateWithLifecycle()
    var idag by rememberSaveable { mutableStateOf(LocalDate.now().toString()) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { idag = LocalDate.now().toString() }

    var fane by rememberSaveable { mutableStateOf(Fane.IDAG) }
    var stabel by rememberSaveable(saver = SideSaver) { mutableStateOf(listOf<Side>(Side.Hoved)) }
    val side = stabel.last()
    fun apne(s: Side) { stabel = stabel + s }
    fun tilbake() { if (stabel.size > 1) stabel = stabel.dropLast(1) }

    BackHandler(enabled = stabel.size > 1) { tilbake() }
    BackHandler(enabled = stabel.size == 1 && fane != Fane.IDAG) { fane = Fane.IDAG }

    val d = data ?: return
    val dagen = LocalDate.parse(idag)

    AnimatedContent(targetState = side, transitionSpec = { fadeIn() togetherWith fadeOut() }, label = "side") { s ->
        when (s) {
            is Side.Hoved -> Scaffold(
                bottomBar = {
                    NavigationBar {
                        Fane.entries.forEach { f ->
                            NavigationBarItem(
                                selected = f == fane,
                                onClick = { fane = f },
                                icon = { Icon(if (f == fane) f.valgt else f.ikkeValgt, contentDescription = null) },
                                label = { Text(f.tekst) },
                            )
                        }
                    }
                },
            ) { innrykk ->
                val m = Modifier.padding(innrykk)
                when (fane) {
                    Fane.IDAG -> IDagSkjerm(d, dagen, m, onApne = { apne(Side.Detalj(it)) }, onNy = { apne(Side.Rediger(null)) })
                    Fane.VANER -> VanerSkjerm(d, dagen, m, onApne = { apne(Side.Detalj(it)) }, onNy = { apne(Side.Rediger(null)) })
                    Fane.STATISTIKK -> StatistikkSkjerm(d, dagen, m)
                    Fane.INNSTILLINGER -> InnstillingerSkjerm(m)
                }
            }
            is Side.Detalj -> {
                val v = d.vaner.firstOrNull { it.id == s.id }
                if (v == null) {
                    androidx.compose.runtime.LaunchedEffect(s.id) { tilbake() }
                    return@AnimatedContent
                }
                DetaljSkjerm(d, v, dagen, onTilbake = ::tilbake, onRediger = { apne(Side.Rediger(v.id)) }, onSlett = {
                    Lager.slettVane(ctx, v.id)
                    Paminnelser.planleggAlle(ctx, fjernet = listOf(v.id))
                    tilbake()
                })
            }
            is Side.Rediger -> RedigerSkjerm(
                eksisterende = d.vaner.firstOrNull { it.id == s.id },
                onAvbryt = ::tilbake,
                onLagre = { v ->
                    Lager.lagreVane(ctx, v)
                    Paminnelser.planlegg(ctx, v)
                    tilbake()
                },
            )
        }
    }
}

private val SideSaver = androidx.compose.runtime.saveable.Saver<androidx.compose.runtime.MutableState<List<Side>>, List<String>>(
    save = { st ->
        st.value.map {
            when (it) {
                Side.Hoved -> "h"
                is Side.Detalj -> "d:${it.id}"
                is Side.Rediger -> "r:${it.id ?: ""}"
            }
        }
    },
    restore = { lagret ->
        mutableStateOf(lagret.map {
            when {
                it.startsWith("d:") -> Side.Detalj(it.removePrefix("d:"))
                it.startsWith("r:") -> Side.Rediger(it.removePrefix("r:").ifEmpty { null })
                else -> Side.Hoved
            }
        })
    },
)
