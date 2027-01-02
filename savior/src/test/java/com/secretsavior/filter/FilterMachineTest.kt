package com.secretsavior.filter

import com.secretsavior.filter.Provider.ADGUARD
import com.secretsavior.filter.Provider.CLEANBROWSING
import com.secretsavior.filter.Provider.CLOUDFLARE
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.PriorityQueue
import java.util.Random

/**
 * [FilterMachine] contra un teléfono de mentira con reloj virtual: horas de red en un instante. Lo
 * que importa se mide siempre: cambios hechos (cada uno corta conexiones), tiempo sin filtro y
 * tiempo sin DNS habiendo salida.
 */
class FilterMachineTest {

    /** Lo que deja pasar una red. Se puede cambiar sobre la marcha con [Phone.alter]. */
    private class Wifi(
        val id: Long,
        var dot: Set<Provider> = Provider.entries.toSet(),
        var names: Boolean = true,
        var dns53: Boolean = true,
        var internet: Boolean = true,
        var portal: Boolean = false,
        /** Contestan a la prueba, pero el DNS privado de Android no se entiende con ellos. */
        var androidFails: Set<Provider> = emptySet(),
        /** No es una Wi-Fi sino los datos móviles. */
        val cell: Boolean = false,
    )

    private class Phone(
        var canSet: Boolean = true,
        var vpnAllowed: Boolean = true,
        /** La VPN arranca de verdad cuando se le pide. */
        var vpnStarts: Boolean = true,
        /** El ajuste obedece. */
        var writable: Boolean = true,
        var dns: SystemDns.Setting = SystemDns.Setting(SystemDns.AUTO, null),
    ) : FilterMachine.World {

        private class Event(val at: Long, val n: Int, val run: () -> Unit)

        var now = 1_000L
        private var seq = 0
        private val events = PriorityQueue<Event>(compareBy<Event> { it.at }.thenBy { it.n })
        private fun later(ms: Long, run: () -> Unit) { events += Event(now + ms, seq++, run) }

        var preferred = CLOUDFLARE

        /** Hay un vídeo puesto. */
        var busy = false

        /** Android acepta la Wi-Fi que espera cuando se le pide que la mire. */
        var obeys = true
        var wifi: Wifi? = null
        var validated = false
        var vpn = false
        var state: FilterState = FilterState.Checking
        val machine = FilterMachine(this)

        // --- Lo que se mide
        val changes = ArrayList<String>()
        var tests = 0
        var unfiltered = 0L
        var deaf = 0L
        var both = 0L

        private fun strictHost() = dns.host.takeIf { dns.mode == SystemDns.STRICT }
        private fun reaches(p: Provider?) = p != null && wifi!!.names && p in wifi!!.dot && p !in wifi!!.androidFails

        /** Los que Android consiguió usar en esta red. Si falla no vuelve a probarlo hasta pasado un rato, se le diga lo que se le diga. */
        private val dotReady = HashSet<Provider>()
        private val dotTrying = HashSet<Provider>()
        private var visit = 0
        private val strictWorks: Boolean
            get() = Provider.byHost(strictHost()).let { p -> reaches(p) && p in dotReady }

        private fun tryDot(p: Provider?, wait: Long = 60_000L) {
            if (p == null || wifi == null || p in dotReady) return
            dotTrying += p
            if (reaches(p) && wifi!!.internet) { dotReady += p; return }
            val v = visit
            later(wait) {
                if (v != visit) return@later
                if (Provider.byHost(strictHost()) == p) tryDot(p, minOf(2 * wait, 3_600_000L)) else dotTrying -= p
            }
        }

        /** Android comprobó que hay internet y que el DNS privado no contesta. */
        private var dnsBroken = false

        /** ¿Resuelven las apps? */
        fun resolves(): Boolean = when {
            strictHost() != null -> !vpn && strictWorks
            vpn -> wifi!!.dns53
            else -> true
        }

        fun run(ms: Long) {
            val end = now + ms
            while (true) {
                val next = events.peek()?.takeIf { it.at <= end }
                val to = next?.at ?: end
                val w = wifi
                if (w != null && w.internet && !w.portal) {
                    if (!resolves()) deaf += to - now
                    if (!vpn && Provider.byHost(strictHost()) == null) unfiltered += to - now
                    if (vpn && strictHost() != null) both += to - now
                }
                now = to
                if (next == null) return
                events.poll()
                next.run()
            }
        }

        // --- Android: valida al conectar y al cambiar el DNS; si falla insiste cada vez más tarde.
        private var round = 0

        private fun evaluate(tries: Int, r: Int) {
            val w = wifi ?: return
            if (r != round) return
            val ok = w.internet && !w.portal && (if (strictHost() != null && !vpn) strictWorks else true)
            later(if (ok) 600 else 4_200) {
                if (r != round) return@later
                val mobile = data
                if (!ok && mobile != null && w !== mobile) { // Android vuelve a los datos; la Wi-Fi sigue conectada
                    waiting = w
                    connect(mobile)
                    return@later
                }
                val broken = !ok && w.internet && !w.portal
                if (validated != ok || dnsBroken != broken) { validated = ok; dnsBroken = broken; machine.step() }
                if (!ok) later(minOf(600_000L, 1_000L shl minOf(tries, 10))) { evaluate(tries + 1, r) }
            }
        }

        private fun reevaluate() {
            round++
            Provider.byHost(strictHost()).let { if (it !in dotTrying) tryDot(it) }
            evaluate(0, round)
        }

        private fun arrive(w: Wifi?) {
            wifi = w
            visit++
            dotReady.clear()
            dotTrying.clear()
            dnsBroken = false
        }

        fun connect(w: Wifi?) {
            arrive(w)
            validated = false
            reevaluate()
            machine.step()
        }

        fun alter(change: Wifi.() -> Unit) { wifi!!.change(); reevaluate() }

        /** El usuario (o el sistema) toca el ajuste. */
        fun userSets(s: SystemDns.Setting) {
            dns = s
            reevaluate()
            later(10) { machine.step() }
        }

        // --- Una Wi-Fi conectada mientras se usan los datos: sólo pasa a usarse si se valida.
        var waiting: Wifi? = null
        var asked = 0

        /** Los datos móviles, si están encendidos: a ellos vuelve Android cuando una Wi-Fi deja de valerle. */
        var data: Wifi? = null

        private fun evaluateWaiting() {
            val w = waiting ?: return
            later(600) {
                if (w !== waiting || !w.internet || w.portal) return@later
                if (strictHost() != null && Provider.byHost(strictHost()) !in (if (w.names) w.dot - w.androidFails else emptySet())) return@later
                waiting = null
                arrive(w)
                tryDot(Provider.byHost(strictHost()))
                validated = true
                round++
                machine.step()
            }
        }

        fun join(w: Wifi) { waiting = w; evaluateWaiting(); machine.step() }

        override fun testWifi(net: Net) {
            asked++
            val w = waiting
            later(3_000) {
                machine.testedWifi(net.id, if (w == null || !w.internet) Probe() else Probe(false, if (w.names) w.dot else emptySet(), w.dns53, true))
            }
        }

        // --- Lo que hace FilterKeeper
        override fun read() = Inputs(
            now, true, canSet, dns, preferred, vpn, { vpnAllowed },
            wifi?.let { Net(it.id, validated, it.portal, cell = it.cell, dnsBroken = dnsBroken) },
            waiting?.takeIf { !it.portal }?.let { Net(it.id, false) },
            vpnStuck = vpn && wifi?.let { it.internet && !it.dns53 } == true,
            busy = { busy },
        )

        private fun write(s: SystemDns.Setting): Boolean {
            if (!writable) return false
            if (s != dns) { changes += s.host ?: "auto"; userSets(s) }
            return true
        }

        override fun setDns(p: Provider): Boolean {
            stopVpn()
            return write(SystemDns.Setting(SystemDns.STRICT, p.host))
        }

        private var starting = 0
        override fun useVpn(): Boolean {
            if (dns.mode == SystemDns.STRICT && !write(SystemDns.Setting(SystemDns.AUTO, null))) return false
            if (vpn || !vpnAllowed) return vpn
            val s = ++starting
            later(800) {
                if (s != starting || !vpnStarts || dns.mode == SystemDns.STRICT) return@later
                vpn = true
                changes += "vpn"
                machine.step()
            }
            later(2_000) { if (!validated) reevaluate(); if (obeys) evaluateWaiting() }
            return true
        }

        override fun stopVpn() {
            starting++
            if (vpn) { vpn = false; changes += "fin vpn"; later(5) { machine.step() } }
        }

        override fun test(net: Net, working: Provider?) {
            tests++
            val w = wifi
            later(3_000) {
                val up = w != null && w === wifi && w.internet && !w.portal
                machine.tested(
                    net.id, working,
                    if (!up) Probe() else Probe(working != null && strictWorks, if (w!!.names) w.dot else emptySet(), w.dns53, true),
                )
            }
        }

        override fun nudge() = reevaluate()

        private var alarm = 0
        override fun wakeAt(at: Long?) {
            val a = ++alarm
            if (at != null) later(maxOf(0, at - now)) { if (a == alarm) machine.step() }
        }

        override fun publish(s: FilterState) { state = s }
    }

