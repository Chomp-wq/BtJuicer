package com.secretsavior.provision

import android.os.Build
import java.io.File
import java.lang.reflect.InvocationTargetException
import java.util.concurrent.TimeUnit
import kotlin.system.exitProcess

/**
 * Se ejecuta fuera de la app, con la identidad `shell` de ADB (ver [ShellVerdict.command]). Aquí
 * no hay Application ni Context: sólo comandos del sistema. La lógica está en [ShellSetup].
 */
object ShellMain {

    @JvmStatic
    fun main(args: Array<String>) {
        val setup = ShellSetup(RealPhone) { println(ShellReport.format(it)) }
        Runtime.getRuntime().addShutdownHook(Thread { setup.restoreSetupFlag() })
        val ok = setup.run(args.firstOrNull().orEmpty())
        System.out.flush()
        exitProcess(if (ok) 0 else 1)
    }
}

private object RealPhone : Phone {
    override val sdk = Build.VERSION.SDK_INT
    override val xiaomi = listOf(Build.MANUFACTURER, Build.BRAND).any { it.lowercase() in setOf("xiaomi", "redmi", "poco") }

    override fun run(vararg command: String): Phone.Answer {
        val p = ProcessBuilder(*command).redirectErrorStream(true).start()
        p.outputStream.close()
        // Se lee aparte: una salida larga llenaría la tubería y el comando no acabaría nunca.
        val text = StringBuffer()
        val reader = Thread { try { p.inputStream.reader().forEachLine { text.append(it).append('\n') } } catch (e: Throwable) { } }
        reader.isDaemon = true
        reader.start()
        val ended = p.waitFor(COMMAND_S, TimeUnit.SECONDS)
        if (!ended) p.destroyForcibly()
        reader.join(1_000)
        return Phone.Answer(ended && p.exitValue() == 0, if (ended) text.toString().trim() else "sin respuesta: ${command.first()}")
    }

    /** API oculta: aquí no la filtra Android porque el proceso no nace de una app. */
    override fun rereadSetupFlag() {
        val binder = Class.forName("android.os.ServiceManager").getMethod("getService", String::class.java).invoke(null, "device_policy")
        val service = Class.forName("android.app.admin.IDevicePolicyManager\$Stub")
            .getMethod("asInterface", Class.forName("android.os.IBinder")).invoke(null, binder)
        val method = Class.forName("android.app.admin.IDevicePolicyManager")
            .getMethod("forceUpdateUserSetupComplete", Int::class.javaPrimitiveType)
        try {
            method.invoke(service, 0)
        } catch (e: InvocationTargetException) {
            throw e.cause ?: e // el motivo de verdad (en Xiaomi, un permiso que falta)
        }
    }

    /**
     * Si nos matan a medias, `setsid` sobrevive al cable desconectado y lo deja bien. No sobrevive a
     * que se apague la depuración inalámbrica: de eso se encargan Provisioner y el arranque.
     */
    override fun scheduleRescue(): () -> Unit {
        val nothing = File("/dev/null")
        val p = ProcessBuilder("setsid", "sh", "-c", "sleep $RESCUE_S; settings put secure ${ShellSetup.SETUP_COMPLETE} 1")
            .redirectInput(nothing).redirectOutput(nothing).redirectError(nothing).start()
        return { p.destroy() }
    }

    override fun pause(ms: Long) = Thread.sleep(ms)

    private const val COMMAND_S = 12L
    private const val RESCUE_S = 25
}
