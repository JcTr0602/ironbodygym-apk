// 1.50 A7b-20: sort de severidad al final, estable.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/dashboard.dart';

void main() {
  test('ordena por severidad conservando inserción en empates', () {
    final filas = <(int, String)>[
      (2, 'pendiente'),
      (1, 'vencen'),
      (3, 'cumple'),
      (1, 'por-comprobar'),
      (0, 'stock'),
      (1, 'diferencias'),
    ];
    final out = ordenarFilasSeveridad(filas);
    expect(out.map((f) => f.$2).toList(), [
      'stock',
      'vencen',
      'por-comprobar',
      'diferencias',
      'pendiente',
      'cumple',
    ]);
  });
  test('lista vacía y de uno no cambian', () {
    expect(ordenarFilasSeveridad(<(int, String)>[]), isEmpty);
    expect(ordenarFilasSeveridad([(5, 'x')]).single.$2, 'x');
  });
}
