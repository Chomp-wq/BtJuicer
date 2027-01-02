package com.secretsavior.filter

/** La red por la que sale el teléfono. Nunca es nuestra VPN, sino la que lleva debajo. */
data class Net(
    val id: Long,
    /** Android la da por buena. Con DNS privado estricto eso incluye que el DNS privado conteste. */
    val validated: Boolean,
    val portal: Boolean = false,
    val otherVpn: Boolean = false,
    /** Datos móviles. */
    val cell: Boolean = false,
    /** Android acaba de comprobar que hay internet pero el DNS privado no le contesta. */
    val dnsBroken: Boolean = false,
)

/** Lo que se vio al probar una red (ver [NetProbe]). Sin datos todo es «no», y con eso no se cambia nada. */
data class Probe(
    /** Android resuelve con el DNS privado puesto: el filtro funciona aquí, diga lo que diga la validación. */
    val system: Boolean = false,
    /** Proveedores que Android podría usar aquí: aceptan TLS en el 853 y la red resuelve su nombre. */
    val usable: Set<Provider> = emptySet(),
    /** La VPN de reserva llega a nuestros resolutores, por el DNS de siempre (53) o cifrado. */
    val dns53: Boolean = false,
    val https: Boolean = false,
) {
    val internet: Boolean get() = system || usable.isNotEmpty() || dns53 || https
}

/** Lo que hay ahora mismo. [now] cuenta sólo el tiempo con el teléfono despierto. */
class Inputs(
    val now: Long,
    val wanted: Boolean,
    /** La app puede escribir el DNS privado (incluye que el teléfono lo tenga). */
    val canSet: Boolean,
    val dns: SystemDns.Setting,
    val preferred: Provider,
    val vpnRunning: Boolean,
    /** Función y no valor: preguntárselo a Android echa a la VPN que esté puesta, así que sólo si hace falta. */
    val vpnAllowed: () -> Boolean,
    val net: Net?,
    /** Una Wi-Fi conectada que Android no usa porque no la da por buena: mientras tanto gasta los datos. */
    val spareWifi: Net? = null,
    /** La VPN está en marcha pero a la mayoría de las consultas no les contesta nadie. */
    val vpnStuck: Boolean = false,
    /** Se está viendo u oyendo algo que un corte de las conexiones estropearía. */
    val busy: () -> Boolean = { false },
) {
    val strict: Boolean = dns.mode == SystemDns.STRICT
    val ours: Provider? = if (strict) Provider.byHost(dns.host) else null

    /** El filtro del sistema que está trabajando; con la VPN encima no trabaja ninguno. */
    val working: Provider? = ours.takeIf { !vpnRunning }
}

/** Lo que se recuerda entre decisiones. Vive en memoria: al renacer el proceso se vuelve a mirar todo. */
data class Memory(
    val started: Boolean = false,
    // --- La red actual: se olvida al cambiar de red
    val net: Long? = null,
    /** Desde cuándo se está en ella. */
    val netAt: Long = 0,
    /** Datos móviles donde la VPN no resuelve: se queda el DNS privado. */
    val cellDns: Boolean = false,
    val validated: Boolean = false,
    /** Desde cuándo está la red sin validar con lo que hay puesto. */
    val badSince: Long = 0,
    val probe: Probe? = null,
    val probingUntil: Long = 0,
    val nextProbe: Long = 0,
    val tries: Int = 0,
    /** Ya se le pidió a Android que vuelva a mirar. */
    val nudged: Boolean = false,
    /** Contestan a la prueba pero Android no consigue usarlos en esta red. */
    val distrust: Set<Provider> = emptySet(),
    val distrustUntil: Long = 0,
    /** El último que se puso aquí: si alguien lo quita se repone éste. */
    val choice: Provider? = null,
    /** Cuándo mirar si ya se puede volver al preferido. */
    val backAt: Long = 0,
    // --- La Wi-Fi conectada que Android no usa
    val wifi: Long? = null,
    /** Cuándo probarla. */
    val wifiAt: Long = 0,
    /** La prueba dice que sólo le estorba el DNS privado. */
    val wifiBlocks: Boolean = false,
    /** Redes con las que ya se intentó: si ni así las quiso Android, no se repite. */
    val wifiTried: List<Long> = emptyList(),
    /** La última que Android sí aceptó con la reserva, y desde cuándo se puede volver a intentar con ella. */
    val wifiLiked: Long? = null,
    val wifiLikedAt: Long = 0,
    // --- Lo demás
    val ours: Provider? = null,
    /** Cuándo se puso el DNS actual: la validación anterior no dice nada de él. */
    val dnsAt: Long = LONG_AGO,
    /** Cuánto hay que llevar en una Wi-Fi para volver al DNS privado: algo sólo si se va y se viene. */
    val stay: Long = 0,
    /** La última red era de datos móviles; null = aún no hubo ninguna. Quedarse sin red no cuenta. */
    val lastCell: Boolean? = null,
    /** A la red de ahora se llegó desde una Wi-Fi. */
    val fromWifi: Boolean = false,
    /** Últimas redes que no dejan pasar el 853: al volver a una no se repite la espera. */
    val blocked: List<Long> = emptyList(),
    val vpnAt: Long? = null,
    val vpnFails: Int = 0,
    val vpnNotBefore: Long = 0,
    val writeNotBefore: Long = 0,
    /** Veces seguidas que se repuso el filtro. */
    val repairs: Int = 0,
    val repairedAt: Long = LONG_AGO,
    /** El usuario pidió comprobar: se prueba aunque todo parezca bien. */
    val force: Boolean = false,
) {
    val blockedHere: Boolean get() = net != null && net in blocked

    companion object {
        const val LONG_AGO = Long.MIN_VALUE / 4
    }
}

