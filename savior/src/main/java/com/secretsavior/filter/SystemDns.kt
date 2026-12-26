package com.secretsavior.filter

import android.app.admin.DevicePolicyManager
import android.content.Context
import android.os.Build
import android.provider.Settings
import android.util.Log
import com.secretsavior.guard.Status
import com.secretsavior.guard.safelyOr

/**
 * El «DNS privado» de Android: el filtro lo hace el propio sistema, sin VPN ni proceso nuestro
 * de por medio. No gasta batería, sobrevive a que cierren la app y ninguna app ve una VPN.
 */
object SystemDns {

    private const val TAG = "SecretSavior"
    const val MODE = "private_dns_mode"
    const val SPECIFIER = "private_dns_specifier"
    const val STRICT = "hostname"
    const val AUTO = "opportunistic"

    data class Setting(val mode: String?, val host: String?)

    /** Existe desde Android 9. */
    val supported: Boolean get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P

    fun read(c: Context): Setting = safelyOr("leer DNS privado", Setting(null, null)) {
        val r = c.contentResolver
        Setting(Settings.Global.getString(r, MODE), Settings.Global.getString(r, SPECIFIER))
    }

    fun isStrict(c: Context): Boolean = read(c).mode == STRICT

    /** El proveedor nuestro que está puesto en modo estricto, o null (apagado, automático u otro nombre). */
    fun active(c: Context): Provider? = read(c).let { if (it.mode == STRICT) Provider.byHost(it.host) else null }

    /** ¿Puede la app cambiarlo sola? Como propietaria del dispositivo o con WRITE_SECURE_SETTINGS. */
    fun canSet(c: Context): Boolean = supported && (Status.isDeviceOwner(c) || Status.hasSecureSettings(c))

    /** Pone [p] en modo estricto. Devuelve si quedó puesto. Puede tardar: no en el hilo principal. */
    fun set(c: Context, p: Provider): Boolean {
        if (active(c) == p) return true
        // Primero el nombre y luego el modo: al revés habría un instante estricto con el nombre viejo.
        write(c, SPECIFIER, p.host)
        write(c, MODE, STRICT)
        return active(c) == p
    }

    /** Vuelve a «automático». Sólo para dar paso a la VPN de reserva. */
    fun clear(c: Context): Boolean {
        if (isStrict(c)) write(c, MODE, AUTO)
        return !isStrict(c)
    }

    /**
     * Como propietaria se usa setGlobalSetting y no setGlobalPrivateDnsModeSpecifiedHost: esa
     * comprueba el servidor resolviendo su nombre con el DNS actual, así que falla justo cuando
     * hace falta (el proveedor puesto está caído). Y con la restricción de DNS privado activa,
     * ni ADB ni WRITE_SECURE_SETTINGS pueden escribir: sólo la propietaria.
     */
    private fun write(c: Context, key: String, value: String) {
        if (Status.isDeviceOwner(c)) {
            try {
                val d = c.getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
                d.setGlobalSetting(Status.adminComponent(c), key, value)
                return
            } catch (e: Throwable) {
                Log.w(TAG, "setGlobalSetting $key", e) // alguna versión no la admite: se prueba la otra vía
            }
        }
        try {
            if (Status.hasSecureSettings(c)) Settings.Global.putString(c.contentResolver, key, value)
        } catch (e: Throwable) {
            Log.w(TAG, "ajuste $key", e)
        }
    }
}
