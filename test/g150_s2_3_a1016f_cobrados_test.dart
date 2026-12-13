// 1.50 S2-3 (A10-16·f): la memoria de cobrados de Listas
// migra el formato v1, nunca sobrescribe el `antes`
// original, trata cada cobro como operación idempotente
// y poda por identidad de operación.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/listas.dart';

void main() {
  test('migración v1 → operación legado', () {
    final c = CobroPersistidoListas.desdeJson(
        {'antes': '2026-01-01', 'nuevo': '2026-02-01'});
    expect(c.antes, '2026-01-01');
    expect(c.nuevo, '2026-02-01');
    expect(c.ops.single.id, 'legado');
  });

  test('segundo cobro no sobrescribe el antes; idempotencia', () {
    var c = const CobroPersistidoListas(antes: '2026-01-01', ops: []);
    c = c.registrarCobro(opId: 'op1', nuevoHasta: '2026-02-01');
    c = c.registrarCobro(opId: 'op2', nuevoHasta: '2026-03-01');
    expect(c.antes, '2026-01-01');
    expect(c.nuevo, '2026-03-01');
    final otra = c.registrarCobro(opId: 'op2', nuevoHasta: '2026-03-01');
    expect(otra.ops.length, 2);
  });

  test('poda por identidad de operación', () {
    var c = const CobroPersistidoListas(antes: '2026-01-01', ops: []);
    c = c.registrarCobro(opId: 'op1', nuevoHasta: '2026-02-01');
    c = c.registrarCobro(opId: 'op2', nuevoHasta: '2026-03-01');
    // Espejo aún en el antes: nada se poda.
    expect(c.podarConEspejo('2026-01-01')!.ops.length, 2);
    // Espejo refleja op1: sale op1, queda op2.
    final p = c.podarConEspejo('2026-02-01')!;
    expect(p.ops.single.id, 'op2');
    expect(p.nuevo, '2026-03-01');
    // Espejo refleja todo: la entrada muere.
    expect(c.podarConEspejo('2026-03-01'), isNull);
  });
}
