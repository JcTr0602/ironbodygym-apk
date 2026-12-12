// 1.50 · A1-16·d — el titular del veredicto de Reparar cuenta
// operaciones (totales de la foto), no categorías de hallazgo.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/reparar_sync.dart';
import 'package:ironbody_gym/ui/reparar_sync_screen.dart';

void main() {
  test('los totales de la foto suman operaciones, no categorías', () {
    const foto = FotoAtascos(
      opsPendientes: 7,
      opsError: 3,
      opsRechazadas: 2,
      fotosPendientes: 5,
    );
    expect(foto.reparablesAuto, 15);
    expect(foto.deDueno, 2);
    expect(
      fraseVeredictoReparar(
          autoReparables: foto.reparablesAuto, delDueno: foto.deDueno),
      'La revisión encontró 17 cosas por atender: '
      '15 se reparan solas y 2 las decides tú.',
    );
  });

  test('el llamador pasa los totales de la foto, no length de listas', () {
    final src = File('lib/ui/reparar_sync_screen.dart').readAsStringSync();
    expect(src, contains('autoReparables: foto.reparablesAuto'));
    expect(src, contains('delDueno: foto.deDueno'));
    expect(src, isNot(contains('autoReparables: auto.length')));
  });
}
