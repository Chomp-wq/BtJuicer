package com.secretsavior.filter

import com.secretsavior.Srv
import com.secretsavior.filter.Provider.ADGUARD
import com.secretsavior.filter.Provider.CLEANBROWSING
import com.secretsavior.filter.Provider.CLOUDFLARE
import com.secretsavior.vpn.TlsDotTransport
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.Closeable
import java.io.File
import java.io.IOException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.security.KeyStore
import java.util.concurrent.CopyOnWriteArrayList
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext

/** Contra servidores locales de verdad: la dirección de cada proveedor se cambia por la de uno de ellos. */
class NetProbeTest {

    private val lo = InetAddress.getLoopbackAddress()
    private val closeables = CopyOnWriteArrayList<AutoCloseable>()

    @After
    fun tearDown() = closeables.forEach { runCatching { it.close() } }

    private fun <T : AutoCloseable> T.kept(): T = also { closeables += it }

    /** Acepta la conexión y se calla: una red que se traga el 853 después de dejarlo conectar. */
    private fun mute() = ServerSocket(0, 50, lo).kept().also { s ->
        Thread { runCatching { while (true) s.accept().kept() } }.apply { isDaemon = true }.start()
    }

    private val closedPort = ServerSocket(0, 1, lo).use { it.localPort } // nadie escucha: rechazo inmediato

    private fun here(port: Int) = InetSocketAddress(lo, port)

    /** TLS de mentira: sólo contestan [open]. */
    private fun dial(vararg open: Provider) = { _: InetSocketAddress, host: String, _: (Socket) -> Unit ->
        if (open.none { it.host == host }) throw IOException("bloqueado")
        Closeable { }
    }

    private val realTls = { a: InetSocketAddress, host: String, protect: (Socket) -> Unit ->
        TlsDotTransport.tls(protect)(TlsDotTransport.Target(a, host))
    }

    private fun probe(
        tls: (InetSocketAddress, String, (Socket) -> Unit) -> Closeable, dot: Int = closedPort, https: Int = closedPort, timeoutMs: Long = 1_500,
    ) = NetProbe({}, {}, tls, timeoutMs) { _, port -> here(if (port == 853) dot else https) }

    private fun probeThreads() = Thread.getAllStackTraces().keys.count { it.name == "savior-probe" && it.isAlive }

    private fun quiet() {
        val end = System.nanoTime() + 5_000_000_000
        while (probeThreads() > 0 && System.nanoTime() < end) Thread.sleep(10)
        assertEquals("hilos de la prueba sin terminar", 0, probeThreads())
    }

    @Test
    fun aServerThatNeverAnswersCannotHoldTheTestPastItsLimit() {
        val dns = Srv(silent = true).kept()
        val t0 = System.nanoTime()
        val r = probe(realTls, dot = mute().localPort, timeoutMs = 1_000).run(listOf(dns.address), listOf(dns.address)) { Thread.sleep(60_000); true }
        val ms = (System.nanoTime() - t0) / 1_000_000
        println("prueba de red con todo mudo y tope de 1000 ms: $ms ms")
        assertEquals(Probe(), r)
        assertTrue("$ms ms", ms in 900..2_500)
        // Los que esperaban en un socket se van solos; sólo queda el de «system», que duerme a propósito.
        Thread.sleep(500)
        assertEquals(1, probeThreads())
        Thread.getAllStackTraces().keys.filter { it.name == "savior-probe" }.forEach { it.interrupt() }
        quiet()
    }

    @Test
    fun whatIsClosedIsKnownAtOnce() {
        val dns = Srv().kept()
        val t0 = System.nanoTime()
        val r = probe(realTls, timeoutMs = 10_000).run(listOf(dns.address), listOf(dns.address), null)
        val ms = (System.nanoTime() - t0) / 1_000_000
        assertEquals(Probe(dns53 = true), r)
        assertTrue("no agota el tope: $ms ms", ms < 5_000)
        quiet()
    }

    @Test
    fun aProviderNeedsItsPortAndItsName() {
        val dns = Srv().kept()
        val seen = probe(dial(ADGUARD, CLEANBROWSING)).run(listOf(dns.address), listOf(dns.address), { true })
        assertEquals(setOf(ADGUARD, CLEANBROWSING), seen.usable)
        assertTrue(seen.system)
        assertTrue(CLOUDFLARE.host in dns.names) // se preguntó por él aunque su puerto esté cerrado

        // La red contesta 0.0.0.0 a todo: Android no podría encontrar al proveedor.
        val lying = Srv().kept().apply { ip = byteArrayOf(0, 0, 0, 0) }
        assertEquals(emptySet<Provider>(), probe(dial(ADGUARD)).run(listOf(lying.address), listOf(lying.address), null).usable)
        // No se sabe qué DNS tiene la red: no se inventa un bloqueo.
        assertEquals(setOf(ADGUARD), probe(dial(ADGUARD)).run(emptyList(), listOf(dns.address), null).usable)
    }

    @Test
    fun plainInternetIsSeenEvenIfEveryDnsIsBlocked() {
        val refused = Srv(servfail = true, rcode = 5).kept()
        val r = probe(dial(), https = mute().localPort).run(listOf(refused.address), listOf(refused.address), null)
        assertEquals(Probe(https = true), r)
        assertTrue(r.internet)
        assertFalse(Probe().internet)
    }

    @Test
    fun someoneAnsweringWithAFakeCertificateDoesNotCount() {
        val store = File.createTempFile("savior", ".p12").apply { delete() }
        try {
            val keytool = File(System.getProperty("java.home"), "bin/keytool").path
            val made = ProcessBuilder(
                keytool, "-genkeypair", "-alias", "a", "-keyalg", "RSA", "-storetype", "PKCS12", "-keystore", store.path,
                "-storepass", "secreto", "-dname", "CN=${CLOUDFLARE.host}", "-ext", "san=dns:${CLOUDFLARE.host}",
            ).redirectErrorStream(true).start().waitFor()
            assertEquals(0, made)
            val keys = KeyStore.getInstance("PKCS12").apply { store.inputStream().use { load(it, "secreto".toCharArray()) } }
            val km = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm()).apply { init(keys, "secreto".toCharArray()) }
            val server = SSLContext.getInstance("TLS").apply { init(km.keyManagers, null, null) }
                .serverSocketFactory.createServerSocket(0, 50, lo).kept()
            Thread {
                runCatching { while (true) server.accept().let { s -> Thread { runCatching { s.getInputStream().read() } }.apply { isDaemon = true }.start() } }
            }.apply { isDaemon = true }.start()
            val dns = Srv().kept()
            assertEquals(emptySet<Provider>(), probe(realTls, dot = server.localPort, timeoutMs = 5_000).run(listOf(dns.address), listOf(dns.address), null).usable)
        } finally {
            store.delete()
        }
    }
}
