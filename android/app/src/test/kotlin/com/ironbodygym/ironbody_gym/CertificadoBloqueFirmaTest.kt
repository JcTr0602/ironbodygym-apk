package com.ironbodygym.ironbody_gym

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File

// CURA · incidente del parche 113 (2026-12-16/17): el
// lector del bloque de firma (capa de fondo de la
// verificación) contra los APK REALES del incidente.
//
// Las rutas llegan por variables de entorno para no
// acoplar el repo a la carpeta de cierres; sin ellas, la
// prueba se salta (en CI no hay APK de release). En el
// escritorio de la casa:
//   G151_APK112  gestion-1.50.0+112.apk (cierre 1.50)
//   G151_APK113  gestion-1.51.0+113.apk (cierre 1.51)
//   G151_APK113R reconstruida_verificacion_113.apk
//   G151_APKOTRO el 112 re-firmado con OTRA llave
//     (harness del incidente; huella 75331948…)
class CertificadoBloqueFirmaTest {

    private fun apk(env: String): File {
        val ruta = System.getenv(env)
        assumeTrue("sin $env: se omite", !ruta.isNullOrBlank())
        val f = File(ruta!!)
        assumeTrue("no existe $ruta", f.isFile)
        return f
    }

    @Test
    fun el113RealDaLaHuellaDeLaCasa() {
        assertEquals(
            "5fa468508615f7f90f05b3777f25577bfa8480d2b7ef8ab97e7d2329973a2994",
            CertificadoBloqueFirma.sha256PrimerFirmante(apk("G151_APK113")),
        )
    }

    @Test
    fun el112RealDaLaMismaHuella() {
        assertEquals(
            "5fa468508615f7f90f05b3777f25577bfa8480d2b7ef8ab97e7d2329973a2994",
            CertificadoBloqueFirma.sha256PrimerFirmante(apk("G151_APK112")),
        )
    }

    @Test
    fun laReconstruidaPorElParcheDaLaMismaHuella() {
        assertEquals(
            "5fa468508615f7f90f05b3777f25577bfa8480d2b7ef8ab97e7d2329973a2994",
            CertificadoBloqueFirma.sha256PrimerFirmante(apk("G151_APK113R")),
        )
    }

    @Test
    fun negativoLaOtraLlaveDaSuPropiaHuella() {
        // El negativo de la cura: un APK firmado con otra
        // llave NO da la huella de la casa — da la suya, y
        // el verificador (Dart) lo rechaza al compararla.
        assertEquals(
            "75331948356c4449667565549192e135adec3bff6d7d569719bd3f0a2274e2a7",
            CertificadoBloqueFirma.sha256PrimerFirmante(apk("G151_APKOTRO")),
        )
    }

    @Test
    fun unArchivoQueNoEsApkDaNull() {
        val tmp = File.createTempFile("noapk", ".bin")
        try {
            tmp.writeBytes(ByteArray(4096) { (it % 251).toByte() })
            assertNull(CertificadoBloqueFirma.sha256PrimerFirmante(tmp))
        } finally {
            tmp.delete()
        }
    }

    @Test
    fun unApkTruncadoDaNull() {
        val real = apk("G151_APK113")
        val tmp = File.createTempFile("truncado", ".apk")
        try {
            real.inputStream().use { inp ->
                tmp.outputStream().use { out ->
                    val buf = ByteArray(1 shl 20)
                    var quedan = 60_000_000L
                    while (quedan > 0) {
                        val n = inp.read(buf, 0, minOf(buf.size.toLong(), quedan).toInt())
                        if (n < 0) break
                        out.write(buf, 0, n)
                        quedan -= n
                    }
                }
            }
            assertNull(CertificadoBloqueFirma.sha256PrimerFirmante(tmp))
        } finally {
            tmp.delete()
        }
    }
}
