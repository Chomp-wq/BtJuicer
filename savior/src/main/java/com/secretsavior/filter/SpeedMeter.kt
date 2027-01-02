package com.secretsavior.filter

import android.content.Context
import android.net.ConnectivityManager
import com.secretsavior.guard.safelyOr
import com.secretsavior.vpn.TlsDotTransport
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.net.InetSocketAddress
import java.util.concurrent.atomic.AtomicBoolean

/** Lo que se va midiendo; null en [plain] o sin entrada en [filters]: aún no. */
data class SpeedState(
    val running: Boolean = false,
    val filters: Map<Provider, Speed> = emptyMap(),
    val plain: Speed? = null,
    val verdict: SpeedVerdict? = null,
)

/** [SpeedTest] en este teléfono y por la red de ahora. Sólo cuando el usuario toca el botón. */
object SpeedMeter {

    private val mutable = MutableStateFlow(SpeedState())
    val state: StateFlow<SpeedState> = mutable.asStateFlow()
    private val busy = AtomicBoolean()

    fun start(c: Context) {
        if (!busy.compareAndSet(false, true)) return
        mutable.value = SpeedState(running = true)
        val app = c.applicationContext
        Thread({
            mutable.value = safelyOr("medir la red", SpeedState(verdict = SpeedVerdict.NoNetwork)) { run(app) }
            busy.set(false)
        }, "savior-speed").apply { isDaemon = true }.start()
    }

    private fun run(c: Context): SpeedState {
        val n = FilterKeeper.current ?: return SpeedState(verdict = SpeedVerdict.NoNetwork)
        val test = SpeedTest(
            bind = { n.bindSocket(it) },
            bindUdp = { n.bindSocket(it) },
            tls = { address, host, protect -> TlsDotTransport.tls(protect)(TlsDotTransport.Target(address, host)) },
        )
        for (p in Provider.entries) mutable.value = mutable.value.let { it.copy(filters = it.filters + (p to test.provider(p))) }
        val dns = c.getSystemService(ConnectivityManager::class.java).getLinkProperties(n)?.dnsServers.orEmpty()
        val plain = test.network(dns.map { InetSocketAddress(it, 53) })
        val filters = mutable.value.filters
        return SpeedState(false, filters, plain, SpeedVerdict.of(FilterKeeper.preferred(c), filters, plain))
    }

    /** Al salir de la pantalla: lo medido vale para la red y el momento en que se midió. */
    fun forget() {
        if (!busy.get()) mutable.value = SpeedState()
    }
}
