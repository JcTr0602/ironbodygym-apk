/// 1.50 (B4b-05) — test de criterio: Pagaron tiene
/// controlador de scroll, la lista lo usa y buscar/limpiar
/// salta al inicio.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pagaron_mes: ScrollController con jumpTo(0) al buscar', () {
    final s = File('lib/ui/pagaron_mes.dart').readAsStringSync();
    expect(s.contains('final _scrollCtrl = ScrollController();'),
        isTrue);
    expect(s.contains('controller: _scrollCtrl,'), isTrue);
    expect(s.contains('_scrollCtrl.jumpTo(0)'), isTrue);
    expect(s.contains('onChanged: _alCambiarBusqueda,'), isTrue);
  });
}
