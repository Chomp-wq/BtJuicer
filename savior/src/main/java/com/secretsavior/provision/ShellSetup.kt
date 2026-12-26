package com.secretsavior.provision

/** Lo que [ShellSetup] necesita del teléfono. En las pruebas es un teléfono de mentira. */
interface Phone {
    val sdk: Int
    val xiaomi: Boolean

    /** Ejecuta y espera. [Answer.ok] es el código de salida; el texto lleva también los errores. */
    fun run(vararg command: String): Answer

    /** Hace que el servicio de políticas vuelva a leer user_setup_complete. Lanza si no puede. */
    fun rereadSetupFlag()

    /** Deja programado, en un proceso aparte, devolver user_setup_complete a 1. Devuelve cómo anularlo. */
    fun scheduleRescue(): () -> Unit

    fun pause(ms: Long)

    data class Answer(val ok: Boolean, val text: String)
}

/** Por qué no se pudo. [code] viaja en la salida; el texto para el usuario lo pone [ShellVerdict]. */
enum class Reason(val code: String) {
    XIAOMI("xiaomi"),
    ACCOUNTS("cuentas"),
    USERS("usuarios"),
    PRIVATE_SPACE("espacio_privado"),
    OTHER_OWNER("otra_propietaria"),
    UNKNOWN("desconocido"),
}

/**
 * Lo que habla [ShellMain] con la app: una línea por paso, «SAVIOR|clave|ok|detalle» o
 * «SAVIOR|clave|error|detalle», y siempre una última con clave [END]. Si ésta falta, se cortó.
 */
object ShellReport {
    private const val TAG = "SAVIOR"
    const val END = "fin"
    const val PERMISSION = "permiso"

    data class Line(val key: String, val ok: Boolean, val detail: String)

    fun format(l: Line): String {
        val detail = l.detail.replace('|', '/').split('\n', '\r').map { it.trim() }.filter { it.isNotEmpty() }.joinToString(" / ")
        return "$TAG|${l.key}|${if (l.ok) "ok" else "error"}|${detail.take(400)}"
    }

    fun parse(output: String): List<Line> = output.lineSequence().map { it.trim() }.mapNotNull { line ->
        val p = line.split('|', limit = 4)
        if (p.size == 4 && p[0] == TAG) Line(p[1], p[2] == "ok", p[3]) else null
    }.toList()
}

/** Lo que se lee del texto de `dumpsys`, `pm` y `dpm`. */
object ShellText {

    /** Cuentas del teléfono por su tipo, con nombre que se entienda. Los nombres de usuario no salen de aquí. */
    fun accounts(dump: String): List<String> =
        Regex("""^\s*Account \{.*type=([^}]+)\}""", RegexOption.MULTILINE).findAll(dump)
            .map { accountLabel(it.groupValues[1].trim()) }.distinct().toList()

    private fun accountLabel(type: String): String {
        val t = type.lowercase()
        return KNOWN_ACCOUNTS.firstOrNull { t.startsWith(it.first) }?.second ?: type
    }

    private val KNOWN_ACCOUNTS = listOf(
        "com.google" to "Google", "com.xiaomi" to "Xiaomi", "com.whatsapp.w4b" to "WhatsApp Business",
        "com.whatsapp" to "WhatsApp", "org.telegram" to "Telegram", "com.facebook.messenger" to "Messenger",
        "com.facebook" to "Facebook", "com.instagram" to "Instagram", "com.osp.app" to "Samsung",
        "com.samsung" to "Samsung", "com.microsoft" to "Microsoft", "com.zhiliaoapp" to "TikTok",
        "com.spotify" to "Spotify", "com.linkedin" to "LinkedIn", "com.viber" to "Viber",
        "com.google.android.apps.tachyon" to "Google Meet", "com.twitter" to "X", "com.reddit" to "Reddit",
    ).sortedByDescending { it.first.length } // la más concreta primero

    /** Los usuarios de `pm list users`, por número. */
    fun users(list: String): Map<Int, String> =
        Regex("""UserInfo\{(\d+):(.*):[^:]*\}""").findAll(list)
            .associate { it.groupValues[1].toInt() to it.groupValues[2] }

    /** Los perfiles 999 y similares son las «Apps duales» de Xiaomi y otros: no son otra persona ni otro espacio. */
    fun realExtraUsers(users: Map<Int, String>): List<String> = users.filterKeys { it != 0 && it < CLONE_MIN }.values.toList()

    private const val CLONE_MIN = 900

    /** `dumpsys user`: hay un Espacio privado de Android 15. */
    fun hasPrivateSpace(dump: String): Boolean =
        Regex("""^\s*Type: \S*profile\.PRIVATE\s*$""", RegexOption.MULTILINE).containsMatchIn(dump)

