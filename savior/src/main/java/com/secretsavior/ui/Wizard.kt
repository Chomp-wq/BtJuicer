package com.secretsavior.ui

/** Los tres recorridos: los dos niveles, y pasar de Básico a Blindaje con la app ya cerrada. */
enum class Plan { BASICO, BLINDAJE, SUBIR }

enum class Step(val title: String) {
    REASON("Tu razón"),
    CONNECT("Prepara el celular"),
    PAIR("Vincula"),
    COMPUTER("Usa una computadora"),
    FILTER("Enciende el filtro"),
    GUARD("Enciende el guardián"),
    AWAKE("Que no se apague solo"),
    CHECK("Encendiendo la protección"),
    TRY("Prueba tus apps"),
    CLOSE("Cerrar"),
}

/**
 * Dónde va el asistente. Sin Android; se guarda como texto en Store.wizardStep. [pc]: los permisos
 * se dan desde una computadora (Android 10 o menos, o quien lo prefiera).
 */
data class Wizard(val plan: Plan, val step: Step, val pc: Boolean = false) {

    fun save(): String = "$plan:$step:$pc"

    companion object {
        fun load(s: String): Wizard? {
            val p = s.split(':')
            val plan = Plan.entries.firstOrNull { it.name == p[0] } ?: return null
            val step = Step.entries.firstOrNull { it.name == p.getOrNull(1) } ?: return null
            return Wizard(plan, step, p.getOrNull(2) == "true")
        }

        fun steps(plan: Plan, pc: Boolean, xiaomi: Boolean): List<Step> {
            val link = if (pc) listOf(Step.COMPUTER) else listOf(Step.CONNECT, Step.PAIR)
            return when (plan) {
                Plan.BASICO -> listOfNotNull(Step.REASON, Step.FILTER, Step.GUARD, Step.AWAKE.takeIf { xiaomi }, Step.TRY, Step.CLOSE)
                Plan.BLINDAJE -> listOf(Step.REASON) + link + listOf(Step.CHECK, Step.TRY, Step.CLOSE)
                Plan.SUBIR -> link + Step.CLOSE
            }
        }

        /** Lo que el teléfono puede confirmar. Los pasos que decide la persona nunca se dan por hechos. */
        fun done(step: Step, f: Facts): Boolean = when (step) {
            // En Xiaomi hace falta además un ajuste que no se puede leer: lo confirma la persona.
            Step.CONNECT -> (f.wireless && !f.xiaomi) || (f.secure && f.paired)
            Step.PAIR -> f.secure && f.paired && !f.working
            Step.COMPUTER -> f.secure
            Step.FILTER -> f.filtering
            Step.GUARD -> f.guard
            Step.AWAKE -> f.awake
            Step.CHECK -> f.filtering && f.guard && f.awake
            Step.REASON, Step.TRY, Step.CLOSE -> false
        }

        /** El siguiente que no esté hecho ya. [from] null = desde el principio. */
        fun next(steps: List<Step>, from: Step?, f: Facts): Step =
            steps.drop(steps.indexOf(from) + 1).firstOrNull { !done(it, f) } ?: steps.last()

        /** Hacia atrás no se salta nada: se puede volver a cualquier paso. */
        fun previous(steps: List<Step>, from: Step): Step? = steps.getOrNull(steps.indexOf(from) - 1)

        /** No se cierra con el filtro o el guardián apagados: a qué paso hay que volver, o null. */
        fun missing(steps: List<Step>, f: Facts): Step? =
            if (f.filtering && f.guard) null
            else steps.firstOrNull { it == Step.CHECK || ((it == Step.FILTER || it == Step.GUARD) && !done(it, f)) }
    }
}
