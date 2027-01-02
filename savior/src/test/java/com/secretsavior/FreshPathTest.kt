package com.secretsavior

import com.secretsavior.vpn.DnsForwarder
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** Datos móviles con mala cobertura: envíos que se pierden y puertos que dejan de recibir sin avisar. */
class FreshPathTest {

    private val closeables = mutableListOf<AutoCloseable>()
    private val timer = Executors.newSingleThreadScheduledExecutor()

    @After
    fun tearDown() {
        timer.shutdownNow()
        closeables.forEach { runCatching { it.close() } }
    }

    private fun srv(silent: Boolean = false) = Srv(silent = silent).also { closeables += it }

    private fun fwd(s: Srv, giveUp: Long = 8_000) = DnsForwarder(
        listOf(s.address), emptyList(), protect = {}, cache = null, escalateAfterMs = 150, giveUpAfterMs = giveUp,
    ).also { closeables += it }

    private fun ask(f: DnsForwarder, name: String): Pair<ByteArray?, Long> {
        val latch = CountDownLatch(1)
        var r: ByteArray? = null
        val t0 = System.nanoTime()
        f.query(dnsQuery(name, 7)) { r = it; latch.countDown() }
        assertTrue(latch.await(20, TimeUnit.SECONDS))
        return r to (System.nanoTime() - t0) / 1_000_000
    }

    @Test
    fun aMicrocutThatSwallowsBothSendsIsOverAsSoonAsCoverageReturns() {
        val s = srv(silent = true)
        val f = fwd(s)
        timer.schedule({ s.silent = false }, 700, TimeUnit.MILLISECONDS) // el envío y su reintento ya se perdieron
        val (r, ms) = ask(f, "corte.example")
        assertNotNull("antes se quedaba callada hasta rendirse", r)
        assertTrue("$ms ms", ms < 4_000)
    }

    @Test
    fun aPortThatStopsReceivingIsReplacedWithoutWaitingForQueriesToFail() {
        val s = srv()
        val f = fwd(s)
        assertNotNull(ask(f, "antes.example").first)
        val dead = f.currentSocket().localPort
        s.answersTo = { it != dead }
        val (r, ms) = ask(f, "despues.example")
        assertNotNull(r)
        assertTrue("$ms ms", ms < 4_000)
        assertNotEquals(dead, f.currentSocket().localPort)
        assertEquals("sin llegar a atasco: nadie vio un fallo", 0, f.stallRecoveries)
        assertTrue("y las siguientes van directas", ask(f, "otra.example").second < 1_000)
    }

    @Test
    fun aSlowAnswerThroughTheOldPortStillCounts() {
        val s = srv()
        val f = fwd(s)
        val first = f.currentSocket().localPort
        s.answersTo = { it == first }
        s.delayMs = 1_800 // llega cuando ya se cambió de puerto
        val (r, ms) = ask(f, "lenta.example")
        assertNotNull("el puerto viejo se sigue oyendo", r)
        assertNotEquals(first, f.currentSocket().localPort)
        assertTrue("la primera, no una repetida: $ms ms", ms < 3_500)
    }

    @Test
    fun aNameNobodyAnswersDoesNotChangeThePortWhileOthersGetThrough() {
        val s = srv()
        val mute = srv(silent = true)
        val f = DnsForwarder(
            listOf(mute.address), listOf(s.address), protect = {}, cache = null, escalateAfterMs = 150, giveUpAfterMs = 2_600,
        ).also { closeables += it }
        val port = f.currentSocket().localPort
        assertNotNull(ask(f, "a.example").first) // contesta el de reserva
        s.silent = true
        val done = CountDownLatch(1)
        var r: ByteArray? = byteArrayOf()
        f.query(dnsQuery("nadie.example", 9)) { r = it; done.countDown() }
        Thread.sleep(300)
        s.silent = false // los demás sí; ésta ya salió y la que la repite tarda en tocarle
        assertNotNull(ask(f, "b.example").first)
        s.silent = true
        assertTrue(done.await(20, TimeUnit.SECONDS))
        assertNull(r)
        assertEquals("el camino vive: no se toca", port, f.currentSocket().localPort)
    }

    @Test
    fun withoutCoverageItDoesNotBurnThroughPorts() {
        val s = srv(silent = true)
        val f = fwd(s, giveUp = 2_800)
        val first = f.currentSocket().localPort
        val latch = CountDownLatch(40)
        repeat(40) { f.query(dnsQuery("n$it.example", it + 1)) { latch.countDown() } }
        Thread.sleep(1_700)
        val second = f.currentSocket().localPort
        assertNotEquals(first, second)
        Thread.sleep(700)
        assertEquals("uno cada varios segundos, no uno por consulta", second, f.currentSocket().localPort)
        assertTrue(latch.await(20, TimeUnit.SECONDS))
    }
}
