/// Gestión 1.49 · Oleada 2 fase SEGURAS · paquete S-DIN2-5
/// (cadena del importe). Tests puros de las piezas cerradas
/// en este paquete; las piezas con causa van en el informe,
/// no aquí.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/cobro_parcial.dart';
import 'package:ironbody_gym/precio_cobro.dart';
import 'package:ironbody_gym/tarifa_especial.dart';

Map<String, dynamic> _fila({
  required String id,
  required int clienteId,
  double? transferencia,
  int activa = 1,
  String ts = '2026-12-10T10:00:00-04:00',
}) =>
    {
      'id': id,
      'cliente_id': clienteId,
      'nombre': 'X',
      'monto_efectivo': null,
      'monto_transferencia': transferencia,
      'periodo': 'mensual',
      'vigente_desde': '2026-10-24',
      'vigente_hasta': null,
      'motivo': 'pactada',
      'activa': activa,
      'historial': '[]',
      'creada_ts': ts,
      'actualizada_ts': ts,
    };

Map<String, dynamic> _espejo({
  required String id,
  required int clienteId,
  double? transferencia,
  int activa = 1,
  String ts = '2026-12-01T08:00:00-04:00',
}) =>
    {
      'id': id,
      'cliente_id': clienteId,
      'nombre': 'Del servidor',
      'monto_efectivo': null,
      'monto_transferencia': transferencia,
      'periodo': 'mensual',
      'vigente_desde': '2026-11-01',
      'vigente_hasta': null,
      'motivo': 'otorgada',
      'activa': activa,
      'historial': <dynamic>[],
      'creada_ts': ts,
      'actualizada_ts': ts,
    };

void main() {
  group('DIN2-5-14 · semilla legacy subordinada en la fusión', () {
    test('la revocación del espejo (mismo id, más vieja) gana '
        'a la semilla legacy recién sembrada', () {
      final out = fusionarTarifasEspeciales(
        [_fila(id: 'seed_legacy_900', clienteId: 900, transferencia: 2000)],
        [
          _espejo(
              id: 'seed_legacy_900',
              clienteId: 900,
              transferencia: 2000,
              activa: 0),
        ],
      );
      expect(out, hasLength(1));
      expect(out.first['activa'], 0,
          reason: 'la especial revocada no resucita por el '
              'sello de instalación de la semilla');
    });

    test('el espejo con otra fila del mismo cliente descarta '
        'la semilla legacy local', () {
      final out = fusionarTarifasEspeciales(
        [_fila(id: 'seed_legacy_900', clienteId: 900, transferencia: 2000)],
        [_espejo(id: 'srv-9', clienteId: 900, transferencia: 3000)],
      );
      expect(out.map((f) => f['id']), ['srv-9']);
    });

    test('un pull de OTROS clientes NO descarta la semilla '
        'legacy (su fila canónica aún no bajó)', () {
      final out = fusionarTarifasEspeciales(
        [_fila(id: 'seed_legacy_900', clienteId: 900, transferencia: 2000)],
        [_espejo(id: 'srv-1', clienteId: 999, transferencia: 1500)],
      );
      expect(out.map((f) => f['id']),
          containsAll(['seed_legacy_900', 'srv-1']));
    });

    test('sin pull (espejo vacío) la semilla legacy se conserva',
        () {
      final out = fusionarTarifasEspeciales(
          [_fila(id: 'seed_legacy_900', clienteId: 900, transferencia: 2000)],
          const []);
      expect(out, hasLength(1));
    });
  });
}
