// 1.50 B1b-08: desglose del entrenador con la lógica del dueño.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sección condicionada a _miMes != 0 y cortes rotulados', () {
    final s = File('lib/ui/dashboard.dart').readAsStringSync();
    final ent = s.substring(s.indexOf('Widget _buildEntrenador()'),
        s.indexOf('Widget _columnaMonto'));
    expect(ent, contains('if (_miMes != 0)'));
    expect(ent, contains("Text('Por método'"));
    expect(ent, contains("Text('Por tipo'"));
    // Ninguna fila de desglose incondicional: cada _filaDesglose
    // del entrenador va precedida de su guarda de cero.
    expect(ent, contains("if ((_miPorMetodo['efectivo'] ?? 0) != 0)"));
    expect(ent, contains("if ((_miPorTipo['mensual'] ?? 0) != 0)"));
  });
}
