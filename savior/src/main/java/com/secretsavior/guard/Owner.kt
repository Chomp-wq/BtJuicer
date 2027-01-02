package com.secretsavior.guard

import android.Manifest
import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import com.secretsavior.R
import com.secretsavior.data.Store
import com.secretsavior.filter.SystemDns
import com.secretsavior.vpn.SaviorVpnService
import java.util.concurrent.Executors

/**
 * Políticas de propietaria del dispositivo (sólo si la app lo es y el bloqueo está activo).
 * Cada llamada va en su propio try/catch: las ROM de fabricante lanzan excepciones raras y una
 * no debe impedir las demás. Es idempotente y [apply] se acelera sola.
 */
object Owner {

    private const val TAG = "SecretSavior"

    /** Nadie más puede quitar estas políticas: repasarlas de vez en cuando basta. */
    private const val APPLY_GAP_MS = 10 * 60_000L

    private val throttle = Throttle(APPLY_GAP_MS)

    /** Para no hablar con el sistema decenas de veces en el hilo principal. */
    private val background by lazy { Executors.newSingleThreadExecutor(NamedThreads("savior-owner")) }

    private fun dpm(c: Context) = c.getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager

    private fun eligible(c: Context) = Store.isLocked(c) && Status.isDeviceOwner(c)

    private inline fun step(name: String, block: () -> Unit) {
        try {
            block()
        } catch (e: Throwable) { // también NoSuchMethodError & co. de ROM raras
            Log.w(TAG, "propietaria: $name", e)
        }
    }

    // --- Lo que preguntan los demás ---------------------------------------------------------

    @Volatile
    private var enforced: Boolean? = null

    /**
     * CONTRATO: la app es propietaria, está bloqueada y la protección contra desinstalar y forzar
     * detención está puesta de verdad (leída del sistema, no supuesta). Se pregunta en cada evento
     * del guardián: del sistema sólo se lee la primera vez y al aplicar.
     */
    fun isEnforced(c: Context): Boolean = enforced ?: readEnforced(c.applicationContext).also { enforced = it }

    /** Antes de Android 11 no hay forma de comprobar lo de forzar detención: no se da por hecho. */
    private fun readEnforced(c: Context): Boolean = safelyOr("blindaje", false) {
        val admin = Status.adminComponent(c)
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && eligible(c) &&
            dpm(c).isUninstallBlocked(admin, c.packageName) &&
            c.packageName in dpm(c).getUserControlDisabledPackages(admin)
    }

    @Volatile
    private var managed: Set<String> = emptySet()

    /** CONTRATO: ¿este navegador obedece las políticas de [apply] (sitios bloqueados, sin DNS propio)? */
    fun managesBrowser(pkg: String): Boolean = pkg in managed

    // --- VPN de reserva ---------------------------------------------------------------------

    /** En memoria basta: con la reserva en uso no hay DNS privado puesto, y sin él [apply] no la quita. */
    @Volatile
    private var fallbackVpn = false

    /** CONTRATO: VPN de reserva sin pedir permiso (siempre activa, sin lockdown). Devuelve si se pudo. */
    fun startFallbackVpn(c: Context): Boolean {
        fallbackVpn = true // antes de ponerla: si no, un apply() a la vez podría quitarla
        val ok = safelyOr("VPN de reserva", false) {
            val admin = Status.adminComponent(c)
            Status.isDeviceOwner(c) && run {
                // Sin «lockdown»: el túnel sólo lleva DNS y bloquear lo demás dejaría el móvil sin internet.
                if (dpm(c).getAlwaysOnVpnPackage(admin) != c.packageName) dpm(c).setAlwaysOnVpnPackage(admin, c.packageName, false)
                dpm(c).getAlwaysOnVpnPackage(admin) == c.packageName
            }
        }
        fallbackVpn = ok
        return ok
    }

    /** CONTRATO: quita la VPN siempre activa que se puso con [startFallbackVpn] o la 4.0.1. */
    fun stopFallbackVpn(c: Context) = safely("quitar VPN de reserva") {
        fallbackVpn = false
        if (!Status.isDeviceOwner(c)) return@safely
        val admin = Status.adminComponent(c)
        if (dpm(c).getAlwaysOnVpnPackage(admin) == c.packageName) dpm(c).setAlwaysOnVpnPackage(admin, null, false)
    }

    // --- Aplicar ----------------------------------------------------------------------------

