// 1.50 · A6c-27 — Medicion.fromJson parsea el id por tipo:
// un id en String ya no lanza TypeError ni aborta la lista.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/pestana_progreso.dart';

void main() {
  test('id numérico: se conserva', () {
    final m = Medicion.fromJson({'id': 42, 'cliente_id': '55'});
    expect(m.id, 42);
    expect(m.idServidor, 42);
  });

  test('id en String numérico: se parsea, sin lanzar', () {
    final m = Medicion.fromJson({'id': '77', 'cliente_id': '55'});
    expect(m.id, 77);
    expect(m.idServidor, 77);
  });

  test('id en String UUID: id 0 e idServidor null (vía de ops)', () {
    final m = Medicion.fromJson(
        {'id': '9b1d8f2e-1111-4000-8000-000000000000',
         'cliente_id': '55'});
    expect(m.id, 0);
    expect(m.idServidor, isNull);
    expect(m.idCrudo, '9b1d8f2e-1111-4000-8000-000000000000');
  });

  test('sin id: 0 sin lanzar', () {
    final m = Medicion.fromJson({'cliente_id': '55'});
    expect(m.id, 0);
  });
}