    private val sec = 1_000L
    private val min = 60 * sec
    private val hour = 60 * min
    private val none = emptySet<Provider>()
    private fun ours(p: Provider) = SystemDns.Setting(SystemDns.STRICT, p.host)

    @Test
    fun onANormalNetworkItIsSetOnceAndLeftAlone() {
        val f = Phone()
        f.connect(Wifi(1))
        f.run(24 * hour)
        assertEquals(listOf(CLOUDFLARE.host), f.changes)
        assertEquals(FilterState.On(CLOUDFLARE, true), f.state)
        assertEquals("ni una prueba de red", 0, f.tests)
        assertEquals(0, f.deaf)

        val again = Phone(dns = ours(CLOUDFLARE)) // el proceso renace con todo puesto
        again.connect(Wifi(1))
        again.run(24 * hour)
        assertTrue(again.changes.isEmpty())
        assertEquals(0, again.unfiltered)
    }

    @Test
    fun aNetworkThatBlocksPrivateDnsGoesToTheReserveAndBackWhenLeaving() {
        val f = Phone(dns = ours(CLOUDFLARE))
        f.connect(Wifi(1))
        f.run(hour)
        f.connect(Wifi(2, dot = none))
        f.run(20 * sec)
        assertEquals(FilterState.OnVpn(networkBlocks = true), f.state)
        assertTrue("sin internet ${f.deaf} ms", f.deaf <= 13 * sec)
        assertTrue("sin filtro ${f.unfiltered} ms", f.unfiltered <= 1 * sec)
        f.run(24 * hour)
        assertEquals("un cambio, y quieto todo el día", listOf("auto", "vpn"), f.changes)
        assertTrue("una prueba cada media hora: ${f.tests}", f.tests in 40..60)
        assertTrue(f.deaf <= 13 * sec)
        f.connect(Wifi(3))
        f.run(20 * sec)
        assertEquals(FilterState.On(CLOUDFLARE, true), f.state)
        assertEquals(listOf("auto", "vpn", "fin vpn", CLOUDFLARE.host), f.changes)
        assertEquals(0, f.both)
    }

