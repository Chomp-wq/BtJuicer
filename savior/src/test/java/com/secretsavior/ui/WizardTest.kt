package com.secretsavior.ui

import com.secretsavior.filter.FilterState
import com.secretsavior.filter.Provider
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WizardTest {

    private val on = FilterState.On(Provider.CLOUDFLARE, verified = true)
    private fun steps(plan: Plan, pc: Boolean = false, xiaomi: Boolean = true) = Wizard.steps(plan, pc, xiaomi)

    @Test
    fun `los pasos de cada recorrido`() {
        assertEquals(listOf(Step.REASON, Step.FILTER, Step.GUARD, Step.AWAKE, Step.TRY, Step.CLOSE), steps(Plan.BASICO))
        assertEquals("el autoencendido es cosa de Xiaomi", 5, steps(Plan.BASICO, xiaomi = false).size)
        assertEquals(listOf(Step.REASON, Step.CONNECT, Step.PAIR, Step.CHECK, Step.TRY, Step.CLOSE), steps(Plan.BLINDAJE))
        assertEquals(listOf(Step.REASON, Step.COMPUTER, Step.CHECK, Step.TRY, Step.CLOSE), steps(Plan.BLINDAJE, pc = true))
        assertEquals(listOf(Step.CONNECT, Step.PAIR, Step.CLOSE), steps(Plan.SUBIR))
        assertEquals(listOf(Step.COMPUTER, Step.CLOSE), steps(Plan.SUBIR, pc = true))
    }

    @Test
    fun `se guarda y se recupera, y lo que no se entiende empieza de cero`() {
        for (plan in Plan.entries) for (step in Step.entries) for (pc in listOf(true, false)) {
            val w = Wizard(plan, step, pc)
            assertEquals(w, Wizard.load(w.save()))
        }
        for (junk in listOf("", "NIVEL", "BASICO", "BASICO:VOLAR:true", "OTRO:PAIR:false")) assertNull(junk, Wizard.load(junk))
    }

    @Test
    fun `hacia delante se salta lo que ya esta y hacia atras nada`() {
        val f = Facts(filter = on, guard = true)
        assertEquals(Step.AWAKE, Wizard.next(steps(Plan.BASICO), Step.REASON, f))
        assertEquals(Step.GUARD, Wizard.previous(steps(Plan.BASICO), Step.AWAKE))
        assertNull(Wizard.previous(steps(Plan.BASICO), Step.REASON))
        // Probar las apps y cerrar los decide la persona: no se saltan aunque todo lo demás esté hecho.
        val all = f.copy(autostart = true, battery = true, secure = true, paired = true, wireless = true)
        assertEquals(Step.TRY, Wizard.next(steps(Plan.BLINDAJE), Step.REASON, all))
        assertEquals(Step.CLOSE, Wizard.next(steps(Plan.BLINDAJE), Step.TRY, all))
        assertEquals(Step.CLOSE, Wizard.next(steps(Plan.SUBIR), null, all))
        assertEquals(Step.CONNECT, Wizard.next(steps(Plan.SUBIR), null, Facts()))
    }

    @Test
    fun `en Xiaomi la depuracion inalambrica encendida no basta para saltarse el paso`() {
        assertTrue(Wizard.done(Step.CONNECT, Facts(wireless = true)))
        assertFalse(Wizard.done(Step.CONNECT, Facts(wireless = true, xiaomi = true)))
        assertTrue(Wizard.done(Step.CONNECT, Facts(secure = true, paired = true, xiaomi = true)))
    }

    @Test
    fun `vincular no se da por hecho a medias`() {
        val f = Facts(secure = true, paired = true)
        assertTrue(Wizard.done(Step.PAIR, f))
        assertFalse("todavía está dando permisos", Wizard.done(Step.PAIR, f.copy(working = true)))
        assertFalse("con permisos dados por cable no se puede poner el Blindaje sin cable", Wizard.done(Step.PAIR, f.copy(paired = false)))
        assertTrue(Wizard.done(Step.COMPUTER, f.copy(paired = false)))
    }

    @Test
    fun `no se cierra con el filtro o el guardian apagados`() {
        assertNull(Wizard.missing(steps(Plan.BASICO), Facts(filter = on, guard = true)))
        assertEquals(Step.GUARD, Wizard.missing(steps(Plan.BASICO), Facts(filter = on)))
        assertEquals(Step.CHECK, Wizard.missing(steps(Plan.BLINDAJE), Facts(filter = on)))
        val noInternet = Facts(filter = FilterState.NetworkBlocks(Provider.CLOUDFLARE), guard = true)
        assertEquals("sin internet no se pudo probar nada", Step.FILTER, Wizard.missing(steps(Plan.BASICO), noInternet))
        // Quien ya la cerró antes puede subir aunque falte algo: el Blindaje no lo empeora.
        assertNull(Wizard.missing(steps(Plan.SUBIR), Facts()))
    }
}
