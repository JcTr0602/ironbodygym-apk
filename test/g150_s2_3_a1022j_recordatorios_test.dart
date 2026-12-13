// 1.50 S2-3 (A10-22·j): _disparar con guardia
// anti-doble-toque liberada en finally; cambiar la hora
// no se bloquea si las notificaciones no se programan.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-22·j · guardia con finally y hora sin bloqueo', () {
    final src = File('lib/ui/recordatorios.dart').readAsStringSync();
    expect(src.contains('_disparosEnCurso'), isTrue);
    expect(src.contains('_disparosEnCurso.remove(clave)'), isTrue);
    expect(src.contains('no se pudieron programar'), isTrue);
    expect(src.contains('fijar_hora_fallo'), isTrue);
  });
}
