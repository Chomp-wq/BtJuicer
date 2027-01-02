package com.secretsavior.vpn

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.Process
import android.system.OsConstants
import android.provider.Settings
import android.util.Log
import com.secretsavior.MainActivity
import com.secretsavior.data.Store
import com.secretsavior.filter.FilterKeeper
import com.secretsavior.filter.Provider
import com.secretsavior.filter.SystemDns
import com.secretsavior.guard.Notice
import com.secretsavior.guard.Status
import com.secretsavior.guard.Watchdog
import com.secretsavior.guard.safely
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.net.Inet4Address
import java.net.InetSocketAddress
import java.util.concurrent.ScheduledThreadPoolExecutor
import java.util.concurrent.TimeUnit

/**
 * Filtro DNS local, de reserva: lo normal es el DNS privado de Android (ver [FilterKeeper], que
 * decide cuándo toca cada uno). No es una VPN de verdad: ningún dato viaja por un servidor ajeno.
 * Sólo declara un "servidor DNS" falso dentro de la subred del túnel y enruta esa subred; el resto
 * del tráfico sale por la red de siempre.
 *
 * Cada consulta que llega al túnel pasa por [DnsFilter]. Si el nombre está bloqueado se contesta
 * con 0.0.0.0; si no, se reenvía a un resolutor con filtro familiar.
 */
class SaviorVpnService : VpnService() {

    @Volatile
    private var tun: ParcelFileDescriptor? = null
    private var reader: Thread? = null
    @Volatile
    private var forwarder: DnsForwarder? = null
    private val writeLock = Any()

    /** Como mucho una petición de revalidación por minuto: no es para martillear al sistema. */
    private val revalidateGate = MinGap(REVALIDATE_GAP_MS)

    /** Los bytes de la dirección del "servidor DNS" de este túnel (la subred se elige al arrancar). */
    @Volatile
    private var dnsBytes = Subnets.CANDIDATES.first().dnsBytes

    private val pipeline = DnsPipeline { forwarder }

    /** Barrido de conexiones DNS-sobre-TCP inactivas; el hilo sólo existe mientras las hay. */
    @Volatile
    private var sweeper: ScheduledThreadPoolExecutor? = null