    /** Lo que hace falta volver a mandar en cuanto cambia, sin esperar a la siguiente ronda. */
    private data class Inputs(val domains: Set<String>, val filterWorks: Boolean, val adbBlocked: Boolean)

    private var applied: Inputs? = null

    /** Desde el hilo principal sigue en otro y vuelve enseguida; desde los demás, espera a terminar. */
    fun apply(c: Context, force: Boolean = false) = safely("propietaria") {
        val app = c.applicationContext
        if (Looper.myLooper() == Looper.getMainLooper()) {
            background.execute { safely("propietaria") { applyInner(app, force) } }
        } else {
            applyInner(app, force)
        }
    }

    @Synchronized
    private fun applyInner(c: Context, force: Boolean) {
        if (!eligible(c)) {
            enforced = false
            return
        }
        val d = dpm(c)
        val admin = Status.adminComponent(c)
        val dns = SystemDns.active(c) != null
        // Ya filtraba con la VPN antes de ser propietaria: fijarla es lo que deja cerrar sus ajustes.
        // Lo último: si el filtro está pasando al DNS privado ahora mismo, no se vuelve a fijar.
        if (!dns && Status.isVpnRunning() && !vpnIsFixed(c) && !SaviorVpnService.halted && SystemDns.active(c) == null) startFallbackVpn(c)
        val now = Inputs(Store.extraDomains(c), dns || vpnIsFixed(c), Store.adbBlocked(c))
        if (!throttle.tryPass(SystemClock.elapsedRealtime()) && !force && now == applied) return
        applied = now

        protectSelf(c, d, admin)
        // La dejó puesta la 4.0.1. Con el DNS del sistema ya filtrando, las dos a la vez son cero DNS.
        if (dns && !fallbackVpn) stopFallbackVpn(c)
        restrict(d, admin, now)
        explain(c, d, admin)
        liftOldSuspension(c, d, admin)
        for (pkg in OwnerPolicy.HIDDEN_APPS) {
            step("ocultar $pkg") { if (installed(c, pkg)) d.setApplicationHidden(admin, pkg, true) }
        }
        manageBrowsers(c, d, admin, now.domains)
        manageInAppWeb(c, d, admin, now.domains)
        enforced = readEnforced(c)
        GuardService.refresh() // con el Blindaje puesto deja de vigilar Ajustes
    }

