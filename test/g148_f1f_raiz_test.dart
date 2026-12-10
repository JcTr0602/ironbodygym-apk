// Gestión 1.48 · Familia E-F1F-RAIZ (F1F-14…F1F-35).
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion/avisos_automaticos.dart';

void main() {
  group('F1F-14 triestado del registro de envíos', () {
    test('ok=false ante excepción, ok=true con respuesta válida', () async {
      final roto = await leerRegistroEnviosHoyTriestado(
          puerto: () async => throw Exception('sin red'));
      expect(roto.ok, isFalse);
      expect(roto.registro, isNull);
      final malo = await leerRegistroEnviosHoyTriestado(
          puerto: () async => {'ok': false});
      expect(malo.ok, isFalse);
      final bueno = await leerRegistroEnviosHoyTriestado(
          puerto: () async => {
                'ok': true,
                'resumen': <String, dynamic>{},
                'envios': <dynamic>[],
              });
      expect(bueno.ok, isTrue);
      expect(bueno.registro, isNotNull);
    });
  });
}
