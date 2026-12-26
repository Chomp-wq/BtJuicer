package com.secretsavior.guard

import android.app.admin.DeviceAdminService
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import androidx.core.content.ContextCompat
import com.secretsavior.data.Store

/**
 * Android enlaza solo este servicio mientras la app sea propietaria del dispositivo: al serlo, en
 * cada arranque y si el proceso muere. Mantiene vivo el proceso sin notificación, sin alarmas y
 * sin preguntar nada cada pocos segundos.
 */
class KeeperService : DeviceAdminService() {

    private val installs = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = safely("app instalada") {
            // X y los navegadores: al volver a instalarlos pierden lo que se les hubiera puesto.
            val pkg = intent.data?.schemeSpecificPart ?: return@safely
            if (Owner.caresAbout(pkg)) Owner.apply(context, force = true)
        }
    }

    override fun onCreate() {
        super.onCreate()
        safely("propietaria enlazada") {
            // Que el sistema enlace esto ya prueba que es propietaria, también si se hizo desde un ordenador.
            if (Status.isDeviceOwner(this)) Store.lock(this)
            Owner.apply(this, force = true)
            Watchdog.ensure(this)
        }
        safely("vigilar instalaciones") {
            val f = IntentFilter(Intent.ACTION_PACKAGE_ADDED).apply {
                addAction(Intent.ACTION_PACKAGE_REPLACED)
                addDataScheme("package")
            }
            ContextCompat.registerReceiver(this, installs, f, ContextCompat.RECEIVER_NOT_EXPORTED)
        }
    }

    override fun onDestroy() {
        safely("dejar de vigilar instalaciones") { unregisterReceiver(installs) }
        super.onDestroy()
    }
}
