// 20×20 · Tramo 5 · Grupo 9 (cobro-guardas): M07-12 — el
// compositor del cobro parcial distingue el MOTIVO de cada
// null; el resto del grupo son guardas en pantallas, fijadas
// por pines de contrato.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/cobro_parcial.dart';

void main() {
  FilaCobro fila(int id, double monto) => FilaCobro(
        tabla: 'pagos',
        id: id,
        monto: monto,
        fecha: DateTime(2026, 12, 1),
      );

  group('M07-12 · motivoCobroParcialInvalido', () {
    test('compone: motivo null y composición no nula', () {
      expect(
          motivoCobroParcialInvalido(
              filasFifo: [fila(1, 1000)], arrastre: 0, monto: 500),
          isNull);
      expect(
          componerCobroParcial(
              filasFifo: [fila(1, 1000)], arrastre: 0, monto: 500),
          isNotNull);
    });

    test('importe cero o negativo: su motivo, no el genérico', () {
      expect(
          motivoCobroParcialInvalido(
              filasFifo: [fila(1, 1000)], arrastre: 0, monto: 0),
          contains('mayor que cero'));
      expect(
          motivoCobroParcialInvalido(
              filasFifo: [fila(1, 1000)], arrastre: 0, monto: -5),
          contains('mayor que cero'));
    });

    test('importe no finito: motivo propio', () {
      expect(
          motivoCobroParcialInvalido(
              filasFifo: [fila(1, 1000)],
              arrastre: 0,
              monto: double.nan),
          contains('no es un número válido'));
    });

    test('supera el pendiente: motivo propio', () {
      expect(
          motivoCobroParcialInvalido(
              filasFifo: [fila(1, 1000)], arrastre: 0, monto: 1500),
          contains('supera el pendiente total'));
    });

    test('fila ilegible y arrastre negativo: motivos propios', () {
      expect(
          motivoCobroParcialInvalido(
              filasFifo: [fila(1, double.infinity)],
              arrastre: 0,
              monto: 10),
          contains('ilegible'));
      expect(
          motivoCobroParcialInvalido(
              filasFifo: [fila(1, 1000)], arrastre: -10, monto: 10),
          contains('arrastrado es negativo'));
    });

    test('cada motivo coincide con el null del compositor', () {
      final casos = <({List<FilaCobro> f, double a, double m})>[
        (f: [fila(1, 1000)], a: 0, m: 0),
        (f: [fila(1, 1000)], a: 0, m: 1500),
        (f: [fila(1, double.nan)], a: 0, m: 10),
        (f: [fila(1, 1000)], a: -1, m: 10),
      ];
      for (final c in casos) {
        expect(
            componerCobroParcial(
                filasFifo: c.f, arrastre: c.a, monto: c.m),
            isNull);
        expect(
            motivoCobroParcialInvalido(
                filasFifo: c.f, arrastre: c.a, monto: c.m),
            isNotNull);
      }
    });
  });

  group('pines de contrato del grupo', () {
    test('S01-260: la guarda del parcial se toma al entrar', () {
      final s = File('lib/ui/pendiente.dart').readAsStringSync();
      expect(s.contains('_abrirCobrarParcialReal'), isTrue);
      expect(
          s.contains("setState(() => _confirmando = true);\n    try {\n      await _abrirCobrarParcialReal(ent);"),
          isTrue);
    });

    test('S05-02: las anulaciones se asignan de una vez', () {
      final s = File('lib/ui/pago.dart').readAsStringSync();
      expect(s.contains('final anulacionesNuevas ='), isTrue);
      expect(s.contains('_anulacionesVivas = anulacionesNuevas;'),
          isTrue);
    });

    test('S05-17/19: atajo con la cantidad elegida y recarga esperada',
        () {
      final s = File('lib/ui/pago_diario.dart').readAsStringSync();
      expect(s.contains('final cantRapida = _cantidad;'), isTrue);
      expect(s.contains('await _trasGuardar(uuid, cantRapida);'),
          isTrue);
      expect(
          s.contains('Future<void> _trasGuardar('), isTrue);
      expect(s.contains('await _cargarHoy();'), isTrue);
    });

    test('S05-44: la guarda de reentrada vive en pagoDialogo', () {
      final s = File('lib/ui/dialogo_pago.dart').readAsStringSync();
      expect(s.contains('bool _pagoDialogoEnCurso = false;'), isTrue);
      expect(s.contains('_pagoDialogoReal(context, cliente)'), isTrue);
    });

    test('S05-91: el aviso de duplicado nombra periodo y método', () {
      final s = File('lib/ui/preview_cobro.dart').readAsStringSync();
      expect(s.contains('periodoTextoPreview(payload)'), isTrue);
      expect(s.contains('metodoTextoPreview(payload)'), isTrue);
    });
  });
}
