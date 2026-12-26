package com.secretsavior.guard

import android.Manifest
import android.app.NotificationManager
import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.ProxyInfo
import android.net.Uri
import android.net.VpnService
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import com.secretsavior.filter.SystemDns
import com.secretsavior.vpn.SaviorVpnService

/** Preguntas al sistema sobre cada una de las capas de protección. */
object Status {

    /** Dónde guarda Android los accesos directos de accesibilidad: teclas de volumen, botón, gesto y ajustes rápidos. */
    val SHORTCUTS = listOf("accessibility_shortcut_target_service", "accessibility_button_targets") +
        if (Build.VERSION.SDK_INT >= 35) listOf("accessibility_gesture_targets", "accessibility_qs_targets") else emptyList()

    /** El guardián tiene un acceso directo: con él se apaga sin abrir ninguna pantalla. */
    fun hasGuardShortcut(c: Context): Boolean {
        // Hasta Android 10 el atajo se apaga con un ajuste aparte, y el nombre del servicio se queda.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R &&
            safelyOr("acceso directo", 1) { Settings.Secure.getInt(c.contentResolver, "accessibility_shortcut_enabled", 1) } == 0
        ) return false
        val me = ComponentName(c, GuardService::class.java).flattenToString()
        return SHORTCUTS.any { safelyOr("acceso directo", false) { A11yList.contains(Settings.Secure.getString(c.contentResolver, it), me) } }
    }

    /** La red de ahora lleva un proxy: puesto a mano en la Wi-Fi, automático o global. */
    fun hasProxy(c: Context): Boolean = safelyOr("proxy", false) { proxy(c) != null }

    private fun proxy(c: Context): ProxyInfo? =
        c.getSystemService(ConnectivityManager::class.java).defaultProxy
            ?.takeIf { !it.host.isNullOrEmpty() || !Uri.EMPTY.equals(it.pacFileUrl) }

    /**
     * Los navegadores usan un proxy: los nombres los resuelve él y el filtro no los ve. Con nuestra VPN
     * llevan el del túnel (ninguno) y no el de la Wi-Fi, que es el que ve esta app por ir fuera. Uno
     * global sí les llega, y antes de Android 10 también puede llegarles el de la Wi-Fi.
     */
    fun proxySkipsFilter(c: Context): Boolean = safelyOr("proxy", false) {
        val p = proxy(c) ?: return@safelyOr false
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || !isVpnRunning()) return@safelyOr true
        val cm = c.getSystemService(ConnectivityManager::class.java)
        p != cm.getLinkProperties(cm.activeNetwork)?.httpProxy
    }

    fun adminComponent(c: Context) = ComponentName(c, AdminReceiver::class.java)

    /*
     * Estas preguntas las hacen eventos y temporizadores en el hilo principal: una ROM que lanza
     * (DeadObjectException, SecurityException) no puede tumbar el proceso. Sin respuesta se da el
     * valor que no activa nada por sí solo.
     */

    fun isAdminActive(c: Context): Boolean = safelyOr("administrador", false) {
        (c.getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager)
            .isAdminActive(adminComponent(c))
    }

    fun isGuardEnabled(c: Context): Boolean = safelyOr("guardián activo", false) {
        val me = ComponentName(c, GuardService::class.java).flattenToString()
        val enabled = Settings.Secure.getString(
            c.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
        ).orEmpty()
        // Android reescribe la lista en forma corta («pkg/.Clase») al guardarla: se compara sin forma.
        A11yList.contains(enabled, me)
    }

    /**
     * El usuario ya aceptó el diálogo del sistema de la VPN. Cuidado: si es que sí, la pregunta misma
     * apaga la VPN de otra app que esté puesta. Sólo cuando de verdad se vaya a usar la nuestra.
     */
    fun isVpnPermitted(c: Context): Boolean = safelyOr("permiso de VPN", false) { VpnService.prepare(c) == null }

    /** Hay alguna forma de filtro puesta (la del sistema o la VPN). */
    fun isFiltering(c: Context): Boolean =
        SystemDns.active(c) != null || SaviorVpnService.running

    fun isVpnRunning(): Boolean = SaviorVpnService.running

    /**
     * DNS privado fijado en un nombre que no es de los nuestros: Android manda allí las consultas,
     * sin filtrar, y con él la VPN no resuelve nada. En uno de los nuestros es el filtro.
     */
    fun isPrivateDnsStrict(c: Context): Boolean = SystemDns.isStrict(c) && SystemDns.active(c) == null

    fun isBatteryExempt(c: Context): Boolean = safelyOr("batería", false) {
        (c.getSystemService(Context.POWER_SERVICE) as PowerManager)
            .isIgnoringBatteryOptimizations(c.packageName)
    }

    /** Propietaria del dispositivo: la versión dura (sin forzar detención, sin modo seguro...). */
    fun isDeviceOwner(c: Context): Boolean = try {
        (c.getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager).isDeviceOwnerApp(c.packageName)
    } catch (e: Throwable) {
        false
    }

    /** Concedido una vez por ADB: deja a la app reencender su propia accesibilidad. */
    fun hasSecureSettings(c: Context): Boolean = safelyOr("ajustes seguros", false) {
        c.checkSelfPermission(Manifest.permission.WRITE_SECURE_SETTINGS) == PackageManager.PERMISSION_GRANTED
    }

    /**
     * Acceso a notificaciones: es lo que hace que Android vuelva a levantar la app tras forzar su
     * detención. La pregunta directa existe desde Android 8.1; en 8.0 llamarla lanza
     * NoSuchMethodError (un Error, no lo atrapa `catch (Exception)`), así que se lee el ajuste.
     */
    fun isReviveEnabled(c: Context): Boolean = try {
        val me = ComponentName(c, ReviveListener::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            (c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .isNotificationListenerAccessGranted(me)
        } else {
            val enabled = Settings.Secure.getString(c.contentResolver, "enabled_notification_listeners").orEmpty()
            val full = me.flattenToString()
            val short = me.flattenToShortString()
            enabled.split(':').any { it.equals(full, ignoreCase = true) || it.equals(short, ignoreCase = true) }
        }
    } catch (e: Throwable) {
        false
    }
}