sealed interface Action {
    data object None : Action

    /** Parar la VPN y poner [p] en el DNS privado. */
    data class SetDns(val p: Provider) : Action

    /** Quitar el DNS privado estricto y tener la VPN en marcha. */
    data object UseVpn : Action
    data object StopVpn : Action

    /** Probar la red; el resultado vuelve por [FilterLogic.absorb]. */
    data object Test : Action

    /** Probar la Wi-Fi que Android no usa; el resultado vuelve por [FilterLogic.absorbWifi]. */
    data object TestWifi : Action
}

/** [wakeAt]: cuándo volver a decidir si no pasa nada antes (null = cuando pase algo). */
class Decision(val action: Action, val state: FilterState, val memory: Memory, val wakeAt: Long? = null)

/**
 * Qué filtro toca. Pura: se prueba sin Android.
 *
 * En una Wi-Fi, el DNS privado con el proveedor preferido. La VPN entra si la app no puede ponerlo o
 * si está demostrado que esta red no lo deja pasar, y se deja en cuanto pasa. Con los dos a la vez
 * el teléfono se queda sin DNS: eso se deshace antes que nada.
 *
 * Con datos móviles, la VPN siempre que se pueda. El DNS privado de Android va por una única
 * conexión cifrada, y la cobertura las corta sin avisar: medido, una que muere en silencio deja al
 * teléfono 55 s sin abrir nada con la red dada por buena (el motor propio, por UDP, 6 s), y si falla
 * justo al conectar Android no lo vuelve a intentar hasta pasado un minuto, luego dos, cuatro...
 * Además el cambio sale gratis: al pasar de Wi-Fi a datos las conexiones se cortan igual.
 *
 * Cada cambio corta conexiones, así que hace falta la prueba de red para cambiar algo que ya está
 * puesto: que Android diga «sin validar» sólo sirve para decidir probar.
 */
object FilterLogic {

    /** Lo que se le da a Android para validar una red o un proveedor nuevo antes de sospechar. */
    const val SETTLE_MS = 8_000L

    /**
     * Con el DNS privado puesto y la red sin validar, lo que se espera antes de probarla: lo que
     * tarda Android en rendirse con una consulta. Probar no cambia nada; esperar es estar sin internet.
     */
    const val PATIENCE_MS = 4_000L

    /** El proveedor contesta pero Android aún no lo usa: se mira otra vez por si estaba en ello. */
    const val RETRY_MS = 3_000L

    /** Volver a los datos antes de esto tras poner el DNS de una Wi-Fi es ir y venir: la próxima tendrá que durar. */
    const val FLAP_MS = 10 * 60_000L

    /** Con la pantalla en uso se deja la VPN: cada cuánto se mira si ya no. Apagar la pantalla también avisa. */
    const val BUSY_MS = 5 * 60_000L

