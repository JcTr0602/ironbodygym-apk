/// CORR-GINT A-12 (G-INT-15, adjudicación del pase Neon
/// de integración de Gestión): las dos comprobaciones de
/// manifiesto bajo demanda comparten UN cuerpo.
///
/// Antes cada una traía el suyo y la de Reparar NO
/// capturaba _CicloSinLock: si el candado expiraba a
/// mitad de su pasada, la excepción se propagaba y solo
/// la atrapaba el catch de su llamador en
/// reparar_sync.dart. Ahora el cuerpo único captura en
/// ambas y solo difiere el código de registro. Contrato
/// de fuente (la conducta con candado tomado/libre la
/// cubren corr_sync1_a11 y gsync_gs09a).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('un solo cuerpo: el ayudante captura _CicloSinLock '
      'y ambas vías delegan con su código de log', () {
    final sync = File('lib/sync.dart').readAsStringSync();

    // El ayudante existe una sola vez y concentra el
    // contrato: candado sin diario + captura → -1.
    final defs = 'Future<int> _comprobarManifiestoBajoCandado('
        .allMatches(sync)
        .length;
    expect(defs, 1);
    final i =
        sync.indexOf('Future<int> _comprobarManifiestoBajoCandado(');
    final cuerpo = sync.substring(i, i + 1600);
    expect(cuerpo.contains('_conLock('), isTrue);
    expect(cuerpo.contains('registrarEnDiario: false'), isTrue);
    expect(cuerpo.contains('on _CicloSinLock'), isTrue);
    expect(cuerpo.contains('verificarManifiesto(forzarCompleta: true)'),
        isTrue);

    // Ninguna de las dos vías conserva cuerpo propio con
    // candado: ambas son la delegación de una línea.
    expect(
        sync.contains("comprobarManifiestoAhora() =>\n"
            "      _comprobarManifiestoBajoCandado("
            "'salud_manifiesto_difiere')"),
        isTrue);
    expect(
        sync.contains('comprobarManifiestoParaReparar() =>\n'
            "      _comprobarManifiestoBajoCandado("
            "'reparar_manifiesto_difiere')"),
        isTrue);
  });
}
