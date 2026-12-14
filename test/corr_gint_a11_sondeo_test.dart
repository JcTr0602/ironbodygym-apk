/// CORR-GINT A-11 (G-INT-13, adjudicación del pase Neon
/// de integración de Gestión): el sondeo diferido de
/// fotos consume los pendientes que su _syncOpStatus
/// enciende.
///
/// _syncOpStatus aplica estados de todas las ops
/// 'enviada' (no solo las de foto): un rechazo confirmado
/// ahí encendía el pull protegido o un refresco
/// sin-escritura que nadie consumía hasta un ciclo
/// posterior. Contrato de fuente: la sonda espeja al
/// barrido diferido de SYNC-1 A-02.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('la sonda consume pull protegido y refresco tras '
      '_syncOpStatus, como el barrido de A-02', () {
    final sync = File('lib/sync.dart').readAsStringSync();

    String cuerpoDe(String firma, int ventana) {
      final i = sync.indexOf(firma);
      expect(i, isNonNegative, reason: 'no se encontró $firma');
      return sync.substring(i, i + ventana);
    }

    final sonda = cuerpoDe('Future<void> _sondeoFotoDiferido()', 800);
    final iStatus = sonda.indexOf('await _syncOpStatus();');
    // 1.49 (A1-10·a): la pareja protegido→refresco se
    // unificó en _drenarProtegidoYRefresco (antes copiada
    // en 6 sitios): la sonda la consume tras aplicar los
    // estados, dentro del mismo candado — y el helper
    // conserva el orden pull protegido → refresco.
    final iDrenar = sonda.indexOf('await _drenarProtegidoYRefresco();');
    expect(iStatus, isNonNegative);
    expect(iDrenar, greaterThan(iStatus),
        reason: 'el drenado (pull protegido + refresco) se '
            'consume tras aplicar los estados, dentro del '
            'mismo candado');
    final drenar = cuerpoDe('Future<void> _drenarProtegidoYRefresco(', 500);
    expect(
        drenar.indexOf('await _pullSiProtegidoPendiente();'),
        lessThan(drenar
            .indexOf('await _refrescarClientesSinEscrituraPendientes();')),
        reason: 'el helper drena en el orden de siempre: '
            'pull protegido y después refresco');

    // El espejo de referencia (A-02) sigue intacto.
    // INT-G41-FINAL (contrato desplazado por G41 A4): el
    // barrido ahora devuelve su saldo (Future<bool>) para
    // que la cadena de rearmes decida si sigue; el espejo
    // A-02 no cambia: tras barrer consume el mismo
    // drenado unificado dentro del mismo candado.
    final barrido =
        cuerpoDe('Future<bool> _barridoDiferidoConfirmacion()', 500);
    expect(barrido.contains('await _drenarProtegidoYRefresco();'),
        isTrue);
  });
}
