package no.sparhell.jobb

/** Jobbsidene, de samme som i iPhone-appen (jobb-ios/Jobb/Sites.swift). */
enum class Side(val tittel: String, val hjem: String, val topasVisning: String? = null) {
    DAGSVERK("Dagsverk", "https://tog.personell.vy.no/", "dag"),
    TOG("Tog", "https://tog.personell.vy.no/", "tog"),
    FIDO("FIDO", "https://fido.banenor.no/Rolle/Foerer"),
    TPO("TPO", "https://tpowebservice.nsb.no:8512/app/dashboard"),
    SHAREPOINT("SharePoint", "https://nsbas.sharepoint.com/"),
    GTPS("GTPS", "https://gtps2.cargonet.no/main.page"),
    LOK("Lok", "https://alnabru.cnlok.org/"),
    SIRKULAERER("Sirkulærer", "https://tog.personell.vy.no/", "sirk");
}

/** Skriptene fra iPhone-appen (assets = jobb-ios/Jobb/Scripts). [vedStart] = kjøres før siden er lastet. */
data class Sideskript(val fil: String, val vedStart: Boolean, val vakt: String)

val sideskript = listOf(
    Sideskript("topas-skall", false, "location.hostname === 'tog.personell.vy.no'"),
    Sideskript("fido-drakt", true, "location.hostname === 'fido.banenor.no'"),
    Sideskript("sharepoint-snarvei", false, "location.hostname === 'nsbas.sharepoint.com' && !/\\.pdf/i.test(location.pathname)"),
    Sideskript("gtps-mobil", false, "location.hostname === 'gtps2.cargonet.no' && location.pathname.indexOf('/main.page') === 0"),
    Sideskript("lokparkering", false, "/(^|\\.)cnlok\\.org$/.test(location.hostname)"),
    Sideskript("innlogging", false, "true"),
)
