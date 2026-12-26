package com.secretsavior.guard

import android.content.Context
import com.secretsavior.data.Store

/** Los dos niveles que ve el usuario. */
enum class Tier {
    /** Aún no está bloqueada. */
    NONE,

    /** Administrador + guardián: frena los impulsos, pero alguien con tiempo puede quitarla. */
    BASIC,

    /** Propietaria del dispositivo: es Android quien se niega a pararla, borrarla o desinstalarla. */
    OWNER,
}

object Protection {
    /**
     * Con [Tier.OWNER] el guardián no tiene que vigilar Ajustes ni el instalador: el sistema ya
     * rechaza lo peligroso, y Ajustes se puede usar con normalidad.
     */
    fun tier(c: Context): Tier = when {
        !Store.isLocked(c) -> Tier.NONE
        Owner.isEnforced(c) -> Tier.OWNER
        else -> Tier.BASIC
    }
}
