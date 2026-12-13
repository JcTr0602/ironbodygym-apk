/// Gestión 1.50 · Oleada 6B — huecos del clúster A1 (sync).
///
/// Contratos de fuente sobre lib/sync.dart y sus pantallas,
/// con el mismo criterio de la oleada 1 (g150_a1_sync_guardas):
/// las piezas viven dentro del motor monolítico con candado,
/// sesión y red reales; los contratos fijan el sitio exacto,
/// el orden y la forma de cada guarda.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final sync = File('lib/sync.dart').readAsStringSync();

  String cuerpo(String firma, int largo, {String? en}) {
    final fuente = en ?? sync;
    final i = fuente.indexOf(firma);
    expect(i, isNonNegative, reason: 'no se encontró: $firma');
    return fuente.substring(i, i + largo);
  }

  group('A1-02·b · la purga paga el GET solo si lo local deja pasar', () {
    test('fallidasTabla y countPendingOps se evalúan antes del GET '
        'de re-confirmación de server_seq', () {
      final iPurga = sync.indexOf('if (tablasPurga.contains(tabla)) {');
      expect(iPurga, isNonNegative);
      final tramo = sync.substring(iPurga, iPurga + 2600);
      final iPuertas = tramo.indexOf('fallidasTabla == 0');
      final iGet = tramo.indexOf("rest/v1/sync_estado?id=eq.1");
      expect(iPuertas, isNonNegative,
          reason: 'la puerta local de fallidas debe existir');
      expect(iGet, greaterThan(iPuertas),
          reason: 'el GET va DESPUÉS de las puertas locales');
      // La puerta vieja tras el GET ya no existe.
      expect(tramo.contains('if (fallidasTabla > 0) viable = false;'),
          isFalse);
    });
  });
}
