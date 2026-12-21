// 20×20 · Tramo 4 · Grupos 9 y 10: M04-02 (espera de
// permisos) y S10 m014a-01 (abrir turno sin usuarios,
// decisión divergente de Jc). Pines de fuente.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('M04-02 · la espera de permisos baja a ~4 s', () {
    final s = File('lib/permisos_entrenador.dart').readAsStringSync();

    test('la RPC de permisos corta a los 4 s, no a los 12', () {
      final i = s.indexOf("rpc('obtener_mis_permisos')");
      final tramo = s.substring(i, i + 200);
      expect(tramo, contains('Duration(seconds: 4)'));
      expect(tramo.contains('Duration(seconds: 12)'), isFalse);
    });

    test('el refresco al volver a la app sigue vivo', () {
      final home = File('lib/ui/home.dart').readAsStringSync();
      expect(home, contains('didChangeAppLifecycleState'));
      expect(home, contains('_verificarPermisos();'));
    });
  });

  group('S10 m014a-01 · abrir con la caché, turno no verificado', () {
    final s = File('lib/ui/turno_abrir.dart').readAsStringSync();
    final hub = File('lib/ui/hub_turnos.dart').readAsStringSync();

    test('la apertura permite la caché y la estricta sigue por defecto',
        () {
      expect(s.contains('{bool permitirCache = false}'), isTrue);
      expect(s, contains('otrosEntrenadores(permitirCache: true)'));
      expect(s, contains('_suplentesCacheProceso'));
      expect(s, contains('bool get suplentesDesdeCache'));
    });

    test('la apertura degradada se confirma y marca el turno', () {
      expect(s, contains('Abrir sin comprobar la suplencia'));
      expect(s, contains('marcarTurnoNoVerificado(turnoId)'));
      expect(s.contains('turno_no_verificado:'), isTrue);
    });

    test('el hub enseña la marca en «Mi turno»', () {
      expect(hub, contains('turnoMarcadoNoVerificado'));
      expect(hub, contains('_miTurnoNoVerificado'));
      expect(hub, contains('Suplencia sin verificar'));
    });

    test('remarcar y la suplencia del hub siguen estrictas (SL-11)',
        () {
      // marcarCubreA no pasa permitirCache: la lectura
      // fallida sigue subiendo como error.
      final i = s.indexOf('marcarCubreA');
      final tramo = s.substring(i, i + 700);
      expect(tramo, contains('await otrosEntrenadores();'));
    });
  });
}
