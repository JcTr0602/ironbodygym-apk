/// DIN-A-04 (1.48) — idsEnConfirmacionesEnCola: los ids
/// que ya viajan en una op `confirmar_entrega` viva de la
/// cola, por entrenador (el espejo de liquidacionEnCola
/// para la confirmación por ids de Pendiente).
///
/// Qué fija:
/// - Extrae los uids 'tipo_id' de las cuatro listas del
///   payload (pagos, diarios, suplementos, servicios) y de
///   los adelantos.
/// - Solo atribuye ops del entrenador pedido; las de otro
///   entrenador y las legado sin trainer_telegram_id no
///   cuentan.
/// - Ignora otros tipos de op y payloads corruptos sin
///   lanzar.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/pendiente.dart';

Map<String, dynamic> _op(String tipo, Map<String, dynamic> payload) => {
      'tipo': tipo,
      'payload': jsonEncode(payload),
    };

void main() {
  group('idsEnConfirmacionesEnCola (DIN-A-04)', () {
    test('extrae los uids de las cuatro listas y adelantos', () {
      final ops = [
        _op('confirmar_entrega', {
          'trainer_telegram_id': 111,
          'pago_ids': [1, 2],
          'pago_diario_ids': [3],
          'suplemento_ids': [4],
          'servicio_ids': [5],
          'adelanto_ids': [6],
        }),
      ];
      expect(idsEnConfirmacionesEnCola(ops, 111), {
        'mensual_1',
        'mensual_2',
        'diario_3',
        'suplemento_4',
        'servicio_5',
        'adelanto_6',
      });
    });

    test('otro entrenador no se atribuye', () {
      final ops = [
        _op('confirmar_entrega', {
          'trainer_telegram_id': 222,
          'pago_ids': [1],
        }),
      ];
      expect(idsEnConfirmacionesEnCola(ops, 111), isEmpty);
      expect(idsEnConfirmacionesEnCola(ops, 222), {'mensual_1'});
    });

    test('op legado sin trainer no se atribuye a nadie', () {
      final ops = [
        _op('confirmar_entrega', {
          'pago_ids': [1],
        }),
      ];
      expect(idsEnConfirmacionesEnCola(ops, 111), isEmpty);
    });

    test('otros tipos y payloads corruptos se ignoran', () {
      final ops = [
        _op('liquidar_caja', {
          'entrenador_telegram_id': 111,
          'pago_ids': [1],
        }),
        {'tipo': 'confirmar_entrega', 'payload': 'no-es-json'},
        {'tipo': 'confirmar_entrega', 'payload': null},
      ];
      expect(idsEnConfirmacionesEnCola(ops, 111), isEmpty);
    });

    test('trainer como texto también casa (normalización)', () {
      final ops = [
        _op('confirmar_entrega', {
          'trainer_telegram_id': '111',
          'pago_ids': [7],
        }),
      ];
      expect(idsEnConfirmacionesEnCola(ops, 111), {'mensual_7'});
    });
  });
}
