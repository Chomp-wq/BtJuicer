package com.secretsavior.filter

import com.secretsavior.filter.Provider.ADGUARD
import com.secretsavior.filter.Provider.CLEANBROWSING
import com.secretsavior.filter.Provider.CLOUDFLARE
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Una decisión cada vez. Las secuencias, en [FilterMachineTest]. */
class FilterLogicTest {

    private val now = 1_000_000L
    private val good = Net(1, validated = true)
    private val bad = Net(1, validated = false)

    private val auto = SystemDns.Setting(SystemDns.AUTO, null)
    private val off = SystemDns.Setting("off", null)
    private val other = SystemDns.Setting(SystemDns.STRICT, "dns.google")
    private fun strict(p: Provider) = SystemDns.Setting(SystemDns.STRICT, p.host)

    private var askedForVpn = 0

    private fun inputs(
        dns: SystemDns.Setting, net: Net? = good, canSet: Boolean = true, vpn: Boolean = false, allowed: Boolean = false,
        preferred: Provider = CLOUDFLARE, wanted: Boolean = true, at: Long = now,
    ) = Inputs(at, wanted, canSet, dns, preferred, vpn, { askedForVpn++; allowed }, net)

    /** La memoria de llevar [ms] en esa situación, con el resultado de una prueba si se da. */
    private fun after(ms: Long, i: Inputs, probe: Probe? = null) = Memory(
        started = true, net = i.net?.id, validated = i.net?.validated == true, badSince = i.now - ms, ours = i.ours,
        probe = probe, nextProbe = if (probe == null) 0 else i.now + 1,
    )

    private fun check(what: String, d: Decision, action: Action, state: FilterState) {
        assertEquals(what, action, d.action)
        assertEquals(what, state, d.state)
    }

    private val blocked = Probe(dns53 = true, https = true)
    private val nothingWorks = Probe()
    private fun opens(vararg p: Provider) = Probe(usable = p.toSet(), dns53 = true, https = true)

    @Test
    fun withoutPermissionToWriteTheSetting() {
        class Case(
            val what: String, val dns: SystemDns.Setting, val vpn: Boolean, val allowed: Boolean, val action: Action, val state: FilterState,
        )
        for (c in listOf(
            Case("puso uno de los nuestros a mano", strict(ADGUARD), false, true, Action.None, FilterState.On(ADGUARD, true)),
            Case("ídem, con la VPN encima: sin DNS", strict(ADGUARD), true, true, Action.StopVpn, FilterState.Off(false)),
            Case("sin nada, hay permiso de VPN", auto, false, true, Action.UseVpn, FilterState.Off(false)),
            Case("sin nada, sin permiso", auto, false, false, Action.None, FilterState.Off(false)),
            Case("apagado no es peor que automático", off, false, true, Action.UseVpn, FilterState.Off(false)),
            Case("la VPN ya va", auto, true, true, Action.None, FilterState.OnVpn(false)),
            Case("otro nombre: la VPN no tendría DNS", other, false, true, Action.None, FilterState.Off(true)),
            Case("otro nombre con la VPN en marcha", other, true, true, Action.StopVpn, FilterState.Off(true)),
        )) {
            val i = inputs(c.dns, canSet = false, vpn = c.vpn, allowed = c.allowed)
            check(c.what, FilterLogic.decide(i, after(60_000, i)), c.action, c.state)
        }
    }

    @Test
    fun withPermissionTheSystemDnsIsAlwaysTheFirstChoice() {
        for ((what, dns) in listOf("automático" to auto, "apagado" to off, "otro nombre" to other)) {
            val i = inputs(dns, preferred = CLEANBROWSING, allowed = true)
            assertEquals(what, Action.SetDns(CLEANBROWSING), FilterLogic.decide(i, after(60_000, i)).action)
        }
        assertEquals("preguntarlo apaga la VPN de otra app", 0, askedForVpn)
    }

    @Test
    fun beforeTheUserAsksForItNothingIsTouched() {
        for (dns in listOf(auto, other, strict(ADGUARD))) for (vpn in listOf(true, false)) {
            val i = inputs(dns, net = bad, vpn = vpn, allowed = true, wanted = false)
            assertEquals(Action.None, FilterLogic.decide(i, Memory()).action)
        }
        assertEquals(0, askedForVpn)
    }

