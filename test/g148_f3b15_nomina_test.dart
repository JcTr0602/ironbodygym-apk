/// Gestión 1.48 · F3B-15 — Nómina del dueño: progreso y
/// pendientes primero.
///
/// Contrato nuevo (ADJ_F3_AREA §2): bajo el mes fijo, la
/// tarjeta «Liquidadas x de n» con el pendiente de pagar
/// como héroe; la lista ordena pendientes con importe
/// primero (liquidadas y sin importe, atenuadas, al
/// final). Los puros de orden y resumen viven en
/// lib/ui/nomina.dart y no tocan ninguna cifra.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/nomina.dart';

void main() {
  group('F3B-15 · grupo de orden', () {
    test('pendiente con importe manda; el resto atenúa', () {
      expect(
          grupoOrdenNomina(liquidada: false, total: 1200), 0);
      expect(grupoOrdenNomina(liquidada: true, total: 1200), 1);
      expect(grupoOrdenNomina(liquidada: false, total: 0), 1,
          reason: 'sin importe no hay nada que cobrar: '
              'va con el grupo atenuado');
      expect(grupoOrdenNomina(liquidada: true, total: 0), 1);
    });
  });

  group('F3B-15 · orden pendientes primero', () {
    final liquidadas = {'gabriel': true, 'duany': false, 'mi': false};
    final totales = {'gabriel': 3000.0, 'duany': 2500.0, 'mi': 0.0};

    test('la liquidada y la de cero bajan; estable entre iguales', () {
      final orden = ordenarNominaPendientesPrimero(
        ['gabriel', 'duany', 'mi'],
        liquidada: (c) => liquidadas[c] ?? false,
        total: (c) => totales[c] ?? 0,
      );
      expect(orden, ['duany', 'gabriel', 'mi'],
          reason: 'duany (pendiente con importe) primero; '
              'gabriel liquidada y mi sin importe conservan '
              'su orden de entrada al final');
    });

    test('sin pendientes, el orden de entrada se conserva', () {
      final orden = ordenarNominaPendientesPrimero(
        ['gabriel', 'mi'],
        liquidada: (_) => true,
        total: (c) => totales[c] ?? 0,
      );
      expect(orden, ['gabriel', 'mi']);
    });
  });

  group('F3B-15 · resumen de progreso', () {
    test('cuenta liquidadas y suma SOLO el pendiente', () {
      final r = resumenProgresoNomina(
        ['duany', 'gabriel'],
        liquidada: (c) => c == 'gabriel',
        totalDe: (c) => c == 'gabriel' ? 3000 : 2500,
      );
      expect(r.liquidadas, 1);
      expect(r.total, 2);
      expect(r.pendiente, 2500,
          reason: 'el neto liquidado no entra en el '
              'pendiente de pagar');
    });

    test('todo liquidado: pendiente cero', () {
      final r = resumenProgresoNomina(
        ['duany'],
        liquidada: (_) => true,
        totalDe: (_) => 2500,
      );
      expect(r.liquidadas, 1);
      expect(r.pendiente, 0);
    });
  });
}
