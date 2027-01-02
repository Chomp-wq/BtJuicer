package com.secretsavior.filter

import android.app.ActivityManager
import android.app.ActivityManager.RunningAppProcessInfo
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.database.ContentObserver
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.PowerManager
import android.os.Process
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import com.secretsavior.R
import com.secretsavior.data.Store
import com.secretsavior.guard.Notice
import com.secretsavior.guard.Owner
import com.secretsavior.guard.Status
import com.secretsavior.guard.safely
import com.secretsavior.guard.safelyOr
import com.secretsavior.vpn.SaviorVpnService
import com.secretsavior.vpn.TlsDotTransport
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.net.InetSocketAddress
import java.util.UUID

/** Cómo está el filtro ahora mismo. Lo único que miran la interfaz, el guardián y el vigilante. */
sealed interface FilterState {
    /** Aún no se ha comprobado nada en este proceso. La interfaz no enseña verde con esto. */
    data object Checking : FilterState

    /** Filtra el propio Android con [provider]. [verified]: la red actual lo ha validado. */
    data class On(val provider: Provider, val verified: Boolean) : FilterState

    /**
     * Filtra la VPN local: o el teléfono no tiene DNS privado, o la app no puede ponerlo, o esta red
     * no lo deja pasar, o son datos móviles ([mobile]), donde va mejor.
     */
    data class OnVpn(val networkBlocks: Boolean, val mobile: Boolean = false) : FilterState

    /** No hay filtro. [otherHost]: hay DNS privado estricto con un nombre que no es de los nuestros. */
    data class Off(val otherHost: Boolean) : FilterState

    /** Filtro puesto, pero esta red no lo deja pasar y no hay reserva: no hay internet en ella. */
    data class NetworkBlocks(val provider: Provider) : FilterState

    val filtering: Boolean get() = this is On || this is OnVpn || this is NetworkBlocks
}

/**
 * Mantiene el filtro puesto y elige entre el del sistema y la VPN de reserva. Qué hacer lo decide
 * [FilterLogic]; aquí está lo que toca Android. Todo corre en un hilo propio, y los avisos de red
 * y de ajustes hacen innecesario preguntar cada poco.
 */
object FilterKeeper {

    const val ALWAYS_ON = "always_on_vpn_app"
    private const val TAG = "SecretSavior"

    private val _state = MutableStateFlow<FilterState>(FilterState.Checking)
    val state: StateFlow<FilterState> = _state.asStateFlow()

    private val handler: Handler by lazy { Handler(HandlerThread("savior-filter").apply { start() }.looper) }
    private val stepTask = Runnable {
        safely("filtro") {
            register()
            moved() // si la VPN arrancó o paró, la misma red por defecto significa otra cosa
            machine.step()
        }
    }

    /** Aparte de [stepTask]: al cambiar la alarma no se puede borrar un aviso que acabe de llegar. */
    private val alarmTask = Runnable { stepTask.run() }

    @Volatile
    private var app: Context? = null

    /** Idempotente y barato. Registra los avisos de red y de ajustes una vez por proceso. */
    fun start(c: Context) {
        if (app != null) return
        app = c.applicationContext
        poke()
    }

    /** Al nacer el proceso: mirar si se quiere el filtro lee del disco, y no va a esperar nadie a eso. */
    fun startIfWanted(c: Context) {
        val a = c.applicationContext
        handler.post { safely("arranque del filtro") {
            if (Store.filterWanted(a)) {
                Store.note(a, "La app arrancó")
                start(a)
            }
        } }
    }

    /**
     * Pone el filtro si no lo está. false = hace falta el usuario. No bloquea: se puede llamar
     * desde el hilo principal. Antes de bloquear la app no hace nada si el usuario no lo pidió
     * (ver Store.filterWanted).
     */
    fun ensure(c: Context): Boolean {
        start(c)
        poke()
        return safelyOr("estado del filtro", true) {
            when {
                SystemDns.active(c) != null || !helpless && SystemDns.canSet(c) -> true
                SystemDns.isStrict(c) -> false // otro nombre, y la app no puede cambiarlo
                SaviorVpnService.running -> true
                // Lo último: preguntar por el permiso echa a la VPN que haya puesta.
                else -> !helpless && Status.isVpnPermitted(c)
            }
        }
    }

    /** Vuelve a comprobar la red ya mismo (el usuario pulsó «Revisar», volvió a la app...). */
    fun recheck(c: Context) {
        start(c)
        handler.post { safely("revisar el filtro") { machine.recheck() } }
    }

    /** El proveedor elegido (por el usuario o el de por defecto). */
    fun preferred(c: Context): Provider {
        val name = Store.provider(c)
        return Provider.entries.firstOrNull { it.name == name } ?: Provider.DEFAULT
    }

