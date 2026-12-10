// Gestión 1.48 · Familia E-F1F-RAIZ (F1F-14…F1F-35).
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion/avisos_automaticos.dart';
import 'package:gestion/localdb.dart';
import 'package:gestion/plantilla_mensaje.dart';
import 'package:gestion/plus_reportes.dart';
import 'package:gestion/plus_residual.dart';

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

  group('F1F-20 frescura y fechas del Plus', () {
    test('avisoFrescura avisa desde las 2 h exactas', () {
      // `ahora` es hora de PARED de La Habana; el sello es
      // un instante UTC (12:30 Habana = 17:30 UTC).
      final ahora = DateTime(2026, 12, 10, 12, 30);
      final instanteAhora = DateTime.utc(2026, 12, 10, 17, 30);
      final sello =
          instanteAhora.subtract(const Duration(hours: 2, minutes: 15));
      expect(
          avisoFrescura(
              ultimoPullIso: sello.toIso8601String(),
              opsPendientes: 0,
              ahora: ahora),
          isNotNull);
      final fresco =
          instanteAhora.subtract(const Duration(hours: 1, minutes: 59));
      expect(
          avisoFrescura(
              ultimoPullIso: fresco.toIso8601String(),
              opsPendientes: 0,
              ahora: ahora),
          isNull);
    });
    test('textoPlusResidual rechaza una fecha imposible', () {
      expect(
          textoPlusResidual(
              activo: true, hasta: '2026-02-31', hoyIso: '2026-02-01'),
          isNull);
      expect(
          textoPlusResidual(
              activo: true, hasta: '2026-03-03', hoyIso: '2026-02-01'),
          contains('03/03/2026'));
    });
  });
}
