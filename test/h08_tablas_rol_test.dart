/// Tests de H-08 (1.23, espejo por rol) — parte pura:
/// - tablas activas por rol: 43 admin / 30 entrenador (las 13
///   del Grupo 1 resuelto fuera — la 1.38 suma la gemela USD
///   de entregas al Grupo 1; nomina_bonos NO es Grupo 1).
///   Eran 39/28 hasta la 1.28; la 1.29 (Oleada 4, FB-09) suma
///   solicitudes_relleno, que baja a AMBOS roles; y el ajuste
///   H-02 de Argón al código de la 1.29 saca 'gastos' del
///   Grupo 1: desde D-A1 su corte es por fila (Grupo 2), así
///   que el entrenador pasa de 29 a 30 tablas. La Congelación
///   0.5 suma cliente_congelaciones SOLO al dueño (Grupo 1):
///   el dueño pasa de 41 a 42 y el entrenador se queda en 30.
/// - D-01 (cierre 1.23): servicio_pomos NO es Grupo 1 — la
///   fila del pomo es operativa para vender dosis; el conteo
///   se oculta vía servicio_lotes, que sí sigue prohibida.
/// - la intersección en LocalDb.tablasConWatermarkParaRol.
/// - SyncScope.resolver intersectado con el rol.
/// - la guarda anti-espejo-vacío de clientes/suplementos.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';

