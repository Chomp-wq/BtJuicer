package com.secretsavior.ui

import android.app.AppOpsManager
import android.content.Context
import android.database.ContentObserver
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Process
import android.provider.Settings
import com.secretsavior.data.Store
import com.secretsavior.filter.FilterKeeper
import com.secretsavior.filter.SystemDns
import com.secretsavior.guard.Protection
import com.secretsavior.guard.Status
import com.secretsavior.guard.safely
import com.secretsavior.guard.safelyOr
import com.secretsavior.provision.ProvisionState
import com.secretsavior.provision.Provisioner
import com.secretsavior.provision.ShellVerdict.Goal
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.launch

val isXiaomi: Boolean = Build.MANUFACTURER.orEmpty().lowercase() in setOf("xiaomi", "redmi", "poco")

/** El teléfono puede vincularse consigo mismo por depuración inalámbrica. */
val canPairItself: Boolean = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R

private const val SETTINGS = "com.android.settings"
private const val POLL_MS = 5_000L

fun readFacts(c: Context): Facts = Facts(
    locked = Store.isLocked(c),
    tier = Protection.tier(c),
    owner = Status.isDeviceOwner(c),
    xiaomi = isXiaomi,
    day = Store.daysLocked(c) + 1,
    filter = FilterKeeper.state.value,
    preferred = FilterKeeper.preferred(c),
    guard = Status.isGuardEnabled(c),
    admin = Status.isAdminActive(c),
    otherVpn = !Status.isVpnRunning() && anyVpn(c),
    proxy = Status.proxySkipsFilter(c),
    oldAlwaysOn = !Status.isDeviceOwner(c) && Store.oldAlwaysOn(c),
    shortcut = !Status.hasSecureSettings(c) && Status.hasGuardShortcut(c),
    autostart = !isXiaomi || Store.autostartConfirmed(c) || miuiAutostart(c),
    battery = Status.isBatteryExempt(c) || Store.batteryContinue(c),
    dnsSupported = SystemDns.supported,
    setsDns = SystemDns.canSet(c),
    secure = Status.hasSecureSettings(c),
    vpnAllowed = vpnAllowed(c),
    devOptions = safelyOr("opciones de desarrollador", false) {
        Settings.Global.getInt(c.contentResolver, Settings.Global.DEVELOPMENT_SETTINGS_ENABLED, 0) == 1
    },
    wireless = safelyOr("depuración inalámbrica", false) { Provisioner.wirelessDebuggingOn(c) },
    paired = Provisioner.alreadyPaired(c),
    keys = Provisioner.hasKeys(c),
    working = Provisioner.state.value is ProvisionState.Working,
)

/**
 * Se vuelve a leer cuando algo avisa (filtro, vinculación, ajustes) y, por lo que no avisa
 * (batería, administrador, otra VPN), cada 5 s. Sólo mientras alguien lo mira: quien lo recoge
 * lo hace con la pantalla delante.
 */
fun watchFacts(c: Context): Flow<Facts> = callbackFlow {
    val observer = object : ContentObserver(null) {
        override fun onChange(selfChange: Boolean) {
            trySend(Unit)
        }
    }
    safely("observar ajustes") {
        for (uri in listOf(
            Settings.Secure.getUriFor(Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES),
            Settings.Global.getUriFor(Settings.Global.DEVELOPMENT_SETTINGS_ENABLED),
            Settings.Global.getUriFor("adb_wifi_enabled"),
        )) c.contentResolver.registerContentObserver(uri, false, observer)
    }
    launch { merge(FilterKeeper.state, Provisioner.state, asked).collect { trySend(Unit) } }
    launch { while (true) { trySend(Unit); delay(POLL_MS) } }
    awaitClose { safely("dejar de observar") { c.contentResolver.unregisterContentObserver(observer) } }
}.conflate().filter { !sealing() }.map { readFacts(c) }.distinctUntilChanged().flowOn(Dispatchers.Default)

private val asked = MutableStateFlow(0)

/** Tras algo que hizo el propio usuario en la app: que la pantalla no espere a la siguiente ronda. */
fun refreshFacts() = asked.update { it + 1 }

/** Mientras se pone el Blindaje Android activa y quita el administrador: lo que se lea no vale. */
private fun sealing() = (Provisioner.state.value as? ProvisionState.Working)?.goal == Goal.OWNER

@Suppress("DEPRECATION") // la alternativa es un callback permanente sólo para esto
private fun anyVpn(c: Context): Boolean = safelyOr("otra VPN", false) {
    val cm = c.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    cm.allNetworks.any { cm.getNetworkCapabilities(it)?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true }
}

/** Se mira el permiso y no VpnService.prepare(): preguntar con prepare() le quita la VPN a la app que la tenga. */
@Suppress("DEPRECATION")
private fun vpnAllowed(c: Context): Boolean = safelyOr("permiso de VPN", false) {
    val ops = c.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
    ops.checkOpNoThrow("android:activate_vpn", Process.myUid(), c.packageName) == AppOpsManager.MODE_ALLOWED
}

/**
 * MIUI guarda el autoencendido como un permiso propio, el 10008, que sólo se pregunta por número.
 * Un sí vale; un no o un fallo no dicen nada, porque no todas sus versiones lo contestan.
 */
private fun miuiAutostart(c: Context): Boolean = safelyOr("autoencendido", false) {
    val ops = c.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
    val check = AppOpsManager::class.java.getMethod("checkOpNoThrow", Int::class.java, Int::class.java, String::class.java)
    check.invoke(ops, 10008, Process.myUid(), c.packageName) == AppOpsManager.MODE_ALLOWED
}

/** El texto exacto que enseña Ajustes en este teléfono y en su idioma, o [fallback] si no se puede leer. */
fun settingsLabel(c: Context, id: String, fallback: String): String = safelyOr("texto de Ajustes", fallback) {
    val res = c.packageManager.getResourcesForApplication(SETTINGS)
    val found = res.getIdentifier(id, "string", SETTINGS)
    if (found == 0) fallback else res.getString(found).trim().ifEmpty { fallback }
}
