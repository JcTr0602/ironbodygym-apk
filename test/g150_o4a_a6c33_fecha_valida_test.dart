// 1.50 · A6c-33 — Una pagado_hasta no parseable va a la
// banda «Sin fecha de vencimiento» (fecha_valida=false), no
// a dias=0 dentro de «De 1 a 30 días».
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/cuentas_cobrar.dart').readAsStringSync();

  test('la fila marca fecha_valida solo si diasRestantes parsea', () {
    expect(src, contains("'fecha_valida': fechaValida,"));
    expect(src, contains('if (dr != null) {\n          fechaValida = true;'));
  });

  test('sinFecha cubre también la fecha no válida', () {
    expect(src, contains("c['fecha_valida'] != true;"));
  });
}
