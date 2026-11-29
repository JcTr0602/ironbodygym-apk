package com.ironbodygym.ironbody_gym

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

// Tests JVM de la lógica pura de CrashNativa (el parseo
// de la pila de Dart): sin Context ni Firebase — lo que
// necesita el SDK real queda para el banco, como en
// Clientes.
class CrashNativaTest {

    @Test
    fun parsearPilaDartReconstruyeMarcos() {
        val pila = """
            #0      SyncService.empujarOps (package:ironbody_gym/sync.dart:612:20)
            #1      main (package:ironbody_gym/main.dart:56:3)
        """.trimIndent()
        val marcos = CrashNativa.parsearPilaDart(pila)
        assertEquals(2, marcos.size)
        assertEquals("SyncService", marcos[0].className)
        assertEquals("empujarOps", marcos[0].methodName)
        assertEquals("sync.dart", marcos[0].fileName)
        assertEquals(612, marcos[0].lineNumber)
        assertEquals("main", marcos[1].methodName)
    }

    @Test
    fun parsearPilaDartConservaLoIrreconocible() {
        val marcos = CrashNativa.parsearPilaDart(
            "una línea rara sin formato")
        assertEquals(1, marcos.size)
        assertEquals("una línea rara sin formato", marcos[0].methodName)
        assertTrue(CrashNativa.parsearPilaDart("").isEmpty())
        assertTrue(CrashNativa.parsearPilaDart("   ").isEmpty())
    }
}
