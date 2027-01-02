package com.secretsavior

import com.secretsavior.vpn.DnsCache
import com.secretsavior.vpn.DnsForwarder
import com.secretsavior.vpn.DotFraming
import com.secretsavior.vpn.DotTransport
import com.secretsavior.vpn.TlsDotTransport
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.DataInputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/** Una red que se queda con el 53 y contesta ella, sin filtrar: ver [DnsForwarder.Canary]. */
class InterceptTest {

    private val closeables = CopyOnWriteArrayList<AutoCloseable>()

    @After
    fun tearDown() = closeables.forEach { runCatching { it.close() } }

    private val name = "prueba.example"
    private val zero = ByteArray(4)

    /** Quien está en el 53: el de verdad bloquea [name]; el que se mete en medio da una dirección a todo. */
    private fun udp(honest: Boolean, silent: Boolean = false) = Srv(silent = silent).also {
        closeables += it
        if (honest) it.ipFor = { n -> zero.takeIf { n == name } }
    }

    private val lo = InetAddress.getLoopbackAddress()
    private lateinit var dot: FakeDot

    private fun fwd(s: Srv, silentDot: Boolean = false, dotBlocks: Boolean = true, giveUp: Long = 4_000, stallQueries: Int = 6) = DnsForwarder(
        listOf(s.address), emptyList(), protect = {}, cache = DnsCache(), giveUpAfterMs = giveUp, stallQueries = stallQueries,
        dot = { m -> FakeDot(m, silent = silentDot, ipFor = { n -> zero.takeIf { dotBlocks && n == name } }).also { dot = it; closeables += it } },
        canary = DnsForwarder.Canary(name, listOf(s.address), InetSocketAddress(lo, 853)),
    ).also { closeables += it }

