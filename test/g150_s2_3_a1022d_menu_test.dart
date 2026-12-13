// 1.50 S2-3 (A10-22·d): el menú rápido de Buscar no
// navega con id nulo — ficha/acceso no disponibles con
// aviso; nada de FichaScreen(clienteId: 0).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-22·d · sin navegación con 0 en _menuRapido', () {
    final src = File('lib/ui/buscar.dart').readAsStringSync();
    final ini = src.indexOf('Future<void> _menuRapido');
    final fin = src.indexOf('Cadena de avisos a los seleccionados', ini);
    final cuerpo = src.substring(ini, fin);
    expect(cuerpo.contains('idSeguroBuscar(c[\'id\']) ?? 0'), isFalse);
    expect(cuerpo.contains('Falta el registro local de este cliente'),
        isTrue);
    expect(cuerpo.contains('habilitada: idMenu != null'), isTrue);
  });
}