    /** Tras pedirle que vuelva a mirar. */
    const val NUDGE_MS = 10_000L

    /** Con la reserva, o con un proveedor que no es el preferido: cada cuánto se mira si se puede volver. */
    const val REPROBE_MS = 30 * 60_000L

    /** Si Android suelta la red antes de esto tras cambiarle el DNS, fue por el DNS. */
    private const val DROPPED_MS = 2 * 60_000L

    /** Un fallo de una tarde no condena a un proveedor en la Wi-Fi de casa, que puede durar meses. */
    const val DISTRUST_MS = 6 * 60 * 60_000L

    const val VPN_START_MS = 6_000L

    /** Si no arranca tantas veces seguidas, con datos móviles se deja el DNS privado, que funciona. */
    const val MAX_VPN_FAILS = 3

    /** Con la reserva puesta por una Wi-Fi: lo que se le da a Android para pasarse a ella. */
    const val WIFI_TRIAL_MS = 60_000L

    /** Si alguien deshace el filtro [MAX_REPAIRS] veces seguidas se espera [REPAIR_REST_MS], no se pelea en bucle. */
    const val MAX_REPAIRS = 5
    const val REPAIR_REST_MS = 60_000L

    /** El permiso está pero el ajuste no cambia (alguna ROM): se trata como si no se pudiera. */
    const val WRITE_RETRY_MS = 6 * 60 * 60_000L

    private const val TEST_STUCK_MS = 15_000L
    private const val MAX_BLOCKED = 8

    fun decide(i: Inputs, before: Memory): Decision {
        if (!i.wanted) return Decision(Action.None, asIs(i), before)
        val m = observe(i, before)
        val canSet = i.canSet && i.now >= m.writeNotBefore
        return when {
            i.vpnRunning && i.strict -> when {
                !canSet || resting(i, m) -> Decision(Action.StopVpn, asIs(i), m)
                wantsVpn(i, m) -> repair(i, m, Action.UseVpn)
                i.ours != null -> Decision(Action.StopVpn, asIs(i), m)
                else -> repair(i, m, Action.SetDns(m.choice ?: i.preferred))
            }
            i.ours != null -> onSystemDns(i, m, i.ours, canSet)
            i.vpnRunning -> if (canSet) onFallback(i, m) else wait(m, FilterState.OnVpn(networkBlocks = false))
            else -> unfiltered(i, m, canSet)
        }
    }

    /** Pone la memoria al día: cada plazo cuenta desde que cambió aquello de lo que depende. */
    private fun observe(i: Inputs, before: Memory): Memory {
        var m = before
        val ok = i.net?.validated == true
        // Se pasó a una Wi-Fi con la VPN, se le puso un proveedor y Android la soltó: ahí no le vale
        // ninguno. Sin apuntarlo se repetiría cada media hora, con cortes cada vez.
        if (
            m.started && m.net != null && i.net?.id != m.net && m.net == m.wifiLiked &&
            i.ours != null && i.ours == m.ours && i.now - m.dnsAt < DROPPED_MS
        ) {
            m = m.copy(wifiTried = (m.wifiTried + m.net!!).takeLast(MAX_BLOCKED))
        }
        if (!m.started || i.net?.id != m.net) {
            m = m.copy(
                net = i.net?.id, netAt = i.now, cellDns = false,
                validated = ok, badSince = i.now, probe = null, probingUntil = 0, nextProbe = 0,
                tries = 0, nudged = false, distrust = emptySet(), choice = null, backAt = 0,
            )
            if (i.net != null) m = m.copy(fromWifi = m.lastCell == false, lastCell = i.net.cell)
        }
        val here = i.net?.id
        if (here != null && here in m.wifiTried) {
            m = m.copy(wifiTried = m.wifiTried - here, wifiLiked = here, wifiLikedAt = i.now + REPROBE_MS)
        }
        if (i.spareWifi?.id != m.wifi) {
            val rest = if (i.spareWifi != null && i.spareWifi.id == m.wifiLiked) m.wifiLikedAt else 0L
            m = m.copy(wifi = i.spareWifi?.id, wifiAt = maxOf(i.now + SETTLE_MS, rest), wifiBlocks = false)
        }
        if (i.ours != m.ours) {
            m = m.copy(ours = i.ours)
            if (i.ours != null) {
                m = m.copy(
                    dnsAt = if (m.started) i.now else Memory.LONG_AGO,
                    badSince = i.now, probe = null, probingUntil = 0, nextProbe = 0, nudged = false,
                )
            }
        }
        if (ok != m.validated) {
            m = m.copy(validated = ok, badSince = i.now)
            if (i.ours != null) m = m.copy(probe = null, nextProbe = 0, tries = 0, nudged = false)
        }
        if (m.distrust.isNotEmpty() && i.now >= m.distrustUntil) m = m.copy(distrust = emptySet())
        if (i.vpnRunning) m = m.copy(vpnFails = 0)
        if (i.vpnRunning || i.ours != null) m = m.copy(vpnAt = null)
        return m.copy(started = true)
    }