    @Test
    fun aWifiThatBlocksIsUsedEvenWithMobileDataOn() {
        val f = Phone(dns = ours(CLOUDFLARE))
        f.connect(Wifi(1)) // los datos
        f.run(hour)
        f.join(Wifi(2, dot = none))
        f.run(20 * sec)
        assertEquals("ya va por la Wi-Fi", 2L, f.wifi!!.id)
        assertEquals(FilterState.OnVpn(networkBlocks = true), f.state)
        f.run(24 * hour)
        assertEquals("y se queda", listOf("auto", "vpn"), f.changes)
        f.connect(Wifi(1)) // fuera otra vez
        f.run(20 * sec)
        assertEquals(FilterState.On(CLOUDFLARE, true), f.state)
    }

    @Test
    fun aWifiThatFailedForAMomentIsUsedAgain() {
        val f = Phone(dns = ours(CLOUDFLARE))
        val office = Wifi(2, dot = none)
        f.connect(Wifi(1))
        f.join(office)
        f.run(20 * sec)
        assertEquals(2L, f.wifi!!.id)
        f.connect(Wifi(1)) // Android la suelta un momento, sin desconectarse de ella
        f.run(10 * sec)
        f.join(office)
        f.run(31 * min)
        assertEquals(2L, f.wifi!!.id)
        assertEquals(FilterState.OnVpn(networkBlocks = true), f.state)
        assertTrue("${f.changes}", f.changes.size <= 6)
    }

    @Test
    fun aWifiThatOnlyBlocksOurProviderIsUsedWithAnother() {
        val f = Phone(dns = ours(CLOUDFLARE))
        f.connect(Wifi(1))
        f.run(hour)
        f.join(Wifi(2, dot = setOf(CLEANBROWSING)))
        f.run(30 * sec)
        assertEquals(2L, f.wifi!!.id)
        assertEquals(FilterState.On(CLEANBROWSING, true), f.state)
    }

