package com.secretsavior.provision

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Un Android de mentira con las reglas reales de `dpm set-device-owner` (DevicePolicyManagerService 13-15). */
private class FakePhone(
    override val sdk: Int = 33,
    override val xiaomi: Boolean = false,
    var accounts: List<String> = emptyList(),
    var users: List<String> = listOf("0:Dueño:c13"),
    var owner: String? = null,
    /** Xiaomi sin «Depuración USB (ajustes de seguridad)». */
    val locked: Boolean = false,
    val privateSpace: Boolean = false,
) : Phone {
    val commands = ArrayList<String>()
    var setupFlag = "1"
    private var policySeesSetup = true
    var admin = true
    var rescue = false
    var putZeroWorks = true
    var rereadFails = false
    var putOneFailures = 0
    var dpmDies = false

    val dpmCalls get() = commands.count { it.startsWith("dpm set-device-owner") }

    override fun run(vararg command: String): Phone.Answer {
        val c = command.joinToString(" ")
        commands += c
        return when {
            c.startsWith("pm grant") ->
                if (locked) no("Exception occurred while executing 'grant':\njava.lang.SecurityException: Neither user 2000 nor current process has android.permission.GRANT_RUNTIME_PERMISSIONS.") else yes()
            c == "cmd appops set com.secretsavior 10008 allow" && !xiaomi -> no("Error: Bad operation #10008")
            c == "settings put secure user_setup_complete 0" -> if (putZeroWorks) yes().also { setupFlag = "0" } else no("Security exception: Permission denial")
            c == "settings put secure user_setup_complete 1" ->
                if (putOneFailures-- > 0) no("ocupado") else yes().also { setupFlag = "1"; policySeesSetup = true }
            c == "settings get secure user_setup_complete" -> yes(setupFlag)
            c == "dpm list-owners" ->
                yes(owner?.let { "1 owner:\nUser  0: admin=$it/.guard.AdminReceiver,DeviceOwner,Affiliated" } ?: "no owners")
            c == "dumpsys account" -> yes(
                "User UserInfo{0:Dueño:c13}:\n  Accounts: ${accounts.size}\n" +
                    accounts.joinToString("") { "    Account {name=yo@x.com, type=$it}\n" } +
                    "  RegisteredServicesCache: 1 services\n    ServiceInfo: AuthenticatorDescription {type=com.vacia}, x",
            )
            c == "pm list users" -> yes("Users:\n" + users.joinToString("\n") { "\tUserInfo{$it} running" })
            c == "dumpsys user" -> yes("  UserInfo{11:x:1090}\n    Type: android.os.usertype.profile.${if (privateSpace) "PRIVATE" else "CLONE"}\n")
            c.startsWith("dpm set-device-owner") -> setOwner()
            else -> yes()
        }
    }

    private fun setOwner(): Phone.Answer {
        if (dpmDies) error("se cortó")
        val why = when {
            owner != null -> "Trying to set the device owner, but device owner is already set."
            policySeesSetup && users.size > 1 -> "Not allowed to set the device owner because there are already several users on the device."
            policySeesSetup && accounts.isNotEmpty() -> "Not allowed to set the device owner because there are already some accounts on the device."
            else -> null
        }
        if (why != null) {
            admin = false
            return no("\njava.lang.IllegalStateException: $why\n\tat android.os.Parcel.x(Parcel.java:1)")
        }
        owner = "com.secretsavior"
        return yes("Success: Device owner set to package com.secretsavior/.guard.AdminReceiver")
    }

    override fun rereadSetupFlag() {
        if (rereadFails) throw SecurityException("no")
        policySeesSetup = setupFlag != "0"
    }

    override fun scheduleRescue(): () -> Unit {
        rescue = true
        return { rescue = false }
    }

    override fun pause(ms: Long) {}

    private fun yes(t: String = "") = Phone.Answer(true, t)
    private fun no(t: String) = Phone.Answer(false, t)
}

class ShellSetupTest {

    private class Result(val ok: Boolean, val output: String) {
        val lines = ShellReport.parse(output)
        fun message() = ShellVerdict.interpret(ShellVerdict.Goal.OWNER, output, ok).message
    }

    private fun run(phone: FakePhone, mode: String = "all"): Result {
        val out = StringBuilder()
        val ok = ShellSetup(phone) { out.append(ShellReport.format(it)).append('\n') }.run(mode)
        val r = Result(ok, out.toString())
        assertEquals("siempre hay línea final", ShellReport.END, r.lines.last().key)
        assertEquals(ok, r.lines.last().ok)
        // Pase lo que pase, el teléfono no se queda «sin configurar» ni con el rescate pendiente.
        assertEquals("1", phone.setupFlag)
        assertFalse(phone.rescue)
        return r
    }

    @Test
    fun cleanPhoneGoesDirectWithoutTouchingTheSetupFlag() {
        val p = FakePhone()
        assertTrue(run(p).ok)
        assertEquals("com.secretsavior", p.owner)
        assertTrue(p.commands.none { it.startsWith("settings put") })
    }

    @Test
    fun accountsAndClonedAppsDoNotGetInTheWay() {
        val p = FakePhone(accounts = listOf("com.google", "com.xiaomi", "com.whatsapp"), users = listOf("0:Dueño:c13", "999:Apps duales:1030"))
        assertTrue(run(p).ok)
        assertEquals("com.secretsavior", p.owner)
        assertTrue("nunca un intento que se sabe fallido: quitaría el administrador", p.admin)
        assertEquals(1, p.dpmCalls)
    }

