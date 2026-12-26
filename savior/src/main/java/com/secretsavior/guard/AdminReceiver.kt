package com.secretsavior.guard

import android.app.admin.DeviceAdminReceiver
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import com.secretsavior.R
import com.secretsavior.data.Store
import com.secretsavior.provision.Provisioner

/**
 * Mientras esta app sea administrador del dispositivo, Android no deja
 * desinstalarla. Quitarla de la lista de administradores es la única ruta, y es
 * la pantalla que [GuardService] cierra en cuanto aparece.
 */
class AdminReceiver : DeviceAdminReceiver() {

    /**
     * Ser administrador bloquea. Pero `dpm set-device-owner` lo activa *antes* de saber si podrá
     * terminar, y si no puede lo quita: bloquear aquí mismo encerraría a quien aún no ha activado
     * nada. Por eso se mira un poco después si sigue puesto ([Store.isLocked] bloquea entonces).
     * Si el proceso muere mientras tanto da igual: la siguiente vez que se pregunte, bloqueará.
     */
    override fun onEnabled(context: Context, intent: Intent) = safely("administrador activado") {
        val app = context.applicationContext
        Handler(Looper.getMainLooper()).postDelayed({
            safely("administrador activado") {
                // Con un intento en marcha lo remata Provisioner, que sí sabe cómo acabó.
                if (!Provisioner.settingOwner && Store.isLocked(app)) {
                    Watchdog.ensure(app)
                }
            }
        }, SETTLE_MS)
    }

    override fun onDisableRequested(context: Context, intent: Intent): CharSequence =
        safelyOr("aviso de administrador", "") { context.getString(R.string.admin_warning) }

    /** Si pese a todo se desactiva, la app lo nota y pide volver a activarlo. */
    override fun onDisabled(context: Context, intent: Intent) = safely("administrador desactivado") {
        // Durante un intento de Blindaje lo quita el propio Android; el resultado ya lo cuenta.
        // [Store.lockedAt] y no isLocked: aquí Android aún la da por administradora, y un intento
        // fallido desde un ordenador dejaría bloqueado a quien no había bloqueado nada.
        if (!Provisioner.settingOwner && Store.lockedAt(context) > 0L) Watchdog.nag(context)
    }

    private companion object {
        const val SETTLE_MS = 3_000L
    }
}
