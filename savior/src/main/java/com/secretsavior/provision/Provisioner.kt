package com.secretsavior.provision

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.RemoteInput
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.provider.Settings
import android.util.Log
import com.secretsavior.MainActivity
import com.secretsavior.R
import com.secretsavior.data.Store
import com.secretsavior.filter.FilterKeeper
import com.secretsavior.guard.NamedThreads
import com.secretsavior.guard.Owner
import com.secretsavior.guard.Safe
import com.secretsavior.guard.SelfHeal
import com.secretsavior.guard.Status
import com.secretsavior.guard.Watchdog
import com.secretsavior.guard.safely
import com.secretsavior.guard.safelyOr
import com.secretsavior.provision.ShellVerdict.Goal
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

sealed interface ProvisionState {
    data object Idle : ProvisionState
    data class WaitingCode(val goal: Goal) : ProvisionState
    data class Working(val goal: Goal, val step: String) : ProvisionState
    data class Done(val goal: Goal, val ok: Boolean, val message: String) : ProvisionState
}

/**
 * Vincular por depuración inalámbrica y ejecutar el comando, sin ordenador.
 *
 * El diálogo «Vincular con código» de Ajustes se cierra en cuanto Ajustes pasa a segundo plano,
 * así que el código no se puede teclear en la app: se escribe en una notificación con campo de
 * respuesta (el mismo truco que Shizuku), sin salir de Ajustes. BT Juicer lo resuelve con
 * pantalla partida, que aquí no sirve: hace falta poder seguir en Ajustes.
 */
object Provisioner {

    private const val TAG = "SecretSaviorProv"
    private const val CHANNEL = "savior_provision"
    private const val NOTIF_ID = 4107
    const val KEY_CODE = "code"
    const val ACTION_REPLY = "com.secretsavior.PROVISION_CODE"

    /**
     * Última red: lo que se escape de un `launch` llegaría al manejador de excepciones del hilo y
     * mataría el proceso (que lleva el túnel). Aquí se registra y se deja la pantalla en un
     * estado final en vez de «Trabajando…» para siempre. Hilo con nombre: el registro dice cuál.
     */
    private val failSafe = CoroutineExceptionHandler { _, t ->
        Safe.failed("vinculación", t)
        safely("estado final") {
            (_state.value as? ProvisionState.Working)?.let {
                _state.value = ProvisionState.Done(it.goal, false, "Algo falló por dentro. Vuelve a intentarlo.")
            }
        }
    }
    private val scope = CoroutineScope(
        SupervisorJob() + Executors.newCachedThreadPool(NamedThreads("savior-provision")).asCoroutineDispatcher() + failSafe,
    )
    private val _state = MutableStateFlow<ProvisionState>(ProvisionState.Idle)
    val state: StateFlow<ProvisionState> = _state.asStateFlow()

    @Volatile
    private var adb: AdbLink? = null

    @Synchronized
    private fun link(c: Context): AdbLink =
        adb ?: AdbLink(c.applicationContext).also { adb = it }

    /**
     * La última conexión falló: puede ser la Wi-Fi o que el teléfono ya no reconozca la vinculación.
     * No se borran las claves, pero se deja de dar por hecha para que se pueda repetir.
     */
    @Volatile
    private var stale = false

    /** Hay claves de un emparejamiento anterior, valgan o no ahora mismo. */
    fun hasKeys(c: Context): Boolean = runCatching { AdbKeys.load(c) != null }.getOrDefault(false)

    /** Ya hubo un emparejamiento en este teléfono: basta conectar, sin código. */
    fun alreadyPaired(c: Context): Boolean = !stale && hasKeys(c)

    /** CONTRATO: la depuración inalámbrica está encendida (Android 11+). */
    fun wirelessDebuggingOn(c: Context): Boolean = safelyOr("depuración inalámbrica", false) {
        Settings.Global.getInt(c.contentResolver, ADB_WIFI, 0) == 1
    }

    /** Hace falta el permiso que da la preparación. */
    private fun setWireless(c: Context, on: Boolean) {
        safely("depuración inalámbrica") { Settings.Global.putInt(c.contentResolver, ADB_WIFI, if (on) 1 else 0) }
    }