    @Test
    fun secondUserAlsoWorks() {
        assertTrue(run(FakePhone(users = listOf("0:Dueño:c13", "10:Segundo espacio:410"))).ok)
    }

    @Test
    fun alreadyOwnerIsFineAndStillGetsThePermissions() {
        val p = FakePhone(owner = "com.secretsavior", accounts = listOf("com.google"))
        assertTrue(run(p, "owner").ok)
        assertEquals(0, p.dpmCalls)
        assertTrue("pm grant com.secretsavior android.permission.WRITE_SECURE_SETTINGS" in p.commands)
    }

    @Test
    fun anotherOwnerIsNamedAndNothingIsTried() {
        val p = FakePhone(owner = "com.empresa.mdm")
        val r = run(p)
        assertFalse(r.ok)
        assertEquals(0, p.dpmCalls)
        assertTrue(r.message().contains("Otra app ya controla este teléfono (com.empresa.mdm)"))
    }

    @Test
    fun xiaomiWithoutTheExtraSwitchStopsBeforeRiskingTheAdmin() {
        val p = FakePhone(xiaomi = true, locked = true, accounts = listOf("com.google"))
        val r = run(p)
        assertFalse(r.ok)
        assertEquals(0, p.dpmCalls)
        assertTrue(p.admin)
        assertTrue(p.commands.none { it.startsWith("settings put") })
        assertTrue(r.message().contains("Depuración USB (ajustes de seguridad)"))
    }

    @Test
    fun whenTheFlagCannotBeSetTheDoomedAttemptIsSkipped() {
        for (p in listOf(
            FakePhone(accounts = listOf("com.google")).apply { putZeroWorks = false },
            FakePhone(accounts = listOf("com.google")).apply { rereadFails = true },
        )) {
            assertFalse(run(p).ok)
            assertEquals(0, p.dpmCalls)
            assertTrue(p.admin)
        }
    }

    @Test
    fun theFlagComesBackEvenIfEverythingGoesWrong() {
        assertFalse(run(FakePhone(accounts = listOf("com.google")).apply { dpmDies = true }).ok)
        assertTrue(run(FakePhone(accounts = listOf("com.google")).apply { putOneFailures = 3 }).ok)
    }

    @Test
    fun beforeAndroid12AccountsAreExplainedWithoutTrying() {
        val p = FakePhone(sdk = 30, accounts = listOf("com.google", "com.whatsapp", "org.telegram.messenger", "com.rara.sync"))
        val r = run(p)
        assertFalse(r.ok)
        assertEquals(0, p.dpmCalls)
        assertTrue(r.message().contains("(Google, WhatsApp, Telegram, com.rara.sync)"))
        assertFalse("los nombres de usuario no salen", r.output.contains("yo@x.com"))
    }

    @Test
    fun beforeAndroid12ASecondSpaceIsNamedButClonedAppsAreNotBlamed() {
        val r = run(FakePhone(sdk = 30, users = listOf("0:Dueño:c13", "10:Segundo espacio:410", "999:Apps duales:1030")))
        assertTrue(r.message().contains("(Segundo espacio)"))
    }

    @Test
    fun androidWouldWipeAPrivateSpaceSoItIsRefused() {
        val p = FakePhone(sdk = 35, privateSpace = true)
        val r = run(p)
        assertFalse(r.ok)
        assertEquals(0, p.dpmCalls)
        assertTrue(r.message().contains("Espacio privado"))
        assertTrue(run(FakePhone(sdk = 35)).ok)
    }

    @Test
    fun prepareNeverTouchesOwnership() {
        val p = FakePhone(xiaomi = true, accounts = listOf("com.google"))
        assertTrue(run(p, "prepare").ok)
        assertNull(p.owner)
        assertTrue(p.commands.none { it.startsWith("dpm") || it.startsWith("settings put") })
        assertTrue("cmd appops set com.secretsavior 10008 allow" in p.commands)
        assertTrue("cmd deviceidle whitelist +com.secretsavior" in p.commands)
    }

    @Test
    fun prepareOnlyAsksForWhatEachAndroidHas() {
        val old = FakePhone(sdk = 26).also { run(it, "prepare") }.commands
        assertTrue(old.none { "POST_NOTIFICATIONS" in it || "RESTRICTED" in it || "RUN_ANY" in it || "AUTO_REVOKE" in it || "10008" in it })
        assertTrue("cmd appops set com.secretsavior ACTIVATE_VPN allow" in old)
    }

    @Test
    fun theOptionalStepsMayFail() {
        val p = object : Phone by FakePhone() {
            private val real = FakePhone()
            override fun run(vararg command: String) =
                if (command[0] == "cmd") Phone.Answer(false, "Can't find service: x\ncon|barras") else real.run(*command)
        }
        val out = ArrayList<String>()
        assertTrue(ShellSetup(p) { out += ShellReport.format(it) }.run("prepare"))
        assertTrue(out.any { it == "SAVIOR|bateria|error|Can't find service: x / con/barras" })
    }

    @Test
    fun oldPhonesWithoutListOwnersFallBackToTheDump() {
        val dump = "Current Device Policy Manager state:\n  Device Owner: \n    admin=ComponentInfo{com.secretsavior/com.secretsavior.guard.AdminReceiver}\n    name=\n"
        assertEquals("com.secretsavior", ShellText.ownerFromDump(dump))
        assertNull(ShellText.ownerFromDump("Current Device Policy Manager state:\n  Enabled Device Admins (User 0):"))
        assertNull(ShellText.ownerFromList("1 owner:\nUser 10: admin=a.b/.C,ManagedProfileOwner(parentUserId=0)"))
    }
}