void main() {
  group('H-08: tablas activas por rol', () {
    test('admin/dueño: las 43 (42 + la gemela USD)', () {
      // 1.30 (D2, GEN-10): el pull suma el espejo solo-dueño
      // avisos_vistos (40 → 41 tablas activas para el dueño).
      // Congelación 0.5: el pull suma el espejo solo-dueño
      // cliente_congelaciones (41 → 42); los motivos pueden
      // traer datos de salud y NO bajan al staff.
      // 1.38 (ARGON-USD-APP): el pull suma la gemela
      // espejo_entregas_efectivo_usd (42 → 43), también
      // solo-dueño (ver el Grupo 1 abajo).
      final t = SyncEngine.tablasEspejoActivasParaRol(true);
      expect(t.length, 43);
      expect(t, contains('espejo_entregas_efectivo_usd'));
      expect(t, SyncEngine.tablasEspejo);
      expect(t, contains('solicitudes_relleno'));
      expect(t, contains('avisos_vistos'));
      expect(t, contains('cliente_congelaciones'));
    });

    test('el Grupo 1 resuelto es exactamente el de la decisión', () {
      expect(LocalDb.tablasProhibidasEntrenador, {
        'servicio_lotes',
        'servicio_compras',
        'suplemento_ajustes',
        'espejo_entregas_efectivo',
        // 1.38 (ARGON-USD-APP): la gemela USD del libro de
        // entregas es solo-dueño como la CUP (su RLS en el
        // servidor es h08_solo_dueno): el entrenador no la
        // descarga.
        'espejo_entregas_efectivo_usd',
        'diferencias_caja',
        'espejo_tarifas_especiales',
        'espejo_recordatorio_config',
        'turnos_apertura',
        'turnos_cierre',
        'espejo_gympedia_borradores',
        // 1.30 (D2, GEN-10): los vistos de avisos son
        // solo-dueño por decisión de la oleada.
        'avisos_vistos',
        // Congelación 0.5: las congelaciones (con su motivo)
        // son solo-dueño; el staff solo ve la ventana vigente
        // por la RPC congelacion_vigente_staff, sin motivo.
        'cliente_congelaciones',
      });
      expect(LocalDb.tablasProhibidasEntrenador.length, 13);
    });

    test('entrenador: 43 − 13 = 30, sin ninguna del Grupo 1', () {
      final t = SyncEngine.tablasEspejoActivasParaRol(false);
      expect(t.length, 30);
      // FB-09: sus propias solicitudes SÍ le bajan.
      expect(t, contains('solicitudes_relleno'));
      for (final g1 in LocalDb.tablasProhibidasEntrenador) {
        expect(t.contains(g1), isFalse, reason: g1);
      }
    });

    test('D-01: servicio_pomos SÍ baja al entrenador (fila '
        'operativa); el conteo sigue oculto vía servicio_lotes',
        () {
      expect(LocalDb.tablasProhibidasEntrenador.contains('servicio_pomos'),
          isFalse);
      expect(SyncEngine.tablasEspejoActivasParaRol(false),
          contains('servicio_pomos'));
      expect(LocalDb.tablasProhibidasEntrenador.contains('servicio_lotes'),
          isTrue);
      expect(SyncEngine.tablasEspejoActivasParaRol(false)
          .contains('servicio_lotes'), isFalse);
      // Y su watermark entra en el mínimo del entrenador.
      expect(LocalDb.tablasConWatermarkParaRol(false),
          contains('servicio_pomos'));
      expect(LocalDb.tablasConWatermarkParaRol(false)
          .contains('servicio_lotes'), isFalse);
    });

    test('nomina_bonos NO es Grupo 1: el entrenador sí la pide', () {
      // Su corte es por fila en el servidor (Grupo 2); la
      // pantalla Mi Nómina del entrenador lee esta tabla.
      expect(LocalDb.tablasProhibidasEntrenador.contains('nomina_bonos'),
          isFalse);
      expect(SyncEngine.tablasEspejoActivasParaRol(false),
          contains('nomina_bonos'));
    });

    test('gastos NO es Grupo 1 (H-02 de Argón a la 1.29): el '
        'entrenador sí la pide, recortada por fila', () {
      // Desde D-A1 el corte de gastos es POR FILA en el
      // servidor (policy h08_propias) + el predicado único de
      // la app: es Grupo 2, como nomina_bonos. Si volviera a
      // la lista, el entrenador ni siquiera descargaría su
      // espejo y sus gastos sincronizados desaparecerían de
      // su vista (solo quedaría su cola).
      expect(LocalDb.tablasProhibidasEntrenador.contains('gastos'),
          isFalse);
      expect(SyncEngine.tablasEspejoActivasParaRol(false),
          contains('gastos'));
      // Y su watermark entra en el mínimo del entrenador.
      expect(LocalDb.tablasConWatermarkParaRol(false),
          contains('gastos'));
    });
  });

  group('H-08: watermarks por rol', () {
    test('admin: la lista histórica intacta', () {
      expect(LocalDb.tablasConWatermarkParaRol(true),
          LocalDb.tablasConWatermark);
    });

    test('entrenador: fuera el Grupo 1 que lleva watermark (11)', () {
      final admin = LocalDb.tablasConWatermarkParaRol(true);
      final ent = LocalDb.tablasConWatermarkParaRol(false);
      for (final t in ent) {
        expect(LocalDb.tablasProhibidasEntrenador.contains(t), isFalse,
            reason: t);
      }
      // 11 de las 13 del Grupo 1 están en tablasConWatermark
      // (GEN-10 suma avisos_vistos, que sí lleva watermark);
      // espejo_gympedia_borradores está exenta de antemano y
      // cliente_congelaciones también (secuencia propia: no
      // entra en tablasConWatermark).
      // (Hasta el ajuste H-02 eran 10 de 11: 'gastos' salió
      // del Grupo 1 y su watermark ya cuenta para el
      // entrenador, como el de nomina_bonos.)
      // 1.38 (ARGON-USD-APP): la gemela USD entra en el
      // Grupo 1 Y en tablasConWatermark (cursor propio):
      // la diferencia pasa de 10 a 11.
      expect(admin.length - ent.length, 11);
      expect(ent, contains('nomina_bonos'));
      expect(ent, contains('gastos'));
      expect(ent, contains('clientes'));
    });
  });

  group('H-08: SyncScope.resolver por rol', () {
    test('sin rol informado: comportamiento histórico', () {
      expect(SyncScope.resolver('servicios'),
          containsAll(['servicio_lotes', 'servicio_compras', 'servicio_pomos']));
    });

    test('entrenador: el scope pierde el Grupo 1 y conserva el resto', () {
      final ent = SyncScope.resolver('servicios', esAdmin: false);
      expect(ent.contains('servicio_lotes'), isFalse);
      expect(ent.contains('servicio_compras'), isFalse);
      // D-01: el pomo operativo SÍ entra en el scope del
      // entrenador (la venta de dosis lo lee localmente).
      expect(ent.contains('servicio_pomos'), isTrue);
      expect(ent, contains('servicio_ventas'));
      expect(ent, contains('servicio_botes'));
    });

    test('admin: el scope completo', () {
      expect(SyncScope.resolver('servicios', esAdmin: true),
          SyncScope.resolver('servicios'));
    });

    test('scope «gastos»: resuelve para AMBOS roles (H-02)', () {
      // Antes de H-02 el scope del entrenador salía vacío
      // ('gastos' era Grupo 1). Al pasar a Grupo 2, el
      // alcance lo pide y el SERVIDOR recorta por fila. El
      // vaciado por rol de tablas que SÍ son Grupo 1 queda
      // cubierto por el scope «servicios» de arriba.
      expect(SyncScope.resolver('gastos', esAdmin: false), ['gastos']);
      expect(SyncScope.resolver('gastos', esAdmin: true), ['gastos']);
    });
  });

  group('H-08: guarda anti-espejo-vacío', () {
    test('clientes/suplementos vacíos contra >10 locales: prohibida', () {
      expect(
          SyncEngine.purgaVacioProhibidaH08(
              tabla: 'clientes', idsVistos: 0, filasLocales: 11),
          isTrue);
      expect(
          SyncEngine.purgaVacioProhibidaH08(
              tabla: 'suplementos', idsVistos: 0, filasLocales: 160),
          isTrue);
    });

    test('no se dispara fuera de los casos exactos', () {
      // 10 filas no son «sustancia» suficiente.
      expect(
          SyncEngine.purgaVacioProhibidaH08(
              tabla: 'clientes', idsVistos: 0, filasLocales: 10),
          isFalse);
      // El servidor SÍ vio filas: no es el caso vacío.
      expect(
          SyncEngine.purgaVacioProhibidaH08(
              tabla: 'clientes', idsVistos: 3, filasLocales: 50),
          isFalse);
      // Otras tablas no entran en esta guarda.
      expect(
          SyncEngine.purgaVacioProhibidaH08(
              tabla: 'pagos', idsVistos: 0, filasLocales: 50),
          isFalse);
      // Sin filas locales no hay nada que proteger.
      expect(
          SyncEngine.purgaVacioProhibidaH08(
              tabla: 'clientes', idsVistos: 0, filasLocales: 0),
          isFalse);
    });
  });
}