    /** Sin Wi-Fi Android la apaga al momento, sin decir nada. */
    @Suppress("DEPRECATION") // la alternativa es un callback permanente sólo para esto
    private fun onWifi(c: Context): Boolean = safelyOr("hay Wi-Fi", true) {
        val cm = c.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        cm.allNetworks.any { n ->
            val caps = cm.getNetworkCapabilities(n) ?: return@any false
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) && !caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
        }
    }

    /**
     * En una Wi-Fi que no se aceptó «siempre», Android pregunta, y hasta el «Permitir» sigue apagada.
     * Devuelve si quedó encendida.
     */
    private suspend fun wirelessOn(c: Context, goal: Goal): Boolean {
        if (!onWifi(c)) return false
        step(c, goal, "Si Android pregunta, toca «Permitir».")
        setWireless(c, true)
        delay(SETTLE_MS)
        withTimeoutOrNull(ALLOW_MS) { while (!wirelessDebuggingOn(c)) delay(500) }
        step(c, goal, "Conectando…")
        return wirelessDebuggingOn(c)
    }

    /**
     * Hay un intento de Blindaje en marcha: Android activa el administrador antes de saber si podrá
     * terminar, y si no puede lo quita. Mientras tanto ser administrador no significa nada.
     */
    val settingOwner: Boolean get() = (_state.value as? ProvisionState.Working)?.goal == Goal.OWNER

    /** Pone la notificación con el campo del código y espera a que se escriba. */
    fun begin(c: Context, goal: Goal) = safely("preparar código") {
        if (_state.value is ProvisionState.Working) return@safely
        val ctx = c.applicationContext
        _state.value = ProvisionState.WaitingCode(goal)
        notifyWaiting(ctx, null)
        scope.launch { link(ctx).learnPort() }
    }

    /** Ya vinculado antes: conecta y ejecuta, sin código. */
    fun runPaired(c: Context, goal: Goal) = safely("conectar") {
        if (_state.value is ProvisionState.Working) return@safely
        val ctx = c.applicationContext
        _state.value = ProvisionState.Working(goal, "Conectando…")
        scope.launch { runGuarded(ctx, goal) { connectAndRun(ctx, goal, link(ctx)) } }
    }

    /** Si el cuerpo lanza, el usuario ve un resultado fallido en vez de un proceso caído o un diálogo colgado. */
    private suspend fun runGuarded(ctx: Context, goal: Goal, body: suspend () -> Unit) {
        try {
            body()
        } catch (t: Throwable) {
            if (t is java.util.concurrent.CancellationException) throw t
            Safe.failed("vinculación", t)
            safely("resultado") {
                finish(ctx, goal, ShellVerdict.Verdict(false, "Algo falló por dentro. Vuelve a intentarlo."))
            }
        }
    }

    /** Cierra el diálogo y retira la notificación (salvo que esté trabajando). */
    fun reset(c: Context) = safely("reiniciar") {
        if (_state.value is ProvisionState.Working) return@safely
        _state.value = ProvisionState.Idle
        runCatching { nm(c.applicationContext).cancel(NOTIF_ID) }
    }

    /**
     * Llega el código escrito en la notificación. [onPaired] se llama cuando el emparejamiento
     * acaba (bien o mal): el receptor suelta ahí su `goAsync`, porque un receptor no puede
     * quedarse vivo lo que tarda el resto.
     */
    fun onCode(c: Context, raw: CharSequence?, onPaired: () -> Unit) {
        // Una sola vez: el receptor tiene que soltar su `goAsync` pase lo que pase, y la
        // corrutina lo pide dos veces (al acabar y a los 4 s).
        val released = AtomicBoolean(false)
        val release = { if (released.compareAndSet(false, true)) safely("soltar receptor") { onPaired() } }
        try {
            onCodeInner(c, raw, release)
        } catch (t: Throwable) {
            Safe.failed("código de vinculación", t)
            release()
        }
    }

    private fun onCodeInner(c: Context, raw: CharSequence?, onPaired: () -> Unit) {
        val ctx = c.applicationContext
        val goal = when (val s = state.value) {
            is ProvisionState.WaitingCode -> s.goal
            // El proceso murió esperando y el aviso siguió puesto: sólo se pide código para preparar.
            ProvisionState.Idle -> Goal.PREPARE
            else -> null
        }
        if (goal == null) {
            onPaired()
            return
        }
        val code = ShellVerdict.parseCode(raw)
        if (code == null) {
            notifyWaiting(ctx, "Son 6 números. Inténtalo otra vez.")
            onPaired()
            return
        }
        _state.value = ProvisionState.Working(goal, "Vinculando…")
        notifyProgress(ctx, "Vinculando…")
        val adb = link(ctx)
        scope.launch {
            // Si tarda, el receptor se suelta igualmente: a los 10 s Android mataría la app a medias.
            val guard = launch { delay(4_000); onPaired() }
            try {
                runGuarded(ctx, goal) {
                    val had = hasKeys(ctx)
                    val paired = adb.pair(code)
                    guard.cancel()
                    onPaired()
                    if (paired.isFailure) {
                        Log.w(TAG, "vincular", paired.exceptionOrNull())
                        // Las claves nacen al intentarlo: sin quitarlas parecería ya vinculado.
                        if (!had) AdbKeys.clear(ctx)
                        finish(ctx, goal, ShellVerdict.Verdict(false, PAIR_FAILED))
                    } else {
                        connectAndRun(ctx, goal, adb)
                    }
                }
            } finally {
                guard.cancel()
                onPaired() // también si algo lanzó o se canceló antes de llegar arriba
            }
        }
    }

    private suspend fun connectAndRun(ctx: Context, goal: Goal, adb: AdbLink) {
        step(ctx, goal, "Conectando…")
        val canSwitch = Status.hasSecureSettings(ctx)
        val wasOff = canSwitch && !wirelessDebuggingOn(ctx)
        if (wasOff && !wirelessOn(ctx, goal)) {
            finish(ctx, goal, ShellVerdict.Verdict(false, WIRELESS_FAILED))
            return
        }
        var connected = adb.connect(if (canSwitch) SHORT_SEARCH_MS else LONG_SEARCH_MS)
        if (connected.isFailure && canSwitch) {
            // Apagarla y encenderla hace que vuelva a anunciar su puerto (ver AdbLink.learnPort).
            setWireless(ctx, false)
            delay(SETTLE_MS)
            if (!wirelessOn(ctx, goal)) {
                finish(ctx, goal, ShellVerdict.Verdict(false, WIRELESS_FAILED))
                return
            }
            connected = adb.connect(LONG_SEARCH_MS)
        }
        if (connected.isFailure) {
            if (wasOff) setWireless(ctx, false)
            Log.w(TAG, "conectar", connected.exceptionOrNull())
            stale = true
            finish(ctx, goal, ShellVerdict.Verdict(false, CONNECT_FAILED))
            return
        }
        stale = false
        val verdict = when (goal) {
            Goal.PREPARE -> prepare(ctx, adb)
            Goal.OWNER -> own(ctx, adb)
        }
        // La sesión ADB ya no hace falta; la vinculación queda guardada para otra vez.
        adb.disconnect()
        if (wasOff) setWireless(ctx, false)
        finish(ctx, goal, verdict)
    }

    /** Da los permisos y, con ellos, deja encendidos el filtro y el guardián sin que el usuario toque nada más. */
    private suspend fun prepare(ctx: Context, adb: AdbLink): ShellVerdict.Verdict {
        step(ctx, Goal.PREPARE, "Preparando el teléfono…")
        val out = adb.shell(ShellVerdict.command(Goal.PREPARE))
        val verdict = ShellVerdict.interpret(Goal.PREPARE, out.getOrNull().orEmpty(), Status.hasSecureSettings(ctx))
        if (!verdict.ok) return verdict

        step(ctx, Goal.PREPARE, "Encendiendo el filtro…")
        Store.setFilterWanted(ctx)
        val filter = safelyOr("encender filtro", false) { FilterKeeper.ensure(ctx) }
        step(ctx, Goal.PREPARE, "Encendiendo el guardián…")
        SelfHeal.enableGuard(ctx)
        delay(SETTLE_MS) // Android puede volver a apagarlo un instante después (ajustes restringidos)
        return verdict.copy(message = ShellVerdict.turnedOn(filter, Status.isGuardEnabled(ctx)))
    }

    private suspend fun own(ctx: Context, adb: AdbLink): ShellVerdict.Verdict {
        step(ctx, Goal.OWNER, "Activando el Blindaje…")
        val wasLocked = Store.isLocked(ctx)
        val out = adb.shell(ShellVerdict.command(Goal.OWNER))
        delay(SETTLE_MS) // lo que tarda la app en enterarse de que es (o ya no es) administrador
        // Por si la conexión se cortó con el teléfono marcado como «sin configurar».
        safely("configuración inicial") { SelfHeal.repairSetup(ctx, attemptOver = true) }
        val verdict = ShellVerdict.interpret(Goal.OWNER, out.getOrNull().orEmpty(), Status.isDeviceOwner(ctx))
        if (verdict.ok) {
            Store.lock(ctx)
            Owner.apply(ctx, force = true)
            Watchdog.ensure(ctx)
            return verdict
        }
        if (!wasLocked || Status.isAdminActive(ctx)) return verdict
        return verdict.copy(message = verdict.message + "\n\n" + ShellVerdict.ADMIN_LOST)
    }

    private fun step(ctx: Context, goal: Goal, text: String) {
        _state.value = ProvisionState.Working(goal, text)
        notifyProgress(ctx, text)
    }

    private fun finish(ctx: Context, goal: Goal, v: ShellVerdict.Verdict) {
        _state.value = ProvisionState.Done(goal, v.ok, v.message)
        notifyResult(ctx, if (v.ok) "Listo" else "No se pudo", v.message)
    }

    private const val SETTLE_MS = 1_500L
    private const val ALLOW_MS = 60_000L
    private const val SHORT_SEARCH_MS = 8_000L
    private const val LONG_SEARCH_MS = 20_000L
    private const val ADB_WIFI = "adb_wifi_enabled"

    private const val PAIR_FAILED = "No se pudo vincular. Deja abierta la ventana con los 6 números y escribe justo " +
        "ésos: cambian cada vez que la abres."

    private const val WIRELESS_FAILED = "No se pudo encender «Depuración inalámbrica». Conéctate a una Wi-Fi, vuelve a " +
        "intentarlo y, si Android pregunta, toca «Permitir»."

    private const val CONNECT_FAILED = "No se pudo conectar. Revisa que haya Wi-Fi, apaga y enciende «Depuración " +
        "inalámbrica», y vuelve a intentarlo. Si no sale, vincula otra vez con los 6 números."

    // --- Notificación ------------------------------------------------------------------

    private fun nm(c: Context) = c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    private fun builder(c: Context): Notification.Builder {
        val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            nm(c).createNotificationChannel(
                NotificationChannel(CHANNEL, "Vincular el teléfono", NotificationManager.IMPORTANCE_HIGH),
            )
            Notification.Builder(c, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(c)
        }
        // Con grupo propio Android no lo junta, plegado, con el aviso fijo de la app: escondería «Escribir código».
        return b.setSmallIcon(R.drawable.ic_notification).setGroup(CHANNEL)
    }

    /**
     * Si el proceso murió a medias, su aviso de progreso sigue puesto y ya nadie lo cambia. El que
     * espera el código sí sirve todavía: ése lleva un botón.
     */
    fun clearStale(c: Context) = safely("aviso a medias") {
        if (_state.value != ProvisionState.Idle) return@safely
        val left = nm(c).activeNotifications.firstOrNull { it.id == NOTIF_ID } ?: return@safely
        if (left.isOngoing && left.notification.actions.isNullOrEmpty()) {
            notifyResult(c, "Quedó a medias", "Toca aquí para ver cómo quedó.")
        }
    }

    private fun notifyWaiting(c: Context, hint: String?) {
        try {
            val input = RemoteInput.Builder(KEY_CODE).setLabel("Los 6 números").build()
            val intent = Intent(ACTION_REPLY).setClass(c, ProvisionReceiver::class.java)
            // Mutable: el sistema rellena el texto escrito. El intent es explícito.
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
            val pi = PendingIntent.getBroadcast(c, 0, intent, flags)
            val action = Notification.Action.Builder(null, "Escribir código", pi).addRemoteInput(input).build()
            val body = hint ?: "Deja abierta en Ajustes la ventana con los 6 números, toca aquí «Escribir código» y " +
                "escríbelos. No hace falta volver a la app."
            nm(c).notify(
                NOTIF_ID,
                builder(c)
                    .setContentTitle("Escribe los 6 números")
                    .setContentText(body)
                    .setStyle(Notification.BigTextStyle().bigText(body))
                    .setOngoing(true)
                    .addAction(action)
                    .build(),
            )
        } catch (e: Throwable) {
            Log.w(TAG, "no se pudo mostrar la notificación", e)
        }
    }

    private fun notifyProgress(c: Context, text: String) {
        try {
            nm(c).notify(
                NOTIF_ID,
                builder(c).setContentTitle("Secret Savior").setContentText(text).setOngoing(true).setOnlyAlertOnce(true).build(),
            )
        } catch (e: Throwable) {
            Log.w(TAG, "notificación", e)
        }
    }

    /** El único que abre la app al tocarlo: antes de acabar, salir de Ajustes cierra la ventana de los 6 números. */
    private fun notifyResult(c: Context, title: String, text: String) {
        try {
            val open = Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            nm(c).notify(
                NOTIF_ID,
                builder(c).setContentTitle(title).setContentText(text.lineSequence().first())
                    .setStyle(Notification.BigTextStyle().bigText(text)).setAutoCancel(true)
                    .setContentIntent(PendingIntent.getActivity(c, 0, open, PendingIntent.FLAG_IMMUTABLE)).build(),
            )
        } catch (e: Throwable) {
            Log.w(TAG, "notificación", e)
        }
    }
}

/** Recibe lo escrito en la notificación del código (ver el bloque del manifiesto). */
class ProvisionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        var pending: PendingResult? = null
        try {
            if (intent.action != Provisioner.ACTION_REPLY) return
            val text = RemoteInput.getResultsFromIntent(intent)?.getCharSequence(Provisioner.KEY_CODE)
            val p = goAsync()
            pending = p
            Provisioner.onCode(context, text) { runCatching { p?.finish() } }
        } catch (t: Throwable) {
            // El receptor no puede quedarse sin terminar (ANR) ni lanzar (mata el proceso).
            Safe.failed("receptor de vinculación", t)
            runCatching { pending?.finish() }
        }
    }
}
