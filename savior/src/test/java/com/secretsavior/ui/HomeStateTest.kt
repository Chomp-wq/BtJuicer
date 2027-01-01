package com.secretsavior.ui

import com.secretsavior.filter.FilterState
import com.secretsavior.filter.Provider
import com.secretsavior.guard.Tier
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class HomeStateTest {

    private val on = FilterState.On(Provider.CLOUDFLARE, verified = true)

    /** Todo en orden en Básico; cada caso estropea una cosa. */
    private val good = Facts(locked = true, tier = Tier.BASIC, filter = on, guard = true, admin = true)

    @Test
    fun `cada estado tiene su tono y su arreglo`() {
        val table = listOf(
            Triple(good, Tone.OK, null),
            Triple(good.copy(filter = FilterState.Off(false)), Tone.BAD, Fix.FILTER),
            Triple(good.copy(filter = FilterState.Off(true)), Tone.BAD, Fix.FILTER),
            Triple(good.copy(guard = false), Tone.BAD, Fix.GUARD),
            Triple(good.copy(filter = FilterState.NetworkBlocks(Provider.CLOUDFLARE)), Tone.WARN, Fix.NETWORK),
            Triple(good.copy(admin = false), Tone.WARN, Fix.ADMIN),
            Triple(good.copy(otherVpn = true), Tone.WARN, Fix.VPN),
            Triple(good.copy(autostart = false), Tone.WARN, Fix.AWAKE),
            Triple(good.copy(proxy = true), Tone.WARN, Fix.PROXY),
            Triple(good.copy(oldAlwaysOn = true), Tone.WARN, Fix.VPN),
            Triple(good.copy(oldAlwaysOn = true, filter = FilterState.OnVpn(networkBlocks = true)), Tone.OK, null), // aquí sí se usa
            Triple(good.copy(filter = FilterState.OnVpn(networkBlocks = true)), Tone.OK, null),
            Triple(good.copy(filter = FilterState.OnVpn(networkBlocks = false)), Tone.OK, Fix.IMPROVE),
            // Android 8, o la app ya lo pone sola: no hay nada que ofrecer.
            Triple(good.copy(filter = FilterState.OnVpn(false), dnsSupported = false), Tone.OK, null),
            Triple(good.copy(filter = FilterState.OnVpn(false), setsDns = true), Tone.OK, null),
            Triple(good.copy(filter = FilterState.OnVpn(false, mobile = true), setsDns = true), Tone.OK, null),
            Triple(good.copy(filter = FilterState.On(Provider.ADGUARD, verified = false)), Tone.CHECKING, null),
            Triple(good.copy(filter = FilterState.Checking), Tone.CHECKING, null),
        )
        for ((facts, tone, fix) in table) {
            val s = resolve(facts)
            assertEquals("$facts", tone to fix, s.tone to s.fix)
            assertEquals("un botón si y sólo si lleva a algún sitio: $facts", s.fix != null, s.button != null)
        }
    }

    @Test
    fun `gana lo mas grave y se cuenta lo demas`() {
        val all = good.copy(filter = FilterState.Off(false), guard = false, admin = false, otherVpn = true, autostart = false)
        assertEquals(listOf(Fix.FILTER, Fix.GUARD, Fix.ADMIN, Fix.VPN, Fix.AWAKE), problems(all).map { it.fix })
        assertEquals(Fix.FILTER, resolve(all).fix)
    }

    @Test
    fun `nunca verde sin haber comprobado el filtro`() {
        val filters = listOf(
            FilterState.Checking, FilterState.Off(false), FilterState.Off(true),
            FilterState.NetworkBlocks(Provider.CLOUDFLARE), FilterState.On(Provider.CLOUDFLARE, verified = false),
        )
        for (filter in filters) for (yes in listOf(true, false)) {
            assertFalse("$filter", resolve(good.copy(filter = filter, setsDns = yes, secure = yes, repairing = yes)).tone == Tone.OK)
        }
        assertFalse("sin datos", resolve(Facts()).tone == Tone.OK)
    }

    @Test
    fun `lo que se repara solo espera en gris y luego dice que no pudo`() {
        val off = good.copy(filter = FilterState.Off(false), setsDns = true, secure = true)
        assertEquals(Tone.CHECKING, resolve(off.copy(repairing = true)).tone)
        assertEquals(Fix.FILTER, resolve(off).fix)
        assertTrue(resolve(off).text.contains("no se pudo"))
        val blind = good.copy(guard = false, secure = true)
        assertEquals(Tone.CHECKING, resolve(blind.copy(repairing = true)).tone)
        assertEquals(Fix.GUARD, resolve(blind).fix)
        // Lo que la app no puede arreglar no se esconde tras el gris.
        assertEquals(Fix.GUARD, resolve(good.copy(guard = false, setsDns = true, repairing = true)).fix)
    }

    @Test
    fun `se cambia de filtro una vez al dia salvo que el de ahora falle`() {
        val day = 24L * 60 * 60 * 1000
        val now = 100 * day
        assertTrue("nunca cambiado", canSwitch(now, 0, good))
        assertFalse("hace una hora", canSwitch(now, now - day / 24, good))
        assertTrue("ayer", canSwitch(now, now - day, good))
        assertTrue("reloj atrasado", canSwitch(now, now + day, good))
        assertTrue("antes de cerrar", canSwitch(now, now, good.copy(locked = false)))
        assertTrue("falla aqui", canSwitch(now, now, good.copy(filter = FilterState.NetworkBlocks(Provider.CLOUDFLARE))))
        assertTrue("sin validar", canSwitch(now, now, good.copy(filter = FilterState.On(Provider.CLOUDFLARE, false))))
        assertFalse("con la VPN no falla nada", canSwitch(now, now, good.copy(filter = FilterState.OnVpn(true))))
    }

    @Test
    fun `la respiracion recorre 4, 2 y 6 segundos y vuelve a empezar`() {
        val words = (0L until 24L).map { Breath.at(it).word }
        val cycle = List(4) { "Inhala" } + List(2) { "Espera" } + List(6) { "Exhala" }
        assertEquals(cycle + cycle, words)
    }
}
