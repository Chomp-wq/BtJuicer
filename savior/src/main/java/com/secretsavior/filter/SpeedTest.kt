package com.secretsavior.filter

import com.secretsavior.vpn.DnsPacket
import com.secretsavior.vpn.DotFraming
import java.io.DataInputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket

/**
 * Lo que tarda en abrirse un sitio nuevo: [answer], en saber su dirección; [reach], en llegar al
 * servidor que le tocó. Lo segundo también depende del filtro: las CDN dan un servidor u otro según
 * quién pregunte. En ms, y null si no se pudo medir.
 */
data class Speed(val answer: Int?, val reach: Int?) {
    val total: Int? get() = if (answer == null || reach == null) null else answer + reach
}

/** Mide, uno detrás de otro para que no se estorben. Sin Android: quien la usa ata los sockets a la red. */
class SpeedTest(
    private val bind: (Socket) -> Unit,
    private val bindUdp: (DatagramSocket) -> Unit,
    private val tls: (address: InetSocketAddress, host: String, protect: (Socket) -> Unit) -> Socket,
    private val timeoutMs: Int = 2_500,
    /** Dónde está cada servicio; las pruebas lo cambian. */
    private val at: (ip: String, port: Int) -> InetSocketAddress = { ip, port -> InetSocketAddress(ip, port) },
) {

    /** [p], por TLS: así se sabe que contesta él y no alguien que se queda con el 53. */
    fun provider(p: Provider): Speed {
        for (ip in p.v4) try {
            tls(at(ip, 853), p.host, bind).use { s ->
                s.soTimeout = timeoutMs
                val input = DataInputStream(s.getInputStream())
                return measure { q ->
                    s.getOutputStream().run { write(DotFraming.frame(q)); flush() }
                    ByteArray(input.readUnsignedShort()).also(input::readFully)
                }
            }
        } catch (e: Exception) {
            // por la otra dirección
        }
        return Speed(null, null)
    }

    /** El DNS de la propia red: cómo iría sin filtro. */
    fun network(dns: List<InetSocketAddress>): Speed {
        for (server in dns) try {
            DatagramSocket().use { s ->
                bindUdp(s)
                s.soTimeout = timeoutMs
                val buf = ByteArray(4096)
                return measure { q ->
                    s.send(DatagramPacket(q, q.size, server))
                    val r = DatagramPacket(buf, buf.size)
                    do s.receive(r) while (r.length < 12 || buf[1] != q[1]) // una tardía es de otra pregunta
                    buf.copyOf(r.length)
                }
            }
        } catch (e: Exception) {
            // por el siguiente
        }
        return Speed(null, null)
    }

    /** Dos vueltas: en la primera el resolutor puede estar buscándolo él, y eso lo paga uno de muchos. */
    private fun measure(ask: (ByteArray) -> ByteArray): Speed {
        val answers = ArrayList<Int>()
        val servers = ArrayList<InetAddress>()
        for ((i, name) in SITES.withIndex()) {
            val q = DnsPacket.query(name, DnsPacket.TYPE_A).also { it[1] = (i + 1).toByte() }
            var best = Int.MAX_VALUE
            var last = ByteArray(0)
            repeat(2) {
                val t = System.nanoTime()
                last = ask(q)
                best = minOf(best, msSince(t))
            }
            answers += best
            address(q, last)?.let { servers += it }
        }
        val reached = servers.mapNotNull { a ->
            try {
                Socket().use { s ->
                    bind(s)
                    val t = System.nanoTime()
                    s.connect(at(a.hostAddress!!, 443), timeoutMs)
                    msSince(t)
                }
            } catch (e: Exception) {
                null
            }
        }
        return Speed(median(answers), median(reached))
    }

    private fun address(q: ByteArray, r: ByteArray): InetAddress? {
        if (!DnsPacket.givesAddress(q, r)) return null
        val end = DnsPacket.parseQuestion(q)!!.end
        // Detrás de la pregunta va un registro: 12 bytes de cabecera y la dirección (ver retarget).
        return InetAddress.getByAddress(DnsPacket.retarget(q, DnsPacket.parseQuestion(q)!!, r)!!.copyOfRange(end + 12, end + 16))
    }

    private fun msSince(t: Long) = ((System.nanoTime() - t) / 1_000_000).toInt()

    companion object {
        /** Los que más se abren en un teléfono; casi todos tienen servidores en México. */
        val SITES = listOf("i.instagram.com", "scontent.cdninstagram.com", "www.facebook.com", "i.ytimg.com", "www.google.com", "www.tiktok.com", "web.whatsapp.com")

        internal fun median(v: List<Int>): Int? = if (v.isEmpty()) null else v.sorted()[v.size / 2]
    }
}

/** Qué decirle al usuario con lo medido. */
sealed interface SpeedVerdict {
    data object NoNetwork : SpeedVerdict

    /** El filtro de ahora no contesta aquí y otro sí, o no lo hace ninguno ([better] null). */
    data class Down(val better: Provider?) : SpeedVerdict

    /** [better] abre los sitios [gain] ms antes que el de ahora. */
    data class Switch(val better: Provider, val gain: Int) : SpeedVerdict

    /**
     * El de ahora es el mejor o casi. [extra]: lo que añade frente a no llevar filtro (null = no se
     * sabe). [slowNetwork]: todo tarda mucho, y el filtro tiene poco que ver.
     */
    data class Keep(val extra: Int?, val slowNetwork: Boolean) : SpeedVerdict

    companion object {
        /** Por menos no se nota, y cambia de una medida a otra. */
        private const val WORTH_MS = 25

        /** Si sin filtro ya tarda esto en cada sitio, la red va lenta. */
        private const val SLOW_MS = 300

        fun of(now: Provider, filters: Map<Provider, Speed>, plain: Speed): SpeedVerdict {
            if (plain.answer == null && filters.values.all { it.answer == null }) return NoNetwork
            val best = filters.entries.filter { it.value.total != null }.minByOrNull { it.value.total!! }
            val mine = filters[now]?.total ?: return Down(best?.key)
            val theirs = best!!.value.total!!
            if (best.key != now && mine - theirs >= maxOf(WORTH_MS, mine / 5)) return Switch(best.key, mine - theirs)
            val extra = plain.total?.let { maxOf(0, mine - it) }
            return Keep(extra, slowNetwork = extra != null && plain.total!! >= SLOW_MS && extra <= plain.total!! / 5)
        }
    }
}
