package com.secretsavior.vpn

import java.io.Closeable
import java.io.DataInputStream
import java.io.IOException
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.Inet6Address
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.ScheduledThreadPoolExecutor
import java.util.concurrent.ThreadLocalRandom
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

/**
 * Reenvía consultas DNS sin bloquear un hilo por consulta. Sin Android: se prueba suelto.
 *
 * Un único socket, protegido una sola vez, y un hilo que lo escucha. Cada consulta sale con un
 * identificador propio (para que dos apps con el mismo id no se crucen) y se le devuelve
 * el suyo al contestar. Así una página que pide cincuenta nombres a la vez no hace cola.
 *
 * Una respuesta sólo se acepta si cumple las tres: viene de un servidor al que se preguntó por
 * esa consulta, es de la misma pregunta (nombre, tipo y clase) y todavía hay quien la espera. El
 * identificador, de 16 bits, no basta: se pregunta a varios servidores a la vez y las respuestas
 * repetidas llegan tarde, y una de ellas podía coincidir con el id de OTRA consulta en vuelo y
 * entregarse como suya; el cliente la descarta por no ser su pregunta y se queda esperando una
 * respuesta que ya no llega, con segundos de parón.
 *
 * Un error del servidor (SERVFAIL, REFUSED...) no es una respuesta: como se pregunta a varios, el
 * que falla suele ser el más rápido, y antes ganaba al que iba a contestar bien. Se guarda y se
 * espera a los demás, un poco: si nadie da nada mejor, se entrega.
 *
 * Paquetes por consulta ([ServerStats]): sale a los dos mejores primarios (uno por familia si hay
 * IPv6), y pasado un retraso adaptativo (2,5 × el mejor RTT, 150–800 ms) se pregunta además a los
 * demás, [fallbacks] incluidos. Desde ahí se insiste cada [INSIST_MS]: un microcorte de cobertura se
 * lleva el envío y el reintento, y antes la consulta se quedaba callada hasta rendirse aunque la red
 * hubiera vuelto al instante. Sin respuesta en [giveUpAfterMs] se contesta null (o con la caducada,
 * si la hay) y el llamador manda SERVFAIL. Si los primarios fallan varias veces seguidas, durante un
 * rato se pregunta a todos desde el principio.
 *
 * Consultas idénticas en vuelo se agrupan: la segunda no sale, espera la misma respuesta y se
 * contesta con su id y las mayúsculas de su pregunta (0x20).
 *
 * Caché ([DnsCache]): vigente, o caducada hace muy poco, se contesta al momento (y se renueva si
 * hace falta). Si caducó hace más, primero lo fresco (RFC 8767, modelo del cliente): se pregunta a
 * la red y sólo si no hay respuesta en [staleFallbackMs], o la consulta falla, se contesta con la
 * caducada. Servirla de entrada mandaba la primera conexión a una IP que quizá ya no servía.
 *
 * Camino muerto en silencio (al operador se le olvida nuestro puerto, y lo que contestan se pierde):
 * si al insistir no ha contestado nadie a nada desde que salió la consulta, se sigue por un socket
 * nuevo ([freshPath]). El viejo se escucha unos segundos más: si sólo era lento, su respuesta vale.
 *
 * Atasco: si [stallQueries] consultas seguidas caducan sin respuesta de nadie ([StallDetector]) se
 * reconstruye el socket (puede estar atascado por estado viejo de NAT/ruta tras un cambio de radio),
 * se olvidan los castigos, se reenvía lo que está en vuelo y se llama a [onStall]. Si persiste tras
 * eso y hay [dot], se pasa unos minutos a DNS sobre TLS, sondeando el UDP de vez en cuando.
 *
 * Redes que se quedan con el 53 y contestan ellas, hagan lo que hagan los resolutores: ahí el filtro
 * del proveedor no existe, y los sitios que no están en la lista propia abren. Se nota preguntando
 * por [canary], un nombre que el resolutor de verdad bloquea siempre. Si llega con una dirección y
 * por TLS llega bloqueado, en esa red todo va por TLS y por el 53 no se escucha a nadie ([intercepted]).
 *
 * Si la respuesta llega cortada (TC) se repite la consulta por TCP al mismo servidor.
 *
 * El socket no se conecta a ninguna dirección a propósito: un socket UDP conectado se
 * queda con la ruta del momento y deja de funcionar al pasar de Wi-Fi a datos.
 */
