// 1.47 · G147-06…09 — limpieza de Ajustes según la
// auditoría AUDITORIA_AJUSTES.md (AJ-01…AJ-07).
//
// Guardas de fuente + índice: la puerta única de
// actualización, la puerta única de novedades, la
// bitácora condensada y el renombre «Usuario». La
// discrepancia AJ-06 (Modo Sol) queda fijada también:
// la auditoría decía que no tenía puerta viva y el
// código dice lo contrario (el sol de la cabecera,
// marco.dart) — el Modo Sol NO se retira.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/ajustes.dart';

void main() {
  final ajustes =
      File('lib/ui/ajustes.dart').readAsStringSync();
  final novedades =
      File('lib/novedades.dart').readAsStringSync();
  final marco = File('lib/ui/marco.dart').readAsStringSync();

  group('G147-06 · puerta única de actualización (AJ-01)', () {
    test('el chequeo legado contra GitHub no existe', () {
      expect(ajustes, isNot(contains('api.github.com')));
      expect(ajustes, isNot(contains('_buscarActualizaciones')));
      expect(ajustes, isNot(contains('enlace directo')));
    });
    test('«Versión» es dato: sin spinner ni subtítulo de '
        'búsqueda', () {
      expect(ajustes, isNot(contains('_buscandoUpdate')));
      expect(ajustes,
          isNot(contains('Toca para buscar actualizaciones')));
    });
    test('la única puerta sigue siendo «Actualización»', () {
      expect(ajustes, contains('abrirActualizarApp'));
      expect(titulosPorSeccionAjustes['Acerca de'],
          containsAll(['Versión', 'Actualización']));
    });
  });

  group('G147-07 · puerta única de novedades (AJ-02)', () {
    test('una sola fila «Novedades» con historial dentro', () {
      expect(titulosPorSeccionAjustes['Acerca de'],
          contains('Novedades'));
      expect(ajustes, contains('conHistorial: true'));
      expect(novedades,
          contains('Ver el historial completo'));
    });
    test('el diálogo «Lo nuevo» propio de Ajustes salió', () {
      expect(ajustes, isNot(contains('_verNovedades')));
    });
  });

  group('G147-08 · bitácora en una fila (AJ-04)', () {
    test('la hoja concentra las cuatro acciones', () {
      expect(ajustes, contains('_abrirHojaBitacora'));
      expect(ajustes, contains("titulo: 'Bitácora'"));
      // Las filas permanentes viejas no se pintan: los
      // títulos de acción viven solo en la hoja (ListTile).
      expect('ListTile'.allMatches(ajustes).length,
          greaterThanOrEqualTo(4));
    });
    test('el índice de Diagnóstico abre con «Bitácora»', () {
      expect(titulosPorSeccionAjustes['Diagnóstico']!.first,
          'Bitácora');
    });
  });

  group('G147-09 · pulido (AJ-05 y AJ-07; AJ-06 refutado)',
      () {
    test('«Cuenta» pasa a «Usuario» en fila e índice', () {
      expect(ajustes, contains("titulo: 'Usuario'"));
      expect(titulosPorSeccionAjustes['Perfil'],
          contains('Usuario'));
      expect(titulosPorSeccionAjustes['Perfil'],
          isNot(contains('Cuenta')));
    });
    test('la bitácora ya no comparte icono con Reportar '
        'problema', () {
      expect(ajustes, contains('Icons.receipt_long_rounded'));
    });
    test('AJ-06 REFUTADO contra el código vivo: el Modo '
        'Sol tiene puerta viva en la cabecera y se queda',
        () {
      expect(marco, contains('_interruptorSol(context)'));
      expect(marco, contains('ThemeController.setModoSol'));
    });
  });
}
