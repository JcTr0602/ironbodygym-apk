/// 1.50 (B4a-14, MATIZADA) — test de criterio: la lupa
/// pinta como máximo 12 clientes (kTopeClientesLupa),
/// cuenta el total en el rótulo, ofrece «Ver todos en el
/// Directorio» con la consulta, y el Directorio acepta
/// consultaInicial (patrón filtroInicial).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/lupa_universal.dart';

void main() {
  test('tope de la lupa = 12 y piezas presentes en el código', () {
    expect(kTopeClientesLupa, 12);
    final lupa = File('lib/ui/lupa_universal.dart').readAsStringSync();
    expect(lupa.contains('Ver todos en el Directorio'), isTrue);
    expect(lupa.contains('consultaInicial:'), isTrue);
    expect(lupa.contains('CLIENTES (\${clientesRes.length})'), isTrue);
    final buscar = File('lib/ui/buscar.dart').readAsStringSync();
    expect(buscar.contains('final String? consultaInicial;'), isTrue);
    expect(buscar.contains('_q.text = widget.consultaInicial'), isTrue);
  });
}