    /** Contesta a la prueba, pero Android no se entiende con él ahí: volvería a los datos cada media hora. */
    @Test
    fun aWifiWhereNoProviderWorksForAndroidIsNotTriedForever() {
        val f = Phone(dns = ours(CLOUDFLARE))
        f.data = Wifi(1)
        f.connect(f.data)
        f.run(hour)
        f.join(Wifi(2, dot = setOf(CLEANBROWSING), androidFails = setOf(CLEANBROWSING)))
        f.run(24 * hour)
        assertEquals(1L, f.wifi!!.id)
        assertEquals(FilterState.On(CLOUDFLARE, true), f.state)
        assertTrue("${f.changes}", f.changes.size <= 6)
    }

    @Test
    fun aWifiAndroidDoesNotWantIsTriedOnce() {
        val f = Phone(dns = ours(CLOUDFLARE)).apply { obeys = false }
        f.connect(Wifi(1))
        f.run(hour)
        f.join(Wifi(2, dot = none))
        f.run(24 * hour)
        assertEquals(listOf("auto", "vpn", "fin vpn", CLOUDFLARE.host), f.changes)
        assertEquals(FilterState.On(CLOUDFLARE, true), f.state)
        assertTrue("sin filtro ${f.unfiltered} ms", f.unfiltered <= 2 * sec)

        // Sin internet, o donde la VPN tampoco podría: ni se intenta.
        for (w in listOf(Wifi(3, dot = none, internet = false), Wifi(4, dot = none, dns53 = false), Wifi(5, portal = true))) {
            val g = Phone(dns = ours(CLOUDFLARE))
            g.connect(Wifi(1))
            g.join(w)
            g.run(24 * hour)
            assertTrue("${w.id}: ${g.changes}", g.changes.isEmpty())
            assertTrue("${g.asked} pruebas en un día", g.asked <= 50)
        }
    }

    @Test
    fun theBlockedNetworkThatOpensUpIsNoticedWithinHalfAnHour() {
        val f = Phone(dns = ours(CLOUDFLARE))
        f.connect(Wifi(1, dot = none))
        f.run(5 * min)
        f.alter { dot = Provider.entries.toSet() }
        f.run(31 * min)
        assertEquals(FilterState.On(CLOUDFLARE, true), f.state)
        assertEquals(4, f.changes.size)
    }

    @Test
    fun goingBackToABlockedNetworkDoesNotWaitAgain() {
        val f = Phone(dns = ours(CLOUDFLARE))
        val home = Wifi(1)
        val office = Wifi(2, dot = none)
        f.connect(office)
        f.run(10 * min)
        f.connect(home)
        f.run(10 * min)
        val before = f.deaf
        f.connect(office)
        f.run(10 * min)
        assertTrue("sin internet ${f.deaf - before} ms", f.deaf - before <= 4 * sec)
        assertEquals(FilterState.OnVpn(true), f.state)
    }

    @Test
    fun ifOnlyOneProviderIsBlockedAnotherTakesItsPlaceWithoutSwinging() {
        val f = Phone(dns = ours(CLOUDFLARE))
        f.connect(Wifi(1, dot = setOf(ADGUARD)))
        f.run(24 * hour)
        assertEquals(listOf(ADGUARD.host), f.changes)
        assertEquals(FilterState.On(ADGUARD, true), f.state)
        assertEquals("la elección del usuario no se toca", CLOUDFLARE, f.preferred)
        f.alter { dot = setOf(CLOUDFLARE, ADGUARD) }
        f.run(31 * min)
        assertEquals(listOf(ADGUARD.host, CLOUDFLARE.host), f.changes)
    }

    @Test
    fun withNothingToGainTheDnsStaysAndTheStateSaysWhy() {
        // Ni 853 ni 53: la VPN tampoco resolvería.
        val f = Phone(dns = ours(CLOUDFLARE))
        f.connect(Wifi(1, dot = none, dns53 = false))
        f.run(24 * hour)
        assertTrue(f.changes.isEmpty())
        assertEquals(FilterState.NetworkBlocks(CLOUDFLARE), f.state)

        // La VPN no se puede usar: ni un instante sin filtro.
        val g = Phone(dns = ours(CLOUDFLARE), vpnAllowed = false)
        g.connect(Wifi(1, dot = none))
        g.run(24 * hour)
        assertTrue(g.changes.isEmpty())
        assertEquals(0, g.unfiltered)
        assertEquals(FilterState.NetworkBlocks(CLOUDFLARE), g.state)
    }

