/// 1.50 (B4a-11): las lentes activas del Directorio — sin
/// filtros la lista es vacía (la fila no existe); cada
/// lente activa se nombra, incluida la edad.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/buscar.dart';

void main() {
  test('sin filtros: ninguna lente', () {
    expect(
        lentesActivasBuscar(
            filtro: 'todos',
            etiquetaFiltro: 'Todos (9)',
            rangoEdad: 'todas',
            enNotas: false),
        isEmpty);
  });

  test('cada lente activa se nombra', () {
    final l = lentesActivasBuscar(
        filtro: 'vencidos',
        etiquetaFiltro: 'Vencidos (3)',
        rangoEdad: '18-25',
        enNotas: true);
    expect(l.map((e) => e.lente), ['filtro', 'edad', 'notas']);
    expect(l[0].etiqueta, 'Vencidos (3)');
    expect(l[1].etiqueta, 'Edad 18–25');
    expect(l[2].etiqueta, 'En notas');
  });
}
