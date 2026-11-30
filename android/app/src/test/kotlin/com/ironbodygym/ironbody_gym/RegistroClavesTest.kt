package com.ironbodygym.ironbody_gym

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

// Tests JVM de la lógica pura del registro de push del
// staff: solo las claves y los ids de bandeja — sin
// tocar ninguna clase de Android/Firebase (lo que
// necesita Context queda para el banco, como en
// Clientes).
class RegistroClavesTest {

    @Test
    fun claveExactaSigueElFormatoDelContrato() {
        assertEquals(
            "aviso_12_rev_3",
            RegistroPushVistos.claveExacta("aviso", "12", "3")
        )
    }

    @Test
    fun claveVistaCuelgaDelPrefijoDeEntidad() {
        assertTrue(
            RegistroPushVistos.claveVistaDeEntidad("aviso", "12")
                .startsWith("aviso_12_rev_")
        )
    }

    @Test
    fun canalParaEligePorUrgencia() {
        // G-INT-03: dos canales — el normal no irrumpe y
        // el urgente sí; la elección es por el payload.
        assertEquals(
            CanalesStaff.CANAL_STAFF,
            CanalesStaff.canalPara(false)
        )
        assertEquals(
            CanalesStaff.CANAL_STAFF_URGENTE,
            CanalesStaff.canalPara(true)
        )
        assertTrue(
            CanalesStaff.CANAL_STAFF !=
                CanalesStaff.CANAL_STAFF_URGENTE)
    }

    @Test
    fun idBandejaViveEnSuFranjaYEsEstable() {
        val a = IronBodyMessagingService.idBandejaPush("aviso", "77")
        val b = IronBodyMessagingService.idBandejaPush("aviso", "77")
        assertEquals(a, b)
        assertTrue(a in 45000..49999)
        // Entidades distintas no comparten hueco por
        // accidente dentro de la franja de 5000.
        assertTrue(
            IronBodyMessagingService.idBandejaPush("aviso", "78") != a)
    }
}
