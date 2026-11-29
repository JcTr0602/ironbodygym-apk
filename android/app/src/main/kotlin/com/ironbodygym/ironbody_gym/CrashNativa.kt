package com.ironbodygym.ironbody_gym

import com.google.firebase.crashlytics.FirebaseCrashlytics

// Crashlytics (debate Firebase): el lado nativo del
// puente Dart→Kotlin, espejo del de Clientes. Dart ya
// envía el error SANEADO (sin teléfonos, correos, JWT ni
// carnets — el sanitizador vive en crash_report.dart y
// es la única puerta); aquí la pila de Dart se
// reconstruye como elementos de traza de una excepción
// sintética para que Crashlytics la agrupe y la pinte
// como una traza legible, no como un bloque de texto.
object CrashNativa {

    /// La excepción que se entrega a Crashlytics: el
    /// mensaje saneado de Dart y su pila reconstruida.
    class ErrorDeDart(mensaje: String) : RuntimeException(mensaje)

    fun registrarError(origen: String, mensaje: String, pila: String) {
        try {
            val crash = FirebaseCrashlytics.getInstance()
            crash.setCustomKey("origen_dart", origen)
            val error = ErrorDeDart(mensaje)
            error.stackTrace = parsearPilaDart(pila)
            crash.recordException(error)
        } catch (e: Exception) {
            // El reporte de errores nunca tumba la app.
        }
    }

    /// Fija el usuario de Crashlytics. SOLO ids sin PII
    /// (el installation_id): lo garantiza el llamador de
    /// Dart (CrashReport.fijarUsuario).
    fun fijarUsuario(idSeguro: String) {
        try {
            FirebaseCrashlytics.getInstance().setUserId(idSeguro)
        } catch (e: Exception) {
        }
    }

    /// Convierte las líneas de una pila de Dart
    /// («#0  Foo.bar (package:x/y.dart:12:3)») en
    /// elementos de traza. Lo que no se reconoce se
    /// conserva como marco genérico con la línea cruda:
    /// perder el formato no puede perder el error.
    fun parsearPilaDart(pila: String): Array<StackTraceElement> {
        if (pila.isBlank()) return emptyArray()
        val patron = Regex(
            """^#\d+\s+(.+?)\s*\((.+?):(\d+)(?::\d+)?\)\s*$"""
        )
        val marcos = mutableListOf<StackTraceElement>()
        for (linea in pila.lineSequence()) {
            val limpia = linea.trim()
            if (limpia.isEmpty()) continue
            val m = patron.matchEntire(limpia)
            if (m != null) {
                val metodo = m.groupValues[1]
                val archivo = m.groupValues[2]
                    .substringAfterLast('/')
                val numLinea = m.groupValues[3].toIntOrNull() ?: -1
                // El método de Dart puede venir como
                // «Clase.metodo» o suelto: se separa lo
                // último como nombre de método.
                val clase = metodo.substringBeforeLast('.', "")
                val nombre = if (clase.isEmpty()) {
                    metodo
                } else {
                    metodo.substringAfterLast('.')
                }
                marcos.add(
                    StackTraceElement(
                        clase.ifEmpty { "dart" }, nombre,
                        archivo, numLinea
                    )
                )
            } else {
                marcos.add(
                    StackTraceElement("dart", limpia, "", -1)
                )
            }
            if (marcos.size >= 64) break
        }
        return marcos.toTypedArray()
    }
}
