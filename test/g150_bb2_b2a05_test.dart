// 1.50 B2a-05: el banner «¡Cumpleaños hoy!» es tocable y
// lleva al mismo _regalarMes() del Panel del dueño.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('banner de cumpleaños con onTap a _regalarMes', () {
    final s = File('lib/ui/ficha.dart').readAsStringSync();
    final i = s.indexOf('¡Cumpleaños hoy!');
    // 20×20 T4: la ventana sube de 1500 a 2200 — ya en la
    // base la distancia real al onTap era 1538 (el pin
    // nació descalibrado y S03-64 añadió su comentario).
    final tramo = s.substring(i - 2200, i);
    expect(tramo, contains('child: InkWell('));
    expect(tramo, contains('onTap: _regalarMes,'));
  });
}
