package lt.vakaris.ten

import java.util.Locale

/** The phone's language: Lithuanian, Russian (also for Ukrainian and Belarusian) or English. */
object Tr {
    val lang: String = when (Locale.getDefault().language) {
        "lt" -> "lt"
        "ru", "uk", "be" -> "ru"
        else -> "en"
    }

    fun t(lt: String, en: String, ru: String): String = when (lang) {
        "lt" -> lt
        "ru" -> ru
        else -> en
    }
}
