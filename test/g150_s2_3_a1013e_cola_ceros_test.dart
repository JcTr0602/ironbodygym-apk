// 1.50 S2-3 (A10-13·e): la Cola no inventa ceros — cada
// bloque (recientes, revisión, detalle) se actualiza solo
// si su fuente responde; ante el fallo conserva el último
// estado bueno y la carga señaliza «Sin verificar».
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-13·e · lecturas base por bloque con respaldo', () {
    final src = File('lib/ui/cola.dart').readAsStringSync();
    expect(src.contains('var ops = _ops;'), isTrue);
    expect(src.contains('var bloqueadas = _bloqueadas;'), isTrue);
    expect(src.contains('var det = _det;'), isTrue);
    expect(src.contains('ops = await LocalDb.instance.recentOps();'), isTrue);
    // La señalización existe: lecturasFallidas alimenta
    // _lecturaSinVerificar en el setState de la carga.
    expect(src.contains('colaLecturaSinVerificar('), isTrue);
  });
}
