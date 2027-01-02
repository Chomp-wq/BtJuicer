package com.secretsavior.guard

import com.secretsavior.vpn.DnsFilter
import com.secretsavior.vpn.SafeSearch
import java.net.URLDecoder
import java.text.Normalizer

/**
 * Texto que se considera pornográfico al escribirlo o verlo en una barra de
 * direcciones. Sin Android: lógica pura. Nada de lo que pasa por aquí se guarda.
 */
object ContentRules {

    /**
     * Nombres de sitios y palabras que no significan otra cosa. Se vigila también en Telegram y Reddit.
     * «porn» y «hentai» valen en medio de otra palabra: se escriben pegadas («videosporno», «nhentai»).
     */
    private val strict = Regex(
        "porn|hentai|\\b(p0rn\\w*|pr0n|xvideos?|xn+xx?|xxnxx?|xhamster|redtube|chaturbate|onlyfans|rule\\s?34|" +
            "brazzers|bangbros|spankbang|redgifs|gonewild|stripchat|bongacams|livejasmin|camsoda|fansly|fapello|poringa)\\b",
    )

    /**
     * Además, en navegadores —donde alguien está buscando, no hablando—, frases
     * que sólo tienen un sentido. "xxx" a solas se queda fuera de [strict]:
     * es como se firman los mensajes cariñosos.
     */
    private val search = Regex(
        "\\b(xxx|nsfw|milf|sex(o)?\\s+(video|videos|cam|cams|chat|gratis|free|tube|anal|oral|duro)|" +
            "(video|videos|fotos|imagenes)\\s+(de\\s+)?(sexo|xxx|porno)|" +
            "nudes?|desnud[ao]s?|naked\\s+(girls?|women|pics?)|tetas|follando|sex\\s*cams?|" +
            "nopor|tetonas?|culonas?|encuerad[ao]s?|(mujer|mujeres|chicas|parejas?|viejas|morras)\\s+cogiendo)\\b",
    )

    /**
     * Quien busca cómo dejarlo escribe las mismas palabras que quien lo busca. Con una de éstas no
     * se cierra nada: el DNS ya fuerza la búsqueda segura y bloquea los sitios, así que lo único que
     * se dejaría pasar son resultados limpios. «deja» o «sin» no van: salen en títulos.
     */
    private val recovery = Regex(
        "\\b(dejar(lo|la|me|se)?|dejo|deje|dejado|dejando|adicci\\w*|adict[oa]s?|ayud(a|ar|as|en|ame|arme|enme|eme)|" +
            "terapia\\w*|terapeut\\w*|psicolog\\w*|psiquiatr\\w*|superar(lo|la)?|recaid[ao]s?|recaer|abstinencia|" +
            "rehabilitaci\\w*|recuperaci\\w*|recuperar(me|se)|bloquear(lo|la)?|bloqueador\\w*|" +
            "quit|quitting|stop|stopping|addict\\w*|recovery|recovering|nofap|no\\s+fap|help|therap(y|ist|ists)|relapse\\w*|overcom(e|ing)|" +
            "block(er|ers|ing)?)\\b",
    )

    /**
     * ¿Hay que cerrar el navegador por lo que muestra su barra de direcciones? Un sitio de
     * ayuda de la lista blanca no se cierra aunque su dirección lleve la palabra: los
     * artículos para dejarlo la llevan casi siempre en el título.
     */
    fun urlLooksBlocked(raw: String): Boolean {
        val t = raw.trim()
        if (t.isEmpty()) return false
        val host = if (t.any { it.isWhitespace() }) null else hostOf(t)
        if (host != null && DnsFilter.isAllowlisted(host)) return false
        if (isExplicit(decoded(t), inBrowser = true)) return true
        return host != null && (DnsFilter.isBlocked(host) || SafeSearch.isUnsafePage(host, t.substringAfter("://").substringAfter('/', "")))
    }

    /** Lo escrito es la dirección de un sitio bloqueado, y nada más. */
    fun isBlockedSite(typed: String): Boolean {
        val t = typed.trim()
        if ('.' !in t || t.any { it.isWhitespace() }) return false
        val host = hostOf(t)
        return !DnsFilter.isAllowlisted(host) && DnsFilter.isBlocked(host)
    }

    private val SECURE = Regex("segur|secur|https|cifrad|encrypt|privad|private")

    /** «Usar DNS seguro», «DNS mediante HTTPS»... */
    fun namesSecureDns(text: CharSequence?): Boolean {
        // Con dirección es la fila que resume lo elegido, en una pantalla con otros interruptores.
        if (text == null || !text.contains("dns", ignoreCase = true) || text.contains("://")) return false
        return SECURE.containsMatchIn(text.toString().lowercase())
    }

    /** El servidor de una dirección: sin esquema, usuario, puerto, ruta ni consulta. */
    fun hostOf(url: String): String =
        url.substringAfter("://").substringBefore('/').substringBefore('?').substringBefore('#')
            .substringAfterLast('@').substringBefore(':').lowercase()

    /** «dejar%20el%20porno» con sus espacios: pegadas al «20», las palabras no se reconocen. */
    private fun decoded(url: String): String =
        if ('%' !in url) url else try { URLDecoder.decode(url, "UTF-8") } catch (e: IllegalArgumentException) { url }

    private val MARKS = Regex("\\p{Mn}+")

    /** [inBrowser] activa el conjunto ampliado. Las búsquedas de ayuda pasan (ver [recovery]). */
    fun isExplicit(text: CharSequence, inBrowser: Boolean): Boolean {
        if (text.isBlank()) return false
        val lower = text.toString().lowercase()
        // Se escribe una letra cada vez: no normalizar ni crear regex si no hace falta.
        val t = if (lower.all { it.code < 128 }) lower else MARKS.replace(Normalizer.normalize(lower, Normalizer.Form.NFD), "")
        val hit = strict.containsMatchIn(t) || inBrowser && search.containsMatchIn(t)
        return hit && !recovery.containsMatchIn(t)
    }
}