    @Test
    fun aVpnThatNeverComesUpIsTriedLessAndLess() {
        val f = Phone(dns = ours(CLOUDFLARE), vpnStarts = false)
        f.connect(Wifi(1, dot = none))
        f.run(24 * hour)
        assertEquals("vuelve siempre al DNS del sistema", ours(CLOUDFLARE), f.dns)
        assertEquals(FilterState.NetworkBlocks(CLOUDFLARE), f.state)
        assertTrue("${f.changes.size} cambios", f.changes.size <= 70)
        assertTrue("sin filtro ${f.unfiltered / 1000} s en un día", f.unfiltered <= 4 * min)
    }

    @Test
    fun outagesPortalsAndPassingGlitchesChangeNothing() {
        val f = Phone(dns = ours(CLOUDFLARE))
        f.connect(Wifi(1))
        repeat(200) { // parpadeos: la validación cae unos segundos cada poco
            f.run(min)
            f.validated = false
            f.machine.step()
            f.run(3 * sec)
            f.validated = true
            f.machine.step()
        }
        assertEquals("un parpadeo no merece ni una prueba", 0, f.tests)
        f.alter { internet = false } // sin internet dos horas
        f.run(2 * hour)
        assertEquals(FilterState.On(CLOUDFLARE, false), f.state)
        f.alter { internet = true }
        f.run(10 * min)
        assertEquals(FilterState.On(CLOUDFLARE, true), f.state)
        val portal = Wifi(2, portal = true)
        f.connect(portal)
        f.run(hour)
        f.connect(null)
        f.run(hour)
        assertTrue("${f.changes}", f.changes.isEmpty())
    }

    @Test
    fun whenAndroidCannotUseAProviderThatAnswersTheTestItMovesOn() {
        val f = Phone(dns = ours(CLOUDFLARE))
        f.connect(Wifi(1, androidFails = setOf(CLOUDFLARE)))
        f.run(5 * min)
        assertEquals(FilterState.On(CLEANBROWSING, true), f.state)
        assertTrue("sin internet ${f.deaf} ms", f.deaf <= 40 * sec)
        f.run(24 * hour)
        assertTrue("como mucho lo vuelve a intentar cada seis horas: ${f.changes}", f.changes.size <= 1 + 2 * 4)

        val g = Phone(dns = ours(CLOUDFLARE))
        g.connect(Wifi(1, androidFails = Provider.entries.toSet()))
        g.run(5 * min)
        assertEquals("ninguno: la reserva", FilterState.OnVpn(true), g.state)
        assertTrue("sin internet ${g.deaf} ms", g.deaf <= 2 * min)
        g.run(24 * hour)
        assertTrue("${g.changes}", g.changes.size <= 5 * 6)
    }

    @Test
    fun aNetworkThatHidesTheProviderNamesCountsAsBlocked() {
        val f = Phone(dns = ours(CLOUDFLARE))
        f.connect(Wifi(1, names = false))
        f.run(hour)
        assertEquals(FilterState.OnVpn(true), f.state)
        assertEquals(listOf("auto", "vpn"), f.changes)
    }

    @Test
    fun whatTheUserUndoesIsPutBackAtOnceButNotForever() {
        val f = Phone(dns = ours(CLOUDFLARE))
        f.connect(Wifi(1))
        f.run(hour)
        for (s in listOf(SystemDns.Setting("off", null), SystemDns.Setting(SystemDns.AUTO, null), SystemDns.Setting(SystemDns.STRICT, "dns.google"))) {
            f.userSets(s)
            f.run(20)
            assertEquals(ours(CLOUDFLARE), f.dns)
            f.run(2 * min)
        }
        // Algo que lo deshace al instante, siempre.
        val before = f.changes.size
        repeat(10 * 60) {
            if (f.dns.mode == SystemDns.STRICT) f.userSets(SystemDns.Setting("off", null))
            f.run(sec)
        }
        val fights = f.changes.size - before
        assertTrue("$fights en 10 min", fights in 10..60)
        f.run(2 * min)
        assertEquals("cuando para, queda puesto", ours(CLOUDFLARE), f.dns)
    }

    @Test
    fun aSettingThatDoesNotObeyEndsInTheVpn() {
        val f = Phone(writable = false)
        f.connect(Wifi(1))
        f.run(10 * sec)
        assertEquals(FilterState.OnVpn(false), f.state)
        f.run(24 * hour)
        assertEquals(listOf("vpn"), f.changes)
    }