    /** El DNS privado es de los nuestros y no hay VPN. */
    private fun onSystemDns(i: Inputs, m: Memory, p: Provider, canSet: Boolean): Decision {
        val net = i.net
        // Sin red no hay nada que probar, y en un portal hay que iniciar sesión primero.
        if (net == null || net.portal) return wait(m, FilterState.On(p, verified = false))
        val reserve = canSet && prefersVpn(i, m)
        if (reserve && canUseVpn(i, m)) {
            // Al encender el teléfono también se acaba de poner el DNS, pero eso no es ir y venir.
            return useVpn(i, m.copy(stay = if (m.fromWifi && i.now - m.dnsAt < FLAP_MS) FLAP_MS else 0))
        }
        val r = m.probe
        val good = r?.usable.orEmpty() - m.distrust
        // Una prueba que no vio nada no contradice a Android: hay ROM que cortan la red a la app.
        val healthy = if (r == null || !r.internet) net.validated else r.system || net.validated && p in good
        if (healthy) {
            val away = canSet && p != i.preferred && i.preferred !in m.distrust
            if (away && i.preferred in good) return setDns(i, m, i.preferred)
            val settled = m.dnsAt + SETTLE_MS
            val state = FilterState.On(p, verified = r?.system == true || net.validated && i.now >= settled)
            if (m.force || away && i.now >= m.backAt || !net.validated && i.now >= m.nextProbe) return test(i, m, state)
            // Se funciona por los datos mientras una Wi-Fi espera: puede que sólo le estorbe el filtro.
            val wifi = i.spareWifi?.id?.takeIf { canSet && net.validated && it !in m.wifiTried }
            if (wifi != null && m.wifiBlocks && canUseVpn(i, m)) {
                val tried = m.copy(wifiBlocks = false, wifiTried = (m.wifiTried + wifi).takeLast(MAX_BLOCKED), probe = null)
                return useVpn(i, tried, i.now + WIFI_TRIAL_MS)
            }
            if (wifi != null && i.now >= m.wifiAt) {
                return Decision(Action.TestWifi, state, m.copy(wifiAt = i.now + REPROBE_MS), i.now + REPROBE_MS)
            }
            return wait(
                m, state, m.wifiAt.takeIf { wifi != null },
                settled.takeIf { !state.verified }, m.backAt.takeIf { away }, m.nextProbe.takeIf { !net.validated },
                m.vpnNotBefore.takeIf { reserve && it > i.now },
            )
        }

        val patience = if (m.force || m.blockedHere || net.dnsBroken) 0 else PATIENCE_MS
        if (r == null && i.now < m.badSince + patience) {
            return wait(m, FilterState.On(p, verified = false), m.badSince + patience)
        }
        val blocks = r != null && r.internet && p !in good
        val state = if (blocks) FilterState.NetworkBlocks(p) else FilterState.On(p, verified = false)
        if (r == null || i.now >= m.nextProbe) return test(i, m, state)
        if (canSet && p !in good) {
            pick(good, i.preferred)?.let { return setDns(i, m, it) }
            if (r.dns53 && canUseVpn(i, m)) return useVpn(i, m)
        }
        return wait(m, state, m.nextProbe)
    }