    private fun waitFor(what: String, timeoutMs: Long = 20_000, cond: () -> Boolean) {
        val end = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs)
        while (!cond() && System.nanoTime() < end) Thread.sleep(10)
        assertTrue("$what no se cumplió a tiempo", cond())
    }

    private fun ask(f: DnsForwarder, name: String): Pair<ByteArray?, Long> {
        val latch = CountDownLatch(1)
        var r: ByteArray? = null
        val t0 = System.nanoTime()
        f.query(dnsQuery(name, 99)) { r = it; latch.countDown() }
        assertTrue(latch.await(20, TimeUnit.SECONDS))
        return r to (System.nanoTime() - t0) / 1_000_000
    }

    @Test
    fun whereSomeoneElseAnswersEverythingGoesOverTls() {
        val s = udp(honest = false)
        val f = fwd(s)
        waitFor("notarlo") { f.intercepted }
        assertTrue(f.usingDot)
        val before = s.received.get()
        assertEquals("9.9.9.9", ipOfAnswer(ask(f, "sitio.example").first!!))
        assertEquals("por el 53 no se le pregunta nada más", before, s.received.get())
        assertFalse(f.tampered)
    }

    @Test
    fun whatItAnsweredBeforeIsNotKept() {
        val s = udp(honest = false)
        s.delayMs = 300 // la consulta de la app sale antes de saber quién contesta
        val f = fwd(s)
        val first = ask(f, "sitio.example").first!!
        waitFor("notarlo") { f.intercepted }
        assertEquals("9.9.9.9", ipOfAnswer(ask(f, "sitio.example").first!!))
        println("la primera consulta, antes de saberlo: ${ipOfAnswer(first)}")
    }

    @Test
    fun withTheRealOneNothingChanges() {
        val s = udp(honest = true)
        val f = fwd(s)
        waitFor("la comprobación") { name in s.names }
        assertEquals("1.1.1.1", ipOfAnswer(ask(f, "sitio.example").first!!))
        Thread.sleep(300)
        assertFalse(f.intercepted)
        assertFalse(f.usingDot)
        assertEquals("ni una consulta por TLS", 0, dot.sent.get())
        assertEquals("se comprueba una vez", 1, s.names.count { it == name })
    }

    @Test
    fun ifTheNetworkDoesNotAllowTlsEitherItKeepsWorkingAndSaysSo() {
        val s = udp(honest = false)
        val f = fwd(s, silentDot = true)
        waitFor("darse por vencido con el TLS") { f.tampered }
        assertFalse(f.intercepted)
        assertEquals("1.1.1.1", ipOfAnswer(ask(f, "sitio.example").first!!))
    }

    @Test
    fun aTestNameThatIsNoLongerBlockedProvesNothing() {
        val s = udp(honest = false)
        val f = fwd(s, dotBlocks = false)
        waitFor("preguntar por TLS") { dot.sent.get() == 1 }
        Thread.sleep(300)
        assertFalse(f.intercepted)
        assertFalse(f.tampered)
        assertEquals("1.1.1.1", ipOfAnswer(ask(f, "sitio.example").first!!))
    }

    @Test
    fun startedWithoutNetworkItIsCheckedAsSoonAsSomethingAnswers() {
        val s = udp(honest = false, silent = true)
        val f = fwd(s)
        waitFor("rendirse") { s.names.count { it == name } == DnsForwarder.ASK_TIMES }
        Thread.sleep(DnsForwarder.INSIST_MS + 300)
        assertFalse(f.intercepted)
        s.silent = false
        ask(f, "sitio.example")
        waitFor("notarlo al volver la red", 2_000) { f.intercepted }
    }

    @Test
    fun withoutCoverageItDoesNotGoBackToTheOneInTheMiddle() {
        val s = udp(honest = false)
        val f = fwd(s, giveUp = 300, stallQueries = 3)
        waitFor("notarlo") { f.intercepted }
        s.silent = true
        dot.silent = true
        repeat(4) {
            val done = CountDownLatch(3)
            repeat(3) { i -> f.query(dnsQuery("a$it$i.example", i + 1)) { done.countDown() } }
            assertTrue(done.await(20, TimeUnit.SECONDS))
        }
        waitFor("los atascos") { f.stallRecoveries >= 3 }
        assertTrue("sigue sin fiarse", f.intercepted)
        assertTrue("abre otra conexión", dot.disconnects.get() >= 1)
        dot.silent = false
        assertEquals("9.9.9.9", ipOfAnswer(ask(f, "vuelve.example").first!!))
    }

    @Test
    fun ifTlsStopsWorkingInThatNetworkTheInternetComesBack() {
        val s = udp(honest = false)
        val f = fwd(s, giveUp = 300, stallQueries = 3)
        waitFor("notarlo") { f.intercepted }
        dot.silent = true // el 53 sí contesta
        val end = System.nanoTime() + TimeUnit.SECONDS.toNanos(20)
        var i = 0
        while (!f.tampered && System.nanoTime() < end) {
            f.query(dnsQuery("b${i++}.example", 1)) { }
            Thread.sleep(50)
        }
        assertTrue(f.tampered)
        assertEquals("1.1.1.1", ipOfAnswer(ask(f, "sitio.example").first!!))
    }

    @Test
    fun anotherNetworkIsCheckedAgain() {
        val s = udp(honest = false)
        val f = fwd(s)
        waitFor("notarlo") { f.intercepted }
        s.ipFor = { n -> zero.takeIf { n == name } } // la nueva no se mete
        val before = s.names.count { it == name }
        f.onNetworkChanged()
        assertFalse(f.intercepted)
        waitFor("comprobarla") { s.names.count { it == name } > before }
        assertEquals("1.1.1.1", ipOfAnswer(ask(f, "sitio.example").first!!))
        assertFalse(f.intercepted)
    }

    // --- La conexión TLS que muere sin avisar -----------------------------------------------

    /** Por la primera conexión contesta [answers] mensajes y luego se calla sin cerrarla; por las demás, siempre. */
    private inner class ForgetfulServer(private val answers: Int) : AutoCloseable {
        val server = ServerSocket(0, 5, lo)
        val address = InetSocketAddress(lo, server.localPort)
        val connections = AtomicInteger()

        init {
            Thread {
                while (!server.isClosed) {
                    val s = try { server.accept() } catch (e: Exception) { break }
                    closeables += s
                    val first = connections.incrementAndGet() == 1
                    Thread {
                        runCatching {
                            val input = DataInputStream(s.getInputStream())
                            var n = 0
                            while (true) {
                                val msg = ByteArray(input.readUnsignedShort()).also { input.readFully(it) }
                                if (first && n++ >= answers) continue
                                msg[2] = (msg[2].toInt() or 0x80).toByte()
                                s.getOutputStream().run { write(DotFraming.frame(msg)); flush() }
                            }
                        }
                    }.apply { isDaemon = true; start() }
                }
            }.apply { isDaemon = true; start() }
        }

        override fun close() = server.close()
    }

    @Test
    fun aTlsConnectionThatDiesSilentlyIsReplacedInASecondOrTwo() {
        val s = udp(honest = false)
        val t = ForgetfulServer(answers = 2).also { closeables += it } // la comprobación y una más
        val f = DnsForwarder(
            listOf(s.address), emptyList(), protect = {}, cache = null,
            dot = { m: (ByteArray, InetSocketAddress) -> Unit ->
                TlsDotTransport(listOf(TlsDotTransport.Target(t.address, "x")), { a -> Socket().also { it.connect(a.address, 1_000) } }, m) as DotTransport
            },
            canary = DnsForwarder.Canary(name, listOf(s.address), t.address),
        ).also { closeables += it }
        waitFor("notarlo") { f.intercepted }
        assertNotNull(ask(f, "viva.example").first)
        val (r, ms) = ask(f, "muerta.example")
        println("conexión TLS muerta en silencio: contestada en $ms ms")
        assertNotNull("se quedó sin respuesta", r)
        assertEquals(2, t.connections.get())
        assertTrue("$ms ms", ms < 3_000)
    }

    @Test
    fun withoutATestNameNothingIsAsked() {
        val s = udp(honest = false)
        val f = DnsForwarder(listOf(s.address), emptyList(), protect = {}, dot = { m -> FakeDot(m).also { closeables += it } }).also { closeables += it }
        Thread.sleep(200)
        assertEquals(0, s.received.get())
        assertFalse(f.intercepted)
        s.silent = true
        assertNull(ask(f, "sitio.example").first)
    }
}