    @Test
    fun choosingAProviderPutsItRightAway() {
        val f = Phone(dns = ours(CLOUDFLARE))
        f.connect(Wifi(1))
        f.run(hour)
        f.preferred = ADGUARD
        f.machine.prefer(ADGUARD)
        assertEquals(ours(ADGUARD), f.dns)
        f.run(hour)
        assertEquals(FilterState.On(ADGUARD, true), f.state)
        assertEquals(1, f.changes.size)

        // El elegido no funciona aquí: se usa otro y no se insiste a cada momento.
        f.alter { dot = setOf(CLOUDFLARE) }
        f.run(2 * hour)
        assertEquals(FilterState.On(CLOUDFLARE, true), f.state)
        assertEquals(2, f.changes.size)
    }

    @Test
    fun checkingByHandChangesNothingWhenAllIsWell() {
        val f = Phone(dns = ours(CLOUDFLARE))
        f.connect(Wifi(1))
        f.run(hour)
        repeat(20) { f.machine.recheck(); f.run(5 * sec) }
        assertTrue(f.changes.isEmpty())
        assertEquals(20, f.tests)
        assertEquals(FilterState.On(CLOUDFLARE, true), f.state)
    }

    @Test
    fun withoutPermissionToWriteTheVpnRunsAndGivesWay() {
        val f = Phone(canSet = false)
        f.connect(Wifi(1))
        f.run(hour)
        assertEquals(FilterState.OnVpn(false), f.state)
        f.userSets(ours(ADGUARD)) // el usuario lo pone a mano, como le pide la app
        f.run(hour)
        assertEquals(FilterState.On(ADGUARD, true), f.state)
        assertTrue(f.both <= 100)
        f.userSets(SystemDns.Setting("off", null))
        f.run(min)
        assertEquals(FilterState.OnVpn(false), f.state)
        assertEquals(listOf("vpn", "fin vpn", "vpn"), f.changes)
    }

    /** Lo que se vio en un teléfono real: la red móvil conecta, el 853 falla unos segundos y Android no insiste. */
    @Test
    fun aHiccupWhileConnectingDoesNotLeaveThePhoneWithoutDns() {
        for (reserve in listOf(true, false)) {
            val f = Phone(dns = ours(CLOUDFLARE), vpnAllowed = reserve)
            f.connect(Wifi(1))
            f.run(hour)
            f.connect(Wifi(2, dot = none))
            f.run(2 * sec)
            f.alter { dot = Provider.entries.toSet() }
            f.run(10 * min)
            assertTrue("${f.state}", (f.state as FilterState.On).verified)
            assertTrue("reserva=$reserve, sin internet ${f.deaf} ms", f.deaf <= 11 * sec)
            f.run(24 * hour)
            assertTrue("${f.changes}", f.changes.size <= 2)
        }
    }

    @Test
    fun mobileDataGoesThroughOurOwnEngineAndWifiThroughAndroid() {
        val f = Phone(dns = ours(CLOUDFLARE))
        f.connect(Wifi(1))
        f.run(hour)
        f.connect(Wifi(2, cell = true))
        f.run(3 * sec)
        assertEquals(FilterState.OnVpn(networkBlocks = false, mobile = true), f.state)
        f.run(5 * hour)
        assertEquals(listOf("auto", "vpn"), f.changes)
        assertEquals("con la reserva andando no se gasta en pruebas", 0, f.tests)
        assertEquals("sin internet", 0, f.deaf)
        assertTrue("sin filtro ${f.unfiltered} ms", f.unfiltered <= 1 * sec)
        f.connect(Wifi(3, cell = true)) // otra celda, otra conexión: nada que cambiar
        f.run(hour)
        assertEquals(2, f.changes.size)
        f.connect(Wifi(4))
        f.run(10 * sec)
        assertEquals(FilterState.On(CLOUDFLARE, false).provider, (f.state as FilterState.On).provider)
        f.run(hour)
        assertEquals(listOf("auto", "vpn", "fin vpn", CLOUDFLARE.host), f.changes)
        assertEquals(FilterState.On(CLOUDFLARE, true), f.state)
    }