    /** Paquete de la propietaria según `dpm list-owners`, o null si no hay (o el comando no existe). */
    fun ownerFromList(out: String): String? =
        Regex("""admin=([^/\s,]+)/[^\n]*\bDeviceOwner\b""").find(out)?.groupValues?.get(1)

    /** Lo mismo según `dumpsys device_policy`, para versiones sin `list-owners`. */
    fun ownerFromDump(out: String): String? =
        Regex("""Device Owner:\s+admin=ComponentInfo\{([^/}]+)/""").find(out)?.groupValues?.get(1)

    fun isXiaomiLock(text: String): Boolean {
        val t = text.lowercase()
        return "securityexception" in t || "permission denial" in t || "nor current process has" in t
    }

    /** Por qué dijo que no `dpm set-device-owner` (textos fijos en inglés de Android). */
    fun refusal(text: String): Reason {
        val t = text.lowercase()
        return when {
            isXiaomiLock(t) -> Reason.XIAOMI
            "already some accounts" in t -> Reason.ACCOUNTS
            "several users" in t -> Reason.USERS
            "already set" in t || "already has a profile owner" in t -> Reason.OTHER_OWNER
            else -> Reason.UNKNOWN
        }
    }
}

/**
 * Los dos pasos que necesitan la identidad `shell` de ADB, sin Android para poder probarlos:
 * [prepare] da los permisos (reversible) y [owner] la hace propietaria del dispositivo.
 */
class ShellSetup(private val phone: Phone, private val say: (ShellReport.Line) -> Unit) {

    private val pkg = ShellVerdict.PACKAGE

    /** Devuelve si salió bien. Siempre termina con la línea [ShellReport.END]. */
    fun run(mode: String): Boolean {
        val failure = try {
            when (mode) {
                ShellVerdict.MODE_PREPARE -> prepare()
                ShellVerdict.MODE_OWNER, ShellVerdict.MODE_ALL -> prepare() ?: owner()
                else -> Failure(Reason.UNKNOWN, "modo $mode")
            }
        } catch (e: Throwable) {
            failureFrom(e.toString())
        }
        say(ShellReport.Line(ShellReport.END, failure == null, failure?.let { "${it.reason.code}:${it.detail}" } ?: mode))
        return failure == null
    }

    private class Failure(val reason: Reason, val detail: String)

    private fun failureFrom(text: String) = Failure(if (ShellText.isXiaomiLock(text)) Reason.XIAOMI else Reason.UNKNOWN, text)

    private fun step(key: String, vararg command: String): Phone.Answer {
        val a = phone.run(*command)
        val ok = a.ok && "Exception" !in a.text && !a.text.startsWith("Error")
        say(ShellReport.Line(key, ok, if (ok) "" else a.text))
        return a.copy(ok = ok)
    }

    /** Sólo el primer permiso es imprescindible: los demás evitan preguntas y ahorran que el sistema la duerma. */
    private fun prepare(): Failure? {
        val grant = step(ShellReport.PERMISSION, "pm", "grant", pkg, "android.permission.WRITE_SECURE_SETTINGS")
        if (!grant.ok) return failureFrom(grant.text)
        if (phone.sdk >= 33) step("avisos", "pm", "grant", pkg, "android.permission.POST_NOTIFICATIONS")
        step("bateria", "cmd", "deviceidle", "whitelist", "+$pkg")
        appop("vpn", "ACTIVATE_VPN", "allow") // la VPN de reserva, sin su diálogo
        if (phone.sdk >= 28) appop("segundo_plano", "RUN_ANY_IN_BACKGROUND", "allow")
        if (phone.sdk >= 30) appop("pausa", "AUTO_REVOKE_PERMISSIONS_IF_UNUSED", "ignore")
        if (phone.sdk >= 33) appop("restringidos", "ACCESS_RESTRICTED_SETTINGS", "allow")
        if (phone.xiaomi) appop("autoencendido", MIUI_AUTOSTART, "allow")
        step("oyente", "cmd", "notification", "allow_listener", "$pkg/$pkg.guard.ReviveListener")
        return null
    }

    private fun appop(key: String, op: String, mode: String) = step(key, "cmd", "appops", "set", pkg, op, mode)

    private fun currentOwner(): String? {
        val list = phone.run("dpm", "list-owners").text
        val understood = "no owners" in list || "admin=" in list // las versiones viejas no tienen ese comando
        return if (understood) ShellText.ownerFromList(list) else ShellText.ownerFromDump(phone.run("dumpsys", "device_policy").text)
    }

