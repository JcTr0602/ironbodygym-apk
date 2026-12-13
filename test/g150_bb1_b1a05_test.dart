// 1.50 B1a-05: jerarquía de la banda — un solo 36, pendiente
// sube, celdas del mes bajan; sin cambios de paleta.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/home.dart').readAsStringSync();

  test('solo «Cobrado hoy» conserva el 36 y su naranja', () {
    final ini = s.indexOf('Widget _cifraCobradoBanda()');
    final cob = s.substring(ini, s.indexOf('Widget _cifraPendienteBanda()', ini));
    expect(cob, contains('fontSize: 36'));
    expect(cob, contains('color: AppColores.naranja'));
    // En la banda del dueño, el 36 aparece una sola vez
    // (el otro 36 del archivo es «Pagaron el mes», otra
    // superficie: la celda del entrenador).
    final banda = s.substring(s.indexOf('Widget _bandaDinero()'),
        s.indexOf('Widget _filaMiniMes', s.indexOf('Widget _bandaDinero()')));
    expect(RegExp(r'fontSize: 36').allMatches(banda).length, 1);
  });

  test('«Por recoger» sube a 22/w800 en su ámbar de siempre', () {
    final ini = s.indexOf('Widget _cifraPendienteBanda()');
    final pen = s.substring(ini, s.indexOf('Widget _filaMiniMes', ini));
    expect(pen, contains('fontSize: 22'));
    expect(pen, contains('FontWeight.w800'));
    expect(pen, contains('AppColores.ambarTactico'));
  });

  test('las celdas del mes bajan a 17/w700', () {
    final ini = s.indexOf('Widget _celdaMesBanda({');
    final celda = s.substring(ini, s.indexOf('Widget _bandaDinero()', ini));
    expect(celda, contains('fontSize: 17'));
    expect(celda, isNot(contains('fontSize: 21')));
  });
}
