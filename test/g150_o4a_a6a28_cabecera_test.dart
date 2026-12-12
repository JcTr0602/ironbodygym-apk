// 1.50 · A6a-28 — desplegar la cabecera ya no parpadea: el
// listener de scroll ignora el repliegue mientras dura la
// animación programática de retorno a 0.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha.dart').readAsStringSync();

  test('existe la bandera de despliegue en curso', () {
    expect(src, contains('bool _desplegandoCabecera = false;'));
  });

  test('el listener retorna temprano durante el despliegue', () {
    final ini = src.indexOf('void _alMoverScrollFicha()');
    final f = src.substring(ini, ini + 500);
    expect(f, contains('if (_desplegandoCabecera) return;'));
  });

  test('desplegar levanta la bandera y la baja al completar', () {
    final ini = src.indexOf('void _desplegarCabeceraFicha()');
    final f = src.substring(ini, ini + 900);
    expect(f, contains('_desplegandoCabecera = true;'));
    expect(f, contains('whenComplete(() => _desplegandoCabecera = false)'));
  });
}
