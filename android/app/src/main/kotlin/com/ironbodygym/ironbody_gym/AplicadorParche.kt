package com.ironbodygym.ironbody_gym

import org.apache.commons.compress.compressors.bzip2.BZip2CompressorInputStream
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.FilterInputStream
import java.io.IOException
import java.io.InputStream
import java.io.RandomAccessFile

// ACTUALIZADOR DELTA (1.3, diseño final §2.5/§2.6): el
// aplicador BSDIFF40 en Kotlin. Sin dependencias de
// Android a propósito: la lógica pura corre en los
// tests JVM de la casa con la fixture dorada real.
//
// Contrato de memoria O(1): buffers fijos (64 KB el
// bucle de suma, 256 KB la salida con buffer), lecturas
// POSICIONADAS del APK origen con RandomAccessFile —
// jamás se carga ni el origen (130 MB) ni el destino
// en memoria: el pico medido del diseño es ~13–15 MB.
//
// Contrato de errores: TODO fallo sale como
// [ErrorParche] (o [Cancelada]) con un mensaje limpio
// para el canal — nunca un crash, nunca un destino a
// medias presentado como bueno: el destino se escribe
// sobre un temporal del llamador y solo él decide
// promoverlo tras verificarlo entero en Dart.
object AplicadorParche {

    class ErrorParche(mensaje: String) : Exception(mensaje)

    class Cancelada : Exception("cancelada")

    private const val MAGIA = "BSDIFF40"
    private const val CABECERA = 32
    private const val BUFER_SUMA = 64 * 1024
    private const val BUFER_SALIDA = 256 * 1024

    // Un InputStream que no deja leer más allá del
    // bloque comprimido que le toca: cada bloque bzip2
    // del parche vive en su tramo exacto del archivo y
    // un bloque corrupto no puede invadir el siguiente.
    private class EntradaLimitada(
        entrada: InputStream,
        private var restantes: Long
    ) : FilterInputStream(entrada) {
        override fun read(): Int {
            if (restantes <= 0) return -1
            val b = super.read()
            if (b >= 0) restantes--
            return b
        }

        override fun read(b: ByteArray, off: Int, len: Int): Int {
            if (restantes <= 0) return -1
            val tope = minOf(len.toLong(), restantes).toInt()
            val n = super.read(b, off, tope)
            if (n > 0) restantes -= n
            return n
        }

        override fun skip(n: Long): Long {
            val s = super.skip(minOf(n, restantes))
            if (s > 0) restantes -= s
            return s
        }
    }

    // La codificación de BSDIFF40 es `offtin` de
    // bsdiff/bsdiff4: magnitud little-endian en 7 bytes
    // y pico, con el SIGNO en el bit alto del último
    // byte — signo-magnitud, NO complemento a dos. El
    // salto z de los triples es negativo a menudo:
    // decodificarlo como int64 LE directo reconstruiría
    // otro archivo (la fixture dorada caza esto).
    /// 1.45 (DIS-1): ¿la cadena de la excepción es el
    /// ENOSPC de Android («No space left on device»)?
    /// La escritura del reconstruido lo lanza como
    /// IOException pelada, a veces envuelta por los
    /// flujos bzip2: se recorre la cadena de causas.
    private fun esSinEspacio(e: Throwable?): Boolean {
        var t = e
        while (t != null) {
            if (t.message?.contains("No space left on device") == true) {
                return true
            }
            t = t.cause
        }
        return false
    }

    private fun leerInt64LE(b: ByteArray, off: Int): Long {
        var v = b[off + 7].toLong() and 0x7F
        for (i in 6 downTo 0) {
            v = (v shl 8) or (b[off + i].toLong() and 0xFF)
        }
        return if (b[off + 7].toLong() and 0x80 != 0L) -v else v
    }

