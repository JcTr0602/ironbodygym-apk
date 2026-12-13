// 1.50 B2a-04: acciones diarias arriba (Vender + Avisar/
// Añadir teléfono), Editar solo en el AppBar y Verificar
// con etiqueta en la banda de sync.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/ficha.dart').readAsStringSync();

  test('Verificar sale del AppBar y vive rotulado en la banda', () {
    expect(s, isNot(contains("tooltip: 'Verificar con servidor',")));
    expect(s, contains("label: const Text('Verificar con servidor')"));
    expect(s, contains('onVerificar: _verificarServidor,'));
    // Editar sigue en el AppBar.
    expect(s, contains("tooltip: 'Editar',"));
  });

  test('una sola fila diaria: Vender una vez y Avisar/Añadir según teléfono',
      () {
    expect("texto: 'Vender',".allMatches(s).length, 1);
    expect("texto: 'Avisar por WhatsApp',".allMatches(s).length, 1);
    expect(s, contains("texto: 'Añadir teléfono',"));
    // La fila va tras el fin de cabecera y antes de Información.
    final iFila = s.indexOf("texto: 'Vender',");
    final iInfo = s.indexOf("Text('Información del cliente'");
    expect(iFila, lessThan(iInfo));
  });
}
