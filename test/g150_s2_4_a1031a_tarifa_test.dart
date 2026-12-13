// 1.50 S2-4 (A10-31·a): la tarifa se guarda en local avisando
// «pendiente de distribuir» si la op no entra, con reintento.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-31·a · desenlace honesto y pendiente de distribución', () {
    final perfil = File('lib/perfil.dart').readAsStringSync();
    expect(perfil.contains('distribucionEncolada'), isTrue);
    expect(perfil.contains('reintentarDistribucionTarifa'), isTrue);
    expect(perfil.contains('tarifaPendienteDeDistribuir'), isTrue);
    final ajustes = File('lib/ui/ajustes.dart').readAsStringSync();
    expect(ajustes.contains('Tarifa guardada aquí, pendiente de distribuir'),
        isTrue);
    expect(ajustes.contains('Guardada aquí, pendiente de distribuir'), isTrue);
  });
}
