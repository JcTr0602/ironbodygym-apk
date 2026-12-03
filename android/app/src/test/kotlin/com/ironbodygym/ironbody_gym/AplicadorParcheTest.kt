package com.ironbodygym.ironbody_gym

import org.apache.commons.compress.compressors.bzip2.BZip2CompressorOutputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest

// ACTUALIZADOR DELTA (1.3): el aplicador BSDIFF40
// contra la fixture dorada REAL (el parche 1.0→1.1
// medido del diseño) y contra parches sintéticos
// hostiles. La dorada se salta con assumeTrue si los
// archivos no están en esta máquina (viven fuera del
// repo: entregas/ y cola-123/ del workspace).
class AplicadorParcheTest {

    @get:Rule
    val tmp = TemporaryFolder()

    // ── Utilidades de construcción de parches ─────────

    private fun offtout(v: Long): ByteArray {
        var y = if (v < 0) -v else v
        val b = ByteArray(8)
        for (i in 0..7) {
            b[i] = (y and 0xFF).toByte()
            y = y shr 8
        }
        if (v < 0) b[7] = (b[7].toInt() or 0x80).toByte()
        return b
    }

    private fun bz2(datos: ByteArray): ByteArray {
        val bos = ByteArrayOutputStream()
        BZip2CompressorOutputStream(bos).use { it.write(datos) }
        return bos.toByteArray()
    }

    private fun construirParche(
        triples: List<Triple<Long, Long, Long>>,
        diff: ByteArray,
        extra: ByteArray,
        newSize: Long
    ): ByteArray {
        val ctrlPlano = ByteArrayOutputStream()
        for ((x, y, z) in triples) {
            ctrlPlano.write(offtout(x))
            ctrlPlano.write(offtout(y))
            ctrlPlano.write(offtout(z))
        }
        val cCtrl = bz2(ctrlPlano.toByteArray())
        val cDiff = bz2(diff)
        val cExtra = bz2(extra)
        val out = ByteArrayOutputStream()
        out.write("BSDIFF40".toByteArray(Charsets.US_ASCII))
        out.write(offtout(cCtrl.size.toLong()))
        out.write(offtout(cDiff.size.toLong()))
        out.write(offtout(newSize))
        out.write(cCtrl)
        out.write(cDiff)
        out.write(cExtra)
        return out.toByteArray()
    }

    private fun archivo(nombre: String, datos: ByteArray): File {
        val f = tmp.newFile(nombre)
        f.writeBytes(datos)
        return f
    }

    private fun esperaErrorParche(bloque: () -> Unit): AplicadorParche.ErrorParche {
        try {
            bloque()
        } catch (e: AplicadorParche.ErrorParche) {
            return e
        }
        fail("Se esperaba ErrorParche")
        throw AssertionError("inalcanzable")
    }

    // ── La fixture dorada ─────────────────────────────

    @Test
    fun dorada_parcheRealReconstruyeLa11ByteAByte() {
        val candidatos = listOf(
            File(System.getProperty("user.home"),
                "workspace/entregas/1.0/ironbody-clientes-1.0.0.apk"),
            File("../../../entregas/1.0/ironbody-clientes-1.0.0.apk")
        )
        val apk10 = candidatos.firstOrNull { it.isFile }
        val parcheFile = listOf(
            File(System.getProperty("user.home"),
                "workspace/cola-123/actualizador_delta/trabajo/" +
                    "parche_1.0_a_1.1.bsdiff"),
            File("../../../cola-123/actualizador_delta/trabajo/" +
                "parche_1.0_a_1.1.bsdiff")
        ).firstOrNull { it.isFile }
        assumeTrue("fixture dorada ausente en esta máquina",
            apk10 != null && parcheFile != null)

        val destino = File(tmp.root, "reconstruida.apk")
        var ultimoProgreso = 0.0
        AplicadorParche.aplicar(
            apk10!!, parcheFile!!, destino, 129_995_083L,
            alProgreso = { ultimoProgreso = it },
            cancelada = { false })

        assertEquals(129_995_083L, destino.length())
        val sha = MessageDigest.getInstance("SHA-256")
        destino.inputStream().use { entrada ->
            val bufer = ByteArray(1 shl 20)
            while (true) {
                val n = entrada.read(bufer)
                if (n < 0) break
                sha.update(bufer, 0, n)
            }
        }
        assertEquals(
            "0d221978b5d67733065927fc3f351b0ee92c1091df262117dabda3e00d7cfee2",
            sha.digest().joinToString("") { "%02x".format(it) })
        assertEquals(1.0, ultimoProgreso, 0.0001)
    }

    // ── Camino feliz sintético ────────────────────────

    @Test
    fun sintetico_diffSumaSobreElOrigen() {
        val origen = archivo("viejo.bin", byteArrayOf(10, 20, 30, 40))
        // new = old + diff (5 en cada byte), sin extra.
        val parche = archivo("p.bsdiff", construirParche(
            listOf(Triple(4L, 0L, 0L)),
            byteArrayOf(5, 5, 5, 5), ByteArray(0), newSize = 4))
        val destino = File(tmp.root, "nuevo.bin")
        AplicadorParche.aplicar(origen, parche, destino, 4,
            alProgreso = {}, cancelada = { false })
        assertArrayEquals(byteArrayOf(15, 25, 35, 45),
            destino.readBytes())
    }

