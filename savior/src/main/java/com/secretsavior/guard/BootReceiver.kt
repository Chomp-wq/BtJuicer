package com.secretsavior.guard

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import com.secretsavior.data.Store

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        // Un reinicio a mitad del Blindaje dejaría el teléfono «sin configurar», y nadie más lo mira
        // si la app no está bloqueada.
        if (intent.action == Intent.ACTION_BOOT_COMPLETED) {
            safely("configuración inicial") { SelfHeal.repairSetup(context, attemptOver = true) }
        }
        // También renueva la alarma. Un fallo aquí no puede tumbar el proceso (lleva el túnel).
        safely("arranque") { if (Store.isLocked(context)) Watchdog.ensure(context) }
    }
}
