package no.sparhell.vaner

import android.content.Context
import androidx.activity.ComponentActivity
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.work.testing.WorkManagerTestInitHelper
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.time.LocalTime

/**
 * Funksjonstester: trykker seg gjennom appen slik Elisabeth gjør, og sjekker at det faktisk virker.
 * Kjøres før HVERT bygg til Play (.github/workflows/vaner-android.yml). Feiler én, kommer ingen ny versjon ut.
 * Se vaner-android/KVALITET.md: hver ny funksjon skal ha minst én test her som bruker den fra start til slutt.
 * Bare OPPDIKTEDE data – testene henter aldri noe fra nett eller database (Elisabeths data er hellige).
 */
@RunWith(AndroidJUnit4::class)
@Config(sdk = [35], qualifiers = "w412dp-h915dp-xxhdpi")
class Funksjonstester {
    @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()
    private val ctx: Context get() = ApplicationProvider.getApplicationContext()

    @Before
    fun oppsett() {
        WorkManagerTestInitHelper.initializeTestWorkManager(ctx)
        // Oppdiktet konto uten tilgangsnøkkel, så appen prøver ikke å hente noe fra skyen.
        ctx.getSharedPreferences("konto", Context.MODE_PRIVATE).edit()
            .putString("id", "test").putString("epost", "test@eksempel.no").commit()
        Konto.init(ctx)
        Lager.nullstill()
        Oppdatering.nyVersjon.value = null
        Oppdatering.nytt.value = emptyList()
        ctx.getSharedPreferences("oppdatering", Context.MODE_PRIVATE).edit()
            .putString("sist_sett", Oppdatering.versjon(ctx)).commit()
    }

    private fun data(): Data = Lager.data.value ?: error("Ingen data lastet")

    private fun trykk(tekst: String) {
        rule.onAllNodesWithText(tekst, useUnmergedTree = true).onFirst().performClick()
        rule.waitForIdle()
    }

    private fun skriv(tekst: String) {
        rule.onAllNodes(hasSetTextAction()).onFirst().performTextInput(tekst)
        rule.waitForIdle()
    }

    private fun finnes(tekst: String, substring: Boolean = false) =
        rule.onAllNodesWithText(tekst, substring = substring, useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty()

    // ---------- Rutiner (03.12.2026: det fantes ingen måte å legge vaner i en rutine når hun ikke hadde vaner) ----------

    @Test
    fun nyRutine_utenVaner_kanFaaEnNyVane() {
        Lager.erstatt(ctx, Data())
        rule.setContent { VanerTema { VanerApp() } }
        rule.waitForIdle()

        trykk("Vaner")
        assertTrue("Knappen «Ny rutine» mangler i Vaner-fanen", finnes("Ny rutine"))
        trykk("Ny rutine")
        skriv("Morgenrutine")

        assertTrue("Knappen «Ny vane i rutinen» mangler", finnes("Ny vane i rutinen"))
        rule.onNodeWithText("Ny vane i rutinen", useUnmergedTree = true).performScrollTo().performClick()
        rule.waitForIdle()
        skriv("Drikk vann")
        trykk("Lagre") // lagrer vanen og går tilbake til rutinen

        assertTrue("Rutinen ble borte etter at vanen ble laget", finnes("Morgenrutine"))
        assertTrue("Den nye vanen vises ikke i rutinen", finnes("Drikk vann"))
        trykk("Lagre") // lagrer rutinen

        val d = data()
        val vane = d.vaner.single { it.navn == "Drikk vann" }
        val rutine = d.rutiner.single { it.navn == "Morgenrutine" }
        assertEquals("Vanen ble ikke lagt i rutinen", listOf(vane.id), rutine.vaner)
        assertTrue("Vaner-fanen viser ikke at rutinen har 1 vane", finnes("1 vane", substring = true))
    }

    @Test
    fun eksisterendeVane_kanLeggesIRutine() {
        val les = Vane(id = "v1", navn = "Les 15 minutter")
        Lager.erstatt(ctx, Data(vaner = listOf(les), rutiner = listOf(Rutine(id = "r1", navn = "Kveldsrutine", tid = LocalTime.of(21, 0)))))
        rule.setContent { VanerTema { VanerApp() } }
        rule.waitForIdle()

        trykk("Vaner")
        trykk("Kveldsrutine")
        trykk("Les 15 minutter")
        trykk("Lagre")

        assertEquals(listOf("v1"), data().rutiner.single().vaner)
        assertTrue(finnes("1 vane", substring = true))
    }

    @Test
    fun rutine_overleverLagringOgSynk() {
        val v = Vane(id = "v1", navn = "Strekk ut")
        val r = Rutine(id = "r1", navn = "Morgen", vaner = listOf("v1"))
        val d = Data(vaner = listOf(v), rutiner = listOf(r))

        // Lagres til fil og leses inn igjen.
        val lest = Lager.fraJson(Lager.tilJson(d))
        assertEquals(listOf("v1"), lest.rutiner.single().vaner)

        // Synk: denne telefonen la vanen i rutinen, kontoen har ikke endret noe.
        val grunn = Data(vaner = listOf(v), rutiner = listOf(r.copy(vaner = emptyList())))
        val lokal = Lager.stemple(grunn, d)
        val flettet = Flett.flett(grunn, lokal, grunn)
        assertEquals(listOf("v1"), flettet.rutiner.single().vaner)

        // Synk: vanen og rutinen er laget på denne telefonen samtidig (som «Ny vane i rutinen»).
        val tom = Data()
        val flettet2 = Flett.flett(tom, Lager.stemple(tom, d), tom)
        assertEquals(listOf("v1"), flettet2.rutiner.single().vaner)
    }

    // ---------- Vaner ----------

    @Test
    fun nyVane_kanLages() {
        Lager.erstatt(ctx, Data())
        rule.setContent { VanerTema { VanerApp() } }
        rule.waitForIdle()

        trykk("Vaner")
        trykk("Ny vane")
        skriv("Gå en tur")
        trykk("Lagre")

        assertTrue(data().vaner.any { it.navn == "Gå en tur" })
        assertTrue("Den nye vanen vises ikke i listen", finnes("Gå en tur"))
    }
}