    /** Filtra la VPN: son datos móviles, o esta red (u otra anterior) no dejaba pasar el DNS privado. */
    private fun onFallback(i: Inputs, m: Memory): Decision {
        val net = i.net
        val r = m.probe
        if (net != null && net.cell && !m.cellDns) return onCell(i, m, r)
        val state = when {
            // Ni el 853 ni el 53: la VPN tampoco puede resolver nada.
            r != null && r.internet && !r.dns53 -> FilterState.NetworkBlocks(i.preferred)
            else -> FilterState.OnVpn(networkBlocks = true)
        }
        if (net == null || net.portal) return wait(m, state)
        // Recién vuelto a una Wi-Fi que va y viene: cambiar cortaría las conexiones cada vez.
        val calm = m.netAt + m.stay
        if (i.now < calm && !i.vpnStuck && !m.force) return wait(m, state, calm)
        pick(r?.usable.orEmpty() - m.distrust, i.preferred)?.let {
            // La VPN filtra igual, y al quitarla Android cierra todas las conexiones: un vídeo a medias se para.
            if (!i.vpnStuck && i.busy()) return wait(m, state, i.now + BUSY_MS)
            // Si hubo que esperar, lo que se vio al llegar ya no vale.
            return if (i.now < m.nextProbe) setDns(i, m, it) else test(i, m, state)
        }
        // Aquí la VPN tampoco puede. Con el DNS privado puesto Android la da por mala y usa los datos.
        if (r != null && r.internet && !r.dns53) return repair(i, m, Action.SetDns(m.choice ?: i.preferred))
        // Recién conectada: sus primeros segundos no dicen nada.
        val settled = m.badSince + SETTLE_MS
        if (r == null && !net.validated && !m.force && i.now < settled) return wait(m, state, settled)
        return if (i.now < m.nextProbe) wait(m, state, m.nextProbe) else test(i, m, state)
    }

    /** La VPN con datos móviles: no se toca mientras resuelva, ni se gasta en probar otra cosa. */
    private fun onCell(i: Inputs, m: Memory, r: Probe?): Decision {
        val state = FilterState.OnVpn(networkBlocks = false, mobile = true)
        if (i.net!!.portal || !i.vpnStuck) return wait(m.copy(force = false), state)
        if (r != null && r.internet && !r.dns53) {
            val p = pick(r.usable - m.distrust, i.preferred) ?: i.preferred
            return repair(i, m.copy(cellDns = true), Action.SetDns(p))
        }
        return if (r != null && i.now < m.nextProbe) wait(m, state, m.nextProbe) else test(i, m, state)
    }

    /** Ni VPN ni un DNS privado de los nuestros. */
    private fun unfiltered(i: Inputs, before: Memory, canSet: Boolean): Decision {
        var m = before
        m.vpnAt?.let {
            if (i.now < it + VPN_START_MS) return wait(m, FilterState.Checking, it + VPN_START_MS)
            m = vpnFailed(i, m)
        }
        if (canSet) {
            return if (wantsVpn(i, m)) repair(i, m, Action.UseVpn)
            else repair(i, m, Action.SetDns(m.choice ?: i.preferred))
        }
        if (i.strict) return wait(m, asIs(i)) // con otro nombre puesto la VPN no tendría DNS
        if (i.now < m.vpnNotBefore) return wait(m, asIs(i), m.vpnNotBefore)
        return if (i.vpnAllowed()) repair(i, m, Action.UseVpn) else wait(m, asIs(i))
    }

    /** Lo que dice la prueba. El segundo valor: hay que pedirle a Android que vuelva a mirar la red. */
    fun absorb(i: Inputs, before: Memory, r: Probe): Pair<Memory, Boolean> {
        val m = observe(i, before).copy(probe = r, probingUntil = 0)
        val net = i.net ?: return m to false
        val p = i.working
        val open = p != null && p in r.usable - m.distrust
        // Ya resuelve, pero Android reintenta cada vez más tarde (hasta una hora): se le avisa.
        val nudge = p != null && !net.validated && !m.nudged && r.system
        // A la prueba le contesta y a Android no. Si se le atragantó al conectar no vuelve a probarlo
        // hasta pasado un minuto (y luego dos, cuatro...) por más que se le avise; con otro empieza ya.
        val deaf = open && !net.validated && !r.system
        val again = before.probe?.let { p in it.usable && !it.system } == true
        val distrust = if (deaf && (net.dnsBroken || again)) m.distrust + p!! else m.distrust
        val good = r.usable - distrust
        val blocks = r.internet && !r.system && good.isEmpty()
        val settled = r.system || (if (p == null) blocks else net.validated && open)
        val pause = when {
            settled -> REPROBE_MS
            nudge -> NUDGE_MS
            deaf && distrust == m.distrust -> RETRY_MS
            else -> backoff(m.tries)
        }
        return m.copy(
            distrust = distrust,
            distrustUntil = if (distrust == m.distrust) m.distrustUntil else i.now + DISTRUST_MS,
            nudged = m.nudged || nudge,
            tries = m.tries + 1,
            nextProbe = i.now + pause,
            backAt = i.now + REPROBE_MS,
            blocked = when {
                !r.internet -> m.blocked
                blocks -> (m.blocked - net.id + net.id).takeLast(MAX_BLOCKED)
                else -> m.blocked - net.id
            },
        ) to nudge
    }

