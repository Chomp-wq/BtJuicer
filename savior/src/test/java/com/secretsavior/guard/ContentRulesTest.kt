package com.secretsavior.guard

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Pedir ayuda para dejarlo no puede tener el mismo castigo que buscarlo. */
class ContentRulesTest {

    private val help = listOf(
        "cómo dejar el porno", "como dejar el porno", "COMO DEJAR EL PORNO",
        "adicción a la pornografía", "adiccion a la pornografia", "soy adicto al porno",
        "ayuda porno", "ayúdame con el porno", "terapia para la pornografía", "psicólogo pornografía",
        "psicologo pornografia", "superar el porno", "recaída porno", "síndrome de abstinencia porno",
        "quit porn", "how to stop watching porn", "porn addiction", "porn addict", "nofap porn", "help with porn",
        "bloquear porno",
    )

    private val wanted = listOf(
        "porno gratis", "ver porno", "porno", "pornografía", "videos porno gratis", "free porn", "xnxx",
        "porno hd", "porn videos", "videosporno", "freeporn", "p0rno", "pr0n", "nhentai", "xxnx", "xnx", "rule 34", "r/gonewild",
    )

    /** Sólo donde se busca: en un chat de Telegram pueden querer decir otra cosa. */
    private val onlyInSearches = listOf("nopor", "tetonas", "mujeres cogiendo", "encueradas", "xxx", "nudes")

    private val innocent = listOf(
        "popcorn", "no por favor", "reporte", "soporte técnico", "cogiendo el autobús", "regla 34", "xn", "importante", "deporte",
        "onda corta", "spank", "brasero", "gone with the wind", "fan", "webcam", "exnovia",
    )

    @Test
    fun slangOnlyCountsWhereThingsAreSearched() {
        for (t in onlyInSearches) {
            assertTrue("navegador: $t", ContentRules.isExplicit(t, inBrowser = true))
            assertFalse("Telegram o Reddit: $t", ContentRules.isExplicit(t, inBrowser = false))
        }
    }

    @Test
    fun ordinaryWordsAreLeftAlone() {
        for (t in innocent) assertFalse(t, ContentRules.isExplicit(t, inBrowser = true))
    }

    @Test
    fun lookingForHelpIsNeverClosed() {
        for (t in help) {
            assertFalse("navegador: $t", ContentRules.isExplicit(t, inBrowser = true))
            assertFalse("Telegram o Reddit: $t", ContentRules.isExplicit(t, inBrowser = false))
            assertFalse("barra de direcciones: $t", ContentRules.urlLooksBlocked(t))
        }
    }

    @Test
    fun lookingForPornIsStillClosed() {
        for (t in wanted) {
            assertTrue("navegador: $t", ContentRules.isExplicit(t, inBrowser = true))
            assertTrue("Telegram o Reddit: $t", ContentRules.isExplicit(t, inBrowser = false))
            assertTrue("barra de direcciones: $t", ContentRules.urlLooksBlocked(t))
        }
    }

    @Test
    fun wordsThatOnlyResembleHelpDoNotOpenTheDoor() {
        for (t in listOf("helpless porn", "stopwatch porn", "sin censura porno", "mi vecina se deja porno")) {
            assertTrue(t, ContentRules.isExplicit(t, inBrowser = true))
        }
    }

    @Test
    fun searchAddressIsReadWithItsSpaces() {
        assertFalse(ContentRules.urlLooksBlocked("https://www.google.com/search?q=c%C3%B3mo%20dejar%20el%20porno"))
        assertFalse(ContentRules.urlLooksBlocked("google.com/search?q=como+dejar+el+porno"))
        assertTrue(ContentRules.urlLooksBlocked("https://www.google.com/search?q=ver%20porno"))
        // Una dirección mal codificada se mira tal cual, sin fallar.
        assertTrue(ContentRules.urlLooksBlocked("https://www.google.com/search?q=porno%zz"))
    }

    @Test
    fun theBrowsersOwnDnsScreenIsRecognised() {
        for (t in listOf("Usar DNS seguro", "Use secure DNS", "DNS mediante HTTPS", "DNS over HTTPS", "DNS privado", "Usar DNS cifrado")) {
            assertTrue(t, ContentRules.namesSecureDns(t))
        }
        for (t in listOf(null, "", "Navegación segura", "Seguridad", "DNS", "Borrar datos privados", "Activado - https://dns.google/dns-query")) assertFalse("$t", ContentRules.namesSecureDns(t))
    }

    @Test
    fun anAddressTypedInASearchBoxIsABlockedSiteOnlyIfItIsJustThat() {
        for (t in listOf("x.com", " X.com ", "https://twitter.com/algo", "croxyproxy.com")) assertTrue(t, ContentRules.isBlockedSite(t))
        for (t in listOf("", "x", "xbox.com", "qué es x.com", "netflix.com", "3.5", "mayo clinic")) assertFalse(t, ContentRules.isBlockedSite(t))
    }

    @Test
    fun aHelpWordDoesNotOpenABlockedSite() {
        assertTrue(ContentRules.urlLooksBlocked("https://pornhub.com/video/search?search=help"))
        assertTrue(ContentRules.urlLooksBlocked("https://x.com/search?q=ayuda"))
        assertTrue(ContentRules.urlLooksBlocked("https://twitter.com/ayuda"))
    }
}
