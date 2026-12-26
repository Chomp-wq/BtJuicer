package com.secretsavior.provision

import com.secretsavior.provision.ShellVerdict.Goal
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ShellVerdictTest {

    @Test
    fun verifiedWinsOverTheText() {
        // La conexión pudo cortarse justo después de conseguirlo.
        assertTrue(ShellVerdict.interpret(Goal.OWNER, "SAVIOR|permiso|ok|", true).ok)
        assertTrue(ShellVerdict.interpret(Goal.PREPARE, "", true).ok)
    }

    @Test
    fun whatThePhoneSaysIsNotEnough() {
        assertFalse(ShellVerdict.interpret(Goal.OWNER, "SAVIOR|fin|ok|owner", false).ok)
    }

    @Test
    fun aCutOutputIsNotMistakenForAReason() {
        val v = ShellVerdict.interpret(Goal.OWNER, "SAVIOR|permiso|ok|\nSAVIOR|bateria|error|cuentas:x", false)
        assertFalse(v.ok)
        assertFalse(v.message.contains("Quítalas"))
        assertTrue(ShellVerdict.interpret(Goal.PREPARE, "", false).message.contains("no contestó"))
    }

    @Test
    fun unknownAnswersKeepWhatThePhoneSaid() {
        val v = ShellVerdict.interpret(Goal.OWNER, "SAVIOR|fin|error|desconocido:java.lang.Raro: x: y", false)
        assertTrue(v.message.contains("java.lang.Raro: x: y"))
        // app_process ni siquiera arrancó: no hay líneas nuestras.
        assertTrue(ShellVerdict.interpret(Goal.PREPARE, "sh: app_process: not found", false).message.contains("not found"))
    }

    @Test
    fun missingDetailLeavesNoEmptyBrackets() {
        val v = ShellVerdict.interpret(Goal.OWNER, "SAVIOR|fin|error|usuarios:", false)
        assertFalse(v.message.contains("()"))
    }

    /** La línea va entre comillas dobles en cmd, PowerShell y bash: con uno de estos signos alguno la cambiaría. */
    @Test
    fun pcCommandSurvivesEveryShell() {
        for (g in Goal.entries) {
            val c = ShellVerdict.pcCommand(g)
            assertTrue(c.startsWith("adb shell \"") && c.endsWith("\""))
            val inner = c.removePrefix("adb shell \"").removeSuffix("\"")
            assertTrue(inner, inner.none { it in "\"$`%!^\n" })
        }
    }

    @Test
    fun eachGoalAsksForItsOwnMode() {
        assertTrue(ShellVerdict.command(Goal.PREPARE).contains("ShellMain prepare#"))
        assertTrue(ShellVerdict.command(Goal.OWNER).contains("ShellMain owner#"))
        assertTrue(ShellVerdict.pcCommand(Goal.PREPARE).contains("ShellMain prepare#"))
        assertTrue(ShellVerdict.pcCommand(Goal.OWNER).contains("ShellMain all#"))
        assertTrue(ShellVerdict.command(Goal.OWNER).contains(ShellMain::class.java.name))
    }

    @Test
    fun turnedOnNamesOnlyWhatIsMissing() {
        assertTrue(ShellVerdict.turnedOn(true, true).startsWith("Listo."))
        assertTrue(ShellVerdict.turnedOn(true, false).contains("Falta el guardián"))
        assertTrue(ShellVerdict.turnedOn(false, true).contains("Falta el filtro"))
    }

    @Test
    fun pairingCodeNeedsSixDigits() {
        assertEquals("123456", ShellVerdict.parseCode(" 123 456 "))
        assertNull(ShellVerdict.parseCode("12345"))
        assertNull(ShellVerdict.parseCode("1234567"))
        assertNull(ShellVerdict.parseCode(null))
    }
}
