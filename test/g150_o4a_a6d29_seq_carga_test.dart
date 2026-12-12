// 1.50 · A6d-29 — Vista previa lleva _seqCarga: la
// respuesta RPC y el horario en paralelo de una carga
// superada no pintan sobre la vigente.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/vista_previa_cliente.dart').readAsStringSync();
  final ini = src.indexOf('Future<void> _cargar()');
  final f = src.substring(ini, src.indexOf('Map<String, dynamic>? _datosMemoVista', ini));

  test('la carga captura secuencia y la exige al pintar', () {
    expect(src, contains('int _seqCarga = 0;'));
    expect(f, contains('final seq = ++_seqCarga;'));
    expect(f, contains('bool vigente() => mounted && seq == _seqCarga;'));
    expect(f, contains('if (texto.isNotEmpty && vigente()) {'));
    expect(f, contains('if (vigente()) {\n        setState(() {\n          _datos = data;'));
  });
}
