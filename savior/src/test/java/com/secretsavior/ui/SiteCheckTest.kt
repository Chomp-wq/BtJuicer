package com.secretsavior.ui

import com.secretsavior.filter.Provider
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SiteCheckTest {

    private fun ok(typed: String): String? = (SiteCheck.check(typed) as? SiteCheck.Result.Ok)?.domain

    private fun rejected(why: String, vararg typed: String) {
        for (t in typed) {
            val r = SiteCheck.check(t)
            assertTrue("$t -> $r", r is SiteCheck.Result.No && why in r.why)
        }
    }

    @Test
    fun `acepta sitios como los escribe la gente`() {
        assertEquals("ejemplo.com", ok("ejemplo.com"))
        assertEquals("ejemplo.com", ok("  https://www.Ejemplo.com/algo?x=1 "))
        assertEquals("ejemplo.com.mx", ok("www.ejemplo.com.mx"))
        assertEquals("ejemplo.com", ok("ejemplo.com?x=1"))
        assertEquals("foro.ejemplo.co.uk", ok("foro.ejemplo.co.uk"))
        assertEquals("xn--espaa-rta.com", ok("españa.com"))
        // Se puede querer bloquear: distrae, pero el celular funciona sin él.
        assertEquals("reddit.com", ok("reddit.com"))
        assertEquals("instagram.com", ok("www.instagram.com"))
    }

    @Test
    fun `rechaza lo que no es un sitio`() =
        rejected("no parece", "", "com", "mx", "hola", "dos palabras.com", "1.2.3.4", "http://", "ejemplo..com", "-malo-.com", "a@b", ".com")

    @Test
    fun `rechaza las terminaciones que se llevarian miles de sitios`() =
        rejected("general", "com.mx", "www.com.mx", "org.mx", "edu.mx", "gob.mx", "co.uk", "com.ar", "gob.ar", "https://com.br/", "ne.jp", "uk.com")

    @Test
    fun `rechaza lo que el celular necesita, tambien sus partes`() {
        rejected(
            "necesita", "google.com", "www.google.com", "google.com.mx", "accounts.google.com", "whatsapp.com", "web.whatsapp.com",
            "sat.gob.mx", "googleapis.com", "bbva.mx", "mi.com",
        )
        // Bloquear el filtro, o el dominio que lo contiene, dejaría el celular sin internet.
        for (p in Provider.entries) rejected("necesita", p.host, p.host.substringAfter('.'))
    }

    @Test
    fun `no confunde un nombre parecido con el esencial`() {
        assertEquals("nogoogle.com", ok("nogoogle.com"))
        assertEquals("fakewhatsapp.com", ok("fakewhatsapp.com"))
        assertEquals("migob.mx", ok("migob.mx"))
    }

    @Test
    fun `avisa si ya estaba o si es de ayuda`() {
        rejected("ya está", "xvideos.com", "twitter.com")
        assertTrue(SiteCheck.check("foro.ejemplo.com", setOf("ejemplo.com")) is SiteCheck.Result.No)
        rejected("ayuda", "yourbrainonporn.com")
    }
}
