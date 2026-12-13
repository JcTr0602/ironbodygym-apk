// 1.50 B8a-07: el índice lleva fila de píldoras por
// grupo con salto (GlobalKey por grupo + ensureVisible);
// el grupo 0 sigue sin plegarse (DES-PR-07 intacto).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('píldoras con _irAlGrupo y llaves por grupo', () {
    final s = File('lib/ui/indice_secciones.dart').readAsStringSync();
    expect(s, contains('void _irAlGrupo(int gi)'));
    expect(s, contains('GlobalKey _claveGrupo(int gi)'));
    expect(s, contains('Scrollable.ensureVisible(ctx,'));
    expect(s, contains('ActionChip('));
    expect(s, contains('controller: _scrollIndice,'));
    // DES-PR-07 intacto: el grupo 0 no se pliega.
    expect(s, contains('onTap: gi == 0'));
  });
}