    /** Se paró a propósito: no hay que volver a levantarlo. */
    @Volatile
    private var onPurpose = false

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        goForeground() // obligatorio también si no se va a quedar: Android lo exige tras startForegroundService
        // Con el DNS privado estricto puesto, el teléfono entero se quedaría sin DNS al levantar el
        // túnel: el sistema la arranca solo si está como «siempre activa», y eso no puede pasar.
        if (halted || SystemDns.isStrict(this)) {
            // Con esa acción sólo la arranca Android, por ser la «siempre activa».
            if (intent?.action == SERVICE_INTERFACE && !Status.isDeviceOwner(this)) {
                safely("VPN siempre activa") {
                    Store.setOldAlwaysOn(this, true)
                    // Android lo relee al arrancar: con esto el próximo reinicio ya sale limpio.
                    if (Status.hasSecureSettings(this)) Settings.Secure.putString(contentResolver, FilterKeeper.ALWAYS_ON, null)
                }
            }
            quit()
            return START_NOT_STICKY
        }
        onPurpose = false
        FilterKeeper.start(this)
        // Cada establish() nuevo corta TODAS las conexiones del teléfono: con el túnel en marcha
        // (vigilante, «siempre activo», el sistema reenviando el arranque) no se toca; ver start().
        start()
        return START_STICKY
    }

    /** Sin esto el sistema mata el proceso en cuanto la app se cierra o falta memoria. */
    private fun goForeground() {
        try {
            val n = Notice.build(this)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(Notice.ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            } else {
                startForeground(Notice.ID, n)
            }
        } catch (e: Throwable) {
            // Android puede negarlo desde segundo plano; el filtro funciona igual, con menos blindaje.
            Log.w(TAG, "sin primer plano", e)
        }
    }

    /** Al deslizar la app fuera de Recientes, algunos fabricantes matan el proceso: volver enseguida. */
    override fun onTaskRemoved(rootIntent: Intent?) {
        Watchdog.schedule(applicationContext, 1_000L)
        super.onTaskRemoved(rootIntent)
    }

    @Synchronized
    private fun start() {
        if (running) return
        DnsFilter.extra = Store.extraDomains(this)
        val subnet = chooseSubnet()
        // Con las direcciones IPv6 de los resolutores públicos; si el sistema las rechaza (algún
        // fabricante), un segundo intento sin ellas: el filtro por IPv4 es lo imprescindible.
        var established: ParcelFileDescriptor? = null
        for (withV6 in booleanArrayOf(true, false)) {
            established = try {
                buildTunnel(subnet, withV6).establish()
            } catch (e: Exception) {
                Log.w(TAG, "establish falló (v6=$withV6)", e)
                null
            }
            if (established != null) break
        }
        val pfd = established ?: run {
            stopSelf()
            return
        }
        val fwd = newForwarder()
        if (fwd == null) {
            // Un túnel sin reenviador se tragaría todas las consultas y el teléfono se quedaría sin
            // DNS con la VPN "activa". Mejor no levantarlo y reintentar más tarde.
            Log.w(TAG, "sin socket de reenvío")
            try {
                pfd.close()
            } catch (e: IOException) {
                // ya estaba cerrado
            }
            stopSelf()
            return
        }
        forwarder = fwd
        // La caché de Android para este túnel también empieza vacía: que lo de siempre ya esté pedido.
        fwd.warm(hot)
        dnsBytes = subnet.dnsBytes
        tun = pfd
        current = this
        reader = Thread({
            try {
                loop(pfd)
            } catch (t: Throwable) {
                Log.w(TAG, "bucle del túnel", t)
            }
            // Un lector muerto con el túnel en pie dejaría al teléfono sin DNS.
            if (tun === pfd) {
                teardown()
                stopSelf()
            }
        }, "savior-tun").also { it.start() }
        FilterKeeper.vpnChanged()
    }

    private fun newForwarder(): DnsForwarder? = try {
        val prio = { try { Process.setThreadPriority(Process.THREAD_PRIORITY_FOREGROUND) } catch (e: Exception) { } }
        val (first, second) = providers(this)
        DnsForwarder(
            dns(first), dns(second),
            protect = { protect(it) },
            protectTcp = { protect(it) },
            // El receptor es quien entrega cada respuesta: que no pierda la CPU frente a segundo plano.
            onThreadStart = prio,
            onStall = {
                if (revalidateGate.tryAcquire()) {
                    Store.note(this, "La red dejó de contestar")
                    FilterKeeper.revalidate()
                }
            },
            // UDP/53 bloqueado o interceptado en esta red: DNS sobre TLS a los mismos resolutores con filtro.
            dot = { onMessage ->
                TlsDotTransport(listOf(tls(first), tls(second)), TlsDotTransport.tls { protect(it) }, onMessage, prio)
            },
            canary = CANARY,
        )
    } catch (e: Throwable) {
        Log.w(TAG, "reenviador", e)
        null
    }

    /** El usuario eligió otro filtro: se cambia a quién se pregunta sin tocar el túnel, que cortaría las conexiones. */
    @Synchronized
    private fun swapForwarder() {
        val old = forwarder ?: return
        val new = newForwarder() ?: return
        forwarder = new
        new.warm(old.hottest())
        // Lo que ya está preguntado aún se contesta: cerrarlo ahora dejaría a esas apps esperando.
        Handler(Looper.getMainLooper()).postDelayed({ old.close() }, 5_000)
    }

    /**
     * Cierra el túnel ya. Tiene que ser lo primero: mientras exista, el sistema mantiene enlazado
     * el servicio y stopSelf() por sí solo no lo para.
     */
    @Synchronized
    private fun teardown() {
        if (current === this) current = null
        val pfd = tun
        tun = null // antes de cerrar: así el lector sabe que es a propósito
        reader?.interrupt()
        reader = null
        sweeper?.shutdownNow()
        sweeper = null
        forwarder?.let {
            hot = it.hottest()
            it.close()
        }
        forwarder = null
        try {
            pfd?.close()
        } catch (e: IOException) {
            // ya estaba cerrado
        }
    }

    private fun quit() {
        onPurpose = true
        // Siendo propietaria la quita ella; si no, sólo puede el usuario, y hay que decírselo. Sin el
        // túnel en pie Android contesta siempre que no.
        if (tun != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) safely("VPN siempre activa") {
            Store.setOldAlwaysOn(this, isAlwaysOn && !Status.isDeviceOwner(this))
        }
        teardown()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun buildTunnel(subnet: Subnets.Candidate, withV6: Boolean): Builder {
        val builder = Builder()
            .setSession("Secret Savior")
            .setMtu(1500)
            // Por defecto el descriptor del túnel es no bloqueante: read() devuelve 0 al
            // instante si no hay nada y el bucle lector giraría sin parar con un núcleo al 100 %.
            .setBlocking(true)
            .addAddress(subnet.address, 24)
            .addDnsServer(subnet.dns)
            .addRoute(subnet.network, 24)
            // Imprescindible. Este túnel sólo declara IPv4, y Android, ante una VPN sin nada de
            // una familia, da por hecho que no la soporta y BLOQUEA todo el tráfico de esa
            // familia: sin esta línea ninguna app del teléfono puede usar IPv6. En redes móviles
            // sólo IPv6 eso manda todo por la traducción a IPv4 (464XLAT), más lenta.
            .allowFamily(OsConstants.AF_INET)
            .allowFamily(OsConstants.AF_INET6)
            .setConfigureIntent(
                PendingIntent.getActivity(
                    this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE,
                ),
            )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) builder.setMetered(false)
        // DNS público por IP (DoH/DoT/DNS clásico): al túnel, donde se filtra o se rechaza.
        // Rutas sueltas, nunca por defecto: el resto del tráfico sigue su camino normal.
        // IPv6 necesita una dirección propia para poder declarar rutas: una ULA fija (RFC 4193,
        // no enrutable en internet) que no se usa para nada más. Sin ruta ni DNS v6 por defecto.
        if (withV6) builder.addAddress(TUN_ULA, 64)
        for (r in resolverTable.routes) {
            if (r.v6 && !withV6) continue
            try {
                builder.addRoute(r.inet, r.prefix)
            } catch (e: Exception) {
                Log.w(TAG, "ruta rechazada", e) // una ruta de más no vale un túnel caído
            }
        }
        excludeFromTunnel(builder)
        return builder
    }

    /**
     * Netflix (y en general cualquier app que compruebe si hay una VPN activa, como algunos
     * bancos) se niega a funcionar aunque ésta no toque su tráfico: sólo filtra DNS. Android no
     * distingue una VPN que reenvía todo de una que sólo captura DNS, así que la única forma de
     * que una app no la vea es que su tráfico no pase por el túnel en absoluto. Para las apps de
     * [EXCLUDED_APPS], DNS incluido, sale por la red real: el filtro de contenido no les llega,
     * pero ninguna de ellas es una vía de pornografía. Prime Video no necesita esto: no detecta
     * la VPN.
     *
     * Esta app también va fuera: lo que prueba [FilterKeeper] no pasa por aquí.
     */
    private fun excludeFromTunnel(builder: Builder) {
        for (pkg in EXCLUDED_APPS + packageName) {
            try {
                builder.addDisallowedApplication(pkg)
            } catch (e: PackageManager.NameNotFoundException) {
                // no está instalada: nada que excluir
            }
        }
    }

    /**
     * La subred del túnel no puede coincidir con la de la red real: con el túnel encima, el
     * teléfono dejaría de ver a su propio router (y sin él, sin Wi-Fi). Se elige una que no se
     * pise con ninguna red en uso; casi siempre es la de siempre.
     */
    private fun chooseSubnet(): Subnets.Candidate {
        val used = ArrayList<Pair<Int, Int>>()
        try {
            val cm = getSystemService(ConnectivityManager::class.java) ?: return Subnets.CANDIDATES.first()
            @Suppress("DEPRECATION")
            for (network in cm.allNetworks) {
                // Las VPN no cuentan: la nuestra de antes (si la hay) se sustituye, y otra se revoca.
                if (cm.getNetworkCapabilities(network)?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true) continue
                val lp = cm.getLinkProperties(network) ?: continue
                for (la in lp.linkAddresses) {
                    (la.address as? Inet4Address)?.let { used += Subnets.toInt(it.address) to la.prefixLength }
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    for (r in lp.routes) {
                        val d = r.destination
                        (d.address as? Inet4Address)?.let { used += Subnets.toInt(it.address) to d.prefixLength }
                    }
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "no se pudo mirar las redes", e)
        }
        return Subnets.pick(used)
    }

    private fun loop(pfd: ParcelFileDescriptor) {
        // Todas las conexiones del teléfono esperan a este hilo para resolver su DNS: no puede
        // perder la CPU frente a trabajo en segundo plano.
        try { Process.setThreadPriority(Process.THREAD_PRIORITY_FOREGROUND) } catch (e: Exception) { }
        val input = FileInputStream(pfd.fileDescriptor)
        val output = FileOutputStream(pfd.fileDescriptor)
        val tcp = TcpDns(
            send = { write(output, it) },
            resolve = { q, done -> pipeline.resolve(q, done) },
            schedule = { delay, task -> scheduleSweep(delay, task) },
        )
        val buf = ByteArray(32767)
        var ioErrors = 0
        try {
            while (!Thread.currentThread().isInterrupted) {
                val n = try {
                    input.read(buf).also { ioErrors = 0 }
                } catch (e: IOException) {
                    // Salir de aquí rehace la VPN y corta todas las conexiones del teléfono: un
                    // error suelto de lectura no lo justifica; sólo si persiste (descriptor muerto).
                    if (!TunnelRecovery.retryRead(tun !== pfd, ++ioErrors, MAX_IO_ERRORS)) throw e
                    Thread.sleep(IO_RETRY_MS)
                    continue
                }
                if (n < 0) break
                if (n > 0) {
                    try {
                        handle(buf, n, output, tcp)
                    } catch (e: Throwable) {
                        // Un paquete raro no puede tumbar el túnel: se rehace con un parón de
                        // todas las conexiones del teléfono (cada VPN nueva las corta).
                        Log.w(TAG, "paquete descartado", e)
                    }
                } else {
                    Thread.sleep(IDLE_MS) // por si acaso
                }
            }
        } catch (e: InterruptedException) {
            // teardown: salir
        } catch (e: IOException) {
            // el túnel se cerró: salir del bucle es lo correcto
        }
    }

    private fun scheduleSweep(delayMs: Long, task: Runnable) {
        if (tun == null) return
        val ex = sweeper ?: synchronized(this) {
            sweeper ?: ScheduledThreadPoolExecutor(1) { r -> Thread(r, "savior-tcp-sweep").apply { isDaemon = true } }
                .apply {
                    setKeepAliveTime(10, TimeUnit.SECONDS)
                    allowCoreThreadTimeOut(true)
                }.also { sweeper = it }
        }
        try {
            ex.schedule({ try { task.run() } catch (t: Throwable) { } }, delayMs, TimeUnit.MILLISECONDS)
        } catch (e: Exception) {
            // cerrándose el servicio
        }
    }

    /**
     * Al túnel sólo llegan paquetes para la dirección del "servidor DNS" propio y para las de
     * [resolverTable]. Primero una comprobación sin asignar nada (el 99 % de lo que se lee); sólo
     * lo que de verdad nos toca se analiza.
     */
    private fun handle(buf: ByteArray, n: Int, out: FileOutputStream, tcp: TcpDns) {
        val own: Boolean
        val captured: Boolean
        when ((buf[0].toInt() and 0xF0) shr 4) {
            4 -> {
                if (n < 28) return
                val dns = dnsBytes
                own = buf[16] == dns[0] && buf[17] == dns[1] && buf[18] == dns[2] && buf[19] == dns[3]
                captured = !own && resolverTable.containsV4(
                    ((buf[16].toInt() and 0xFF) shl 24) or ((buf[17].toInt() and 0xFF) shl 16) or
                        ((buf[18].toInt() and 0xFF) shl 8) or (buf[19].toInt() and 0xFF),
                )
            }
            6 -> {
                if (n < 48) return
                own = false
                captured = resolverTable.containsV6(Resolvers.long(buf, 24), Resolvers.long(buf, 32))
            }
            else -> return
        }
        if (!own && !captured) return
        val p = IpPacket.parse(buf, n) ?: return

        when (p.proto) {
            IpPacket.PROTO_UDP -> {
                if (p.l4Len < 8 || n < p.l4 + 8) return
                val port = IpPacket.u16(buf, p.l4 + 2)
                if (port != 53) {
                    // QUIC (443) o DNS-sobre-QUIC (853) a un resolutor público: "puerto inaccesible"
                    // y la app vuelve a TCP/DNS normal al instante. Al DNS propio no se contesta.
                    if (captured) IpPacket.icmpPortUnreachable(buf, n, p)?.let { write(out, it) }
                    return
                }
                val len = minOf(IpPacket.u16(buf, p.l4 + 4) - 8, n - p.l4 - 8)
                if (len <= 0) return
                val header = buf.copyOf(p.l4 + 8)
                val query = buf.copyOfRange(p.l4 + 8, p.l4 + 8 + len)
                pipeline.resolve(query) { reply ->
                    if (reply != null) write(out, IpPacket.udpReply(header, p, reply))
                }
            }

            IpPacket.PROTO_TCP -> {
                if (p.l4Len < 20 || n < p.l4 + 20) return
                // 53: un servidor DNS de verdad. 853 (DoT) y 443 (DoH) y todo lo demás: RST, para
                // que Android y los navegadores vuelvan al DNS normal sin esperar.
                if (IpPacket.u16(buf, p.l4 + 2) == 53) tcp.onPacket(buf, n, p)
                else IpPacket.tcpReset(buf, n, p)?.let { write(out, it) }
            }

            IpPacket.PROTO_ICMP, IpPacket.PROTO_ICMP6 ->
                IpPacket.icmpEchoReply(buf, n, p)?.let { write(out, it) }
        }
    }

    private fun write(out: FileOutputStream, packet: ByteArray) {
        synchronized(writeLock) {
            try {
                out.write(packet)
            } catch (e: IOException) {
                // túnel cerrado mientras se contestaba
            }
        }
    }

    /** Otra VPN tomó el relevo: el túnel ya no existe. */
    override fun onRevoke() {
        safely("VPN retirada") { teardown() }
        super.onRevoke()
    }

    override fun onDestroy() {
        teardown()
        if (!onPurpose) {
            // La paró el sistema u otra VPN. Un respiro: si es que otra está arrancando, que acabe.
            val app = applicationContext
            safely("historial") { Store.note(app, "Android paró la VPN") }
            Handler(Looper.getMainLooper()).postDelayed({
                safely("volver a filtrar") { if (!FilterKeeper.ensure(app) && Store.isLocked(app)) Watchdog.nag(app) }
            }, 1_500L)
        }
        super.onDestroy()
    }

    companion object {
        private const val TAG = "SecretSavior"
        private const val IDLE_MS = 20L
        private const val MAX_IO_ERRORS = 5
        private const val IO_RETRY_MS = 50L
        private const val REVALIDATE_GAP_MS = 60_000L

        /**
         * A quién se pregunta: los dos mejores del primero y, si tardan, también los del segundo (ver
         * [DnsForwarder]). El primero es el que eligió el usuario; si no eligió, Cloudflare, que tiene
         * servidores en México y CleanBrowsing no: eso acorta cada consulta y además hace que las CDN
         * den servidores cercanos.
         */
        internal fun providers(c: Context): Pair<Provider, Provider> {
            val first = FilterKeeper.preferred(c)
            return first to if (first == Provider.CLOUDFLARE) Provider.CLEANBROWSING else Provider.CLOUDFLARE
        }

        internal fun dns(p: Provider) = (p.v4 + p.v6).map { InetSocketAddress(it, 53) }

        /** DNS sobre TLS (RFC 7858), con el nombre del certificado comprobado. */
        private fun tls(p: Provider) = TlsDotTransport.Target(InetSocketAddress(p.v4.first(), 853), p.host)

        /** Cloudflare Familia contesta 0.0.0.0 a este nombre, que es suyo y está para probarlo. Los otros dos no tienen uno así. */
        private val CANARY = Provider.CLOUDFLARE.let { DnsForwarder.Canary("nudity.testcategory.com", dns(it), tls(it).address) }

        /** Lo más preguntado la última vez que hubo túnel. Sólo en memoria. */
        @Volatile
        private var hot: List<ByteArray> = emptyList()

        /** Cómo va el DNS, o null si el filtro no corre o aún no ha contestado nada. */
        val dnsHealth: DnsHealth?
            get() = current?.forwarder?.let {
                // Con la caché casi todo se contesta sin salir a la red: hay datos aunque recentTotal sea 0.
                if (it.recentTotal == 0 && it.cacheLookups == 0) null
                else DnsHealth(
                    it.averageMs, it.recentTotal, it.recentFailed, it.cacheHits, it.cacheLookups,
                    it.stallRecoveries, it.usingDot, it.intercepted, it.tampered,
                )
            }

        data class DnsHealth(
            val averageMs: Long,
            val recentTotal: Int,
            val recentFailed: Int,
            val cacheHits: Int = 0,
            val cacheLookups: Int = 0,
            /** Veces que el DNS se atascó y se recuperó el camino (socket nuevo, aviso a Android). */
            val stallRecoveries: Int = 0,
            /** El UDP/53 no pasa en esta red y el DNS va por TLS. */
            val usingDot: Boolean = false,
            /** Ver [DnsForwarder.intercepted] y [DnsForwarder.tampered]. */
            val intercepted: Boolean = false,
            val tampered: Boolean = false,
        ) {
            /** Porcentaje de consultas contestadas desde la caché; null con pocas para que no bailen las cifras. */
            val cachePercent: Int? get() = if (cacheLookups < 20) null else cacheHits * 100 / cacheLookups

            /** Más de la mitad de las últimas consultas sin respuesta: algo impide llegar a los resolutores. */
            val broken get() = recentTotal >= 10 && recentFailed * 2 >= recentTotal
        }

        @Volatile
        private var current: SaviorVpnService? = null

        /** Apps que se niegan a funcionar si ven cualquier VPN activa, sea cual sea su propósito. */
        val EXCLUDED_APPS = listOf("com.netflix.mediaclient")

        /** Hay túnel. */
        val running: Boolean get() = current != null

        /** Mientras valga true no se levanta el túnel aunque llegue un arranque que ya estaba en camino. */
        @Volatile
        internal var halted = false

        /** Devuelve si Android aceptó el arranque (desde segundo plano puede negarse). */
        internal fun start(c: Context): Boolean = try {
            c.startForegroundService(Intent(c, SaviorVpnService::class.java))
            true
        } catch (e: Throwable) {
            Log.w(TAG, "no se pudo arrancar la VPN", e)
            false
        }

        /** La va a parar la app. Siendo «siempre activa» la cierra Android al quitarla, y parecería cosa suya. */
        internal fun expectStop() {
            current?.onPurpose = true
        }

        /** Para el túnel y no vuelve hasta que se cierra: después ya se puede poner el DNS privado. */
        internal fun stop() {
            current?.quit()
        }

        internal fun usePreferred() {
            current?.swapForwarder()
        }

        /** El teléfono salió a otra red. */
        internal fun networkChanged() {
            current?.forwarder?.onNetworkChanged()
        }

        /** Resolutores públicos a capturar: todos menos los de reserva. A los nuestros se llega siempre por fuera del túnel. */
        private val resolverTable: Resolvers.Table by lazy {
            Resolvers.build((dns(Provider.CLOUDFLARE) + dns(Provider.CLEANBROWSING)).mapNotNull { it.address })
        }

        /** Dirección ULA (RFC 4193) del túnel: sólo existe para poder declarar rutas IPv6. */
        private const val TUN_ULA = "fd53:5a76:7230::2"
    }
}