    /** Medido en Android 13: quitar la VPN cierra todas las conexiones, y un vídeo se para al llegar a casa. */
    @Test
    fun onArrivingToWifiTheVpnStaysWhileSomeoneIsWatching() {
        val f = Phone(dns = ours(CLOUDFLARE))
        f.connect(Wifi(1, cell = true))
        f.run(hour)
        f.busy = true
        val before = f.changes.toList()
        f.connect(Wifi(2))
        f.run(3 * hour)
        assertEquals("con el vídeo puesto no se toca nada", before, f.changes)
        assertTrue("${f.state}", f.state is FilterState.OnVpn)
        assertTrue("ni se gasta en pruebas: ${f.tests}", f.tests <= 2)
        f.busy = false
        f.machine.step() // se apagó la pantalla
        f.run(20 * sec)
        assertEquals(before + listOf("fin vpn", CLOUDFLARE.host), f.changes)
        assertEquals(FilterState.On(CLOUDFLARE, true), f.state)
        assertEquals("sin internet", 0, f.deaf)
    }

    @Test
    fun aVpnThatCannotResolveIsLeftEvenWithAVideoOn() {
        val f = Phone(dns = ours(CLOUDFLARE))
        f.connect(Wifi(1, cell = true))
        f.run(hour)
        f.busy = true
        f.connect(Wifi(2, dns53 = false))
        f.run(20 * sec)
        assertEquals(CLOUDFLARE, (f.state as FilterState.On).provider)
    }

    /** En la puerta de casa: cada cambio de filtro corta todo, así que con dos idas y vueltas basta. */
    @Test
    fun comingAndGoingBetweenWifiAndMobileDataDoesNotSwitchEveryTime() {
        val f = Phone(dns = ours(CLOUDFLARE))
        val home = Wifi(1)
        f.connect(home)
        f.run(hour)
        for (n in 0 until 20L) {
            f.connect(Wifi(100 + n, cell = true))
            f.run(40 * sec)
            f.connect(home)
            f.run(40 * sec)
        }
        assertTrue("${f.changes}", f.changes.size <= 6)
        f.run(20 * min)
        assertEquals("cuando se queda en casa, el de Android", FilterState.On(CLOUDFLARE, true), f.state)
        f.run(hour)
        val before = f.changes.size
        f.connect(Wifi(200, cell = true))
        f.run(hour)
        f.connect(home)
        f.run(20 * sec)
        assertEquals("pasado el baile, al llegar se cambia enseguida", before + 4, f.changes.size)
        assertEquals(CLOUDFLARE, (f.state as FilterState.On).provider)
    }

    /** Al encender se pone el DNS privado antes de que haya red: eso no es venir de una Wi-Fi. */
    @Test
    fun afterRebootingTheFirstWifiDoesNotHaveToWait() {
        val f = Phone()
        f.connect(null)
        f.run(20 * sec)
        assertEquals("sin red aún, ya puesto", ours(CLOUDFLARE), f.dns)
        f.connect(Wifi(1, cell = true))
        f.run(min)
        assertEquals(FilterState.OnVpn(networkBlocks = false, mobile = true), f.state)
        f.connect(Wifi(2))
        f.run(20 * sec)
        assertEquals(FilterState.On(CLOUDFLARE, true), f.state)
    }

    /** Un teléfono recién encendido va tan cargado que la VPN puede no llegar a tiempo. */
    @Test
    fun aReserveThatIsLateIsTriedAgainAndOneThatNeverStartsIsLeftAlone() {
        val f = Phone(dns = ours(CLOUDFLARE), vpnStarts = false)
        f.connect(Wifi(1, cell = true))
        f.run(10 * sec)
        assertEquals("mientras tanto filtra Android", ours(CLOUDFLARE), f.dns)
        f.vpnStarts = true
        f.run(min)
        assertEquals(FilterState.OnVpn(networkBlocks = false, mobile = true), f.state)

        val g = Phone(dns = ours(CLOUDFLARE), vpnStarts = false)
        g.connect(Wifi(1, cell = true))
        g.run(24 * hour)
        assertEquals(FilterState.On(CLOUDFLARE, true), g.state)
        assertTrue("${g.changes}", g.changes.size <= 2 * FilterLogic.MAX_VPN_FAILS)
    }

    @Test
    fun mobileDataWithoutTheReserveKeepsTheSystemDns() {
        val f = Phone(dns = ours(CLOUDFLARE), vpnAllowed = false)
        f.connect(Wifi(1, cell = true))
        f.run(24 * hour)
        assertTrue(f.changes.isEmpty())
        assertEquals(FilterState.On(CLOUDFLARE, true), f.state)
        assertEquals(0, f.unfiltered)

        // A mano tampoco se toca.
        val g = Phone(dns = ours(CLOUDFLARE), canSet = false)
        g.connect(Wifi(1, cell = true))
        g.run(hour)
        assertTrue(g.changes.isEmpty())
    }

