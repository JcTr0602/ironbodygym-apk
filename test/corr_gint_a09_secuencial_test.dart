/// CORR-GINT A-9 (G-INT-10, adjudicación del pase Neon de
/// integración de Gestión): la vuelta a primer plano
/// encadena push y pull en UN disparo secuencial.
///
/// Lanzados como dos unawaited por separado, ambos leían
/// en local y pedían push()/pull() a la vez: competían
/// por el _conLock del motor y el segundo devolvía «en
/// curso», perdiendo su oportunidad inmediata. Contrato
/// de fuente sobre _alVolverPrimerPlano.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('la vuelta encadena push → pull en un solo '
      'unawaited secuencial', () {
    final main = File('lib/main.dart').readAsStringSync();
    final i = main.indexOf('Future<void> _alVolverPrimerPlano()');
    expect(i, isNonNegative);
    final cuerpo = main.substring(i, i + 2600);
    // Un solo disparo que ESPERA el push antes del pull.
    expect(cuerpo.contains('await _pushSiReclamablesAlVolver();'),
        isTrue);
    expect(cuerpo.contains('await _pullSiBajadaViejaAlVolver();'),
        isTrue);
    expect(
        cuerpo.indexOf('await _pushSiReclamablesAlVolver();') <
            cuerpo.indexOf('await _pullSiBajadaViejaAlVolver();'),
        isTrue,
        reason: 'el orden es push primero, pull después');
    // Y ya no existen los dos disparos sueltos en la vuelta.
    expect(cuerpo.contains('unawaited(_pushSiReclamablesAlVolver())'),
        isFalse);
    expect(cuerpo.contains('unawaited(_pullSiBajadaViejaAlVolver())'),
        isFalse);
  });
}
