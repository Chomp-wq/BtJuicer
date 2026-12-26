package com.secretsavior.ui

import com.secretsavior.filter.Provider
import com.secretsavior.vpn.DnsFilter
import java.net.IDN

/**
 * ¿Se puede bloquear para siempre lo que escribió el usuario? No hay vuelta atrás, así que se
 * rechaza lo que se llevaría por delante medio internet («com.mx») o el propio teléfono.
 */
object SiteCheck {

    sealed interface Result {
        data class Ok(val domain: String) : Result
        data class No(val why: String) : Result
    }

    fun check(input: String, already: Set<String> = emptySet()): Result {
        val typed = input.trim().trimEnd('.')
        val ascii = try { IDN.toASCII(typed.substringAfter("://").substringBefore('/').substringBefore('?')) } catch (e: IllegalArgumentException) { "" }
        val full = DnsFilter.normalize(ascii) ?: return Result.No("Eso no parece un sitio. Escribe algo como ejemplo.com.")
        // «www.ejemplo.com» sólo bloquearía esa puerta: se bloquea el sitio.
        val d = full.removePrefix("www.").takeIf { '.' in it } ?: full
        return when {
            isSuffix(d) -> Result.No("«$d» es demasiado general: son miles de sitios. Escribe el nombre completo.")
            isEssential(d) -> Result.No("Tu celular necesita «$d» para funcionar. No se puede bloquear.")
            DnsFilter.isAllowlisted(d) -> Result.No("«$d» es un sitio de ayuda. No se bloquea.")
            under(d, already) || DnsFilter.isBlocked(d) -> Result.No("«$d» ya está bloqueado.")
            else -> Result.Ok(d)
        }
    }

    /** «com.mx», «co.uk», «gob.ar»: terminaciones de país, no sitios. Las de una sola palabra («com») ya no llegan aquí. */
    private fun isSuffix(d: String): Boolean {
        val p = d.split('.')
        return p.size == 2 && ((p[1].length == 2 && p[0] in GENERIC) || d in PRIVATE_SUFFIXES)
    }

    /** Vale en los dos sentidos: ni «accounts.google.com» ni, si lo esencial es un subdominio, el dominio que lo contiene. */
    private fun isEssential(d: String): Boolean =
        d.startsWith("google.") || ".google." in d || under(d, ESSENTIAL) || ESSENTIAL.any { it.endsWith(".$d") }

    private fun under(d: String, set: Set<String>) = set.any { d == it || d.endsWith(".$it") }

    private val GENERIC = setOf(
        "com", "co", "org", "or", "net", "ne", "gob", "gov", "gub", "go", "gouv", "gv", "govt", "edu", "ed", "ac", "sch", "k12",
        "mil", "int", "info", "nom", "name", "biz", "ltd", "plc", "me", "web", "tv", "art", "pro", "ind", "firm", "gen", "res",
        "nic", "nhs", "police", "id", "idv", "ad", "gr", "lg", "asn", "in", "my",
    )

    private val PRIVATE_SUFFIXES = setOf("uk.com", "us.com", "eu.com", "de.com", "co.com", "br.com", "mx.com", "github.io", "web.app")

    private val ESSENTIAL: Set<String> = setOf(
        // El teléfono y las tiendas de apps
        "googleapis.com", "gstatic.com", "googleusercontent.com", "android.com", "gmail.com", "ggpht.com", "gvt1.com", "gvt2.com",
        "mi.com", "miui.com", "xiaomi.com", "xiaomi.net", "samsung.com", "apple.com", "icloud.com", "microsoft.com", "live.com",
        "office.com", "outlook.com", "github.com", "githubusercontent.com",
        // Hablar con la gente
        "whatsapp.com", "whatsapp.net", "wa.me", "telegram.org", "t.me",
        // Las redes por las que pasa casi todo
        "cloudflare.com", "cloudflare.net", "cloudfront.net", "amazonaws.com", "akamai.net", "akamaiedge.net", "akamaihd.net",
        "akamaized.net", "edgekey.net", "edgesuite.net", "fastly.net", "azure.com", "azureedge.net", "windows.net",
        // Trámites, dinero y emergencias en México
        "gob.mx", "unam.mx", "paypal.com", "mercadopago.com", "mercadopago.com.mx", "mercadolibre.com.mx", "visa.com", "mastercard.com",
        "bbva.mx", "bbva.com", "banamex.com", "citibanamex.com", "santander.com.mx", "banorte.com", "hsbc.com.mx",
        "scotiabank.com.mx", "bancoazteca.com.mx", "bancoppel.com", "inbursa.com", "nu.com.mx", "telcel.com", "att.com.mx",
        "movistar.com.mx", "telmex.com",
    ) + Provider.entries.map { it.host }
}
