package no.sparhell.vaner

import android.content.Context
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.activity.ComponentActivity
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.work.testing.WorkManagerTestInitHelper
import com.github.takahirom.roborazzi.captureRoboImage
import com.github.takahirom.roborazzi.captureScreenRoboImage
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import kotlin.random.Random

/**
 * Skjermbilder av Vaner med OPPDIKTEDE eksempeldata.
 * Elisabeths data skal aldri vises til noen andre (Tor 30.11.2026). Testen henter ingenting fra nett eller database.
 * Kjøres av .github/workflows/vaner-skjermbilder.yml, som legger bildene ut som GitHub-release «vaner-skjermbilder».
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w412dp-h915dp-xxhdpi")
class Skjermbilder {
    @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()
    private val ctx: Context get() = ApplicationProvider.getApplicationContext()

    private fun bilde(navn: String) {
        rule.waitForIdle()
        rule.onRoot().captureRoboImage("build/skjermbilder/$navn.png")
    }

    /** Trykker på første element med teksten. Finnes det ikke, skrives det ut og testen går videre. */
    private fun trykk(tekst: String): Boolean {
        val noder = rule.onAllNodesWithText(tekst, substring = true, useUnmergedTree = true).fetchSemanticsNodes()
        if (noder.isEmpty()) { println("SKJERMBILDE: fant ikke «$tekst»"); return false }
        rule.onAllNodesWithText(tekst, substring = true, useUnmergedTree = true).onFirst().performClick()
        rule.waitForIdle()
        return true
    }

    private fun tilbake(beskrivelse: String) {
        runCatching { rule.onNodeWithContentDescription(beskrivelse).performClick(); rule.waitForIdle() }
            .onFailure { println("SKJERMBILDE: fant ikke knappen «$beskrivelse»") }
    }

    @Before
    fun oppsett() {
        WorkManagerTestInitHelper.initializeTestWorkManager(ctx)
        // Oppdiktet konto. Ingen tilgangsnøkkel, så appen prøver ikke å hente noe fra skyen.
        ctx.getSharedPreferences("konto", Context.MODE_PRIVATE).edit()
            .putString("id", "eksempel").putString("epost", "kari.nordmann@eksempel.no").commit()
        Innstillinger.settNavn(ctx, "Kari")
        Konto.init(ctx)
        Lager.nullstill()
        Lager.erstatt(ctx, eksempeldata())
        Sky.meldinger.value = eksempelmeldinger()
        Oppdatering.nyVersjon.value = null
        Oppdatering.nytt.value = emptyList()
        // Vanlige bilder: ingen «ny versjon installert»-boble.
        ctx.getSharedPreferences("oppdatering", Context.MODE_PRIVATE).edit()
            .putString("sist_sett", Oppdatering.versjon(ctx)).commit()
    }

    @Test
    fun oppdatering() {
        // Som første åpning etter en oppdatering fra 0.5, og med en enda nyere versjon klar i Play.
        ctx.getSharedPreferences("oppdatering", Context.MODE_PRIVATE).edit().remove("sist_sett").commit()
        rule.setContent { VanerTema { VanerApp() } }
        rule.waitForIdle()
        Oppdatering.nyVersjon.value = 999
        bilde("10-ny-versjon-installert")
        if (trykk("Ny versjon installert")) {
            rule.waitForIdle(); captureScreenRoboImage("build/skjermbilder/11-hva-er-nytt.png")
            trykk("Lukk")
        }
        if (trykk("Claude")) { rule.waitForIdle(); captureScreenRoboImage("build/skjermbilder/12-ny-versjon-klar.png") }
    }

    @Test
    fun appen() {
        rule.setContent { VanerTema { VanerApp() } }
        bilde("01-i-dag")
        trykk("Vaner"); bilde("02-vaner")
        trykk("Statistikk"); bilde("03-statistikk")
        trykk("Innstillinger"); bilde("04-innstillinger")
        trykk("I dag"); if (trykk("Les 15 minutter")) { bilde("05-vane"); tilbake("Tilbake") }
        trykk("Vaner"); if (trykk("Morgenrutine")) { bilde("06-rutine"); tilbake("Avbryt") }
        trykk("I dag"); if (trykk("Ny vane")) bilde("07-ny-vane")
    }

    @Test
    fun claudeChat() {
        rule.mainClock.autoAdvance = false
        rule.setContent { VanerTema { ClaudeChatSkjerm(null, "I dag") {} } }
        rule.mainClock.advanceTimeBy(1500)
        rule.onRoot().captureRoboImage("build/skjermbilder/08-claude.png")
    }

    @Test
    fun innlogging() {
        rule.setContent { VanerTema { InnloggingSkjerm() } }
        bilde("09-innlogging")
    }

    private fun eksempeldata(): Data {
        val idag = LocalDate.now()
        val start = idag.minusDays(45)
        val vaner = listOf(
            Vane(id = "v1", navn = "Drikk et glass vann", ikon = "vann", farge = 1, tid = Tid.MORGEN, opprettet = start),
            Vane(id = "v2", navn = "Strekk ut i 5 minutter", ikon = "strekk", farge = 0, tid = Tid.MORGEN, opprettet = start, hvorfor = "Mindre stiv i nakken og en rolig start på dagen."),
            Vane(id = "v3", navn = "Ta vitaminer", ikon = "piller", farge = 2, tid = Tid.MORGEN, opprettet = start, paminnelse = LocalTime.of(8, 0)),
            Vane(id = "v4", navn = "Gå en tur", ikon = "gaa", farge = 3, tid = Tid.DAG, maalTekst = "20 minutter", opprettet = start),
            Vane(id = "v5", navn = "Drikk vann", ikon = "vann", farge = 1, tid = Tid.DAG, type = Type.TELL, maal = 8, enhet = "glass", opprettet = start),
            Vane(id = "v6", navn = "Trening", ikon = "trening", farge = 4, tid = Tid.NAAR, frekvens = Frekvens.PER_UKE, perUke = 3, opprettet = start),
            Vane(id = "v7", navn = "Les 15 minutter", ikon = "bok", farge = 4, tid = Tid.KVELD, opprettet = start),
            Vane(id = "v8", navn = "Skjermfri siste timen", ikon = "maane", farge = 5, tid = Tid.KVELD, frekvens = Frekvens.DAGER,
                dager = setOf(DayOfWeek.MONDAY, DayOfWeek.TUESDAY, DayOfWeek.WEDNESDAY, DayOfWeek.THURSDAY, DayOfWeek.SUNDAY), opprettet = start),
        ).mapIndexed { i, v -> v.copy(rekkefolge = i) }
        val r = Random(42)
        val logg = vaner.associate { v ->
            val dager = mutableMapOf<LocalDate, Int>()
            var d = start
            while (d.isBefore(idag)) {
                val x = r.nextFloat()
                when {
                    x < 0.78f -> dager[d] = v.antallMaal
                    x < 0.84f -> dager[d] = HOPPET
                    v.type == Type.TELL && x < 0.92f -> dager[d] = r.nextInt(2, v.antallMaal)
                }
                d = d.plusDays(1)
            }
            when (v.id) { "v1", "v2", "v4" -> dager[idag] = 1; "v5" -> dager[idag] = 5 }
            v.id to dager.toMap()
        }
        val rutiner = listOf(Rutine(id = "r1", navn = "Morgenrutine", tid = LocalTime.of(7, 0), vaner = listOf("v1", "v2", "v3")))
        return Data(vaner = vaner, logg = logg, rutiner = rutiner)
    }

    private fun eksempelmeldinger(): List<Melding> {
        val naa = Instant.now()
        fun m(i: Int, rolle: String, tekst: String, minAgo: Long, bilde: Boolean = false) =
            Melding("m$i", rolle, tekst, bilde, "behandlet", true, naa.minusSeconds(minAgo * 60))
        return listOf(
            m(1, "bruker", "Kan statistikken vise hele året også?", 30, bilde = true),
            m(2, "claude", "Det ordner jeg! Statistikken får en egen År-visning med én stolpe per måned, så du ser hvordan det har gått gjennom året. Du får beskjed her når den nye versjonen er klar i Play Butikk.", 29),
            m(3, "claude", "Nå er År-visningen klar i Vaner 0.3. Trykk Oppdater på Vaner i Play Butikk hvis den ikke har kommet av seg selv.", 12),
            m(4, "bruker", "Så fint, takk!", 5),
        )
    }
}
