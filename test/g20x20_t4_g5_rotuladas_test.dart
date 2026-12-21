// 20×20 T4 · Grupo 5 (acciones-rotuladas) — pines de
// fuente: S01-127 sobre mi_dia.dart y S03-64 sobre
// ficha.dart.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('S01-127 · el «Cobrar» de Mi Día cobra', () {
    final s = File('lib/ui/mi_dia.dart').readAsStringSync();

    test('el rótulo vive en un botón que abre el cobro '
        'canónico', () {
      expect(s, contains('trailing: TextButton('));
      expect(s, contains('onPressed: (c[\'id\'] as num?)?.toInt() == null'));
      expect(s, contains('_cobrarPorCobrar(c)'));
      // El flujo es el de la casa: permiso, Casa, diálogo
      // y preview con recibo.
      expect(s, contains('permisoOperativoOkConRefresco'));
      expect(s, contains('mostrarBloqueoCasa(context, c)'));
      expect(s, contains('pagoDialogo(context, c)'));
      expect(s, contains('cobrarConPreviewYRecibo('));
    });

    test('la fila sigue abriendo la ficha (su destino, '
        'sin disfraz)', () {
      expect(s, contains('onTap: (c[\'id\'] as num?)?.toInt() == null'));
    });
  });

  group('S03-64 · el chip de cumpleaños lleva su verbo', () {
    final s = File('lib/ui/ficha.dart').readAsStringSync();

    test('el rótulo dice la acción que el toque ejecuta', () {
      expect(s, contains('¡Cumpleaños hoy! · Regalar mes'));
      // La señal de acción acompaña al verbo.
      final i = s.indexOf('¡Cumpleaños hoy! · Regalar mes');
      expect(s.substring(i, i + 800),
          contains('Icons.chevron_right_rounded'));
      // Y el toque sigue yendo a _regalarMes.
      expect(s, contains('onTap: _regalarMes,'));
    });
  });
}
