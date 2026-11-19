/// Yunque de cambios 1.36 · C3-01/C3-02/C3-03 — la op
/// `regalar_mes` (Mes de cortesía) debe vivir en TODOS los
/// registros donde vive su gemela `regalar_mes_cumpleanos`:
///
/// - C3-01: los conjuntos de reversión del reflejo optimista
///   (`_tiposMutacionClienteExistente` en sync.dart y el
///   conjunto que fuerza `forzar_redescarga_clientes` en
///   localdb.dart). Sin ellos, si el servidor rechaza la
///   cortesía, el `pagado_hasta` pintado en la ficha no se
///   revierte (clase AT-04 documentada en el propio código).
/// - C3-02: el flujo de la ficha repite en profundidad la
///   guarda de la fila (Casa / eliminado), no solo `isOwner`.
/// - C3-03: la superficie de auditoría/actividad describe la
///   op con su nombre (tipos sensibles + descripciones), no
///   con el default genérico.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _src(String p) => File(p).readAsStringSync();

void main() {
  group('C3-01 · regalar_mes en los conjuntos de reversión', () {
    test('sync.dart: _tiposMutacionClienteExistente la incluye',
        () {
      final s = _src('lib/sync.dart');
      final i = s.indexOf('_tiposMutacionClienteExistente = {');
      expect(i, greaterThanOrEqualTo(0));
      final bloque = s.substring(i, s.indexOf('};', i));
      expect(bloque, contains("'regalar_mes',"),
          reason: 'sin la entrada, el reflejo optimista de la '
              'cortesía rechazada no se revierte');
      expect(bloque, contains("'regalar_mes_cumpleanos',"));
    });

    test('localdb.dart: el conjunto de forzar_redescarga_clientes '
        'la incluye', () {
      final s = _src('lib/localdb.dart');
      final i = s.indexOf("'regalar_mes_cumpleanos',",
          s.indexOf('forzar_redescarga_clientes'));
      expect(i, greaterThanOrEqualTo(0));
      final ventana = s.substring(i - 500, i + 100);
      expect(ventana, contains("'regalar_mes',"),
          reason: 'la gemela está en el conjunto y regalar_mes '
              'no: al morir la op no se fuerza la re-descarga '
              'del cliente');
    });
  });

  group('C3-02 · guarda en profundidad del flujo de cortesía', () {
    test('ficha.dart: _regalarMesCortesiaFlujo revalida Casa y '
        'eliminado, no solo isOwner', () {
      final s = _src('lib/ui/ficha.dart');
      final i = s.indexOf('_regalarMesCortesiaFlujo() async');
      expect(i, greaterThanOrEqualTo(0));
      final cuerpo = s.substring(i, i + 1200);
      expect(cuerpo, contains('cuentaCasaDe'),
          reason: 'la Casa no es destino de cortesía aunque '
              'una UI vieja invocara el flujo');
      expect(cuerpo, contains('esEliminadoDe'));
    });
  });

  group('C3-03 · la op se describe con su nombre', () {
    test('auditoria.dart: tiposOpSensibles y las dos '
        'descripciones conocen regalar_mes', () {
      final s = _src('lib/ui/auditoria.dart');
      final i = s.indexOf('tiposOpSensibles = <String>{');
      expect(i, greaterThanOrEqualTo(0));
      final bloque = s.substring(i, s.indexOf('};', i));
      expect(bloque, contains("'regalar_mes',"));
      final casos =
          "case 'regalar_mes':".allMatches(s).length;
      expect(casos, greaterThanOrEqualTo(2),
          reason: 'descripcionOp y la descripción corta deben '
              'nombrar la cortesía, no caer al default');
    });

    test('actividad.dart: la etiqueta conoce regalar_mes', () {
      final s = _src('lib/ui/actividad.dart');
      expect(s, contains("case 'regalar_mes':"));
    });
  });
}