    /** Cambia de proveedor. Si la app no puede escribir el ajuste sólo lo recuerda. */
    fun prefer(c: Context, p: Provider) {
        Store.setProvider(c, p.name)
        start(c)
        handler.post {
            safely("cambiar de proveedor") { machine.prefer(p) }
            safely("cambiar de proveedor en la VPN") { SaviorVpnService.usePreferred() }
        }
    }

    /** La red por la que sale el teléfono, por debajo de nuestra VPN. Para [SpeedMeter]. */
    internal val current: Network? get() = network

    /** La VPN arrancó o paró. */
    internal fun vpnChanged() = poke()

    /** El DNS de la VPN se atasca: que Android compruebe la red de verdad y, si va mal, la recupere. */
    internal fun revalidate() {
        handler.post { safely("revalidar la red") { World.nudge() } }
        poke()
    }

    private fun poke() {
        if (app == null) return
        handler.removeCallbacks(stepTask)
        handler.post(stepTask)
    }

    // --- Todo lo de abajo, sólo en el hilo propio -------------------------------------------

    private val machine = FilterMachine(World)
    @Volatile
    private var network: Network? = null
    private var net: Net? = null

    /** La red por defecto según Android (ver [moved]). */
    private var default: Pair<Network, NetworkCapabilities>? = null

    /** Las que no son una VPN; desde Android 12, sólo la mejor. */
    private val real = LinkedHashMap<Network, NetworkCapabilities>()
    private var wifi: Network? = null
    private var wifiNet: Net? = null
    private var watchingNetwork = false
    private var watchingSettings = false
    private var watchingScreen = false

    /** Hay permisos, pero el ajuste no obedece o la VPN no arranca: eso sólo lo arregla el usuario. */
    @Volatile
    private var helpless = false

