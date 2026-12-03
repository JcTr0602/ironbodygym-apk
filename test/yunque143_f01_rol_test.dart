/// YUNQUE 1.42 → 1.43 · F-01: `_accionUnica` y
/// `_confirmarLote` (lib/ui/invitados.dart) NO re-chequeaban
/// el rol dentro del manejador, a diferencia de sus hermanas
/// `_eliminar` (`if (!isOwner) return;`) y `_ajustarClave`.
/// Las acciones Plus dependían solo de que el botón no se
/// construyera para el entrenador.
///
/// Alcance exacto del re-chequeo: las acciones PLUS
/// (plus_cortesia / plus_quitar — la RPC de lote las declara
/// «solo dueño»). `vida_extender` comparte manejador y es
/// de STAFF por diseño (su celda de la barra de lote se
/// construye para todos y la RPC la declara de staff): un
/// `if (!isOwner) return;` a secas en la entrada habría
/// roto Extender vida para los entrenadores, así que la
/// guarda es por acción, no por manejador.
///
/// Los manejadores son privados y hoy ningún camino de UI
/// los alcanza con sesión de entrenador (eso dice el propio
/// hallazgo): la superficie que se fija es el cuerpo del
/// manejador, con el patrón de contrato de fuente de la casa
/// (cf. g41_recogida_dock).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _cuerpo(String fuente, String firma, String siguiente) {
  final i = fuente.indexOf(firma);
  expect(i, greaterThanOrEqualTo(0), reason: 'existe $firma');
  final j = fuente.indexOf(siguiente, i);
  expect(j, greaterThan(i), reason: 'cierra $firma');
  return fuente.substring(i, j);
}

void main() {
  final fuente = File('lib/ui/invitados.dart').readAsStringSync();

  group('F-01 · re-chequeo de rol dentro del manejador', () {
    test('_accionUnica re-chequea dueño para las acciones Plus '
        'antes de cualquier efecto', () {
      final cuerpo = _cuerpo(fuente, 'Future<void> _accionUnica(',
          'Widget _tarjetaAcciones(InvitadoDetalle d)');
      expect(
          cuerpo,
          contains("accion != 'vida_extender' && "
              '!AuthService().isOwner'),
          reason: 'la guarda de rol vive DENTRO del manejador, '
              'como en _eliminar/_ajustarClave');
      // La guarda va ANTES del primer efecto (el diálogo de
      // lote / partirLote): un return tardío no es re-chequeo.
      final guarda = cuerpo.indexOf('!AuthService().isOwner');
      final efecto = cuerpo.indexOf('partirLote(');
      expect(guarda, lessThan(efecto),
          reason: 'la guarda precede a partirLote');
    });

    test('_confirmarLote re-chequea dueño para las acciones '
        'Plus antes de abrir la hoja', () {
      final cuerpo = _cuerpo(fuente, 'Future<void> _confirmarLote(',
          'Future<void> _confirmarLoteReal(');
      expect(
          cuerpo,
          contains("accion != 'vida_extender' && "
              '!AuthService().isOwner'),
          reason: 'la guarda de rol vive DENTRO del manejador');
      final guarda = cuerpo.indexOf('!AuthService().isOwner');
      final efecto = cuerpo.indexOf('_confirmarLoteReal(');
      expect(guarda, lessThan(efecto),
          reason: 'la guarda precede a la hoja de confirmación');
    });

    test('vida_extender queda fuera de la guarda (es de staff '
        'por diseño, no un hueco)', () {
      // La celda «Extender vida» de la barra de lote se
      // construye SIN puerta de dueño, a diferencia de las
      // celdas Plus (if (esDueno) inmediatos encima).
      final barra = _cuerpo(fuente, "celda(\n                  "
          "Icons.event_available_rounded,", 'Future<void> _confirmarLote(');
      expect(barra, contains("'vida_extender'"));
    });

    test('las hermanas conservan su patrón (referencia)', () {
      expect(fuente,
          contains('if (!AuthService().isOwner) return;'),
          reason: '_eliminar mantiene su re-chequeo');
    });
  });
}
