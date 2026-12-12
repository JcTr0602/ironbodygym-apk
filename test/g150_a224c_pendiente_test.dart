// 1.50 · A2-24·C — PagoPendiente.tryFromMap tolerante: monto
// como texto vale; descripcion/entrenador no textuales
// degradan al default; nada lanza contra el contrato
// «null si inválido».
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/models/pendiente.dart';

Map<String, dynamic> _fila(Map<String, dynamic> extra) => {
      'id': 5,
      'tipo': 'mensual',
      'monto': 4000,
      'creada_en': '2026-12-01T10:00:00.000',
      ...extra,
    };

void main() {
  test('monto como texto numérico: se acepta', () {
    final p = PagoPendiente.tryFromMap(_fila({'monto': '4000'}));
    expect(p, isNotNull);
    expect(p!.monto, 4000);
  });

  test('monto ilegible: null (descarte), no excepción', () {
    expect(PagoPendiente.tryFromMap(_fila({'monto': true})), isNull);
    expect(PagoPendiente.tryFromMap(_fila({'monto': 'abc'})), isNull);
  });

  test('descripcion/entrenador no textuales: defaults', () {
    final p = PagoPendiente.tryFromMap(_fila({
      'descripcion': 123,
      'entrenador_nombre': true,
    }));
    expect(p, isNotNull);
    expect(p!.descripcion, '');
    expect(p.entrenador, 'Sin asignar');
  });

  test('fila canónica intacta', () {
    final p = PagoPendiente.tryFromMap(_fila({
      'descripcion': 'Mensualidad',
      'entrenador_nombre': 'Duany',
    }));
    expect(p!.descripcion, 'Mensualidad');
    expect(p.entrenador, 'Duany');
  });
}