    /**
     * Un `dpm set-device-owner` fallido quita además el administrador que la app ya tuviera, así
     * que no se intenta si se sabe que Android lo va a rechazar.
     */
    private fun owner(): Failure? {
        when (val current = currentOwner()) {
            null -> {}
            pkg -> return done("ya lo era")
            else -> return Failure(Reason.OTHER_OWNER, current)
        }
        // Android 15 borra el Espacio privado, con todo dentro, al nombrar una propietaria.
        if (phone.sdk >= 35 && ShellText.hasPrivateSpace(phone.run("dumpsys", "user").text)) {
            return Failure(Reason.PRIVATE_SPACE, "")
        }
        val accounts = ShellText.accounts(phone.run("dumpsys", "account").text)
        val users = ShellText.users(phone.run("pm", "list", "users").text)
        val clean = accounts.isEmpty() && users.size == 1 // sin poder leer los usuarios no se da por limpio

        var answer = ""
        if (clean) {
            answer = setOwner()
            if (currentOwner() == pkg) return done("directo")
        }
        // Antes de Android 12 el servicio de políticas no vuelve a leer el ajuste en teléfonos de venta: no sirve.
        val blocked = !clean || ShellText.refusal(answer).let { it == Reason.ACCOUNTS || it == Reason.USERS }
        if (blocked && phone.sdk >= 31) {
            answer = asIfNew { setOwner() }
            if (currentOwner() == pkg) return done("con cuentas")
        }
        return explain(answer, accounts, users)
    }

    private fun done(how: String): Failure? {
        say(ShellReport.Line("propietaria", true, how))
        return null
    }

    private fun setOwner(): String = phone.run("dpm", "set-device-owner", ShellVerdict.ADMIN).text

    private fun explain(answer: String, accounts: List<String>, users: Map<Int, String>): Failure {
        val extra = ShellText.realExtraUsers(users)
        val reason = when {
            answer.isNotBlank() -> ShellText.refusal(answer)
            accounts.isNotEmpty() -> Reason.ACCOUNTS // ni se intentó
            users.size > 1 -> Reason.USERS
            else -> Reason.UNKNOWN
        }
        val detail = when (reason) {
            Reason.ACCOUNTS -> accounts.joinToString(", ")
            Reason.USERS -> extra.joinToString(", ")
            else -> answer.lineSequence().firstOrNull { "Exception" in it || "Error" in it } ?: answer
        }
        say(ShellReport.Line("propietaria", false, answer))
        return Failure(reason, detail)
    }

    // --- El teléfono «sin configurar» --------------------------------------------------------

    @Volatile
    private var setupFlagDown = false

    /**
     * Con cuentas o con más de un usuario Android sólo acepta una propietaria mientras el teléfono
     * está sin estrenar. Se marca así el instante que tarda [body] y se devuelve pase lo que pase:
     * quedarse a medias deja sin responder el botón de inicio y las notificaciones.
     */
    private fun asIfNew(body: () -> String): String {
        val cancelRescue = try { phone.scheduleRescue() } catch (e: Throwable) { {} }
        setupFlagDown = true
        return try {
            val put = phone.run("settings", "put", "secure", SETUP_COMPLETE, "0")
            // Si no se ha podido marcar, el intento fallaría seguro y costaría el administrador.
            check(readSetupFlag() == "0") { put.text }
            phone.rereadSetupFlag()
            body()
        } finally {
            if (restoreSetupFlag()) cancelRescue()
        }
    }

    /** También la llama el gancho de cierre del proceso. Devuelve si el teléfono quedó bien. */
    @Synchronized
    fun restoreSetupFlag(): Boolean {
        if (!setupFlagDown) return true
        repeat(RESTORE_TRIES) {
            try {
                phone.run("settings", "put", "secure", SETUP_COMPLETE, "1")
                if (readSetupFlag() == "1") {
                    setupFlagDown = false
                    say(ShellReport.Line("arranque", true, ""))
                    // Al ponerlo a 1 el servicio ya se entera solo; esto sólo lo adelanta.
                    try { phone.rereadSetupFlag() } catch (e: Throwable) { }
                    return true
                }
            } catch (e: Throwable) {
                // se repite
            }
            phone.pause(300)
        }
        say(ShellReport.Line("arranque", false, "user_setup_complete"))
        return false
    }

    private fun readSetupFlag() = phone.run("settings", "get", "secure", SETUP_COMPLETE).text.trim()

    companion object {
        const val SETUP_COMPLETE = "user_setup_complete"

        /** Permiso propio de MIUI/HyperOS: «Autoinicio». Sin él, deslizar la app de Recientes la detiene. */
        private const val MIUI_AUTOSTART = "10008"
        private const val RESTORE_TRIES = 5
    }
}
