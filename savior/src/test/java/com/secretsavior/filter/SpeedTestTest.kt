package com.secretsavior.filter

import com.secretsavior.Srv
import com.secretsavior.filter.Provider.ADGUARD
import com.secretsavior.filter.Provider.CLEANBROWSING
import com.secretsavior.filter.Provider.CLOUDFLARE
import com.secretsavior.ui.speedText
import com.secretsavior.vpn.DotFraming
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.DataInputStream
import java.io.IOException
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.CopyOnWriteArrayList

class SpeedTestTest {

    private val lo = InetAddress.getLoopbackAddress()
    private val closeables = CopyOnWriteArrayList<AutoCloseable>()

    @After
    fun tearDown() = closeables.forEach { runCatching { it.close() } }

    private fun <T : AutoCloseable> T.kept(): T = also { closeables += it }

    /** Un resolutor cifrado (sin el TLS) que pasa cada consulta a [dns]. */
    private fun overTcp(dns: Srv) = ServerSocket(0, 5, lo).kept().also { server ->
        Thread {
            runCatching {
                while (true) {
                    val s = server.accept().kept()
                    Thread {
                        runCatching {
                            val input = DataInputStream(s.getInputStream())
                            DatagramSocket().use { u ->
                                val buf = ByteArray(1500)
                                while (true) {
                                    val q = ByteArray(input.readUnsignedShort()).also(input::readFully)
                                    u.send(DatagramPacket(q, q.size, dns.address))
                                    val r = DatagramPacket(buf, buf.size).also(u::receive)
                                    s.getOutputStream().run { write(DotFraming.frame(buf.copyOf(r.length))); flush() }
                                }
                            }
                        }
                    }.apply { isDaemon = true }.start()
                }
            }
        }.apply { isDaemon = true }.start()
    }

    private val site = ServerSocket(0, 50, lo).kept()
    private val closed = ServerSocket(0, 1, lo).use { it.localPort }

    private fun test(dot: Int, sites: Int = site.localPort) = SpeedTest(
        {}, {}, { a, _, _ -> Socket().also { it.connect(a, 1_000) } }, 1_000,
    ) { _, port -> InetSocketAddress(lo, if (port == 853) dot else sites) }

    @Test
    fun itMeasuresTheAnswerAndTheWayToTheSite() {
        val dns = Srv(delayMs = 40).kept()
        val s = test(overTcp(dns).localPort).provider(CLOUDFLARE)
        println("medido con un resolutor a 40 ms: $s")
        assertTrue("$s", s.answer!! in 40..200)
        assertTrue("$s", s.reach!! in 0..100)
        assertEquals("dos vueltas a cada sitio", SpeedTest.SITES.size * 2, dns.received.get())
        val plain = test(closed).network(listOf(dns.address))
        assertTrue("$plain", plain.answer!! in 40..200)
    }

    @Test
    fun whatDoesNotAnswerIsNotANumber() {
        assertEquals(Speed(null, null), test(closed).provider(CLOUDFLARE))
        assertEquals(Speed(null, null), test(closed).network(listOf(Srv(silent = true).kept().address)))
        assertEquals(Speed(null, null), test(closed).network(emptyList()))
        // Contesta, pero con bloqueos: no hay sitio al que ir.
        val lying = Srv().kept().apply { ip = ByteArray(4) }
        val s = test(closed).network(listOf(lying.address))
        assertTrue(s.answer != null)
        assertNull(s.reach)
        assertNull(s.total)
    }

    @Test
    fun aServerThatHangsUpIsNotAnError() {
        val t = SpeedTest({}, {}, { _, _, _ -> throw IOException("cortado") }, 500)
        assertEquals(Speed(null, null), t.provider(ADGUARD))
    }

    private val none = Speed(null, null)
    private fun of(ms: Int) = Speed(ms / 2, ms - ms / 2)
    private fun verdict(cf: Speed, cb: Speed, ag: Speed, plain: Speed, now: Provider = CLOUDFLARE) =
        SpeedVerdict.of(now, mapOf(CLOUDFLARE to cf, CLEANBROWSING to cb, ADGUARD to ag), plain)

    @Test
    fun itOnlyRecommendsAChangeThatIsWorthIt() {
        assertEquals(SpeedVerdict.Switch(ADGUARD, 60), verdict(of(160), of(300), of(100), of(90)))
        assertEquals("20 ms no se notan", SpeedVerdict.Keep(40, false), verdict(of(120), of(300), of(100), of(80)))
        assertEquals("30 de 400 tampoco", SpeedVerdict.Keep(20, true), verdict(of(400), none, of(370), of(380)))
        assertEquals("más rápido que sin filtro", SpeedVerdict.Keep(0, false), verdict(of(80), none, none, of(120)))
        assertEquals("lento, pero por el filtro: no se culpa a la red", SpeedVerdict.Keep(200, false), verdict(of(520), none, none, of(320)))
    }

    @Test
    fun withoutMeasuresItDoesNotInventThem() {
        assertEquals(SpeedVerdict.NoNetwork, verdict(none, none, none, none))
        assertEquals(SpeedVerdict.Down(ADGUARD), verdict(none, of(300), of(100), of(90)))
        assertEquals(SpeedVerdict.Down(null), verdict(none, none, none, of(90)))
        assertEquals("sin el DNS de la red no se puede comparar", SpeedVerdict.Keep(null, false), verdict(of(900), none, none, none))
    }

    @Test
    fun everyVerdictHasItsSentence() {
        val all = listOf(
            SpeedVerdict.NoNetwork, SpeedVerdict.Down(null), SpeedVerdict.Down(ADGUARD), SpeedVerdict.Switch(ADGUARD, 60),
            SpeedVerdict.Keep(null, false), SpeedVerdict.Keep(5, false), SpeedVerdict.Keep(40, false), SpeedVerdict.Keep(10, true),
        ).map(::speedText)
        assertEquals(all.size, all.toSet().size)
        assertTrue(all.all { it.isNotBlank() })
    }
}
