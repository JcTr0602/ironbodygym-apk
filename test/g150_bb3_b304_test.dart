// 1.50 B3-04: el vacío de Pago con «Solo vencidos» y sin
// texto no dice «con ese nombre» (no hubo búsqueda por
// nombre); con texto, sí.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('el título del vacío distingue texto vacío de búsqueda real', () {
    final s = File('lib/ui/pago.dart').readAsStringSync();
    expect(s, contains("_q.text.trim().isNotEmpty"));
    expect(s, contains("'Nadie vencido con ese nombre'"));
    expect(s, contains("'Nadie vencido'"));
    final i = s.indexOf('_q.text.trim().isNotEmpty');
    final tramo = s.substring(i - 200, i + 200);
    expect(tramo, contains('_soloVencidos && _busco'));
  });
}