    private fun protectSelf(c: Context, d: DevicePolicyManager, admin: ComponentName) {
        val me = c.packageName
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            // Sin «Forzar detención» ni «Borrar datos» para nuestro paquete.
            step("setUserControlDisabledPackages") {
                if (me !in d.getUserControlDisabledPackages(admin)) d.setUserControlDisabledPackages(admin, listOf(me))
            }
        }
        step("setUninstallBlocked") {
            if (!d.isUninstallBlocked(admin, me)) d.setUninstallBlocked(admin, me, true)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            step("notificaciones") {
                val p = Manifest.permission.POST_NOTIFICATIONS
                if (d.getPermissionGrantState(admin, me, p) != DevicePolicyManager.PERMISSION_GRANT_STATE_GRANTED) {
                    d.setPermissionGrantState(admin, me, p, DevicePolicyManager.PERMISSION_GRANT_STATE_GRANTED)
                }
            }
        }
        // Al nombrar una propietaria Android apaga la copia de seguridad de Google de todo el teléfono.
        step("copia de seguridad") { if (!d.isBackupServiceEnabled(admin)) d.setBackupServiceEnabled(admin, true) }
    }

    /**
     * La VPN filtra y es la siempre activa. Sin lo segundo no vale para cerrar los ajustes de VPN:
     * al prohibirlos, Android tira cualquier VPN que no haya fijado la propietaria.
     */
    private fun vpnIsFixed(c: Context): Boolean = safelyOr("VPN siempre activa", false) {
        Status.isVpnRunning() && dpm(c).getAlwaysOnVpnPackage(Status.adminComponent(c)) == c.packageName
    }

    private fun restrict(d: DevicePolicyManager, admin: ComponentName, now: Inputs) = step("restricciones") {
        val have = d.getUserRestrictions(admin)
        for (r in OwnerPolicy.OBSOLETE) {
            if (have.getBoolean(r, false)) step("quitar $r") { d.clearUserRestriction(admin, r) }
        }
        for (r in OwnerPolicy.restrictions(Build.VERSION.SDK_INT, now.adbBlocked, now.filterWorks)) {
            if (!have.getBoolean(r, false)) step(r) { d.addUserRestriction(admin, r) }
        }
    }

    /** Lo que dice Ajustes al tocar algo cerrado; sin esto culpa a «tu administrador de TI». */
    private fun explain(c: Context, d: DevicePolicyManager, admin: ComponentName) = step("mensajes") {
        val short = c.getString(R.string.owner_support_short)
        if (d.getShortSupportMessage(admin)?.toString() != short) d.setShortSupportMessage(admin, short)
        val long = c.getString(R.string.owner_support_long)
        if (d.getLongSupportMessage(admin)?.toString() != long) d.setLongSupportMessage(admin, long)
    }

    /** La 4.0.1 suspendía los navegadores si fallaba el filtro. Ya no: se devuelven los que dejara así. */
    private fun liftOldSuspension(c: Context, d: DevicePolicyManager, admin: ComponentName) {
        val prefs = c.getSharedPreferences("savior_owner", Context.MODE_PRIVATE)
        val old = prefs.getStringSet("suspended", emptySet()).orEmpty()
        if (old.isEmpty()) return
        step("devolver navegadores") {
            d.setPackagesSuspended(admin, old.toTypedArray(), false)
            prefs.edit().remove("suspended").apply()
        }
    }

    private fun manageBrowsers(c: Context, d: DevicePolicyManager, admin: ComponentName, domains: Set<String>) {
        val list = OwnerPolicy.blocklist(domains)
        val done = HashSet<String>()
        for (pkg in OwnerPolicy.CHROME + OwnerPolicy.CHROME_LIKE) {
            step("políticas de $pkg") {
                if (installed(c, pkg)) {
                    val cur = d.getApplicationRestrictions(admin, pkg)
                    val same = cur.getString(OwnerPolicy.KEY_BLOCKLIST) == list &&
                        cur.getString(OwnerPolicy.KEY_DOH) == "off" && cur.getBoolean(OwnerPolicy.KEY_SAFE_SEARCH) &&
                        cur.getString(OwnerPolicy.KEY_PROXY) == OwnerPolicy.PROXY_NONE
                    if (!same) {
                        val next = Bundle(cur) // lo demás que hubiera se conserva
                        next.putString(OwnerPolicy.KEY_BLOCKLIST, list)
                        next.putString(OwnerPolicy.KEY_DOH, "off")
                        next.putBoolean(OwnerPolicy.KEY_SAFE_SEARCH, true)
                        next.putString(OwnerPolicy.KEY_PROXY, OwnerPolicy.PROXY_NONE)
                        d.setApplicationRestrictions(admin, pkg, next)
                    }
                    if (pkg in OwnerPolicy.CHROME) done += pkg
                }
            }
        }
        managed = done
    }

    /**
     * X y los sitios de la lista, también en las páginas que otras apps abren por dentro. Los
     * navegadores hechos sobre WebView (DuckDuckGo, alguno de fabricante) la obedecen igual.
     */
    private fun manageInAppWeb(c: Context, d: DevicePolicyManager, admin: ComponentName, domains: Set<String>) {
        val list = OwnerPolicy.blocklist(domains)
        for (pkg in OwnerPolicy.IN_APP_WEB + Browsers.all() - OwnerPolicy.CHROME - OwnerPolicy.CHROME_LIKE) {
            step("páginas dentro de $pkg") {
                if (!installed(c, pkg)) return@step
                val cur = d.getApplicationRestrictions(admin, pkg)
                if (cur.getString(OwnerPolicy.KEY_WEBVIEW_BLOCKLIST) == list) return@step
                d.setApplicationRestrictions(admin, pkg, Bundle(cur).apply { putString(OwnerPolicy.KEY_WEBVIEW_BLOCKLIST, list) })
            }
        }
    }

    /** Recién instalado: ¿hay que ocultarlo o mandarle las políticas? */
    fun caresAbout(pkg: String): Boolean =
        pkg in OwnerPolicy.HIDDEN_APPS || pkg in OwnerPolicy.CHROME || pkg in OwnerPolicy.CHROME_LIKE ||
            pkg in OwnerPolicy.IN_APP_WEB || pkg in Browsers.all()

    /** Las apps ocultas no cuentan como instaladas. */
    private fun installed(c: Context, pkg: String): Boolean = try {
        c.packageManager.getPackageInfo(pkg, 0)
        true
    } catch (e: PackageManager.NameNotFoundException) {
        false
    }
}
