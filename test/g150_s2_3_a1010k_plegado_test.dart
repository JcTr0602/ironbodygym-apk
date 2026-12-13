// 1.50 S2-3 (A10-10·k): el plegado usado para BUSCAR es
// uno solo (plegarTextoBusqueda) en rutinas y en la Guía;
// la generación de slugs queda CONGELADA tal cual.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';
import 'package:ironbody_gym/ui/editor_rutinas_gym.dart';

void main() {
  test('plegado canónico: compuesto y descompuesto coinciden', () {
    expect(plegarTextoBusqueda('Jalón'), 'jalon');
    expect(plegarTextoBusqueda('Jalón'), 'jalon');
    expect(sinAcentosBusqueda('José'), plegarTextoBusqueda('José'));
  });

  test('A10-10·k · guia_lista delega y el slug no se toca', () {
    final guia = File('lib/ui/guia_lista.dart').readAsStringSync();
    expect(guia.contains('static String _sinAcentos(String s) => plegarTextoBusqueda(s);'), isTrue);
    final equipos = File('lib/ui/guia_equipos.dart').readAsStringSync();
    expect(equipos.contains('static String _slugDesdeNombre(String nombre)'), isTrue);
    expect(equipos.contains("s.replaceAll(RegExp(r'[^a-z0-9]+'), '-')"), isTrue);
  });
}
