// Gestión 1.48 · Familia E-F1F-RAIZ (F1F-14…F1F-35).
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion/avisos_automaticos.dart';
import 'package:gestion/localdb.dart';
import 'package:gestion/plus_reportes.dart';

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

  group('F1F-19 decisión Plus defendida en la cola', () {
    ReportePlus reporte(double monto) => ReportePlus(
          id: '7',
          invitadoId: 'inv-7',
          nombre: 'Invitado 7',
          telefono: '58190000',
          monto: monto,
          referencia: 'REF7',
          banco: '',
          movilOrigen: '',
          creadoEn: null,
        );
    test('monto por defecto 0 no se encola; rechazo sin motivo tampoco',
        () async {
      await expectLater(
          encolarDecisionPlus(LocalDb.instance,
              reporte: reporte(0), confirmar: true, opUuid: 'x1'),
          throwsArgumentError);
      await expectLater(
          encolarDecisionPlus(LocalDb.instance,
              reporte: reporte(1000), confirmar: false, opUuid: 'x2'),
          throwsArgumentError);
    });
  });
}
