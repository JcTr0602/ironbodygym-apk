/// SYNC-1 B-07 (auditoría Neon 4, CONFIRMADA en hechos;
/// solo las 2 correcciones de riesgo bajo):
///  · (1) _seguirArranque esperaba `VersionApp.leer()`
///    SOLO para una línea de AppLog, pese a que main ya
///    llamó a precargar() y leer() comparte el futuro
///    cacheado. Ahora la línea usa enCache si ya está y, si
///    no, se anota cuando la lectura aterrice (unawaited):
///    el arranque no se para por un dato forense.
///  · (2) EscaleraPaginas.maxMsRapida 1500 → 3000: en la
///    red real del campo una página sana aterriza a menudo
///    entre 1,5 y 3 s, y con el techo viejo la escalera no
///    subía nunca (todo pull a 100 filas/página). La caída
///    ante fallo sigue al piso a la primera.
/// NO se toca (documentado en el informe): los scopes de
/// solo lectura corriendo _doPush completo (diseño
/// deliberado) ni el pull protegido bajando todo pese a
/// existir la RPC por cliente (cambio de diseño).
///
/// Cobertura: unidad de la escalera a ambos lados del
/// techo nuevo + contrato de fuente del arranque. Los
/// pines viejos de test/sync_pasos3_4_test.dart se
/// re-fijaron al techo nuevo con nota SYNC-1 B-07.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/sync.dart';

void main() {
  group('B-07 · escalera con el techo de 3 s (unidad)', () {
    test('una página sana de 2 s ahora SÍ sube (antes no)', () {
      final e = EscaleraPaginas();
      e.exito(9000, 2000);
      expect(e.limite, 250,
          reason: 'con el techo de 1,5 s esta página sana '
              'de campo no subía nunca');
      e.exito(50000, 2900);
      expect(e.limite, 500);
    });

    test('una página de 3,5 s no sube; el fallo sigue '
        'cayendo al piso', () {
      final e = EscaleraPaginas();
      e.exito(9000, 3500);
      expect(e.limite, 100);
      e.exito(9000, 1000);
      expect(e.limite, 250);
      e.fallo();
      expect(e.limite, 100);
    });

    test('la constante es la adjudicada', () {
      expect(EscaleraPaginas.maxMsRapida, 3000);
    });
  });

  group('B-07 · contrato de fuente (main.dart)', () {
    test('el arranque no espera la versión para el '
        'registro', () {
      final main = File('lib/main.dart').readAsStringSync();
      final i = main.indexOf('Future<void> _seguirArranque()');
      expect(i, isNonNegative);
      final cuerpo = main.substring(i, i + 1400);
      expect(cuerpo, isNot(contains('await VersionApp.leer()')),
          reason: 'el arranque volvió a esperar un dato '
              'que solo alimenta el registro');
      expect(cuerpo, contains('VersionApp.enCache'));
      expect(cuerpo, contains('unawaited(VersionApp.leer()'));
    });
  });
}