    @Test
    fun aNetworkThatDoesNotValidateIsTestedOnlyAfterAWhile() {
        val i = inputs(strict(CLOUDFLARE), net = bad)
        val early = FilterLogic.decide(i, after(FilterLogic.PATIENCE_MS - 1, i))
        check("pronto", early, Action.None, FilterState.On(CLOUDFLARE, false))
        assertEquals("y se vuelve a mirar justo entonces", now + 1, early.wakeAt)
        assertEquals(Action.Test, FilterLogic.decide(i, after(FilterLogic.PATIENCE_MS, i)).action)
        val sure = inputs(strict(CLOUDFLARE), net = bad.copy(dnsBroken = true))
        assertEquals("Android ya dice que es el DNS", Action.Test, FilterLogic.decide(sure, after(0, sure)).action)

        for ((what, net) in listOf("portal cautivo" to bad.copy(portal = true), "sin red" to null)) {
            val j = inputs(strict(CLOUDFLARE), net = net)
            check(what, FilterLogic.decide(j, after(600_000, j)), Action.None, FilterState.On(CLOUDFLARE, false))
        }
    }

    @Test
    fun whatTheTestSaysDecides() {
        class Case(val what: String, val probe: Probe, val allowed: Boolean, val action: Action, val state: FilterState)
        val stay = FilterState.On(CLOUDFLARE, false)
        for (c in listOf(
            Case("el nuestro contesta", opens(CLOUDFLARE, ADGUARD), true, Action.None, stay),
            Case("sólo otro", opens(ADGUARD), true, Action.SetDns(ADGUARD), stay),
            Case("dos: por orden", opens(ADGUARD, CLEANBROWSING), true, Action.SetDns(CLEANBROWSING), stay),
            Case("ninguno, pero hay internet", blocked, true, Action.UseVpn, stay),
            Case("ninguno y la VPN no se puede", blocked, false, Action.None, FilterState.NetworkBlocks(CLOUDFLARE)),
            Case("ninguno y tampoco el 53: la VPN no resolvería", Probe(https = true), true, Action.None, FilterState.NetworkBlocks(CLOUDFLARE)),
            Case("no contesta nada: no hay internet", nothingWorks, true, Action.None, stay),
        )) {
            val i = inputs(strict(CLOUDFLARE), net = bad, allowed = c.allowed)
            val d = FilterLogic.decide(i, after(20_000, i, c.probe))
            assertEquals(c.what, c.action, d.action)
            if (c.action == Action.None) assertEquals(c.what, c.state, d.state)
        }
    }

    @Test
    fun anotherAppsVpnIsNeverKickedOutToUseOurs() {
        val i = inputs(strict(CLOUDFLARE), net = bad.copy(otherVpn = true), allowed = true)
        check("VPN ajena", FilterLogic.decide(i, after(20_000, i, blocked)), Action.None, FilterState.NetworkBlocks(CLOUDFLARE))
        assertEquals(0, askedForVpn)
    }

    @Test
    fun aTestThatSawNothingDoesNotContradictAndroid() {
        val i = inputs(strict(CLOUDFLARE), net = good)
        check("la ROM corta la red a la app", FilterLogic.decide(i, after(60_000, i, nothingWorks)), Action.None, FilterState.On(CLOUDFLARE, true))
    }

    @Test
    fun aNewDnsIsNotVerifiedByTheValidationOfTheOldOne() {
        val before = inputs(auto)
        val i = inputs(strict(CLOUDFLARE), at = now + 100)
        val d = FilterLogic.decide(i, after(60_000, before))
        assertEquals(FilterState.On(CLOUDFLARE, false), d.state)
        val later = inputs(strict(CLOUDFLARE), at = d.wakeAt!!)
        assertEquals(FilterState.On(CLOUDFLARE, true), FilterLogic.decide(later, d.memory).state)
        assertTrue(d.wakeAt!! <= i.now + FilterLogic.SETTLE_MS)
    }

    @Test
    fun strictAndVpnTogetherAreUndoneBeforeAnythingElse() {
        val i = inputs(strict(CLOUDFLARE), net = bad, vpn = true, allowed = true)
        assertEquals("el DNS del sistema manda", Action.StopVpn, FilterLogic.decide(i, after(0, i)).action)
        assertEquals("esta red lo bloquea", Action.UseVpn, FilterLogic.decide(i, after(0, i).copy(blocked = listOf(1))).action)
        val j = inputs(other, vpn = true, allowed = true)
        assertEquals("lo cambió el usuario", Action.SetDns(CLOUDFLARE), FilterLogic.decide(j, after(0, j)).action)
    }

