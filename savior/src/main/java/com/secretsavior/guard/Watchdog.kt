package com.secretsavior.guard

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import android.util.Log
import com.secretsavior.MainActivity
import com.secretsavior.R
import com.secretsavior.data.Store
import com.secretsavior.filter.FilterKeeper

/** Vuelve a levantar lo que se haya caído. Nunca apaga nada. */
object Watchdog {

    private const val TAG = "SecretSavior"

    /**
     * Levanta todo lo que se haya caído. Devuelve false si hace falta el usuario.
     * Cada parte va aparte: que una falle no impide las demás.
     */
    fun ensure(c: Context): Boolean =
        // Sin poder saber el estado no se da por roto nada: así tampoco se molesta al usuario.
        safelyOr("watchdog", true) { ensureInner(c) }

    private fun ensureInner(c: Context): Boolean {
        if (!Store.isLocked(c)) return true
        val app = c.applicationContext
        guarded("alarma") { schedule(app) }
        val ok = safelyOr("filtro", true) { FilterKeeper.ensure(app) }
        if (!ok) Notice.alert(app, Notice.ALERT_FILTER, app.getString(R.string.alert_off_title), app.getString(R.string.alert_off_text))
        guarded("autocuración") {
            SelfHeal.watch(app)
            SelfHeal.heal(app)
        }
        guarded("propietaria") { Owner.apply(app) }
        guarded("nivel") { GuardService.refresh() } // recién bloqueada, el guardián pasa a vigilar
        guarded("oyente") { rebindListener(app) }
        guarded("guardián") {
            if (!Status.isGuardEnabled(app) && !Status.hasSecureSettings(app)) {
                Notice.alert(app, Notice.ALERT_GUARD, app.getString(R.string.alert_guard_title), app.getString(R.string.alert_guard_text))
            }
        }
        return ok
    }

    private val rebindGate = Throttle(30_000L)

    /** Aprobado pero desenlazado: Android no lo vuelve a enlazar solo siempre; se le pide. */
    private fun rebindListener(c: Context) {
        if (ReviveListener.connected || !Status.isReviveEnabled(c)) return
        if (rebindGate.tryPass(SystemClock.elapsedRealtime())) ReviveListener.rebind(c)
    }

    private inline fun guarded(name: String, block: () -> Unit) {
        try {
            block()
        } catch (e: Throwable) {
            Log.w(TAG, "watchdog: $name", e)
        }
    }

    const val ACTION = "com.secretsavior.WATCHDOG"

    /** De respaldo: los cambios de red y de ajustes avisan solos. */
    private const val PERIOD_MS = 15 * 60_000L

    @Volatile
    private var lastScheduled = Long.MIN_VALUE / 2

    /**
     * Una alarma que sobrevive a que cierren la app: si el proceso muere, el sistema
     * lo vuelve a levantar para pasar lista. [BootReceiver] la atiende y la renueva.
     */
    fun schedule(c: Context, delayMs: Long = PERIOD_MS) {
        // ensure() la renueva cada pocos segundos; no hace falta hablar con el sistema cada vez.
        val now = SystemClock.elapsedRealtime()
        if (delayMs == PERIOD_MS && now - lastScheduled < PERIOD_MS / 2) return
        if (delayMs == PERIOD_MS) lastScheduled = now
        try {
            val am = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val pi = PendingIntent.getBroadcast(
                c, 0, Intent(c, BootReceiver::class.java).setAction(ACTION),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val at = SystemClock.elapsedRealtime() + delayMs
            if (delayMs == PERIOD_MS) {
                // La ronda periódica no despierta al teléfono: si duerme, nadie navega. Se
                // entrega en cuanto despierte, y no gasta batería con la pantalla apagada.
                am.set(AlarmManager.ELAPSED_REALTIME, at, pi)
            } else {
                // Volver tras cerrar la app sí corre prisa.
                am.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, at, pi)
            }
        } catch (e: Throwable) {
            Log.w(TAG, "no se pudo programar la alarma", e)
        }
    }

    /**
     * Pide al usuario que repare lo que falta, sin saltarle encima: con una notificación. Abrir la
     * app queda para cuando no hay otra forma de avisar (y desde Android 10, si está en segundo
     * plano, el sistema no lo permite ni lo dice).
     */
    fun nag(c: Context) = safely("aviso al usuario") {
        val app = c.applicationContext
        if (Notice.canAlert(app)) {
            Notice.alert(app, Notice.ALERT_FILTER, app.getString(R.string.alert_nag_title), app.getString(R.string.alert_nag_text))
        } else {
            app.startActivity(
                Intent(app, MainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT),
            )
        }
    }
}