class DnsForwarder(
    private val primaries: List<InetSocketAddress>,
    private val fallbacks: List<InetSocketAddress>,
    private val protect: (DatagramSocket) -> Unit,
    private val protectTcp: (Socket) -> Unit = {},
    /** Retraso fijo antes de preguntar a todos; null = adaptativo según el RTT medido. */
    private val escalateAfterMs: Long? = null,
    private val giveUpAfterMs: Long = 4_000,
    /** null desactiva la caché: cada consulta va a la red. */
    private val cache: DnsCache? = DnsCache(),
    /** Se llama al arrancar cada hilo propio (receptor y TCP); en Android sirve para subirles la prioridad. */
    private val onThreadStart: () -> Unit = {},
    private val staleFallbackMs: Long = STALE_FALLBACK_MS,
    /** Atasco aguas arriba detectado (desde un hilo propio). En Android: pedir que revalide la red. */
    private val onStall: () -> Unit = {},
    stallQueries: Int = StallDetector.STALL_QUERIES,
    stallWindowMs: Long = StallDetector.STALL_WINDOW_MS,
    /** Crea el transporte DNS-sobre-TLS de reserva; recibe a quién entregar los mensajes. null = sin DoT. */
    dot: ((onMessage: (ByteArray, InetSocketAddress) -> Unit) -> DotTransport)? = null,
    private val dotModeMs: Long = DOT_MODE_MS,
    private val dotProbeMs: Long = DOT_PROBE_MS,
    private val warmUpCount: Int = WARM_UP_COUNT,
    /** Con qué se nota que contesta otro. null = no se comprueba; sin [dot] tampoco. */
    private val canary: Canary? = null,
    /** Reloj en ms para plazos y sondeos; inyectable para que las pruebas no dependan del tiempo real. */
    private val clock: () -> Long = { System.nanoTime() / 1_000_000 },
) : Closeable {

    /** [name]: lo que los servidores [servers] bloquean siempre. Por TLS sólo cuenta lo que diga [dot]. */
    class Canary(val name: String, val servers: List<InetSocketAddress>, val dot: InetSocketAddress)

    /** Quien espera una respuesta: cada cliente conserva su id, su pregunta (0x20) y su caducada. */
    private class Waiter(
        val originalId: Int,
        val query: ByteArray,
        /** La caducada que se sirve si la red no contesta a tiempo; ya lleva el id y la pregunta del cliente. */
        val stale: ByteArray?,
        val done: (ByteArray?) -> Unit,
    ) {
        val delivered = AtomicBoolean(false)

        @Volatile
        var staleTimer: ScheduledFuture<*>? = null
    }

    private class Pending(
        /** La consulta con nuestro identificador. */
        val query: ByteArray,
        /** Su pregunta, para comprobar que la respuesta es de esta consulta. */
        val key: String?,
        val startedAt: Long,
    ) {
        @Volatile
        var id = 0

        @Volatile
        var timer: ScheduledFuture<*>? = null

        @Volatile
        var coalesceKey: String? = null

        /** Algún envío no falló: si todos fallan es que no hay red, y eso no es un atasco. */
        @Volatile
        var sendOk = false

        /** A quién se le preguntó y cuándo (la primera vez): sólo de ellos se acepta respuesta. */
        val sentAt = ConcurrentHashMap<InetSocketAddress, Long>()

        /** A quién se le repitió: no se sabe a cuál de los envíos contesta, así que no mide su tiempo. */
        val repeated: MutableSet<InetSocketAddress> = ConcurrentHashMap.newKeySet()

        /** Quiénes contestaron con un error, y el primero de esos errores. */
        val refusedBy: MutableSet<InetSocketAddress> = ConcurrentHashMap.newKeySet()

        @Volatile
        var error: ByteArray? = null

        /** Ya se preguntó a todos. */
        @Volatile
        var wide = false

        /** Es una comprobación ([ask]) y no la consulta de una app: recibe la respuesta, o null, y de quién es. */
        var probe: ((ByteArray?, InetSocketAddress?) -> Unit)? = null

        private val waiters = ArrayList<Waiter>(1)
        private var finished = false

        @Synchronized
        fun attach(w: Waiter, max: Int): Boolean {
            if (finished || waiters.size >= max) return false
            waiters += w
            return true
        }

        @Synchronized
        fun detach(w: Waiter) {
            waiters.remove(w)
        }

        /** Cierra la consulta y devuelve a quienes la esperaban. */
        @Synchronized
        fun finish(): List<Waiter> {
            finished = true
            return waiters.toList().also { waiters.clear() }
        }
    }

    private val everyone = primaries + fallbacks
    private val stats = ServerStats(everyone)
    private val detector = StallDetector(stallQueries, stallWindowMs)
    private val pending = ConcurrentHashMap<Int, Pending>()

    /** Consultas en vuelo por pregunta idéntica (ver [coalesceKey]). */
    private val inflight = ConcurrentHashMap<String, Pending>()
    private val timers = ScheduledThreadPoolExecutor(1).apply {
        removeOnCancelPolicy = true
        setKeepAliveTime(10, TimeUnit.SECONDS)
        allowCoreThreadTimeOut(true) // sin consultas, sin hilo despierto
    }
    private val tcpPool = ThreadPoolExecutor(
        TCP_THREADS, TCP_THREADS, 10, TimeUnit.SECONDS, LinkedBlockingQueue(TCP_QUEUE),
        { r -> Thread({ onThreadStart(); try { r.run() } catch (t: Throwable) { } }, "savior-dns-tcp").apply { isDaemon = true } },
    ).apply { allowCoreThreadTimeOut(true) }

    @Volatile
    private var socket: DatagramSocket = newSocket()
    private val socketLock = Any()

    /** Sustituidos por [freshPath] que aún se escuchan. */
    private val retired: MutableSet<DatagramSocket> = ConcurrentHashMap.newKeySet()

    /** La última vez que contestó alguien, aunque fuera con un error. */
    @Volatile
    private var lastAnswerAt = Long.MIN_VALUE

    @Volatile
    private var freshPathAt = Long.MIN_VALUE

    @Volatile
    private var closed = false

    @Volatile
    private var lastEscalation = 0L

    @Volatile
    private var escalationStreak = 0

    @Volatile
    private var primariesDownUntil = 0L

    /** Hasta cuándo no se envía a direcciones IPv6 (porque el último envío falló). */
    @Volatile
    private var noIpv6Until = Long.MIN_VALUE

    // Antes que el hilo receptor: él los usa en cuanto arranca.
    private val averageMicros = AtomicLong(0)
    private val answeredCount = AtomicInteger()
    private val failed = AtomicInteger()
    private val staleServed = AtomicInteger()
    private val stalls = AtomicInteger()
    private val recent = BooleanArray(RECENT)
    private var recentPos = 0
    private var recentSeen = 0

    // DNS sobre TLS de reserva.
    private val dotLock = Any()

    @Volatile
    private var dotUntil = DOT_OFF
    private var nextProbeAt = 0L
    private var probesSent = 0
    private val consecutiveStalls = AtomicInteger()

    /** En esta red el 53 lo contesta otro: todo va por TLS. */
    @Volatile
    var intercepted = false
        private set

    /** Lo contesta otro y tampoco deja cifrar: aquí sólo bloquea la lista propia. */
    @Volatile
    var tampered = false
        private set

    /** Falta comprobar quién contesta; se hace en cuanto llegue algo por UDP, que es cuando hay red. */
    @Volatile
    private var checkDue = false

    @Volatile
    private var checkNotBefore = Long.MIN_VALUE
    private var checking = false
    private var checkSeq = 0

    private val dotTransport: DotTransport? = dot?.invoke { m, from -> accept(m, m.size, from, viaDot = true) }

    init {
        listen(socket)
        soon { checkPath() }
    }

    /** Fuera del hilo que llama: el servicio crea esto en el principal, y ahí Android no deja usar la red. */
    private fun soon(block: () -> Unit) {
        try {
            timers.execute(safe(block))
        } catch (e: RejectedExecutionException) {
            // close()
        }
    }

    /** Cada socket, con su hilo: así uno retirado se puede seguir oyendo mientras ya se usa el nuevo. */
    private fun listen(s: DatagramSocket) {
        Thread({ onThreadStart(); receiveLoop(s) }, "savior-dns").apply { isDaemon = true }.start()
    }

    private fun newSocket(): DatagramSocket = DatagramSocket().also {
        // Una página que resuelve decenas de nombres, cada uno enviado a varios servidores, trae
        // ráfagas de respuestas; con el búfer por defecto algunas se pierden y cuestan los 800 ms
        // de la escalada. Si el sistema no deja, se queda con el suyo.
        try {
            it.receiveBufferSize = 1 shl 20
        } catch (e: Exception) {
        }
        try {
            protect(it)
        } catch (t: Throwable) {
            it.close()
            throw t
        }
    }

    /** Para las pruebas: el socket en uso, por si hay que romperlo. */
    internal fun currentSocket(): DatagramSocket = socket

    /**
     * [done] se llama una sola vez: con la respuesta o con null. Desde otro hilo si va a la red;
     * si sale de la caché, desde el hilo que llama, que así no espera nada.
     */
    fun query(query: ByteArray, done: (ByteArray?) -> Unit) {
        if (closed || query.size < 12) {
            done(null)
            return
        }
        val hit = cache?.lookup(query)
        if (hit != null && (!hit.stale || hit.recent)) {
            if (hit.stale) staleServed.incrementAndGet()
            try {
                done(hit.response)
            } catch (e: Exception) {
                // igual que en finish: un fallo al contestar no debe tumbar al llamador
            }
            if (hit.needsRefresh) refresh(query)
            return
        }
        // Caducada o ausente: primero lo fresco. Con caducada, ésta espera como red de seguridad.
        val copy = query.copyOf()
        forward(copy, Waiter(u16(copy, 0), copy, hit?.response, done))
    }

    /**
     * Renueva en segundo plano la pregunta de [query]: una consulta normal cuya respuesta nadie
     * espera; [accept] ya la deja en la caché. Si ya hay una igual en vuelo no se repite.
     */
    private fun refresh(query: ByteArray) = forward(query.copyOf(), null)

    /** [w] null: consulta de fondo (renovación, calentamiento) que nadie espera. */
    private fun forward(query: ByteArray, w: Waiter?) {
        val ck = coalesceKey(query)
        if (ck != null) {
            val existing = inflight[ck]
            if (existing != null) {
                if (w == null) return // ya se está renovando
                if (existing.attach(w, MAX_WAITERS)) {
                    scheduleStale(existing, w)
                    return
                }
                inflight.remove(ck, existing) // terminada o llena: se hace una aparte
            }
        }
        if (pending.size >= MAX_PENDING) {
            if (w != null) complete(w, null)
            return
        }
        val p = Pending(query.copyOf(), DnsPacket.questionKey(query), now())
        val id = enlist(p)
        if (w != null) {
            p.attach(w, MAX_WAITERS)
            scheduleStale(p, w)
        }
        if (ck != null && inflight.putIfAbsent(ck, p) == null) p.coalesceKey = ck

        val primariesDown = now() < primariesDownUntil
        p.wide = primariesDown
        dispatch(p, wide = primariesDown)
        val hedge = escalateAfterMs ?: stats.hedgeDelayMs(primaries)
        when {
            primariesDown -> insistLater(id, p, 0L) // ya salió a todos
            hedge < giveUpAfterMs -> later(id, p, hedge) { escalate(id, p, hedge) }
            else -> later(id, p, giveUpAfterMs) { expire(id, p) }
        }
    }

    /** Le da un identificador libre y la pone en vuelo. */
    private fun enlist(p: Pending): Int {
        var id: Int
        do {
            id = ThreadLocalRandom.current().nextInt(0x10000)
        } while (pending.putIfAbsent(id, p) != null)
        p.id = id
        put16(p.query, 0, id)
        return id
    }

    // --- ¿Contestan ellos? -----------------------------------------------------------------

    /**
     * Pregunta por el [canary]; si por el 53 dan una dirección no es nuestro resolutor, y se prueba por
     * TLS. Una a la vez: [anew] (otra red) deja sin efecto la que estuviera a medias.
     */
    private fun checkPath(anew: Boolean = false) {
        val c = canary ?: return
        if (dotTransport == null || closed) return
        val mine = synchronized(dotLock) {
            if (checking && !anew) return
            checking = true
            ++checkSeq
        }
        checkDue = false
        val asked = now()
        /** [again]: cuánto esperar antes de volver a mirarlo; se hace cuando llegue algo por UDP. */
        fun finish(again: Long, block: () -> Unit = {}) {
            synchronized(dotLock) {
                if (mine != checkSeq) return
                checking = false
            }
            block()
            checkNotBefore = now() + again
            checkDue = true
        }
        ask(c, viaDot = false) { plain, _ ->
            when (plain) {
                // No hay red, y se mira en cuanto vuelva; o la hay y sólo se callan a esto.
                null -> finish(if (lastAnswerAt > asked) CHECK_AGAIN_MS else 0)
                false -> finish(CHECK_OK_MS) { trust() }
                true -> ask(c, viaDot = true) { secure, from ->
                    when {
                        // Tampoco deja cifrar: se sigue por el 53, con la lista propia, que es lo que hay.
                        secure == null -> finish(CHECK_AGAIN_MS) { trust(); tampered = true }
                        // Lo dice el de verdad: ya no bloquea ese nombre, así que no prueba nada.
                        secure && from == c.dot -> finish(CHECK_OK_MS) { trust() }
                        else -> finish(CHECK_OK_MS) { tampered = false; setIntercepted(true) }
                    }
                }
            }
        }
    }

    private fun trust() {
        tampered = false
        setIntercepted(false)
    }

    private fun setIntercepted(on: Boolean) {
        if (intercepted == on) return
        intercepted = on
        cache?.forget(0) // lo guardado puede ser de quien se metió en medio
        resendInFlight()
    }

    /** [done]: si dieron una dirección (null = no contestó nadie) y quién. Se repite cada segundo, [ASK_TIMES] veces. */
    private fun ask(c: Canary, viaDot: Boolean, done: (Boolean?, InetSocketAddress?) -> Unit) {
        val q = DnsPacket.query(c.name, DnsPacket.TYPE_A)
        val p = Pending(q, DnsPacket.questionKey(q), now())
        p.probe = { r, from -> done(r?.let { DnsPacket.givesAddress(q, it) }, from) }
        val id = enlist(p)
        fun shoot(n: Int) {
            if (pending[id] !== p) return
            if (n == ASK_TIMES) {
                if (pending.remove(id, p)) p.probe?.invoke(null, null)
                return
            }
            if (viaDot) {
                val t = dotTransport ?: return
                for (a in t.servers) p.sentAt.putIfAbsent(a, now())
                t.send(p.query)
            } else {
                send(p, c.servers)
            }
            try {
                p.timer = timers.schedule(safe { shoot(n + 1) }, INSIST_MS, TimeUnit.MILLISECONDS)
            } catch (e: RejectedExecutionException) {
                pending.remove(id, p)
            }
        }
        shoot(0)
    }

    private fun later(id: Int, p: Pending, ms: Long, block: () -> Unit) {
        try {
            p.timer = timers.schedule(safe(block), ms, TimeUnit.MILLISECONDS)
        } catch (e: RejectedExecutionException) {
            // close() se cruzó con esta consulta
            expire(id, p)
        }
    }

    /** Lo siguiente para una consulta que lleva [waited] ms y ya se mandó a todos: insistir, o rendirse si no da tiempo. */
    private fun insistLater(id: Int, p: Pending, waited: Long) {
        val next = waited + INSIST_MS
        if (next < giveUpAfterMs) later(id, p, INSIST_MS) { insist(id, p, next) }
        else later(id, p, maxOf(1L, giveUpAfterMs - waited)) { expire(id, p) }
    }

    /** Si la red no contesta en [staleFallbackMs], [w] recibe su caducada (la consulta sigue y renueva la caché). */
    private fun scheduleStale(p: Pending, w: Waiter) {
        if (w.stale == null) return
        try {
            w.staleTimer = timers.schedule(safe {
                if (!w.delivered.get()) {
                    p.detach(w)
                    complete(w, null)
                }
            }, staleFallbackMs, TimeUnit.MILLISECONDS)
        } catch (e: RejectedExecutionException) {
            // close(): el llamador ya recibirá null
        }
    }

    /**
     * La clave para agrupar: la consulta entera sin el id y con el nombre en minúsculas. Dos consultas
     * que sólo difieren en el id o en las mayúsculas (0x20) son la misma; si difieren en banderas o
     * en EDNS (tamaño de UDP, DO) no, porque tendrían respuestas distintas.
     */
    private fun coalesceKey(q: ByteArray): String? {
        val end = DnsPacket.parseQuestion(q)?.end ?: return null
        val b = q.copyOf()
        b[0] = 0
        b[1] = 0
        for (i in 12 until end - 4) if (b[i] in 'A'.code.toByte()..'Z'.code.toByte()) b[i] = (b[i] + 32).toByte()
        return String(b, Charsets.ISO_8859_1)
    }

    /** Las consultas de las apps que esperan respuesta. */
    private fun waiting() = pending.values.filter { it.probe == null }

    private fun v6Works() = now() >= noIpv6Until

    /**
     * Saca la consulta por donde toque. [wide]: a todos (reintento, o primarios caídos); si no, a los
     * dos mejores. En modo DoT sale por TLS, y por UDP sólo un sondeo de vez en cuando (o si no se pudo).
     */
    private fun dispatch(p: Pending, wide: Boolean) {
        val down = now() < primariesDownUntil
        val udp = if (wide || down) stats.order(everyone) else stats.initial(primaries, v6Works())
        val dotT = dotTransport
        if (dotT != null && inDotMode()) {
            val now = now()
            for (a in dotT.servers) p.sentAt.putIfAbsent(a, now) // antes de enviar: la respuesta puede llegar al instante
            val ok = dotT.send(p.query)
            if (ok) p.sendOk = true
            if (intercepted) return // por el 53 contestaría el que se mete en medio, y antes
            if (!ok || wide || shouldProbe()) send(p, udp)
            return
        }
        send(p, udp)
    }

    private fun escalate(id: Int, p: Pending, hedge: Long) {
        if (pending[id] !== p) return
        if (p.error != null) { // alguien contestó, aunque mal: el enlace vive y no es un primario mudo
            askEveryoneAfterError(id, p)
            return
        }
        val t = now()
        escalationStreak = if (t - lastEscalation < STREAK_WINDOW_MS) escalationStreak + 1 else 1
        lastEscalation = t
        if (escalationStreak >= STREAK_TO_MARK_DOWN) primariesDownUntil = t + DOWN_FOR_MS
        for (a in p.sentAt.keys) stats.missed(a) // a quienes se preguntó y no contestaron a tiempo
        p.wide = true
        dispatch(p, wide = true)
        insistLater(id, p, hedge)
    }

    /**
     * Sigue sin contestar nadie. Por TLS no se repite, de que llegue ya se encarga TCP; pero si la
     * conexión murió sin avisar (al operador se le olvidó) TCP tarda minutos en saberlo: se abre otra.
     */
    private fun insist(id: Int, p: Pending, waited: Long) {
        if (pending[id] !== p || p.error != null) return // con un error en la mano ya corre su propio plazo
        if (dotTransport == null || !inDotMode()) {
            val mute = p.sendOk && lastAnswerAt <= p.startedAt
            if (!mute || !freshPath()) send(p, stats.initial(primaries, v6Works()) + stats.order(fallbacks).take(1))
        } else if (lastAnswerAt <= p.startedAt) {
            freshTls()
        }
        insistLater(id, p, waited)
    }

    /**
     * Sigue por un socket nuevo y repite por él lo que está en vuelo, sin dejar de oír el viejo. Como
     * mucho una vez cada [FRESH_GAP_MS]: si no hay cobertura, cambiar de puerto no la trae. Devuelve si lo hizo.
     */
    private fun freshPath(): Boolean {
        val t = now()
        if (freshPathAt != Long.MIN_VALUE && t - freshPathAt < FRESH_GAP_MS) return false
        freshPathAt = t
        if (!rebuildSocket(linger = true)) return false
        // Lo que se perdió no es culpa de ningún servidor.
        primariesDownUntil = 0
        escalationStreak = 0
        stats.reset(rtt = false)
        for (q in waiting()) if (q.error == null) dispatch(q, wide = false)
        return true
    }

    private fun freshTls() {
        val t = now()
        if (freshPathAt != Long.MIN_VALUE && t - freshPathAt < FRESH_GAP_MS) return
        freshPathAt = t
        dotTransport?.disconnect()
        for (q in waiting()) if (q.error == null) dotTransport?.send(q.query)
    }

    /** [from] contestó con un error: se guarda y se espera a los demás, pero no los cuatro segundos. */
    private fun hold(id: Int, p: Pending, from: InetSocketAddress, error: ByteArray) {
        if (!p.refusedBy.add(from)) return
        lastAnswerAt = now()
        stats.missed(from)
        detector.answered()
        synchronized(p.refusedBy) {
            val first = p.error == null
            if (first) p.error = error
            val everyoneFailed = p.refusedBy.containsAll(p.sentAt.keys)
            when {
                everyoneFailed && p.wide -> deliverError(id, p)
                everyoneFailed -> askEveryoneAfterError(id, p)
                first && p.wide -> endIn(ERROR_GRACE_MS, id, p)
                // si no, la escalada ya está programada y llega antes que el abandono
            }
        }
    }

    private fun askEveryoneAfterError(id: Int, p: Pending) {
        if (p.wide) return
        p.wide = true
        dispatch(p, wide = true)
        endIn(ERROR_GRACE_MS, id, p)
    }

    private fun endIn(ms: Long, id: Int, p: Pending) {
        p.timer?.cancel(false)
        try {
            p.timer = timers.schedule(safe { deliverError(id, p) }, ms, TimeUnit.MILLISECONDS)
        } catch (e: RejectedExecutionException) {
            deliverError(id, p)
        }
    }

    private fun deliverError(id: Int, p: Pending) {
        if (!pending.remove(id, p)) return
        p.timer?.cancel(false)
        release(p)
        noteLatency(now() - p.startedAt)
        deliverAll(p, p.error)
    }

    private fun expire(id: Int, p: Pending) {
        if (p.error != null) {
            deliverError(id, p)
            return
        }
        if (!pending.remove(id, p)) return
        release(p)
        failed.incrementAndGet()
        outcome(false)
        for (a in p.sentAt.keys) stats.missed(a)
        // El atasco se decide ANTES de avisar a los clientes: quien recibe su caducada y lanza otra
        // consulta en el acto (o un test que espera a las N caducadas) debe encontrar el detector ya
        // rearmado; si no, esa consulta nueva saldría «antes» del atasco y no contaría para el siguiente.
        val stalled = detector.expired(p.startedAt, now(), p.sendOk)
        if (stalled) onStalled()
        deliverAll(p, null) // cada uno recibe su caducada, si la tiene, en vez de un SERVFAIL
    }

    private fun release(p: Pending) {
        p.coalesceKey?.let { inflight.remove(it, p) }
    }

    /**
     * Varias consultas seguidas sin que conteste nadie. Se hace lo que un cambio de radio haría pasar
     * por casualidad: socket nuevo (el viejo puede tener NAT/ruta atascados), sin castigos, y se
     * reenvía lo que espera. Después se avisa, para que Android revalide la red. Persistiendo, DoT.
     */
    private fun onStalled() {
        if (closed) return
        val n = consecutiveStalls.incrementAndGet()
        resetPath(newNetwork = false)
        if (intercepted) {
            // Sin cobertura se insiste por TLS. Si hay red y es que ya no lo deja pasar, lo dirá la prueba.
            dotTransport?.disconnect()
            if (n >= DOT_AFTER_STALLS) checkPath()
        } else if (dotTransport != null && n >= DOT_AFTER_STALLS) {
            enterDot()
        }
        resendInFlight()
        // El contador se publica al final, con el socket ya nuevo y el modo DoT ya decidido: quien lo
        // lee (estadísticas, pruebas) no puede ver «atasco n» con el estado todavía a medias.
        stalls.incrementAndGet()
        try {
            onStall()
        } catch (t: Throwable) {
            // el aviso no puede tumbar al hilo de los temporizadores
        }
    }

    /** Socket nuevo, castigos fuera y la cuenta de atascos a cero. */
    private fun resetPath(newNetwork: Boolean) {
        rebuildSocket()
        noIpv6Until = Long.MIN_VALUE
        primariesDownUntil = 0
        escalationStreak = 0
        stats.reset(rtt = newNetwork)
        // En un atasco el detector ya se rearmó él mismo en el instante de la detección.
        if (newNetwork) detector.reset(now())
    }

    private fun resendInFlight() {
        for (p in waiting()) dispatch(p, wide = false)
    }

    /**
     * La red por defecto cambió de verdad (Wi-Fi a datos o al revés; no un parpadeo de otra red).
     * Se olvida lo que contestó la anterior, se hace el reinicio completo del camino (socket nuevo,
     * castigos y RTT fuera, fin del modo DoT), se reenvía lo que está en vuelo y se calientan las
     * consultas más usadas para que las primeras páginas no esperen. No toca los temporizadores: la
     * escalada y el abandono siguen su curso, y reenviar es inofensivo (la primera respuesta gana).
     */
    fun onNetworkChanged() {
        if (closed) return
        val hottest = cache?.forget(warmUpCount).orEmpty()
        synchronized(dotLock) {
            intercepted = false
            tampered = false
            exitDot() // también la conexión: es de la red de antes
        }
        resetPath(newNetwork = true)
        checkPath(anew = true)
        resendInFlight()
        warm(hottest)
    }

    /** Pide ya lo que más se usa ([hottest]), para que las primeras páginas no esperen. */
    fun warm(queries: List<ByteArray>) = soon {
        if (pending.size <= MAX_PENDING / 2) for (q in queries) forward(q, null)
    }

    /** Lo más usado hasta ahora, para [warm] en el siguiente reenviador. */
    fun hottest(): List<ByteArray> = cache?.hottest(warmUpCount).orEmpty()

    /** Tiempo medio de respuesta (media móvil), para verlo en la app y saber si el resolutor va lento. */
    val averageMs: Long get() = averageMicros.get() / 1000

    /** Para la interfaz: cuántas consultas se contestaron desde la caché y cuántas pasaron por ella. */
    val cacheHits: Int get() = cache?.let { it.hits + staleServed.get() } ?: 0
    val cacheLookups: Int get() = cache?.let { it.hits + it.staleHits + it.misses } ?: 0

    /** Consultas contestadas y consultas que se quedaron sin respuesta, desde que arrancó. */
    val answered: Int get() = answeredCount.get()
    val unanswered: Int get() = failed.get()

    /** Veces que se detectó un atasco aguas arriba y se recuperó el camino. */
    val stallRecoveries: Int get() = stalls.get()

    /** ¿Se está usando DNS sobre TLS porque el UDP no pasa? */
    val usingDot: Boolean get() = dotTransport != null && inDotMode()

    /** De las últimas [RECENT] consultas, cuántas se quedaron sin respuesta y cuántas hubo. */
    val recentFailed: Int get() = synchronized(recent) { (0 until minOf(recentSeen, RECENT)).count { !recent[it] } }
    val recentTotal: Int get() = synchronized(recent) { minOf(recentSeen, RECENT) }

    private fun outcome(ok: Boolean) = synchronized(recent) {
        recent[recentPos] = ok
        recentPos = (recentPos + 1) % RECENT
        recentSeen++
    }

    private fun noteLatency(ms: Long) {
        val sample = ms * 1000
        val n = answeredCount.incrementAndGet()
        // Las primeras se promedian sin más; luego pesa más lo reciente (1/32).
        averageMicros.updateAndGet { avg -> if (n <= 32) avg + (sample - avg) / n else avg + (sample - avg) / 32 }
        outcome(true)
    }

    // --- DNS sobre TLS ---------------------------------------------------------------------

    private fun inDotMode(): Boolean {
        if (intercepted) return true
        val until = dotUntil
        if (until == DOT_OFF) return false
        val t = now()
        if (t < until) return true
        synchronized(dotLock) {
            if (dotUntil == DOT_OFF) return false
            if (probesSent > 0) { // los sondeos de UDP siguen sin contestar: el bloqueo sigue
                dotUntil = t + dotModeMs
                probesSent = 0
                return true
            }
            exitDot()
            return false
        }
    }

    private fun enterDot() {
        synchronized(dotLock) {
            if (dotUntil != DOT_OFF) return
            dotUntil = now() + dotModeMs
            nextProbeAt = now() + dotProbeMs
            probesSent = 0
        }
    }

    private fun exitDot() {
        synchronized(dotLock) {
            dotUntil = DOT_OFF
            probesSent = 0
            consecutiveStalls.set(0)
            try {
                dotTransport?.disconnect()
            } catch (e: Exception) {
            }
        }
    }

    private fun shouldProbe(): Boolean {
        synchronized(dotLock) {
            val t = now()
            if (t < nextProbeAt) return false
            nextProbeAt = t + dotProbeMs
            probesSent++
            return true
        }
    }

    // --- UDP -------------------------------------------------------------------------------

    private fun send(p: Pending, to: List<InetSocketAddress>) {
        // Sin IPv6 cada envío a un servidor IPv6 lanza una excepción, y crearlas no sale gratis en
        // el camino caliente: tras un fallo se dejan de usar un minuto. Si no hubiera otra cosa a
        // la que enviar se envía igualmente: nunca se deja una consulta sin destino.
        val skipV6 = !v6Works() && to.any { it.address !is Inet6Address }
        for (addr in to) {
            val v6 = addr.address is Inet6Address
            if (skipV6 && v6) continue
            val first = p.sentAt.putIfAbsent(addr, now()) == null // antes de enviar: la respuesta puede llegar al instante
            if (!first) p.repeated += addr
            try {
                socket.send(DatagramPacket(p.query, p.query.size, addr))
                p.sendOk = true
            } catch (e: Exception) {
                if (v6) noIpv6Until = now() + IPV6_BACKOFF_MS
                if (first) p.sentAt.remove(addr) // no salió: de ése no hay nada que esperar
                // Sin red en este instante (IOException) o sin IPv6 en este sistema
                // (UnsupportedAddressTypeException, que no es de E/S): el temporizador decidirá.
                // Dejarla escapar tumbaría al hilo que llama, que puede ser el lector del túnel.
            }
        }
    }

    /**
     * Escucha [s] hasta que se cierra a propósito. Nada más lo deja morir: sin nadie que oiga el socket
     * en uso, el teléfono entero se queda sin DNS con la VPN «activa».
     */
    private fun receiveLoop(s: DatagramSocket) {
        val buf = ByteArray(MAX_RESPONSE)
        val packet = DatagramPacket(buf, buf.size)
        var errors = 0
        while (!closed) {
            try {
                packet.length = buf.size
                s.receive(packet)
                errors = 0
            } catch (t: Throwable) {
                // Ya hay otro en uso, con su hilo (atasco, cambio de red): éste terminó.
                if (closed || s.isClosed && s !== socket) return
                // El socket puede estar roto (lo cerró el sistema, cambió la red). Sin esperar,
                // este bucle giraría a toda velocidad con un núcleo al 100 %; tras varios fallos
                // seguidos se crea un socket nuevo.
                errors++
                try {
                    Thread.sleep(minOf(MAX_BACKOFF_MS, 20L shl minOf(errors, 6)))
                } catch (ie: InterruptedException) {
                    // nadie lo interrumpe; si pasara, sólo es una espera más corta
                }
                if (errors >= REBUILD_AFTER || s.isClosed) { // uno cerrado no se recupera solo
                    if (s !== socket || rebuildSocket()) return
                }
                continue
            }
            try {
                val from = packet.socketAddress as? InetSocketAddress ?: continue
                accept(buf, packet.length, from, viaDot = false)
            } catch (e: Throwable) {
                // un paquete que falla no tumba al receptor: el DNS de todo el teléfono depende de él
            }
        }
    }

    /** [linger]: el de antes se sigue oyendo [LINGER_MS]. Devuelve si hay socket nuevo; si no, sigue el que había. */
    private fun rebuildSocket(linger: Boolean = false): Boolean = synchronized(socketLock) {
        if (closed) return false
        val old = socket
        try {
            val new = newSocket()
            socket = new
            try {
                listen(new)
            } catch (t: Throwable) { // sin memoria para otro hilo
                socket = old
                new.close()
                return false
            }
        } catch (t: Throwable) {
            return false
        }
        if (linger) retire(old) else old.close()
        true
    }

    private fun retire(s: DatagramSocket) {
        retired += s
        try {
            timers.schedule(safe { s.close(); retired -= s }, LINGER_MS, TimeUnit.MILLISECONDS)
        } catch (e: RejectedExecutionException) {
            s.close()
        }
    }

    private fun accept(buf: ByteArray, len: Int, from: InetSocketAddress, viaDot: Boolean) {
        if (len < 12 || !DnsPacket.isResponse(buf, len)) return
        val id = u16(buf, 0)
        val p = pending[id] ?: return // tardía o repetida
        // Todas estas comprobaciones van ANTES de quitarla de la lista: una respuesta que no es
        // la buena no debe gastar la consulta, o la buena llegaría después a nadie.
        val sent = p.sentAt[from] ?: return
        if (p.key != null && DnsPacket.questionKey(buf, len) != p.key) return
        val probe = p.probe
        if (probe != null) {
            if (isServerError(buf) || !pending.remove(id, p)) return // un error no dice quién es: se sigue preguntando
            p.timer?.cancel(false)
            probe(buf.copyOf(len), from)
            return
        }
        if (intercepted && !viaDot) return // no es quien dice ser
        if (isServerError(buf)) {
            hold(id, p, from, buf.copyOf(len))
            return
        }
        if (!pending.remove(id, p)) return
        if (checkDue && !viaDot && now() >= checkNotBefore) checkPath()

        p.timer?.cancel(false)
        release(p)
        val t = now()
        noteLatency(t - p.startedAt)
        lastAnswerAt = t
        if (from in p.repeated) stats.alive(from) else stats.answered(from, t - sent)
        detector.answered()
        consecutiveStalls.set(0)
        // Contestó el UDP: ya no hace falta el túnel TLS.
        if (!viaDot && dotUntil != DOT_OFF) synchronized(dotLock) { if (dotUntil != DOT_OFF) exitDot() }
        val response = buf.copyOf(len)
        cache?.store(p.query, response) // antes de contestar: la siguiente consulta ya la encuentra
        if (!viaDot && DnsPacket.isTruncated(response)) tcpFallback(p, from, response) else deliverAll(p, response)
    }

    /** La respuesta llegó cortada: se repite por TCP a quien contestó, y si no se puede, se entrega cortada. */
    private fun tcpFallback(p: Pending, server: InetSocketAddress, truncated: ByteArray) {
        // Lo que el cliente acepta por UDP; un poco más de 512 B suele caber en su búfer.
        val limit = maxOf(DnsPacket.ednsSize(p.query), 1232).coerceAtMost(4096)
        try {
            tcpPool.execute {
                try {
                    val full = queryTcp(server, p.query)
                    val usable = full != null && full.size <= limit && !DnsPacket.isTruncated(full) &&
                        u16(full, 0) == u16(p.query, 0) && DnsPacket.questionKey(full) == p.key
                    if (usable) {
                        cache?.store(p.query, full!!)
                        deliverAll(p, full!!)
                    } else {
                        deliverAll(p, truncated)
                    }
                } catch (t: Throwable) {
                    deliverAll(p, truncated) // una sola vez: deliverAll ya vació a los que esperaban
                }
            }
        } catch (e: RejectedExecutionException) {
            deliverAll(p, truncated)
        }
    }

    private fun queryTcp(server: InetSocketAddress, query: ByteArray): ByteArray? = try {
        Socket().use { s ->
            s.bind(null) // reserva el descriptor: sin él no se puede proteger
            protectTcp(s)
            s.soTimeout = TCP_READ_MS
            s.connect(server, TCP_CONNECT_MS)
            val out = s.getOutputStream()
            out.write(byteArrayOf((query.size shr 8).toByte(), query.size.toByte()))
            out.write(query)
            out.flush()
            val input = DataInputStream(s.getInputStream())
            val n = input.readUnsignedShort()
            if (n < 12) null else ByteArray(n).also { input.readFully(it) }
        }
    } catch (e: Exception) {
        null
    }

    // --- Entrega ---------------------------------------------------------------------------

    /** [response] llegó (o null: la consulta se rindió): a cada uno de los que esperaban. */
    private fun deliverAll(p: Pending, response: ByteArray?) {
        for (w in p.finish()) complete(w, response)
    }

    /**
     * Entrega a [w] una sola vez. Con respuesta: con su id y las mayúsculas de su pregunta. Sin ella, o
     * con un error del servidor, su caducada si la tiene (nunca una negativa: la caché no las guarda así).
     */
    private fun complete(w: Waiter, response: ByteArray?) {
        if (!w.delivered.compareAndSet(false, true)) return
        w.staleTimer?.cancel(false)
        val out: ByteArray? = when {
            w.stale != null && (response == null || isServerError(response)) -> {
                staleServed.incrementAndGet()
                w.stale
            }
            response == null -> null
            else -> personalize(response, w)
        }
        try {
            w.done(out)
        } catch (e: Exception) {
            // un fallo al contestar una consulta no debe tumbar las demás
        }
    }

    private fun personalize(response: ByteArray, w: Waiter): ByteArray {
        val out = response.copyOf()
        put16(out, 0, w.originalId)
        val end = DnsPacket.parseQuestion(w.query)?.end ?: return out
        if (end <= out.size) System.arraycopy(w.query, 12, out, 12, end - 12)
        return out
    }

    override fun close() {
        closed = true
        synchronized(socketLock) { socket.close() }
        retired.forEach { it.close() }
        timers.shutdownNow()
        tcpPool.shutdownNow()
        try {
            dotTransport?.close()
        } catch (e: Exception) {
        }
        pending.clear()
        inflight.clear()
    }

    private fun now() = clock()

    /** Una tarea de temporizador que falla cancelaría sólo su ejecución; así ni siquiera deja traza fatal. */
    private fun safe(block: () -> Unit) = Runnable {
        try {
            block()
        } catch (t: Throwable) {
            // el hilo de los temporizadores sirve a todas las consultas
        }
    }

    companion object {
        /** Cada cuánto se repite una consulta a la que nadie contesta. */
        const val INSIST_MS = 1_000L

        /** Entre un socket nuevo y otro, cuando no contesta nadie. */
        const val FRESH_GAP_MS = 3_000L

        /** Lo que se sigue oyendo el socket retirado: lo que dura una consulta. */
        const val LINGER_MS = 4_000L

        /** RFC 8767: cuánto se espera a la red antes de contestar con la caducada. */
        const val STALE_FALLBACK_MS = 500L

        /** Cuántas consultas iguales pueden colgar de una sola en vuelo. */
        const val MAX_WAITERS = 64

        /** Las entradas más usadas que se renuevan tras un cambio de red. */
        const val WARM_UP_COUNT = 20

        /** Atascos seguidos (sin respuesta de nadie entre medias) tras los cuales se pasa a DoT. */
        const val DOT_AFTER_STALLS = 2
        const val DOT_MODE_MS = 5 * 60_000L
        const val DOT_PROBE_MS = 30_000L

        /** Las veces que se pregunta por el [Canary] antes de dejarlo para cuando haya red. */
        const val ASK_TIMES = 4

        /** Si no se pudo saber, o la red no deja cifrar: cuándo volver a mirar. */
        const val CHECK_AGAIN_MS = 5 * 60_000L

        /** Sabido ya quién contesta. */
        const val CHECK_OK_MS = 60 * 60_000L

        private const val DOT_OFF = Long.MIN_VALUE
        private const val MAX_PENDING = 2048
        private const val MAX_RESPONSE = 65_535 // el máximo de UDP: una respuesta grande no se corta
        private const val STREAK_WINDOW_MS = 10_000L
        private const val STREAK_TO_MARK_DOWN = 3
        private const val DOWN_FOR_MS = 30_000L
        private const val RECENT = 50
        private const val REBUILD_AFTER = 5
        private const val MAX_BACKOFF_MS = 1_000L
        private const val IPV6_BACKOFF_MS = 60_000L
        private const val TCP_THREADS = 4
        private const val TCP_QUEUE = 32
        private const val TCP_CONNECT_MS = 2_000
        private const val TCP_READ_MS = 3_000

        /** Cuánto se espera a que alguien conteste bien cuando otro ya contestó con un error. */
        const val ERROR_GRACE_MS = 400L

        /** SERVFAIL, NOTIMP, REFUSED...: todo lo que no es «aquí está» (0) ni «no existe» (3). */
        private fun isServerError(b: ByteArray): Boolean = (b[3].toInt() and 0xF).let { it != 0 && it != 3 }

        private fun u16(b: ByteArray, o: Int) = ((b[o].toInt() and 0xFF) shl 8) or (b[o + 1].toInt() and 0xFF)

        private fun put16(b: ByteArray, o: Int, v: Int) {
            b[o] = (v shr 8).toByte()
            b[o + 1] = v.toByte()
        }
    }
}
