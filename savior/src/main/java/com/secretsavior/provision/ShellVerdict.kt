package com.secretsavior.provision

/**
 * Qué se le pide al teléfono por ADB y cómo se le cuenta al usuario lo que contesta [ShellMain].
 * Sin Android: así se prueba suelto.
 */
object ShellVerdict {

    enum class Goal {
        /**
         * CONTRATO: todo lo reversible de una vez (WRITE_SECURE_SETTINGS, batería, permiso de VPN,
         * ajustes restringidos, autoencendido de Xiaomi...). Con esto la app enciende sola el
         * filtro y el guardián. No bloquea nada.
         */
        PREPARE,

        /** Propietaria del dispositivo. De ida: la única salida es restablecer de fábrica. */
        OWNER,
    }

    const val PACKAGE = "com.secretsavior"
    const val ADMIN = "$PACKAGE/.guard.AdminReceiver"
    const val MODE_PREPARE = "prepare"
    const val MODE_OWNER = "owner"
    const val MODE_ALL = "all"

    /**
     * Pregunta al teléfono dónde está nuestro APK y arranca con él [ShellMain]. Con tuberías y no
     * con `$(…)`: así la misma línea va entre comillas dobles en cmd, PowerShell y bash sin que
     * ninguno la toque. Por eso no puede llevar `$`, comillas dobles, acentos graves, `%` ni `!`.
     */
    private fun line(mode: String): String =
        "pm path $PACKAGE | head -1 | " +
            "sed 's#package:\\(.*\\)#CLASSPATH=\\1 app_process / $PACKAGE.provision.ShellMain $mode#' | sh"

    fun command(goal: Goal): String = line(if (goal == Goal.PREPARE) MODE_PREPARE else MODE_OWNER)

    /** Lo mismo desde un ordenador, en una sola línea. Con [Goal.OWNER] lo hace todo, permisos incluidos. */
    fun pcCommand(goal: Goal): String = "adb shell \"" + line(if (goal == Goal.PREPARE) MODE_PREPARE else MODE_ALL) + "\""

    data class Verdict(val ok: Boolean, val message: String)

    /**
     * [verified]: el sistema ya muestra el cambio (permiso concedido / app propietaria). Pesa más
     * que lo que diga la salida, que pudo cortarse a medias.
     */
    fun interpret(goal: Goal, output: String, verified: Boolean): Verdict {
        if (verified) {
            return Verdict(
                true,
                when (goal) {
                    Goal.PREPARE -> "Listo. Secret Savior ya tiene los permisos que necesita."
                    Goal.OWNER -> "Listo. El Blindaje está activo: Android ya no deja detener, borrar ni desinstalar " +
                        "Secret Savior. Puedes usar Ajustes con normalidad."
                },
            )
        }
        val end = ShellReport.parse(output).lastOrNull { it.key == ShellReport.END }
        val code = end?.detail?.substringBefore(':')
        val detail = end?.detail?.substringAfter(':', "").orEmpty()
        val reason = if (end == null || end.ok) Reason.UNKNOWN else Reason.entries.firstOrNull { it.code == code } ?: Reason.UNKNOWN
        val named = if (detail.isEmpty()) "" else " ($detail)"
        return Verdict(
            false,
            when (reason) {
                Reason.XIAOMI ->
                    "Falta un permiso del teléfono. En Opciones de desarrollador enciende «Depuración USB (ajustes de " +
                        "seguridad)» y vuelve a intentarlo. Xiaomi te pedirá entrar con tu cuenta y tener una SIM puesta."

                Reason.ACCOUNTS ->
                    "Android no lo permitió porque hay cuentas en el teléfono$named. Quítalas en Ajustes, en Cuentas, " +
                        "vuelve a intentarlo y después agrégalas otra vez."

                Reason.USERS ->
                    "Android no lo permitió porque hay otro usuario o espacio en el teléfono$named. Quítalo en Ajustes y vuelve a intentarlo."

                Reason.PRIVATE_SPACE ->
                    "Tienes un Espacio privado y Android lo borraría con todo lo que guarda al activar el Blindaje. " +
                        "Saca lo que quieras conservar, elimínalo en Ajustes y vuelve a intentarlo."

                Reason.OTHER_OWNER ->
                    "Otra app ya controla este teléfono$named. Mientras siga así no se puede activar el Blindaje."

                Reason.UNKNOWN -> {
                    val said = detail.ifEmpty { output.trim().take(300) }
                    if (said.isEmpty()) {
                        "El teléfono no contestó. Vuelve a intentarlo."
                    } else {
                        "No se pudo. Vuelve a intentarlo; si se repite, esto es lo que contestó el teléfono:\n$said"
                    }
                }
            },
        )
    }

    /** Lo que se añade al resultado de [Goal.PREPARE]: qué quedó encendido y qué falta. */
    fun turnedOn(filter: Boolean, guard: Boolean): String = when {
        filter && guard -> "Listo. El filtro y el guardián están encendidos."
        filter -> "El filtro está encendido. Falta el guardián: enciéndelo en Ajustes, en Accesibilidad."
        guard -> "El guardián está encendido. Falta el filtro: enciéndelo desde la app."
        else -> "Permisos listos. Faltan el filtro y el guardián: enciéndelos desde la app."
    }

    /** Un intento de Blindaje fallido puede llevarse por delante el administrador que ya había. */
    const val ADMIN_LOST = "Además, Android desactivó el administrador de Secret Savior. " +
        "Abre la app y vuelve a activarlo para que nadie pueda desinstalarla."

    /** Los seis dígitos que enseña Ajustes; null si lo escrito no lo es. */
    fun parseCode(input: CharSequence?): String? {
        val digits = input?.filter { it.isDigit() }?.toString().orEmpty()
        return digits.takeIf { it.length == 6 }
    }
}
