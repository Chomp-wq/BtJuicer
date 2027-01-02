package com.secretsavior.data

import android.content.Context
import android.os.SystemClock
import android.provider.Settings
import com.secretsavior.guard.Status
import com.secretsavior.provision.ProvisionState
import com.secretsavior.provision.Provisioner
import com.secretsavior.provision.ShellVerdict
import com.secretsavior.vpn.DnsFilter

/**
 * Lo poco que la app recuerda. Todo es de ida: se puede añadir un dominio, pero
 * no quitarlo; se puede bloquear, pero no desbloquear.
 */
object Store {

    private fun prefs(c: Context) =
        c.applicationContext.getSharedPreferences("savior", Context.MODE_PRIVATE)

    /** Cuándo se activó el bloqueo (ms desde 1970), o 0 si aún no. */
    fun lockedAt(c: Context): Long = prefs(c).getLong("locked_at", 0L)

    /**
     * Bloqueada = el usuario pulsó "activar", o el sistema aún tiene a la app
     * como administrador. Lo segundo importa: si alguien borra los datos de la
     * app, el administrador sigue ahí y el bloqueo no se evapora con ellos.
     *
     * Por eso el administrador se pide *el último* (botón «Activar y bloquear»): pedirlo
     * antes bloquearía la app a mitad de la configuración.
     */
    fun isLocked(c: Context): Boolean {
        if (lockedCache) return true // es de ida: una vez bloqueada no vuelve atrás
        if (lockedAt(c) > 0) {
            lockedCache = true
            return true
        }
        // `dpm` activa el administrador antes de saber si podrá terminar y lo quita si falla: con un
        // intento de Blindaje en marcha todavía no significa nada.
        val sealing = (Provisioner.state.value as? ProvisionState.Working)?.goal == ShellVerdict.Goal.OWNER
        if (!sealing && Status.isAdminActive(c)) {
            lock(c)
            return true
        }
        return false
    }

    fun lock(c: Context) {
        if (lockedAt(c) == 0L) prefs(c).edit().putLong("locked_at", System.currentTimeMillis()).apply()
        lockedCache = true
    }

    /** Se consulta en cada evento de accesibilidad: mejor una variable que las preferencias. */
    @Volatile
    private var lockedCache = false

    fun daysLocked(c: Context): Long {
        val at = lockedAt(c)
        return if (at == 0L) 0 else (System.currentTimeMillis() - at) / DAY_MS
    }

    fun extraDomains(c: Context): Set<String> =
        prefs(c).getStringSet("extra", emptySet()).orEmpty().toSet()

    /** Devuelve false si lo escrito no es un dominio. */
    @Synchronized
    fun addDomain(c: Context, input: String): Boolean {
        val d = DnsFilter.normalize(input) ?: return false
        val all = extraDomains(c) + d
        prefs(c).edit().putStringSet("extra", all).apply()
        DnsFilter.extra = all
        return true
    }

    /**
     * Qué pantalla de Ajustes puede abrir la app, con el bloqueo ya activo, para conceder algo
     * que falta. El guardián sólo deja pasar la pantalla de ese tipo, y nunca las que ofrecen
     * forzar la detención, desinstalar, borrar datos, desactivar el administrador o desconectar.
     */
    enum class Grace { BATTERY, AUTOSTART, NOTIFICATION_ACCESS, ALWAYS_ON_VPN, AUTO_REVOKE, PRIVATE_DNS, DEV_OPTIONS }

    /** Sólo se abre desde dentro de la app (ver GuardService). */
    fun openGrace(kind: Grace) {
        graceKind = kind
        graceUntil = SystemClock.elapsedRealtime() + if (kind == Grace.DEV_OPTIONS) DEV_GRACE_MS else GRACE_MS
    }

    /**
     * En memoria y con el reloj de arranque, no con la hora del sistema: guardada con la
     * hora, bastaba atrasar el reloj del teléfono para dejar la ventana abierta para siempre.
     */
    fun inGrace(): Boolean = SystemClock.elapsedRealtime() < graceUntil

    /** La ventana abierta ahora mismo, o null. */
    fun grace(): Grace? = if (inGrace()) graceKind else null

    @Volatile
    private var graceUntil = 0L

    @Volatile
    private var graceKind: Grace? = null

    /**
     * Android la arranca como «VPN siempre activa» sin que haga falta. Sólo lo sabe el servicio, y
     * vale hasta el siguiente arranque: si sigue puesta, Android lo llama otra vez y se vuelve a apuntar.
     */
    fun oldAlwaysOn(c: Context): Boolean = prefs(c).getInt("old_always_on_boot", -1) == bootCount(c)

    fun setOldAlwaysOn(c: Context, on: Boolean) {
        if (oldAlwaysOn(c) != on) prefs(c).edit().putInt("old_always_on_boot", if (on) bootCount(c) else -1).apply()
    }

    /** Puertos de la depuración inalámbrica ya vistos, el último primero (ver AdbLink.learnPort). */
    fun adbPorts(c: Context): List<Int> =
        prefs(c).getString("adb_ports", null).orEmpty().split(',').mapNotNull(String::toIntOrNull)

    fun setAdbPorts(c: Context, ports: List<Int>) {
        prefs(c).edit().putString("adb_ports", ports.joinToString(",")).apply()
    }

    /**
     * Lo último que hizo el filtro, lo más nuevo primero: cuándo y qué. Cada cambio cierra las conexiones
     * abiertas, así que con esto se sabe si un parón lo causó la app. Nunca qué páginas se visitan.
     */
    fun history(c: Context): List<Pair<Long, String>> =
        prefs(c).getString("history", null).orEmpty().lines().mapNotNull { line ->
            line.substringBefore(' ').toLongOrNull()?.let { it to line.substringAfter(' ') }
        }