    /** Lo que dice la prueba de la Wi-Fi que Android no usa. */
    fun absorbWifi(m: Memory, id: Long, r: Probe): Memory {
        // Importa el que está puesto: aunque otro sí pase, con éste Android no la da por buena.
        val p = m.ours ?: return m
        return if (id != m.wifi) m else m.copy(wifiBlocks = p !in r.usable && r.dns53)
    }

    /** Se pidió la VPN y no llegó a arrancar: se espera cada vez más antes de volver a intentarlo. */
    fun vpnFailed(i: Inputs, m: Memory): Memory {
        // Con el DNS a mano cada intento son unos segundos sin filtro; sin él es lo único que hay.
        val most = if (i.canSet) 60 * 60_000L else 10 * 60_000L
        return m.copy(
            vpnAt = null, vpnFails = m.vpnFails + 1,
            vpnNotBefore = i.now + (30_000L shl minOf(m.vpnFails, 7)).coerceAtMost(most),
        )
    }

    /** El usuario quiere que se mire otra vez: nada de lo aprendido cuenta, salvo qué redes bloquean. */
    fun recheck(m: Memory): Memory = m.copy(
        probe = null, nextProbe = 0, tries = 0, nudged = false, distrust = emptySet(), backAt = 0,
        vpnNotBefore = 0, writeNotBefore = 0, repairs = 0, force = true,
    )

    /** Aquí filtra mejor la VPN, y se puede usar. */
    private fun wantsVpn(i: Inputs, m: Memory): Boolean = (m.blockedHere || prefersVpn(i, m)) && canUseVpn(i, m)

    /** Datos móviles, y la VPN no ha demostrado que aquí no sirve o que en este teléfono no arranca. */
    private fun prefersVpn(i: Inputs, m: Memory): Boolean =
        i.net?.cell == true && !m.cellDns && m.vpnFails < MAX_VPN_FAILS

    private fun canUseVpn(i: Inputs, m: Memory): Boolean =
        // Otra VPN puesta por el usuario no se echa para esto.
        i.net?.otherVpn != true && i.now >= m.vpnNotBefore && i.vpnAllowed()

    private fun pick(good: Set<Provider>, preferred: Provider): Provider? =
        (listOf(preferred) + Provider.entries).firstOrNull { it in good }

    private fun setDns(i: Inputs, m: Memory, p: Provider) = Decision(
        Action.SetDns(p), asIs(i), m.copy(choice = p, backAt = i.now + REPROBE_MS),
    )

    private fun useVpn(i: Inputs, m: Memory, lookAgain: Long = i.now + REPROBE_MS) = Decision(
        Action.UseVpn, asIs(i), m.copy(vpnAt = i.now.takeIf { !i.vpnRunning }, nextProbe = lookAgain),
    )

    private fun resting(i: Inputs, m: Memory) = m.repairs >= MAX_REPAIRS && i.now < m.repairedAt + REPAIR_REST_MS

    /** Reponer lo que alguien quitó (el usuario, el sistema, otra VPN), con tope. */
    private fun repair(i: Inputs, m: Memory, a: Action): Decision {
        if (resting(i, m)) return wait(m, asIs(i), m.repairedAt + REPAIR_REST_MS)
        val streak = if (i.now < m.repairedAt + REPAIR_REST_MS) m.repairs + 1 else 1
        val n = m.copy(repairs = streak, repairedAt = i.now)
        return if (a is Action.SetDns) setDns(i, n, a.p) else useVpn(i, n)
    }

