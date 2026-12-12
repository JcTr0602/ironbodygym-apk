// 1.50 · A6d-21 — _guardar activa _guardando ANTES del
// await del permiso operativo: la ventana del doble toque
// durante ese await (con refresco por red) queda cerrada.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/inscribir.dart').readAsStringSync();
  final ini = src.indexOf('Future<void> _guardar()');
  final f = src.substring(ini, src.indexOf('Future<void> _guardarAhora()', ini));

  test('la bandera precede al permiso y el finally la libera', () {
    final iBandera = f.indexOf('setState(() => _guardando = true);');
    final iPermiso = f.indexOf('permisoOperativoOkConRefresco');
    expect(iBandera, greaterThanOrEqualTo(0));
    expect(iPermiso, greaterThan(iBandera));
    expect(f, contains('if (_guardando) return;'));
    expect(f, contains('if (mounted) setState(() => _guardando = false);'));
  });
}