    /**
     * Aplica [parche] sobre [origen] y escribe el
     * resultado en [destino]. [tamanoDestinoEsperado] es
     * el tamaño del APK destino según la release: se
     * valida contra el `newsize` de la cabecera ANTES de
     * escribir un solo byte. [alProgreso] recibe la
     * fracción 0.0–1.0 real (bytes del destino escritos
     * sobre el total). [cancelada] se sondea en cada
     * triple de control: si devuelve true, la aplicación
     * se aborta con [Cancelada] y el destino queda
     * parcial (el llamador lo borra).
     */
    fun aplicar(
        origen: File,
        parche: File,
        destino: File,
        tamanoDestinoEsperado: Long,
        alProgreso: (Double) -> Unit,
        cancelada: () -> Boolean
    ) {
        if (!origen.isFile) throw ErrorParche("origen_no_legible")
        if (!parche.isFile) throw ErrorParche("parche_no_legible")
        val tamOrigen = origen.length()
        val tamParche = parche.length()
        if (tamParche < CABECERA) throw ErrorParche("parche_truncado")

        val cab = ByteArray(CABECERA)
        FileInputStream(parche).use { it.read(cab) }
        if (String(cab, 0, 8, Charsets.US_ASCII) != MAGIA) {
            throw ErrorParche("parche_magia")
        }
        val lenCtrl = leerInt64LE(cab, 8)
        val lenDiff = leerInt64LE(cab, 16)
        val newSize = leerInt64LE(cab, 24)
        if (lenCtrl < 0 || lenDiff < 0 || newSize < 0) {
            throw ErrorParche("parche_cabecera")
        }
        // La validación que manda (§2.5): el destino
        // declarado se contrasta ANTES de escribir.
        if (newSize != tamanoDestinoEsperado) {
            throw ErrorParche("parche_tamano_destino")
        }
        if (CABECERA + lenCtrl + lenDiff > tamParche) {
            throw ErrorParche("parche_truncado")
        }

        val rafOrigen = RandomAccessFile(origen, "r")
        try {
            val fisCtrl = FileInputStream(parche)
            val fisDiff = FileInputStream(parche)
            val fisExtra = FileInputStream(parche)
            try {
                fisCtrl.skip(CABECERA.toLong())
                fisDiff.skip(CABECERA + lenCtrl)
                fisExtra.skip(CABECERA + lenCtrl + lenDiff)
                val ctrl = BZip2CompressorInputStream(
                    EntradaLimitada(fisCtrl, lenCtrl))
                val diff = BZip2CompressorInputStream(
                    EntradaLimitada(fisDiff, lenDiff))
                val extra = BZip2CompressorInputStream(
                    EntradaLimitada(fisExtra, tamParche))
                aplicarFlujo(
                    rafOrigen, tamOrigen, ctrl, diff, extra,
                    destino, newSize, alProgreso, cancelada)
            } finally {
                runCatching { fisCtrl.close() }
                runCatching { fisDiff.close() }
                runCatching { fisExtra.close() }
            }
        } catch (e: ErrorParche) {
            throw e
        } catch (e: Cancelada) {
            throw e
        } catch (e: IOException) {
            // 1.45 (DIS-1): el disco que se llena A MITAD
            // de la aplicación no es un parche corrupto:
            // desenlace propio «sin_espacio», para que la
            // app lo diga tal cual y no descarte el
            // parche ni caiga a la vía completa (que
            // necesita aún más sitio).
            if (esSinEspacio(e)) throw ErrorParche("sin_espacio")
            throw ErrorParche("parche_corrupto: ${e.message}")
        } finally {
            runCatching { rafOrigen.close() }
        }
    }

