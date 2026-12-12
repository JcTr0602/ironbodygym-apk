// 1.50 · A6b-22 — el catch de _cargar (ficha_acceso) registra
// siempre en AppLog y avisa con la causa real en las tres
// ramas; ningún refresco fallido queda en silencio.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha_acceso.dart').readAsStringSync();
  final ini = src.indexOf('Future<void> _cargar()');
  final f = src.substring(ini, src.indexOf('_refrescarTodo', ini));

  test('el log precede a las ramas del aviso', () {
    final iLog = f.indexOf("AppLog.error('ficha_acceso', 'cargar_fallo'");
    final iRama = f.indexOf('if (_acceso == null) {');
    expect(iLog, greaterThanOrEqualTo(0));
    expect(iRama, greaterThan(iLog));
  });

  test('las tres ramas avisan y ninguna dice «sin conexión» a ciegas', () {
    expect(f, contains('se muestran los datos guardados del acceso.'));
    expect(f, contains('se muestran los datos de la última carga.'));
    expect(f, isNot(contains('Sin conexión: se muestran')));
    expect('mensajeErrorAmable(e)'.allMatches(f).length,
        greaterThanOrEqualTo(3));
  });
}
