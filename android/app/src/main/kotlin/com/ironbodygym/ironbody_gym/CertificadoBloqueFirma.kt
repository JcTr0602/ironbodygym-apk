package com.ironbodygym.ironbody_gym

import java.io.File
import java.io.RandomAccessFile
import java.security.MessageDigest

// CURA · incidente del parche 113 (2026-12-16/17): el
// certificado firmante de un APK leído DIRECTAMENTE de
// su bloque de firma (APK Signing Block), sin pasar por
// el PackageManager — la capa de fondo de
// `ActualizadorNativo.certificadoDeArchivo`, para cuando
// el sistema devuelve el paquete y la versión de un
// archivo válido pero ningún firmante legible.
//
// Solo se lee la cola del archivo: el registro EOCD del
// ZIP localiza el directorio central, y el bloque de
// firma vive justo antes, cerrado por el pie
// «APK Sig Block 42». Del bloque se recorre la secuencia
// de pares (longitud, id, valor) hasta el bloque de
// firmantes v2 (0x7109871a) — o v3 (0xf05368c0) / v3.1
// (0x1b93ad61), que comparten el mismo prefijo de
// estructura — y de su primer firmante se extrae el
// primer certificado X.509 (bytes DER) y su SHA-256 en
// hex minúscula: la misma huella que imprime apksigner
// y que el pipeline guarda en la release.
//
// Todo límite se comprueba antes de leer: cualquier
// inconsistencia devuelve null (archivo ilegible a este
// nivel), jamás una excepción ni una huella inventada.
// La función es pura sobre el archivo: el mismo lector,
// contra los APK 112 y 113 reales, es el que valida el
// arnés de escritorio del incidente.
object CertificadoBloqueFirma {

    private const val ID_V2 = 0x7109871aL
    private const val ID_V3 = 0xf05368c0L
    private const val ID_V31 = 0x1b93ad61L
    private const val MAGIA = "APK Sig Block 42"

    // El bloque de firma de un APK de la casa mide unos
    // pocos KB; el tope es solo un guardarraíl contra un
    // archivo hostil que declare un bloque gigante.
    private const val TOPE_BLOQUE = 16 * 1024 * 1024

    // Ventana de búsqueda del EOCD: 22 B de registro +
    // el comentario ZIP máximo (65535 B).
    private const val VENTANA_EOCD = 22 + 65535

    fun sha256PrimerFirmante(archivo: File): String? {
        return try {
            RandomAccessFile(archivo, "r").use { raf ->
                val cert = primerCertificado(raf) ?: return null
                val digest = MessageDigest.getInstance("SHA-256").digest(cert)
                digest.joinToString("") { "%02x".format(it) }
            }
        } catch (e: Exception) {
            null
        }
    }

    private fun primerCertificado(raf: RandomAccessFile): ByteArray? {
        val tamArchivo = raf.length()
        if (tamArchivo < VENTANA_EOCD_MIN) return null
        val ventana = minOf(tamArchivo, VENTANA_EOCD.toLong()).toInt()
        val cola = ByteArray(ventana)
        raf.seek(tamArchivo - ventana)
        raf.readFully(cola)
        val eocd = buscarEocd(cola) ?: return null
        val inicioCd = u32(cola, eocd + 16)
        if (inicioCd < 24 || inicioCd > tamArchivo) return null

        // Pie del bloque: [tamaño(8)][magia(16)] justo
        // antes del directorio central.
        val pie = ByteArray(24)
        raf.seek(inicioCd - 24)
        raf.readFully(pie)
        if (String(pie, 8, 16, Charsets.US_ASCII) != MAGIA) return null
        val tamBloque = u64(pie, 0)
        if (tamBloque < 24 || tamBloque > TOPE_BLOQUE) return null
        val inicioBloque = inicioCd - (tamBloque + 8)
        if (inicioBloque < 0) return null
        val bloque = ByteArray((tamBloque + 8).toInt())
        raf.seek(inicioBloque)
        raf.readFully(bloque)
        if (u64(bloque, 0) != tamBloque) return null

        // Pares (longitud u64, id u32, valor): el valor
        // ocupa longitud-4. Se recorre hasta el fin del
        // bloque (el pie repetido cierra la secuencia).
        var p = 8
        val fin = bloque.size - 24
        while (p + 12 <= fin) {
            val longitud = u64(bloque, p)
            if (longitud < 4 || p + 8 + longitud > bloque.size) return null
            val id = u32(bloque, p + 8)
            val valorIni = p + 12
            val valorFin = (p + 8 + longitud).toInt()
            if (id == ID_V2 || id == ID_V3 || id == ID_V31) {
                return certificadoDeBloqueFirmantes(bloque, valorIni, valorFin)
            }
            p = valorFin
        }
        return null
    }

    // Estructura (v2 y v3 comparten el prefijo):
    //   secuencia de firmantes (u32 + datos)
    //     firmante (u32 + datos)
    //       datos firmados (u32 + datos)
    //         resúmenes (u32 + datos)   ← se salta
    //         certificados (u32 + datos)
    //           certificado (u32 + DER) ← el primero
    private fun certificadoDeBloqueFirmantes(
        bloque: ByteArray,
        ini: Int,
        fin: Int,
    ): ByteArray? {
        val firmantes = segmento(bloque, ini, fin) ?: return null
        val firmante = segmento(bloque, firmantes.first, firmantes.second)
            ?: return null
        val datosFirmados = segmento(bloque, firmante.first, firmante.second)
            ?: return null
        val resumenes = segmento(bloque, datosFirmados.first, datosFirmados.second)
            ?: return null
        val certificados = segmento(bloque, resumenes.second, datosFirmados.second)
            ?: return null
        val cert = segmento(bloque, certificados.first, certificados.second)
            ?: return null
        return bloque.copyOfRange(cert.first, cert.second)
    }

    // Un segmento con prefijo de longitud u32 dentro de
    // [ini, fin): devuelve (inicioDatos, finDatos).
    private fun segmento(b: ByteArray, ini: Int, fin: Int): Pair<Int, Int>? {
        if (ini < 0 || ini + 4 > fin || fin > b.size) return null
        val n = u32(b, ini)
        if (n < 0 || ini + 4 + n > fin) return null
        return (ini + 4) to (ini + 4 + n.toInt())
    }

    private fun buscarEocd(cola: ByteArray): Int? {
        // Firma EOCD 0x06054b50; se busca desde el final y
        // se valida que el comentario declarado case con
        // los bytes que quedan tras el registro.
        var i = cola.size - 22
        while (i >= 0) {
            if (cola[i] == 0x50.toByte() && cola[i + 1] == 0x4b.toByte() &&
                cola[i + 2] == 0x05.toByte() && cola[i + 3] == 0x06.toByte()
            ) {
                val comentario = u16(cola, i + 20)
                if (i + 22 + comentario == cola.size) return i
            }
            i--
        }
        return null
    }

    private const val VENTANA_EOCD_MIN = 22L

    private fun u16(b: ByteArray, o: Int): Int =
        (b[o].toInt() and 0xff) or ((b[o + 1].toInt() and 0xff) shl 8)

    private fun u32(b: ByteArray, o: Int): Long =
        (b[o].toLong() and 0xff) or
            ((b[o + 1].toLong() and 0xff) shl 8) or
            ((b[o + 2].toLong() and 0xff) shl 16) or
            ((b[o + 3].toLong() and 0xff) shl 24)

    private fun u64(b: ByteArray, o: Int): Long {
        var v = 0L
        for (k in 7 downTo 0) {
            v = (v shl 8) or (b[o + k].toLong() and 0xff)
        }
        return v
    }
}