    @Test
    fun sintetico_extraYSaltoNegativo() {
        // old = "abcd": diff 2 ("ab", oldpos 0→2), extra
        // 2 ("XY", oldpos no se mueve), salto z=-2
        // (oldpos 2→0) y diff 2 otra vez sobre "ab":
        // la semántica bsdiff exacta da "abXYab".
        val origen = archivo("viejo.bin",
            "abcd".toByteArray(Charsets.US_ASCII))
        val parche = archivo("p.bsdiff", construirParche(
            listOf(Triple(2L, 2L, -2L), Triple(2L, 0L, 0L)),
            byteArrayOf(0, 0, 0, 0),
            "XY".toByteArray(Charsets.US_ASCII), newSize = 6))
        val destino = File(tmp.root, "nuevo.bin")
        AplicadorParche.aplicar(origen, parche, destino, 6,
            alProgreso = {}, cancelada = { false })
        assertEquals("abXYab",
            String(destino.readBytes(), Charsets.US_ASCII))

        // Y con z=0 el segundo diff sigue donde iba:
        // "abXYcd".
        val parche2 = archivo("p2.bsdiff", construirParche(
            listOf(Triple(2L, 2L, 0L), Triple(2L, 0L, 0L)),
            byteArrayOf(0, 0, 0, 0),
            "XY".toByteArray(Charsets.US_ASCII), newSize = 6))
        val destino2 = File(tmp.root, "nuevo2.bin")
        AplicadorParche.aplicar(origen, parche2, destino2, 6,
            alProgreso = {}, cancelada = { false })
        assertEquals("abXYcd",
            String(destino2.readBytes(), Charsets.US_ASCII))
    }

    // ── Hostiles: error limpio, jamás crash ───────────

    @Test
    fun hostil_truncadoYMalaMagia() {
        val origen = archivo("viejo.bin", byteArrayOf(1, 2, 3))
        val corto = archivo("corto.bsdiff", byteArrayOf(1, 2, 3))
        esperaErrorParche {
            AplicadorParche.aplicar(origen, corto,
                File(tmp.root, "o1"), 3, {}, { false })
        }
        val magia = archivo("magia.bsdiff",
            ByteArray(64) { 0x41 })
        esperaErrorParche {
            AplicadorParche.aplicar(origen, magia,
                File(tmp.root, "o2"), 3, {}, { false })
        }
    }

    @Test
    fun hostil_tamanoDestinoDistintoNoEscribe() {
        val origen = archivo("viejo.bin", byteArrayOf(10, 20))
        val parche = archivo("p.bsdiff", construirParche(
            listOf(Triple(2L, 0L, 0L)),
            byteArrayOf(1, 1), ByteArray(0), newSize = 2))
        val destino = File(tmp.root, "nuevo.bin")
        val e = esperaErrorParche {
            AplicadorParche.aplicar(origen, parche, destino, 999,
                {}, { false })
        }
        assertEquals("parche_tamano_destino", e.message)
        assertFalse("no se escribe ni un byte", destino.exists())
    }

    @Test
    fun hostil_controlFueraDeRango() {
        val origen = archivo("viejo.bin", byteArrayOf(10, 20))
        // x=100 con newSize=2: el triple se sale del destino.
        val parche = archivo("p.bsdiff", construirParche(
            listOf(Triple(100L, 0L, 0L)),
            ByteArray(100), ByteArray(0), newSize = 2))
        esperaErrorParche {
            AplicadorParche.aplicar(origen, parche,
                File(tmp.root, "nuevo.bin"), 2, {}, { false })
        }
        // Salto que desborda Long.
        val parche2 = archivo("p2.bsdiff", construirParche(
            listOf(Triple(1L, 0L, Long.MAX_VALUE),
                Triple(1L, 0L, Long.MAX_VALUE)),
            byteArrayOf(0, 0), ByteArray(0), newSize = 2))
        esperaErrorParche {
            AplicadorParche.aplicar(origen, parche2,
                File(tmp.root, "nuevo2.bin"), 2, {}, { false })
        }
    }

    @Test
    fun hostil_bzip2Corrupto() {
        val origen = archivo("viejo.bin", byteArrayOf(10, 20))
        val bueno = construirParche(
            listOf(Triple(2L, 0L, 0L)),
            byteArrayOf(1, 1), ByteArray(0), newSize = 2)
        // Corromper el bloque de control (tras la cabecera).
        val malo = bueno.copyOf()
        for (i in 40 until minOf(56, malo.size)) {
            malo[i] = (malo[i].toInt() xor 0xFF).toByte()
        }
        val parche = archivo("p.bsdiff", malo)
        esperaErrorParche {
            AplicadorParche.aplicar(origen, parche,
                File(tmp.root, "nuevo.bin"), 2, {}, { false })
        }
    }

    @Test
    fun cancelacionCooperativa() {
        val origen = archivo("viejo.bin", ByteArray(100) { 1 })
        val parche = archivo("p.bsdiff", construirParche(
            listOf(Triple(100L, 0L, 0L)),
            ByteArray(100), ByteArray(0), newSize = 100))
        try {
            AplicadorParche.aplicar(origen, parche,
                File(tmp.root, "nuevo.bin"), 100, {}, { true })
            fail("Se esperaba Cancelada")
        } catch (e: AplicadorParche.Cancelada) {
            // Esperado: la cancelación es un resultado,
            // no un error del parche.
        }
    }

    @Test
    fun progresoEsFraccionCreciente() {
        val origen = archivo("viejo.bin", ByteArray(10) { 3 })
        val parche = archivo("p.bsdiff", construirParche(
            listOf(Triple(5L, 0L, 0L), Triple(5L, 0L, 0L)),
            ByteArray(10), ByteArray(0), newSize = 10))
        val vistos = mutableListOf<Double>()
        AplicadorParche.aplicar(origen, parche,
            File(tmp.root, "nuevo.bin"), 10,
            alProgreso = { vistos.add(it) }, cancelada = { false })
        assertTrue(vistos.isNotEmpty())
        assertEquals(0.5, vistos.first(), 0.001)
        assertEquals(1.0, vistos.last(), 0.001)
    }
}
