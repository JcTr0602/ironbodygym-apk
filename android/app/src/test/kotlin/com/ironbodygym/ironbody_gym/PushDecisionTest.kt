package com.ironbodygym.ironbody_gym

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

// C-18 (G-INT-14): la lógica pura del receptor push que
// quedaba sin cubrir en JVM — la decisión de pintado de
// onMessageReceived (extraída a DecisionPush), la
// vigencia por TTL del registro de vistos y el contrato
// de claves del gobierno nativo. Lo que necesita
// Context/SharedPreferences de verdad queda para el
// banco, como en el resto de la casa.
class PushDecisionTest {

    @Test
    fun debePintarSoloSinNingunaGuardaEnContra() {
        assertTrue(
            DecisionPush.debePintar(
                yaEntregado = false,
                entidadVista = false,
                suenaFamilia = true,
                puedePublicar = true,
            )
        )
    }

    @Test
    fun debePintarRechazaCadaGuardaPorSeparado() {
        // La misma revisión ya entregada: no se repinta.
        assertTrue(
            !DecisionPush.debePintar(
                yaEntregado = true,
                entidadVista = false,
                suenaFamilia = true,
                puedePublicar = true,
            )
        )
        // La entidad ya vista en la app: no se repinta.
        assertTrue(
            !DecisionPush.debePintar(
                yaEntregado = false,
                entidadVista = true,
                suenaFamilia = true,
                puedePublicar = true,
            )
        )
        // La familia callada en el gobierno: fuera no suena.
        assertTrue(
            !DecisionPush.debePintar(
                yaEntregado = false,
                entidadVista = false,
                suenaFamilia = false,
                puedePublicar = true,
            )
        )
        // Sin permiso o con el canal apagado: no se publica.
        assertTrue(
            !DecisionPush.debePintar(
                yaEntregado = false,
                entidadVista = false,
                suenaFamilia = true,
                puedePublicar = false,
            )
        )
    }

    @Test
    fun vigenteRespetaElTtlDe14Dias() {
        val ttl = 14L * 24 * 60 * 60 * 1000
        val ts = 1_000_000_000L
        assertTrue(RegistroPushVistos.vigente(ts, ts))
        assertTrue(RegistroPushVistos.vigente(ts, ts + ttl))
        assertTrue(!RegistroPushVistos.vigente(ts, ts + ttl + 1))
    }

    @Test
    fun gobiernoClaveSuenaYFamiliaUnica() {
        assertEquals(
            "suena_staff",
            GobiernoNativo.claveSuena(GobiernoNativo.FAMILIA_STAFF)
        )
        assertEquals("staff", GobiernoNativo.FAMILIA_STAFF)
    }

    @Test
    fun canalesDelStaffSonLosDelContrato() {
        // Los ids de canal son contrato con los ajustes
        // de Android del parque instalado: no se renombran.
        assertEquals("avisos_staff", CanalesStaff.CANAL_STAFF)
        assertEquals(
            "avisos_staff_urgentes",
            CanalesStaff.CANAL_STAFF_URGENTE
        )
    }
}
