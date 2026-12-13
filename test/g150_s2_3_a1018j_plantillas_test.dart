// 1.50 S2-3 (A10-18·j): al fallar el envío de una
// plantilla a un cliente hay UN aviso breve y bitácora
// sin contenido sensible; sin reenvío automático.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-18·j · envío envuelto con aviso y bitácora', () {
    final src = File('lib/ui/plantillas_mensaje.dart').readAsStringSync();
    expect(src.contains('_enviarAClienteInterno(p)'), isTrue);
    expect(src.contains("d: '\${e.runtimeType}'"), isTrue);
    expect(src.contains('whatsapp_no_abrio'), isTrue);
    // La bitácora no lleva el texto del mensaje.
    expect(src.contains("AppLog.error('plantillas', 'enviar_cliente_fallo',\n          d: textoEnvio"), isFalse);
  });
}