    private fun aplicarFlujo(
        rafOrigen: RandomAccessFile,
        tamOrigen: Long,
        ctrl: InputStream,
        diff: InputStream,
        extra: InputStream,
        destino: File,
        newSize: Long,
        alProgreso: (Double) -> Unit,
        cancelada: () -> Boolean
    ) {
        val buferTriple = ByteArray(24)
        val bufer = ByteArray(BUFER_SUMA)
        // 1.44 (H-07): el búfer de lectura del origen se
        // aloca UNA vez por aplicación — antes,
        // sumarOrigen alocaba un ByteArray nuevo por
        // trozo de 64 KB (~1.700 alocaciones por APK).
        val buferOrigen = ByteArray(BUFER_SUMA)
        var oldPos = 0L
        var newPos = 0L
        BufferedOutputStream(FileOutputStream(destino), BUFER_SALIDA)
            .use { salida ->
                while (newPos < newSize) {
                    if (cancelada()) throw Cancelada()
                    if (leerExacto(ctrl, buferTriple, 24) < 24) {
                        throw ErrorParche("parche_control_agotado")
                    }
                    val x = leerInt64LE(buferTriple, 0)
                    val y = leerInt64LE(buferTriple, 8)
                    val z = leerInt64LE(buferTriple, 16)
                    if (x < 0 || y < 0) {
                        throw ErrorParche("parche_control_negativo")
                    }
                    if (x > newSize - newPos || y > newSize - newPos - x) {
                        throw ErrorParche("parche_control_fuera")
                    }
                    // Tramo diff: new[i] = diff[i] + old[oldPos+i],
                    // con la semántica del bspatch de
                    // referencia — el byte de origen fuera
                    // de rango aporta 0 — en trozos de
                    // buffer fijo, con lectura posicionada.
                    // 1.44 (H-07): cancelación y progreso se
                    // comprueban/emiten POR TROZO, no solo al
                    // cerrar el triple: un triple con x de
                    // decenas de MB (un .so casi sin cambios)
                    // congelaba el % durante todo el triple
                    // — riesgo de disparar la cota de 60 s —
                    // y «Cancelar preparación» no aterrizaba
                    // hasta que el triple acababa.
                    var restantes = x
                    while (restantes > 0) {
                        if (cancelada()) throw Cancelada()
                        val trozo = minOf(restantes, bufer.size.toLong())
                            .toInt()
                        if (leerExacto(diff, bufer, trozo) < trozo) {
                            throw ErrorParche("parche_diff_agotado")
                        }
                        sumarOrigen(rafOrigen, tamOrigen, oldPos,
                            bufer, trozo, buferOrigen)
                        salida.write(bufer, 0, trozo)
                        oldPos += trozo
                        newPos += trozo
                        restantes -= trozo
                        if (newSize > 0) {
                            alProgreso(
                                newPos.toDouble() / newSize.toDouble())
                        }
                    }
                    // Tramo extra: copia literal.
                    restantes = y
                    while (restantes > 0) {
                        if (cancelada()) throw Cancelada()
                        val trozo = minOf(restantes, bufer.size.toLong())
                            .toInt()
                        if (leerExacto(extra, bufer, trozo) < trozo) {
                            throw ErrorParche("parche_extra_agotado")
                        }
                        salida.write(bufer, 0, trozo)
                        newPos += trozo
                        restantes -= trozo
                        if (newSize > 0) {
                            alProgreso(
                                newPos.toDouble() / newSize.toDouble())
                        }
                    }
                    // Salto del origen, con guarda de
                    // desbordamiento: un z hostil no puede
                    // llevar oldPos fuera de Long.
                    oldPos = try {
                        Math.addExact(oldPos, z)
                    } catch (e: ArithmeticException) {
                        throw ErrorParche("parche_salto_fuera")
                    }
                    if (newSize > 0) {
                        alProgreso(newPos.toDouble() / newSize.toDouble())
                    }
                }
                salida.flush()
            }
        if (newPos != newSize) throw ErrorParche("parche_incompleto")
    }

    // Suma los bytes del origen (lectura posicionada en
    // [desde], [n] bytes) sobre el búfer, byte a byte
    // solo donde el origen alcanza: fuera de
    // [0, tamOrigen) el aporte es 0 (referencia bspatch).
    // [tmp] es el búfer de lectura reutilizable del
    // llamador (H-07): cuenta ≤ n ≤ tmp.size siempre.
    private fun sumarOrigen(
        raf: RandomAccessFile,
        tamOrigen: Long,
        desde: Long,
        bufer: ByteArray,
        n: Int,
        tmp: ByteArray
    ) {
        val inicio = maxOf(desde, 0L)
        val fin = minOf(desde + n, tamOrigen)
        if (fin <= inicio) return
        val cuenta = (fin - inicio).toInt()
        raf.seek(inicio)
        var leidos = 0
        while (leidos < cuenta) {
            val r = raf.read(tmp, leidos, cuenta - leidos)
            if (r < 0) break
            leidos += r
        }
        val desplazamiento = (inicio - desde).toInt()
        for (i in 0 until leidos) {
            bufer[desplazamiento + i] =
                (bufer[desplazamiento + i] + tmp[i]).toByte()
        }
    }

    private fun leerExacto(
        entrada: InputStream,
        bufer: ByteArray,
        n: Int
    ): Int {
        var total = 0
        while (total < n) {
            val r = try {
                entrada.read(bufer, total, n - total)
            } catch (e: IOException) {
                throw ErrorParche("parche_corrupto: ${e.message}")
            }
            if (r < 0) break
            total += r
        }
        return total
    }
}
