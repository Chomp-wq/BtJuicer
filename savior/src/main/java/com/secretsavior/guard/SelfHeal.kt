package com.secretsavior.guard

import android.content.ComponentName
import android.content.Context
import android.database.ContentObserver
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import com.secretsavior.data.Store
import com.secretsavior.provision.ProvisionState
import com.secretsavior.provision.Provisioner
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Autocuración: con WRITE_SECURE_SETTINGS (concedido una vez por ADB) la app deshace sola los
 * cambios que la apagarían. Sin el permiso no hace nada. Sólo escribe si el valor difiere,
 * para no entrar en bucle con un observador que se dispara con su propia escritura. Del DNS
 * privado se encarga filter/FilterKeeper.
 */
object SelfHeal {

    private const val TAG = "SecretSavior"
    private const val ADB_WIFI = "adb_wifi_enabled" // no hay constante pública
    private const val SETUP_COMPLETE = "user_setup_complete" // tampoco

    private val watching = AtomicBoolean(false)
    private val guardBrake = LoopBrake()
    private val devBrake = LoopBrake()

    /**
     * CONTRATO: enciende el guardián ya mismo, también antes de bloquear (lo pide el asistente
     * tras vincular). Devuelve si quedó encendido; el sistema aún puede deshacerlo un instante
     * después (ajustes restringidos), así que conviene volver a mirar.
     */
    fun enableGuard(c: Context): Boolean = safelyOr("encender guardián", false) {
        if (Status.hasSecureSettings(c)) writeGuard(c.applicationContext)
        Status.isGuardEnabled(c)
    }

    fun heal(c: Context) {
        try {
            if (!Status.hasSecureSettings(c)) return
            val app = c.applicationContext
            step("configuración inicial") { repairSetup(app) }
            if (!Store.isLocked(app)) return
            step("acceso directo") { dropShortcuts(app) }
            step("accesibilidad") {
                if (!guardIsOn(app)) if (guardBrake.mayWrite(now())) writeGuard(app) else healLater(app)
            }
            // Mientras se vincula hacen falta: el Blindaje es más fuerte que tenerlas cerradas.
            val pairing = Store.grace() == Store.Grace.DEV_OPTIONS || Provisioner.state.value !is ProvisionState.Idle
            if (Store.devOptionsBlocked(app) && !pairing) step("opciones de desarrollador") { healDevOptions(app) }
        } catch (e: Throwable) {
            Log.w(TAG, "autocuración", e)
        }
    }

    private fun now() = SystemClock.elapsedRealtime()

    private val main by lazy { Handler(Looper.getMainLooper()) }
    private var healing: Runnable? = null

    /** El freno está puesto y nadie más va a avisar: con el guardián apagado no queda quien pase lista. */
    private fun healLater(c: Context) = main.post {
        if (healing != null) return@post
        healing = Runnable { healing = null; heal(c) }.also { main.postDelayed(it, LoopBrake.PAUSE_MS + 500) }
    }

    /**
     * El acceso directo de accesibilidad (las dos teclas de volumen, el botón flotante) apaga el
     * guardián sin abrir ninguna pantalla: se quita de ahí. Los de otros servicios se respetan.
     */
    private fun dropShortcuts(c: Context) {
        val me = ComponentName(c, GuardService::class.java).flattenToString()
        for (key in Status.SHORTCUTS) step("acceso directo $key") {
            val cur = Settings.Secure.getString(c.contentResolver, key)
            val next = A11yList.without(cur, me)
            if (next != null) Settings.Secure.putString(c.contentResolver, key, next)
        }
    }

    private fun guardIsOn(c: Context): Boolean =
        Status.isGuardEnabled(c) && Settings.Secure.getInt(c.contentResolver, Settings.Secure.ACCESSIBILITY_ENABLED, 0) == 1

    private fun writeGuard(c: Context) {
        if (guardIsOn(c)) return
        val r = c.contentResolver
        val cur = Settings.Secure.getString(r, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES)
        val merged = A11yList.merge(cur, ComponentName(c, GuardService::class.java).flattenToString())
        if (merged != cur.orEmpty()) Settings.Secure.putString(r, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES, merged)
        Settings.Secure.putInt(r, Settings.Secure.ACCESSIBILITY_ENABLED, 1)
    }

    /**
     * Para el Blindaje, ShellMain marca un momento el teléfono como «sin configurar». Si se corta a
     * medias y se queda así, el botón de inicio y el panel de notificaciones dejan de responder.
     * [attemptOver]: el intento ya acabó; si no, sólo se repara lo que lleve así un rato, para no
     * estropear uno que esté en marcha (también puede venir de un ordenador).
     */
    fun repairSetup(c: Context, attemptOver: Boolean = false) {
        if (!Status.hasSecureSettings(c)) return
        val r = c.contentResolver
        val broken = Settings.Secure.getInt(r, SETUP_COMPLETE, 1) == 0 &&
            Settings.Global.getInt(r, Settings.Global.DEVICE_PROVISIONED, 0) == 1
        if (!broken) {
            setupBrokenSince = 0L
            return
        }
        if (!attemptOver) {
            if (Provisioner.settingOwner) return
            if (setupBrokenSince == 0L) setupBrokenSince = now()
            if (now() - setupBrokenSince < SETUP_GRACE_MS) return
        }
        Settings.Secure.putInt(r, SETUP_COMPLETE, 1)
        setupBrokenSince = 0L
    }

    @Volatile
    private var setupBrokenSince = 0L
    private const val SETUP_GRACE_MS = 30_000L

    private fun healDevOptions(c: Context) {
        val on = listOf(Settings.Global.DEVELOPMENT_SETTINGS_ENABLED, Settings.Global.ADB_ENABLED, ADB_WIFI)
            .filter { Settings.Global.getInt(c.contentResolver, it, 0) != 0 }
        if (on.isEmpty() || !devBrake.mayWrite(now())) return
        for (key in on) Settings.Global.putInt(c.contentResolver, key, 0)
    }

    private inline fun step(name: String, block: () -> Unit) {
        try {
            block()
        } catch (e: Throwable) {
            Log.w(TAG, "autocuración: $name", e)
        }
    }

    /**
     * Observadores (una vez por proceso, hilo principal): mientras el proceso viva, cualquier
     * cambio se deshace al instante, sin esperar a la ronda del watchdog.
     */
    fun watch(c: Context) {
        if (watching.get() || !safelyOr("permiso de ajustes", false) { Status.hasSecureSettings(c) }) return
        if (!watching.compareAndSet(false, true)) return
        val app = c.applicationContext
        try {
            val obs = object : ContentObserver(Handler(Looper.getMainLooper())) {
                override fun onChange(selfChange: Boolean) = safely("observador de ajustes") { heal(app) }
            }
            val uris: List<Uri> = listOf(
                Settings.Secure.getUriFor(Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES),
                Settings.Secure.getUriFor(Settings.Secure.ACCESSIBILITY_ENABLED),
                Settings.Global.getUriFor(Settings.Global.DEVELOPMENT_SETTINGS_ENABLED),
                Settings.Global.getUriFor(Settings.Global.ADB_ENABLED),
                Settings.Global.getUriFor(ADB_WIFI),
            ) + Status.SHORTCUTS.map { Settings.Secure.getUriFor(it) }
            for (u in uris) app.contentResolver.registerContentObserver(u, false, obs)
        } catch (e: Throwable) {
            watching.set(false)
            Log.w(TAG, "no se pudo vigilar los ajustes", e)
        }
    }
}