    private fun test(i: Inputs, m: Memory, state: FilterState): Decision {
        if (i.now < m.probingUntil) return wait(m, state, m.probingUntil)
        val until = i.now + TEST_STUCK_MS // por si el hilo de la prueba muriera sin contestar
        return Decision(Action.Test, state, m.copy(probingUntil = until, force = false), until)
    }

    private fun wait(m: Memory, state: FilterState, vararg until: Long?) =
        Decision(Action.None, state, m, until.filterNotNull().minOrNull())

    /**
     * Tope de un minuto: si se entró en la red con su línea caída, Android tarda hasta diez minutos
     * en volver a mirar, y hasta entonces no hay DNS aunque ya haya internet.
     */
    private fun backoff(tries: Int): Long = (15_000L shl minOf(tries, 6)).coerceAtMost(60_000L)

    /** El estado sin interpretar nada: lo que hay puesto. */
    private fun asIs(i: Inputs): FilterState = when {
        i.working != null -> FilterState.On(i.working, verified = i.net?.validated == true)
        i.vpnRunning && !i.strict -> FilterState.OnVpn(networkBlocks = false)
        else -> FilterState.Off(otherHost = i.strict && i.ours == null)
    }
}

/**
 * El bucle: leer, decidir, actuar, hasta que no haya nada que cambiar. Aparte de [FilterKeeper]
 * para poder probarlo contra un teléfono de mentira durante horas simuladas. Un solo hilo.
 */
class FilterMachine(private val w: World) {

    interface World {
        fun read(): Inputs

        /** Para la VPN y pone [p]. Devuelve si quedó puesto. */
        fun setDns(p: Provider): Boolean

        /** Quita el DNS privado estricto y arranca la VPN si no corre. false = no se pudo. */
        fun useVpn(): Boolean
        fun stopVpn()

        /** Prueba [net] sin bloquear y contesta por [tested] con los mismos argumentos. */
        fun test(net: Net, working: Provider?)

        /** Igual con la Wi-Fi que Android no usa; contesta por [testedWifi]. */
        fun testWifi(net: Net)
        fun nudge()
        fun wakeAt(at: Long?)
        fun publish(s: FilterState)
    }

    var memory = Memory()
        private set

    fun step() {
        repeat(MAX_CHAIN) {
            val i = w.read()
            val d = FilterLogic.decide(i, memory)
            memory = d.memory
            when (val a = d.action) {
                Action.None, Action.Test, Action.TestWifi -> {
                    w.publish(d.state)
                    w.wakeAt(d.wakeAt)
                    if (a == Action.Test && i.net != null) w.test(i.net, i.working)
                    if (a == Action.TestWifi && i.spareWifi != null) w.testWifi(i.spareWifi)
                    return
                }
                Action.StopVpn -> w.stopVpn()
                is Action.SetDns ->
                    if (!w.setDns(a.p)) memory = memory.copy(writeNotBefore = i.now + FilterLogic.WRITE_RETRY_MS)
                Action.UseVpn -> if (!w.useVpn()) {
                    i.ours?.let { w.setDns(it) } // sin reserva: mejor filtrado y sin red aquí que sin filtro
                    memory = FilterLogic.vpnFailed(i, memory)
                }
            }
        }
        // Algo no obedece (la VPN no para, el ajuste rebota): se deja respirar.
        w.wakeAt(w.read().now + FilterLogic.REPAIR_REST_MS)
    }

    fun tested(net: Long, working: Provider?, r: Probe) {
        val i = w.read()
        if (i.net?.id != net || i.working != working) {
            memory = memory.copy(probingUntil = 0) // la prueba era de otra cosa
        } else {
            val (m, nudge) = FilterLogic.absorb(i, memory, r)
            memory = m
            if (nudge) w.nudge()
        }
        step()
    }

    fun testedWifi(net: Long, r: Probe) {
        memory = FilterLogic.absorbWifi(memory, net, r)
        step()
    }

    fun recheck() {
        memory = FilterLogic.recheck(memory)
        step()
    }

    /** El usuario eligió [p]: se pone ya. Si la reserva está en marcha se usará al volver. */
    fun prefer(p: Provider) {
        memory = FilterLogic.recheck(memory).copy(choice = null)
        val i = w.read()
        if (i.wanted && i.canSet && !i.vpnRunning) w.setDns(p)
        step()
    }

    private companion object {
        const val MAX_CHAIN = 6
    }
}