    @Test
    fun onTheReserveAnyOpenProviderBringsTheSystemDnsBack() {
        val i = inputs(auto, vpn = true, allowed = true, preferred = ADGUARD)
        assertEquals(Action.SetDns(ADGUARD), FilterLogic.decide(i, after(20_000, i, opens(ADGUARD, CLOUDFLARE))).action)
        assertEquals(Action.SetDns(CLOUDFLARE), FilterLogic.decide(i, after(20_000, i, opens(CLOUDFLARE))).action)
        check("sigue bloqueada", FilterLogic.decide(i, after(20_000, i, blocked)), Action.None, FilterState.OnVpn(true))
        // La VPN tampoco puede: con el DNS puesto Android da la red por mala y usa los datos.
        assertEquals("y además se cerró el 53", Action.SetDns(ADGUARD), FilterLogic.decide(i, after(20_000, i, Probe(https = true))).action)
        // Red nueva ya validada: se prueba sin esperar.
        assertEquals(Action.Test, FilterLogic.decide(i, after(0, i)).action)
    }

    /** A la prueba le contesta y a Android no: o estaba aún en ello, o se atascó y no lo repite en un minuto. */
    @Test
    fun aProviderThatOnlyAnswersTheTestIsGivenOneMoreLook() {
        val i = inputs(strict(CLOUDFLARE), net = bad, allowed = true)
        val (once, nudge) = FilterLogic.absorb(i, after(5_000, i), opens(CLOUDFLARE, ADGUARD))
        assertFalse("avisar a Android no le hace repetirlo", nudge)
        assertEquals(Action.None, FilterLogic.decide(i, once).action)
        assertEquals(now + FilterLogic.RETRY_MS, once.nextProbe)
        val twice = FilterLogic.absorb(i, once, opens(CLOUDFLARE, ADGUARD)).first
        assertEquals(Action.SetDns(ADGUARD), FilterLogic.decide(i, twice).action)

        val sure = inputs(strict(CLOUDFLARE), net = bad.copy(dnsBroken = true), allowed = true)
        val now = FilterLogic.absorb(sure, after(5_000, sure), opens(CLOUDFLARE, ADGUARD)).first
        assertEquals("Android ya se rindió: no hace falta", Action.SetDns(ADGUARD), FilterLogic.decide(sure, now).action)
        assertTrue("si Android resuelve sólo falta que se entere", FilterLogic.absorb(i, after(5_000, i), opens(CLOUDFLARE).copy(system = true)).second)
    }

    @Test
    fun onMobileDataTheReserveGoesFirst() {
        val cell = good.copy(cell = true)
        val i = inputs(strict(CLOUDFLARE), net = cell, allowed = true)
        assertEquals("aunque todo vaya bien", Action.UseVpn, FilterLogic.decide(i, after(60_000, i)).action)
        val j = inputs(auto, net = cell, allowed = true)
        assertEquals("sin pasar antes por el otro", Action.UseVpn, FilterLogic.decide(j, after(60_000, j)).action)
        val k = inputs(auto, net = cell, vpn = true, allowed = true)
        check("y ahí se queda", FilterLogic.decide(k, after(60_000, k)), Action.None, FilterState.OnVpn(false, mobile = true))
        askedForVpn = 0
        val other = inputs(strict(CLOUDFLARE), net = cell.copy(otherVpn = true), allowed = true)
        check("la de otra app no se echa", FilterLogic.decide(other, after(60_000, other)), Action.None, FilterState.On(CLOUDFLARE, true))
        assertEquals(0, askedForVpn)
    }

    @Test
    fun theBlockedNetworksAreRememberedAndForgottenByTheTests() {
        val i = inputs(strict(CLOUDFLARE), net = bad)
        val (m, nudge) = FilterLogic.absorb(i, after(20_000, i), blocked)
        assertTrue(m.blockedHere)
        assertFalse(nudge)
        assertFalse("ya pasa", FilterLogic.absorb(i, m, opens(CLOUDFLARE)).first.blockedHere)
        assertTrue("sin internet no se aprende nada", FilterLogic.absorb(i, m, nothingWorks).first.blockedHere)
        var many = m
        for (id in 2L..40L) many = FilterLogic.absorb(inputs(strict(CLOUDFLARE), net = Net(id, false)), many, blocked).first
        assertTrue(many.blocked.size <= 8)
        assertEquals(40L, many.blocked.last())
        assertNull(many.blocked.find { it == 1L })
    }
}