    /** Cada uno por su lado y hasta que salga: sin avisos sólo quedaría la ronda del vigilante. */
    private fun register() {
        val c = app ?: return
        if (!watchingNetwork) safely("avisos de red") {
            val cm = c.getSystemService(ConnectivityManager::class.java)
            // La de ahora, ya: decidir sin red conocida sería decidir a ciegas.
            cm.activeNetwork?.let { n -> cm.getNetworkCapabilities(n)?.let { default = n to it } }
            moved()
            cm.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
                override fun onCapabilitiesChanged(network: Network, nc: NetworkCapabilities) =
                    safely("cambio de red") {
                        default = network to nc
                        if (moved()) poke()
                    }

                override fun onLost(network: Network) = safely("red perdida") {
                    if (network == default?.first) default = null
                    if (moved()) poke()
                }
            }, handler)
            val best = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
            val underneath = object : ConnectivityManager.NetworkCallback() {
                override fun onCapabilitiesChanged(network: Network, nc: NetworkCapabilities) =
                    safely("cambio de red") {
                        if (best) real.clear()
                        real[network] = nc
                        if (moved()) poke()
                    }

                override fun onLost(network: Network) = safely("red perdida") {
                    real.remove(network)
                    if (moved()) poke()
                }
            }
            // Así construida, la petición ya excluye las VPN.
            val noVpn = NetworkRequest.Builder().addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET).build()
            if (best) cm.registerBestMatchingNetworkCallback(noVpn, underneath, handler)
            else cm.registerNetworkCallback(noVpn, underneath, handler)
            // Con los datos encendidos, una Wi-Fi que no deja pasar el filtro nunca llega a ser la de
            // ahora: Android se queda en los datos sin decir nada.
            val request = NetworkRequest.Builder().addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET).build()
            cm.registerNetworkCallback(request, object : ConnectivityManager.NetworkCallback() {
                override fun onCapabilitiesChanged(network: Network, nc: NetworkCapabilities) =
                    safely("cambio de Wi-Fi") {
                        val now = facts(network, nc)
                        if (now != wifiNet) {
                            wifi = network
                            wifiNet = now
                            poke()
                        }
                    }

                override fun onLost(network: Network) = safely("Wi-Fi perdida") {
                    if (network == wifi) {
                        wifi = null
                        wifiNet = null
                        poke()
                    }
                }
            }, handler)
            watchingNetwork = true
        }
        if (!watchingSettings) safely("avisos del DNS privado") {
            val observer = object : ContentObserver(handler) {
                override fun onChange(selfChange: Boolean) = poke()
            }
            for (key in listOf(SystemDns.MODE, SystemDns.SPECIFIER)) {
                c.contentResolver.registerContentObserver(Settings.Global.getUriFor(key), false, observer)
            }
            watchingSettings = true
        }
        // Al apagar la pantalla es cuando se puede quitar la VPN sin que nadie lo note (ver [Inputs.busy]).
        if (!watchingScreen) safely("aviso de pantalla") {
            c.registerReceiver(object : BroadcastReceiver() {
                override fun onReceive(context: Context?, intent: Intent?) {
                    if (SaviorVpnService.running) poke()
                }
            }, IntentFilter(Intent.ACTION_SCREEN_OFF), null, handler)
            watchingScreen = true
        }
    }

    /**
     * Pone [net] al día. Devuelve si cambió algo que importe: Android avisa también de cada cambio de
     * cobertura.
     *
     * A la dueña de una VPN Android le enseña esa VPN como red por defecto aunque ella vaya fuera del
     * túnel. Creérselo es no salir nunca de la reserva: las pruebas se hacen contra el propio túnel,
     * fallan todas, y pasar de Wi-Fi a datos no se ve. Con la nuestra puesta vale la de debajo.
     */
    private fun moved(): Boolean {
        val now = default?.takeUnless { isOurVpn(it.second) }
            ?: real.entries.maxByOrNull { rank(it.value) }?.toPair()
        val facts = now?.let { facts(it.first, it.second) }
        if (facts == net) return false
        net = facts
        if (now != null) { // sin red, [network] se queda: así se sabe si la siguiente es otra
            val other = network != null && network != now.first
            network = now.first
            if (other) SaviorVpnService.networkChanged()
        }
        return true
    }

    private fun isOurVpn(nc: NetworkCapabilities): Boolean = nc.hasTransport(NetworkCapabilities.TRANSPORT_VPN) &&
        (SaviorVpnService.running || Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && nc.ownerUid == Process.myUid())

    /** Como elige Android: antes una que funcione, y entre iguales la que no gasta datos. */
    private fun rank(nc: NetworkCapabilities): Int =
        (if (nc.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)) 2 else 0) +
            (if (nc.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)) 0 else 1)

    private fun facts(n: Network, nc: NetworkCapabilities) = Net(
        n.networkHandle,
        validated = nc.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED),
        portal = nc.hasCapability(NetworkCapabilities.NET_CAPABILITY_CAPTIVE_PORTAL),
        otherVpn = nc.hasTransport(NetworkCapabilities.TRANSPORT_VPN),
        cell = nc.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) && !nc.hasTransport(NetworkCapabilities.TRANSPORT_VPN),
        // No hay otra forma pública de saberlo. Si un Android no lo escribe sólo se tarda un poco más.
        dnsBroken = !nc.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) && "PrivateDnsBroken" in nc.toString(),
    )

    private object World : FilterMachine.World {

        private val c: Context get() = app!!

        override fun read(): Inputs = Inputs(
            now = SystemClock.uptimeMillis(),
            wanted = Store.filterWanted(c),
            canSet = SystemDns.canSet(c),
            dns = SystemDns.read(c),
            preferred = preferred(c),
            vpnRunning = SaviorVpnService.running,
            vpnAllowed = { Status.isDeviceOwner(c) || Status.isVpnPermitted(c) },
            net = net,
            spareWifi = wifiNet?.takeIf { it.id != net?.id && !it.validated && !it.portal },
            vpnStuck = SaviorVpnService.dnsHealth?.broken == true,
            busy = { safelyOr("uso de la pantalla", false) { busy() } },
        )

        /** Con nuestra app delante no: ahí no se está viendo otra cosa, y se viene a ver el cambio. */
        private fun busy(): Boolean {
            val audio = c.getSystemService(AudioManager::class.java)
            if (audio.isMusicActive || audio.mode != AudioManager.MODE_NORMAL) return true // suena algo, o hay una llamada
            if (!c.getSystemService(PowerManager::class.java).isInteractive) return false
            val me = RunningAppProcessInfo().also(ActivityManager::getMyMemoryState)
            return me.importance != RunningAppProcessInfo.IMPORTANCE_FOREGROUND
        }

        override fun setDns(p: Provider): Boolean {
            Log.i(TAG, "filtro: DNS privado $p en $net")
            Store.note(c, "Pasó al filtro de Android (${p.label})")
            // Entre parar la VPN y poner el DNS no puede colarse un arranque que estuviera en camino.
            SaviorVpnService.halted = true
            try {
                stopVpn()
                return SystemDns.set(c, p)
            } finally {
                SaviorVpnService.halted = false
            }
        }

        override fun useVpn(): Boolean {
            Log.i(TAG, "filtro: VPN en $net")
            if (!SystemDns.clear(c)) return false
            if (SaviorVpnService.running) {
                // Corría desde antes de ser propietaria: que quede como siempre activa.
                if (Status.isDeviceOwner(c)) Owner.startFallbackVpn(c)
                return true
            }
            Store.note(c, "Pasó a la VPN de la app")
            val started = if (Status.isDeviceOwner(c) && Owner.startFallbackVpn(c)) {
                SaviorVpnService.start(c) // si ya estaba como «siempre activa», Android no la arranca de nuevo
                true
            } else {
                Status.isVpnPermitted(c) && SaviorVpnService.start(c)
            }
            // Tras un rato sin DNS, Android tarda minutos en volver a mirar la red por su cuenta.
            if (started) handler.postDelayed({
                safely("revalidar la red") {
                    if (net?.validated == false) nudge()
                    val w = wifi
                    if (w != null && wifiNet?.validated == false) manager.reportNetworkConnectivity(w, true)
                }
            }, 2_000)
            return started
        }

        override fun stopVpn() {
            val owner = Status.isDeviceOwner(c)
            val wasOn = SaviorVpnService.running
            SaviorVpnService.expectStop()
            if (owner) safely("VPN siempre activa") { Owner.stopFallbackVpn(c) }
            SaviorVpnService.stop() // con el túnel en pie apunta si la siempre activa es la nuestra
            if (wasOn && !owner && Status.hasSecureSettings(c)) safely("VPN siempre activa") {
                // La 4.0.1 pedía ponerla a mano. Puede ser de otra app: ésa no se toca. Desde Android 12
                // el ajuste no se puede leer, y preguntarlo de otra forma existe desde Android 10.
                val ours = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) Store.oldAlwaysOn(c)
                else Settings.Secure.getString(c.contentResolver, ALWAYS_ON) == c.packageName
                // Android lo relee al arrancar: se quita en el próximo reinicio.
                if (ours) Settings.Secure.putString(c.contentResolver, ALWAYS_ON, null)
            }
        }

        override fun test(net: Net, working: Provider?) {
            probe(network ?: return, working) { machine.tested(net.id, working, it) }
        }

        override fun testWifi(net: Net) {
            probe(wifi ?: return, null) { machine.testedWifi(net.id, it) }
        }

        private val manager get() = c.getSystemService(ConnectivityManager::class.java)

        private fun probe(n: Network, working: Provider?, done: (Probe) -> Unit) {
            val dns = safelyOr("DNS de la red", emptyList()) {
                manager.getLinkProperties(n)
                    ?.dnsServers.orEmpty().map { InetSocketAddress(it, 53) }
            }
            // Mismo nombre de un solo uso que emplea Android para esto: no puede salir de una caché.
            val system = if (working == null) null else {
                { n.getAllByName(UUID.randomUUID().toString().take(8) + "-dnsotls-ds.metric.gstatic.com").isNotEmpty() }
            }
            Thread({
                val r = safelyOr("prueba de red", Probe()) { probeFor(n).run(dns, SaviorVpnService.providers(c).toList().flatMap(SaviorVpnService::dns), system) }
                Log.i(TAG, "filtro: la red $n da $r")
                handler.post { safely("resultado de la prueba") { done(r) } }
            }, "savior-probe").apply { isDaemon = true }.start()
        }

        private fun probeFor(n: Network) = NetProbe(
            bind = { n.bindSocket(it) },
            bindUdp = { n.bindSocket(it) },
            tls = { address, host, protect -> TlsDotTransport.tls(protect)(TlsDotTransport.Target(address, host)) },
        )

        /** Android sólo vuelve a mirar si se le dice lo contrario de lo que cree. */
        override fun nudge() {
            val n = network ?: return
            val validated = net?.validated ?: return
            manager.reportNetworkConnectivity(n, !validated)
        }

        override fun wakeAt(at: Long?) {
            handler.removeCallbacks(alarmTask)
            if (at != null) handler.postAtTime(alarmTask, at)
        }

        override fun publish(s: FilterState) {
            helpless = s is FilterState.Off && machine.memory.let { it.vpnFails > 0 || it.writeNotBefore > SystemClock.uptimeMillis() }
            val before = _state.value
            _state.value = s
            // Los ajustes de red sólo se cierran con el filtro andando: que se entere del cambio.
            if (before != s && Status.isDeviceOwner(c)) Owner.apply(c)
            if (before is FilterState.Off && s !is FilterState.Off) Notice.cancel(c, Notice.ALERT_FILTER)
            if (!Store.isLocked(c)) return
            if (s is FilterState.NetworkBlocks) {
                if (before !is FilterState.NetworkBlocks) {
                    Notice.alert(c, Notice.ALERT_NETWORK, c.getString(R.string.alert_network_title), c.getString(R.string.alert_network_text))
                }
            } else if (before is FilterState.NetworkBlocks) {
                Notice.cancel(c, Notice.ALERT_NETWORK)
            }
        }
    }
}
