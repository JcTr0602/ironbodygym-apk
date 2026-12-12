/// 1.50 (A3b-25): `lineaPlusSnapshot` decía «Sin verificar»
/// si faltaba `plus_activo`, pero `puedeEnviarConPlus` solo
/// miraba fuente.verificada: se podía enviar con el campo
/// ausente. Y campoSnapshot<bool> rechazaba el 1 numérico.
/// Ahora ambos comparten la lectura tolerante del flag.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/carga_honesta.dart';
import 'package:ironbody_gym/clientes_cli.dart';

void main() {
  final t0 = DateTime(2026, 11, 5);
  EstadoFuente<Map<String, dynamic>> datos(Map<String, dynamic> m) =>
      EstadoFuente<Map<String, dynamic>>.datos(m, verificadoEn: t0);

  test('fuente verificada SIN plus_activo: no se puede enviar '
      '(alineado con la línea «Sin verificar»)', () {
    final f = datos({'otro': 1});
    expect(lineaPlusSnapshot(f), 'Plus · Sin verificar');
    expect(puedeEnviarConPlus(f), isFalse);
  });

  test('plus_activo numérico 1/0: línea y envío alineados', () {
    final activo = datos({'plus_activo': 1});
    expect(lineaPlusSnapshot(activo), 'Plus · Activo');
    expect(puedeEnviarConPlus(activo), isTrue);
    final inactivo = datos({'plus_activo': 0});
    expect(lineaPlusSnapshot(inactivo), 'Plus · Inactivo');
    expect(puedeEnviarConPlus(inactivo), isTrue);
    final texto = datos({'plus_activo': 'true'});
    expect(lineaPlusSnapshot(texto), 'Plus · Activo');
    expect(puedeEnviarConPlus(texto), isTrue);
  });
}
