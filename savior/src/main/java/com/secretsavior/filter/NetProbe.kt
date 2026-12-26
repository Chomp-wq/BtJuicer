package com.secretsavior.filter

import com.secretsavior.vpn.DnsPacket
import java.io.Closeable
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.net.SocketTimeoutException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.ThreadLocalRandom
import java.util.concurrent.TimeUnit

/**
 * Mira qué deja pasar una red, sin depender de su DNS: todo va a direcciones fijas. Se hace sólo
 * cuando algo no cuadra, así que se pregunta todo a la vez y en [timeoutMs] se responde con lo que
 * haya llegado. Sin Android: quien la usa ata los sockets a la red ([bind], [bindUdp]).
 */
class NetProbe(
    private val bind: (Socket) -> Unit,
    private val bindUdp: (DatagramSocket) -> Unit,
    /** Conecta por TLS comprobando que el certificado es del nombre dado; lanza si no. */
    private val tls: (address: InetSocketAddress, host: String, protect: (Socket) -> Unit) -> Closeable,
    private val timeoutMs: Long = 3_000,
    /** Dónde está cada servicio; las pruebas lo cambian. */
    private val at: (ip: String, port: Int) -> InetSocketAddress = { ip, port -> InetSocketAddress(ip, port) },
) {

    /**
     * [linkDns]: los DNS de la propia red. Android busca con ellos el nombre del proveedor, así
     * que si no lo resuelven el proveedor no sirve aunque su 853 conteste. [system]: resolver algo
     * con el DNS privado ya puesto, o null si no lo está. [vpnDns]: a quién pregunta la reserva.
     */
    fun run(linkDns: List<InetSocketAddress>, vpnDns: List<InetSocketAddress>, system: (() -> Boolean)?): Probe {
        val open = ConcurrentHashMap.newKeySet<Closeable>()
        val accepts = ConcurrentHashMap.newKeySet<Provider>()
        val named = ConcurrentHashMap.newKeySet<Provider>()
        val seen = ConcurrentHashMap.newKeySet<String>()

        val tasks = ArrayList<() -> Unit>()
        for (p in Provider.entries) {
            for (ip in p.v4 + p.v6.take(1)) tasks += {
                tls(at(ip, 853), p.host) { open += it; bind(it) }.close()
                accepts += p
            }
            if (linkDns.isEmpty()) named += p
            else tasks += { if (resolves(linkDns, p.host, open)) named += p }
            tasks += {
                Socket().use {
                    open += it
                    bind(it)
                    it.connect(at(p.v4.first(), 443), timeoutMs.toInt())
                    seen += "https"
                }
            }
        }
        tasks += { if (resolves(vpnDns, Provider.DEFAULT.host, open)) seen += "dns53" }
        if (system != null) tasks += { if (system()) seen += "system" }

        val left = CountDownLatch(tasks.size)
        for (t in tasks) {
            Thread({
                try {
                    t()
                } catch (e: Throwable) {
                    // no pasa: es justo lo que se quería saber
                } finally {
                    left.countDown()
                }
            }, "savior-probe").apply { isDaemon = true }.start()
        }
        left.await(timeoutMs, TimeUnit.MILLISECONDS)
        // Cerrar los sockets despierta a los hilos que sigan esperando: no queda nada detrás.
        for (c in open) try { c.close() } catch (e: Exception) { }
        // La reserva también sabe ir por DoT cuando el 53 está cerrado (DnsForwarder.enterDot).
        val spare = "dns53" in seen || Provider.CLOUDFLARE in accepts || Provider.CLEANBROWSING in accepts
        return Probe("system" in seen, accepts intersect named, spare, "https" in seen)
    }

    /** ¿Alguno de [servers] da una dirección de verdad para [name]? Dos envíos, por si se pierde uno. */
    private fun resolves(servers: List<InetSocketAddress>, name: String, open: MutableSet<Closeable>): Boolean {
        val query = DnsPacket.query(name, DnsPacket.TYPE_A)
        val id = ThreadLocalRandom.current().nextInt(0x10000)
        query[0] = (id shr 8).toByte()
        query[1] = id.toByte()
        val question = DnsPacket.parseQuestion(query) ?: return false
        DatagramSocket().use { s ->
            open += s
            bindUdp(s)
            s.soTimeout = (timeoutMs / 3).toInt().coerceAtLeast(1)
            val buf = ByteArray(1500)
            repeat(2) {
                for (a in servers) try { s.send(DatagramPacket(query, query.size, a)) } catch (e: Exception) { }
                try {
                    while (true) {
                        val p = DatagramPacket(buf, buf.size)
                        s.receive(p)
                        val r = buf.copyOf(p.length)
                        if (r.size < 12 || r[0] != query[0] || r[1] != query[1]) continue
                        if (DnsPacket.questionKey(r) != DnsPacket.questionKey(query)) continue
                        // Un bloqueo contesta 0.0.0.0, «no existe» o vacío: eso no es resolver.
                        val answer = DnsPacket.retarget(query, question, r) ?: continue
                        if (answer.size > question.end && answer.takeLast(4).any { it != 0.toByte() }) return true
                    }
                } catch (e: SocketTimeoutException) {
                    // otra vuelta
                }
            }
        }
        return false
    }
}
