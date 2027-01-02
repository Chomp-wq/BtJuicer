package com.secretsavior.ui

import android.Manifest
import android.app.admin.DevicePolicyManager
import android.content.*
import android.net.Uri
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.getSystemService
import androidx.lifecycle.lifecycleScope
import com.secretsavior.data.Store
import com.secretsavior.filter.FilterKeeper
import com.secretsavior.filter.Provider
import com.secretsavior.filter.SystemDns
import com.secretsavior.guard.*
import com.secretsavior.provision.Provisioner
import com.secretsavior.provision.ShellVerdict.Goal
import com.secretsavior.vpn.SaviorVpnService
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

/**
 * Lo que las pantallas pueden pedirle al teléfono. Nótese lo que no hay: con la app cerrada,
 * ninguna acción apaga nada. Se crea con la actividad porque registra sus respuestas.
 */
class Actions(private val a: ComponentActivity) {

    private val app get() = a.applicationContext

    private val vpnConsent = a.registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { turnOn() }

    private val adminConsent = a.registerForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        safely("resultado del administrador") {
            if (Status.isAdminActive(a)) {
                Store.lock(a)
                Watchdog.ensure(a)
            } else if (!Store.isLocked(a)) {
                toast("No se cerró nada. Cuando quieras, inténtalo de nuevo.")
            }
        }
    }

    private val notifyConsent = a.registerForActivityResult(ActivityResultContracts.RequestPermission()) {
        if (canNotify()) startCode() else {
            toast("Sin avisos no puedes escribir los 6 números. Actívalos aquí.")
            openNotificationSettings()
        }
    }

    // --- Encender ---------------------------------------------------------------------------

    /** Enciende todo lo que la app pueda encender sola. Idempotente. */
    fun turnOn() {
        safely("encender el filtro") {
            Store.setFilterWanted(app)
            FilterKeeper.ensure(app)
        }
        background("encender el guardián") { if (Status.hasSecureSettings(app)) SelfHeal.enableGuard(app) }
    }

    fun useVpn() = safely("activar VPN") {
        val consent = VpnService.prepare(a)
        if (consent != null) vpnConsent.launch(consent) else turnOn()
    }

    /** Sólo mientras se prueba: con la app cerrada no hace nada. */
    fun turnOffForNow() = safely("apagar mientras se prueba") {
        if (Store.isLocked(app)) return@safely
        Store.dropFilterWanted(app)
        SaviorVpnService.stop()
        if (SystemDns.isStrict(app) && !SystemDns.canSet(app)) {
            toast("En «DNS privado» elige «Automático».")
            openPrivateDns(null)
        }
        background("quitar DNS privado") { SystemDns.clear(app) }
        FilterKeeper.recheck(app)
    }

    fun switchFilter(p: Provider) = safely("cambiar de filtro") {
        Store.setProviderChangedAt(app, System.currentTimeMillis())
        FilterKeeper.prefer(app, p)
    }

    fun block(domain: String) {
        safely("bloquear sitio") { Store.addDomain(app, domain) }
        background("lista de Chrome") { Owner.apply(app, force = true) }
    }

    fun recheck() = safely("revisar") {
        FilterKeeper.recheck(app)
        if (Store.isLocked(app)) Watchdog.ensure(app)
    }

    /**
     * El administrador es lo que cierra (ver Store.isLocked): pedirlo antes de la última pantalla
     * dejaba la app cerrada a mitad de la configuración.
     */
    fun askAdmin() = safely("pedir administrador") {
        adminConsent.launch(
            Intent(DevicePolicyManager.ACTION_ADD_DEVICE_ADMIN)
                .putExtra(DevicePolicyManager.EXTRA_DEVICE_ADMIN, Status.adminComponent(a))
                .putExtra(DevicePolicyManager.EXTRA_ADD_EXPLANATION, "Con esto, la app no se puede desinstalar."),
        )
    }

    // --- Vincular ---------------------------------------------------------------------------

    /** Los 6 números se escriben en una notificación: sin avisos no hay dónde. Por eso se pide aquí y no al arrancar. */
    fun prepareCode() = safely("preparar código") {
        when {
            canNotify() -> startCode()
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU -> notifyConsent.launch(Manifest.permission.POST_NOTIFICATIONS)
            else -> openNotificationSettings()
        }
    }

    private fun startCode() {
        Provisioner.begin(a, Goal.PREPARE)
        openDevOptions()
    }

    fun reconnect() = Provisioner.runPaired(a, Goal.PREPARE)

    fun seal() = Provisioner.runPaired(a, Goal.OWNER)

    private fun canNotify() = NotificationManagerCompat.from(a).areNotificationsEnabled()

    // --- Abrir la pantalla exacta. Con la app cerrada, el guardián deja pasar la que anuncia openGrace. ---

    /** [host]: lo que hay que pegar; null si sólo se va a poner en «Automático». */
    fun openPrivateDns(host: String?) {
        if (host != null) {
            Store.setFilterWanted(a)
            copy(host)
        }
        Store.openGrace(Store.Grace.PRIVATE_DNS)
        // No hay acceso directo a «DNS privado»; ésta es la pantalla que lo contiene, con la fila señalada.
        open(Settings.ACTION_WIRELESS_SETTINGS, highlight = "private_dns_settings") || open(Settings.ACTION_SETTINGS)
    }

    fun openAccessibility() {
        open(Settings.ACTION_ACCESSIBILITY_SETTINGS, highlight = ComponentName(a, GuardService::class.java).flattenToString())
    }

    fun openAppInfo() {
        open(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, mine)
    }

    fun openDevOptions() {
        Store.openGrace(Store.Grace.DEV_OPTIONS)
        open(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS, highlight = "toggle_adb_wireless") || open(Settings.ACTION_SETTINGS)
    }

    fun openAboutPhone() {
        Store.openGrace(Store.Grace.DEV_OPTIONS)
        open(Settings.ACTION_DEVICE_INFO_SETTINGS) || open(Settings.ACTION_SETTINGS)
    }

    fun openBattery() {
        Store.openGrace(Store.Grace.BATTERY)
        open(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, mine) || open(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
    }

    /** Xiaomi mata las apps sin autoencendido al quitarlas de Recientes. */
    fun openAutostart() {
        Store.openGrace(Store.Grace.AUTOSTART)
        val miui = ComponentName("com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity")
        start(Intent().setComponent(miui)) || open(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, mine)
    }

    /** El proxy se quita editando la red guardada: el panel rápido no llega hasta ahí. */
    fun openWifi() {
        open(Settings.ACTION_WIFI_SETTINGS) || open(Settings.ACTION_SETTINGS)
    }

    fun openVpn() {
        Store.setOldAlwaysOn(a, false) // si sigue puesta, el servicio lo volverá a decir
        Store.openGrace(Store.Grace.ALWAYS_ON_VPN)
        open(Settings.ACTION_VPN_SETTINGS)
    }

    fun openNetworks() {
        (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && open(Settings.Panel.ACTION_INTERNET_CONNECTIVITY)) ||
            open(Settings.ACTION_WIFI_SETTINGS) || open(Settings.ACTION_SETTINGS)
    }

    fun openNotificationSettings() {
        start(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, a.packageName))
    }

    fun dial(phone: String) {
        open(Intent.ACTION_DIAL, Uri.fromParts("tel", phone, null))
    }

    fun openLink(url: String) {
        open(Intent.ACTION_VIEW, Uri.parse(url)) || run { copy(url); toast("No se pudo abrir el navegador. El enlace quedó copiado."); false }
    }

    fun copy(text: String) = safely("copiar") {
        a.getSystemService<ClipboardManager>()?.setPrimaryClip(ClipData.newPlainText("Secret Savior", text))
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) toast("Copiado.") // desde Android 13 ya lo dice el sistema
    }

    private val mine: Uri get() = Uri.fromParts("package", a.packageName, null)

    /** [highlight]: la fila que Ajustes señala, con la clave que usa Android. Donde no la conocen se ignora. */
    private fun open(action: String, data: Uri? = null, highlight: String? = null): Boolean {
        val i = Intent(action).setData(data)
        if (highlight != null) {
            i.putExtra(ROW, highlight).putExtra(":settings:show_fragment_args", Bundle().apply { putString(ROW, highlight) })
        }
        return start(i)
    }

    /**
     * Una ROM sin esa pantalla lanza ActivityNotFoundException, y una pantalla propia del fabricante,
     * SecurityException: un botón no puede tumbar el proceso. Devuelve si abrió.
     */
    private fun start(i: Intent): Boolean = try {
        a.startActivity(i)
        true
    } catch (t: Throwable) {
        Safe.failed("abrir ${i.action ?: i.component?.flattenToShortString()}", t)
        false
    }

    private fun toast(text: String) = Toast.makeText(a, text, Toast.LENGTH_LONG).show()

    /** Escribir ajustes y políticas habla con el sistema: fuera del hilo que dibuja. */
    private fun background(what: String, block: () -> Unit) {
        a.lifecycleScope.launch(Dispatchers.Default) { safely(what) { block() } }
    }

    private companion object {
        const val ROW = ":settings:fragment_args_key"
    }
}