    @Synchronized
    fun note(c: Context, what: String) {
        val all = listOf(System.currentTimeMillis() to what) + history(c)
        prefs(c).edit().putString("history", all.take(HISTORY).joinToString("\n") { "${it.first} ${it.second}" }).apply()
    }

    private fun bootCount(c: Context) = Settings.Global.getInt(c.contentResolver, Settings.Global.BOOT_COUNT, 0)

    /** Se ha visto el autoinicio de la app encendido: desde entonces no se deja apagar. */
    fun autostartSeen(c: Context): Boolean = prefs(c).getBoolean("autostart_seen", false)

    fun setAutostartSeen(c: Context) {
        if (isLocked(c)) return // ya bloqueada no se confirma nada a mano
        if (!autostartSeen(c)) prefs(c).edit().putBoolean("autostart_seen", true).apply()
    }

    /**
     * Para la interfaz: visto encendido, o el usuario dice que ya está. Con el bloqueo activo su
     * palabra sólo quita el aviso de la portada; lo que vigila el guardián es [autostartSeen].
     */
    fun autostartConfirmed(c: Context): Boolean = autostartSeen(c) || prefs(c).getBoolean("autostart_said", false)

    fun confirmAutostart(c: Context) {
        if (isLocked(c)) prefs(c).edit().putBoolean("autostart_said", true).apply() else setAutostartSeen(c)
    }

    /*
     * Ayudas de la configuración inicial para móviles que no informan de un ajuste (MIUI). Sólo
     * existen antes de bloquear: con el bloqueo activo ninguna cambia nada ni sustituye a lo
     * detectado, y las filas de la pantalla bloqueada siguen mostrando el estado real.
     */
    private fun flag(c: Context, key: String) = prefs(c).getBoolean(key, false)

    private fun setFlag(c: Context, key: String) {
        if (isLocked(c)) return
        if (!flag(c, key)) prefs(c).edit().putBoolean(key, true).apply()
    }

    /** «Continuar de todos modos» en batería: sólo cuenta para poder terminar la configuración. */
    fun batteryContinue(c: Context) = flag(c, "battery_continue")
    fun setBatteryContinue(c: Context) = setFlag(c, "battery_continue")

    /**
     * El usuario ya pidió el filtro en la configuración inicial: desde entonces se mantiene
     * puesto aunque aún no haya bloqueado. Con el bloqueo activo siempre se quiere.
     */
    fun filterWanted(c: Context): Boolean = isLocked(c) || prefs(c).getBoolean("filter_wanted", false)

    fun setFilterWanted(c: Context) {
        prefs(c).edit().putBoolean("filter_wanted", true).apply()
    }

    /** Sólo antes de bloquear: si algo falla al probar, el usuario puede dejarlo todo como estaba. */
    fun dropFilterWanted(c: Context) {
        if (!isLocked(c)) prefs(c).edit().remove("filter_wanted").apply()
    }

    /** Nombre del [com.secretsavior.filter.Provider] elegido, o null. */
    fun provider(c: Context): String? = prefs(c).getString("provider", null)

    fun setProvider(c: Context, name: String) {
        prefs(c).edit().putString("provider", name).apply()
    }

    /** Cuándo se cambió de proveedor a mano por última vez (ms desde 1970): como mucho una vez al día. */
    fun providerChangedAt(c: Context): Long = prefs(c).getLong("provider_at", 0L)

    fun setProviderChangedAt(c: Context, at: Long) {
        prefs(c).edit().putLong("provider_at", at).apply()
    }

    /** A quién llamar cuando hay ganas: nombre y teléfono. Vacíos si no se puso. */
    fun contactName(c: Context): String = prefs(c).getString("contact_name", "").orEmpty()
    fun contactPhone(c: Context): String = prefs(c).getString("contact_phone", "").orEmpty()

    fun setContact(c: Context, name: String, phone: String) {
        prefs(c).edit().putString("contact_name", name.trim().take(60)).putString("contact_phone", phone.trim().take(30)).apply()
    }

    /** En qué paso de la configuración inicial se quedó (lo define la interfaz). */
    fun wizardStep(c: Context): String = prefs(c).getString("wizard_step", "").orEmpty()

    fun setWizardStep(c: Context, step: String) {
        prefs(c).edit().putString("wizard_step", step).apply()
    }

    /** Las razones propias, para leerlas justo cuando más falta hacen. */
    fun reason(c: Context): String = prefs(c).getString("reason", "").orEmpty()

    fun setReason(c: Context, text: String) {
        prefs(c).edit().putString("reason", text.take(600)).apply()
    }

    // --- Lo que alguien pudo elegir en la 4.0.1. Ya no se ofrece, pero se respeta ---------

    /**
     * Opciones de desarrollador cerradas mientras dure el bloqueo (cierra la vía de ADB; también
     * deja sin depuración inalámbrica a BT Juicer). De ida.
     */
    fun devOptionsBlocked(c: Context): Boolean = prefs(c).getBoolean("block_dev", false)

    /** Sólo como propietaria del dispositivo: ADB prohibido por política del sistema. De ida. */
    fun adbBlocked(c: Context): Boolean = prefs(c).getBoolean("block_adb", false)

    private const val HISTORY = 12
    private const val GRACE_MS = 120_000L

    /** Vincular lleva varios pasos, y en Xiaomi además iniciar sesión en su cuenta. */
    private const val DEV_GRACE_MS = 600_000L
    private const val DAY_MS = 24L * 60 * 60 * 1000
}
