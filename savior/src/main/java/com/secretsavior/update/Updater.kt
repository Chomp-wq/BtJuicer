package com.secretsavior.update

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.os.Build
import com.secretsavior.guard.Safe
import com.secretsavior.guard.Status
import com.secretsavior.guard.safely
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.HttpURLConnection
import java.net.URL

/** Por dónde va la actualización, para la pantalla. */
sealed interface UpdateState {
    data object Idle : UpdateState

    /** [percent] null: el servidor no dijo cuánto pesa. */
    data class Downloading(val percent: Int?) : UpdateState
    data object Installing : UpdateState
    data object Latest : UpdateState
    data class Failed(val why: String) : UpdateState
}

/** Lo que se decide sin Android, para probarlo con JUnit. */
object UpdateLogic {

    enum class Found { NEWER, LATEST, WRONG }

    /** [code] null: lo descargado no es un APK. La firma no se mira aquí: la exige Android al instalar encima. */
    fun judge(pkg: String?, code: Long?, own: String, current: Long): Found = when {
        pkg != own || code == null -> Found.WRONG
        code > current -> Found.NEWER
        else -> Found.LATEST
    }

    fun percent(done: Long, total: Long): Int? = if (total <= 0) null else (done * 100 / total).toInt().coerceIn(0, 100)

    /** Copia como mucho [max] bytes: un servidor que no para no puede llenar el teléfono. */
    fun copy(from: InputStream, to: OutputStream, max: Long, progress: (Long) -> Unit): Long {
        val buf = ByteArray(64 * 1024)
        var done = 0L
        while (true) {
            val n = from.read(buf)
            if (n < 0) return done
            done += n
            if (done > max) throw IOException("demasiado grande")
            to.write(buf, 0, n)
            progress(done)
        }
    }

    fun whyNot(status: Int): String = when (status) {
        PackageInstaller.STATUS_FAILURE_STORAGE -> "No cabe. Libera espacio en el celular e inténtalo otra vez."
        PackageInstaller.STATUS_FAILURE_BLOCKED -> "El celular bloqueó la instalación. Puede ser Play Protect."
        PackageInstaller.STATUS_FAILURE_CONFLICT, PackageInstaller.STATUS_FAILURE_INVALID, PackageInstaller.STATUS_FAILURE_INCOMPATIBLE ->
            "Esa versión no se puede poner encima de la tuya. La tuya sigue funcionando."
        else -> "No se pudo instalar. La versión que tienes sigue funcionando."
    }
}

/**
 * Ponerse al día desde la propia app, sólo cuando el usuario toca el botón: nunca busca ni instala
 * por su cuenta. La propietaria del dispositivo puede instalar sin el instalador del sistema; en
 * Básico haría falta REQUEST_INSTALL_PACKAGES, que a Play Protect le parecería aún peor, así que ahí
 * la pantalla sólo abre [LINK] en el navegador.
 */
object Updater {

    const val LINK = "https://github.com/Chomp-wq/BtJuicer/releases/download/latest/Secret-Savior.apk"

    private const val MAX_BYTES = 40L * 1024 * 1024
    private const val TIMEOUT_MS = 20_000
    private const val FILE = "actualizacion.apk"

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val mutable = MutableStateFlow<UpdateState>(UpdateState.Idle)
    val state: StateFlow<UpdateState> = mutable.asStateFlow()

    private val busy get() = mutable.value.let { it is UpdateState.Downloading || it is UpdateState.Installing }

    fun start(c: Context) {
        val app = c.applicationContext
        synchronized(this) {
            if (busy || !Status.isDeviceOwner(app)) return
            mutable.value = UpdateState.Downloading(null)
        }
        scope.launch {
            val apk = File(app.cacheDir, FILE)
            try {
                run(app, apk)
            } catch (t: Throwable) {
                Safe.failed("actualizar", t)
                mutable.value = UpdateState.Failed("No se pudo descargar. Revisa tu internet e inténtalo otra vez.")
            } finally {
                apk.delete()
            }
        }
    }

    /** Al salir de la pantalla se olvida lo último que dijo, salvo que siga trabajando. */
    fun forget() {
        if (!busy) mutable.value = UpdateState.Idle
    }

    private fun run(c: Context, apk: File) {
        download(apk)
        val found = c.packageManager.getPackageArchiveInfo(apk.path, 0)
        val mine = c.packageManager.getPackageInfo(c.packageName, 0)
        when (UpdateLogic.judge(found?.packageName, found?.let(::code), c.packageName, code(mine))) {
            UpdateLogic.Found.LATEST -> mutable.value = UpdateState.Latest
            UpdateLogic.Found.WRONG -> mutable.value = UpdateState.Failed("Lo descargado no es la app. Inténtalo más tarde.")
            UpdateLogic.Found.NEWER -> {
                mutable.value = UpdateState.Installing
                try {
                    install(c, apk)
                } catch (t: Throwable) {
                    Safe.failed("instalar", t)
                    failed(PackageInstaller.STATUS_FAILURE)
                }
            }
        }
    }

    private fun download(apk: File) {
        val http = URL(LINK).openConnection() as HttpURLConnection // GitHub manda a otro servidor suyo; se sigue solo
        try {
            http.connectTimeout = TIMEOUT_MS
            http.readTimeout = TIMEOUT_MS
            http.useCaches = false
            http.setRequestProperty("Connection", "close") // si no, Android la guarda abierta cinco minutos
            if (http.responseCode != HttpURLConnection.HTTP_OK) throw IOException("respuesta ${http.responseCode}")
            val total = http.contentLengthLong
            val got = http.inputStream.use { from ->
                apk.outputStream().use { to ->
                    UpdateLogic.copy(from, to, MAX_BYTES) { mutable.value = UpdateState.Downloading(UpdateLogic.percent(it, total)) }
                }
            }
            if (total > 0 && got != total) throw IOException("a medias: $got de $total")
        } finally {
            http.disconnect()
        }
    }

    /** Al acabar, Android cierra este proceso y avisa a BootReceiver, que lo vuelve a levantar todo. */
    private fun install(c: Context, apk: File) {
        val installer = c.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            setAppPackageName(c.packageName)
            setSize(apk.length())
        }
        val id = installer.createSession(params)
        try {
            installer.openSession(id).use { s ->
                s.openWrite("base", 0, apk.length()).use { to ->
                    apk.inputStream().use { it.copyTo(to) }
                    s.fsync(to)
                }
                // Modificable porque Android añade el resultado; explícito, para que nadie más lo reciba.
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
                s.commit(PendingIntent.getBroadcast(c, id, Intent(c, UpdateReceiver::class.java), flags).intentSender)
            }
        } catch (t: Throwable) {
            safely("descartar instalación") { installer.abandonSession(id) }
            throw t
        }
    }

    internal fun failed(status: Int) {
        mutable.value = UpdateState.Failed(UpdateLogic.whyNot(status))
    }

    @Suppress("DEPRECATION") // longVersionCode es de Android 9
    private fun code(p: PackageInfo): Long = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) p.longVersionCode else p.versionCode.toLong()
}

/** Cómo acabó la instalación. Si salió bien, este proceso ya no existe. */
class UpdateReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = safely("resultado de la actualización") {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        if (status == PackageInstaller.STATUS_SUCCESS) return@safely
        // A la propietaria no se le pide confirmación; si una marca la pide igual, aquí no se enseña.
        Safe.failed("instalar", IllegalStateException("$status ${intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)}"))
        Updater.failed(status)
    }
}