    @Test
    fun mobileDataWhereTheReserveCannotResolveGoesBackToTheSystemDns() {
        val f = Phone(dns = ours(CLOUDFLARE))
        f.connect(Wifi(1, dot = setOf(ADGUARD), dns53 = false, cell = true))
        f.run(min)
        assertEquals(FilterState.On(ADGUARD, true), f.state)
        assertTrue("sin internet ${f.deaf} ms", f.deaf <= 15 * sec)
        f.run(24 * hour)
        assertTrue("${f.changes}", f.changes.size <= 4)

        // Ni una cosa ni la otra: se dice, y sin dar vueltas.
        val g = Phone(dns = ours(CLOUDFLARE))
        g.connect(Wifi(1, dot = none, dns53 = false, cell = true))
        g.run(24 * hour)
        assertEquals(FilterState.NetworkBlocks(CLOUDFLARE), g.state)
        assertTrue("${g.changes}", g.changes.size <= 4)
    }

    /** Días de redes al azar: pase lo que pase acaba donde debe, y con pocos cambios. */
    @Test
    fun whateverTheNetworksDoItSettlesWithFewChanges() {
        var worstDeaf = 0L
        for (seed in 1L..400L) {
            val r = Random(seed)
            val f = Phone(vpnAllowed = r.nextInt(5) != 0)
            val known = ArrayList<Wifi>()
            var moves = 0
            repeat(40) { step ->
                val what = "semilla $seed, paso $step"
                val deafBefore = f.deaf
                val changesBefore = f.changes.size
                if (known.isNotEmpty() && r.nextInt(3) == 0) {
                    f.connect(known[r.nextInt(known.size)])
                } else {
                    f.connect(
                        Wifi(
                            100L * seed + known.size, dot = Provider.entries.filter { r.nextInt(3) != 0 }.toSet().takeIf { r.nextInt(4) != 0 } ?: none,
                            names = r.nextInt(8) != 0, dns53 = r.nextInt(6) != 0, internet = r.nextInt(8) != 0, portal = r.nextInt(10) == 0,
                            cell = r.nextInt(3) == 0,
                        ).also { known += it },
                    )
                }
                moves++
                f.busy = r.nextInt(3) == 0
                // A veces se va antes de que se asiente nada.
                if (r.nextInt(3) == 0) {
                    f.run(r.nextInt(12_000).toLong())
                    return@repeat
                }
                f.run(14 * min) // lo que tarda en fiarse de una Wi-Fi a la que se acaba de ir y volver
                val w = f.wifi!!
                assertTrue("$what: DNS privado y VPN a la vez", !(f.vpn && f.dns.mode == SystemDns.STRICT))
                assertTrue("$what: sin filtro", f.vpn || Provider.byHost(f.dns.host) != null)
                if (!w.internet || w.portal) return@repeat
                val open = if (w.names) w.dot else none
                when {
                    w.cell && w.dns53 && f.vpnAllowed -> assertEquals(what, FilterState.OnVpn(false, mobile = true), f.state)
                    // Con un vídeo puesto se queda la VPN, si resuelve: quitarla lo cortaría.
                    f.busy && f.vpn -> assertTrue("$what: sin DNS", f.resolves())
                    open.isNotEmpty() -> {
                        assertTrue("$what: ${f.state} con $open", (f.state as FilterState.On).verified)
                        assertTrue("$what: sin DNS", f.resolves())
                    }
                    w.dns53 && f.vpnAllowed -> assertEquals(what, FilterState.OnVpn(true), f.state)
                    else -> assertTrue("$what: ${f.state}", f.state is FilterState.NetworkBlocks)
                }
                if (f.resolves()) worstDeaf = maxOf(worstDeaf, f.deaf - deafBefore)
                val quiet = f.changes.size
                f.run(3 * hour)
                assertEquals("$what: cambios sin que cambie nada", quiet, f.changes.size)
                assertTrue("$what: ${f.changes.drop(changesBefore)}", quiet - changesBefore <= 4)
            }
            assertTrue("semilla $seed: ${f.both} ms con los dos", f.both <= moves * 50L)
        }
        println("peor espera sin DNS tras cambiar de red: $worstDeaf ms")
        assertTrue("$worstDeaf ms", worstDeaf <= 10 * sec)
    }
}
