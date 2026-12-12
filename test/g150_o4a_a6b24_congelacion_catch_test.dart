// 1.50 · A6b-24 — ficha_congelacion: _cargar captura y marca
// _errorCarga (no pinta «sin congelación» falso) y la recarga
// post-cierre de _cerrar va aislada del desenlace del cierre.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha_congelacion.dart').readAsStringSync();

  test('_cargar tiene catch que marca error y registra', () {
    final ini = src.indexOf('Future<void> _cargar()');
    final f = src.substring(ini, src.indexOf('Future<void> _cargarInterno', ini));
    expect(f, contains('} catch (e) {'));
    expect(f, contains("AppLog.error('ficha congelación cargar'"));
    expect(f, contains('_errorCarga = true'));
  });

  test('la recarga post-cierre va en su propio try', () {
    final ini = src.indexOf('Future<void> _cerrar(');
    final f = src.substring(ini, src.indexOf('Widget build', ini));
    expect(f, contains('await _cargar();'));
    final iOk = f.indexOf("res['ok'] == true");
    final iTry = f.indexOf('try {', iOk);
    final iCargar = f.indexOf('await _cargar();', iOk);
    expect(iTry, greaterThan(iOk));
    expect(iCargar, greaterThan(iTry));
  });
}
