/// P-GES-04 (1.48): el método de pago se captura, viaja y se
/// etiqueta en todo movimiento.
///
/// - clasificarMetodoPago: la clasificación única — lo no
///   reconocido es «Sin método válido», nunca «Mixto» ni
///   efectivo por defecto (salvo la fila legada sin método).
/// - resumenPagosPorMetodoFilas: un solo motor para los tres
///   periodos, con cortesía/promo y montos en cero fuera.
/// - registrarVentaSuplemento: venta pagada sin método (o con
///   uno inválido) se rechaza; el fiado CON método también.
/// - payloadUpsertCompra: el método verdadero viaja en la op.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/ui/centro_compras.dart';

void main() {
  group('clasificarMetodoPago', () {
    test('efectivo y transferencia, con variantes de texto', () {
      expect(clasificarMetodoPago('efectivo'),
          ClaseMetodoPago.efectivo);
      expect(clasificarMetodoPago(' Transferencia '),
          ClaseMetodoPago.transferencia);
      expect(clasificarMetodoPago('transferencia_bancaria'),
          ClaseMetodoPago.transferencia);
    });

    test('la fila legada sin método es efectivo (como los '
        'diarios viejos)', () {
      expect(clasificarMetodoPago(null), ClaseMetodoPago.efectivo);
      expect(clasificarMetodoPago(''), ClaseMetodoPago.efectivo);
    });

    test('«mixto» y cualquier cosa rara: sin método válido, '
        'nunca efectivo', () {
      expect(clasificarMetodoPago('mixto'),
          ClaseMetodoPago.sinMetodoValido);
      expect(clasificarMetodoPago('tarjeta'),
          ClaseMetodoPago.sinMetodoValido);
    });

    test('cortesía y promo no son cobro', () {
      expect(clasificarMetodoPago('cortesia'),
          ClaseMetodoPago.sinCobro);
      expect(
          clasificarMetodoPago('promo'), ClaseMetodoPago.sinCobro);
    });
  });

  group('resumenPagosPorMetodoFilas', () {
    test('suma por método con conteos y deja fuera lo que no '
        'es cobro', () {
      final r = resumenPagosPorMetodoFilas([
        {'monto': 4000.0, 'metodo': 'efectivo'},
        {'monto': 5000.0, 'metodo': 'transferencia'},
        {'monto': 2000.0, 'metodo': 'mixto'},
        {'monto': 9000.0, 'metodo': 'cortesia'},
        {'monto': 0.0, 'metodo': 'efectivo'},
        {'monto': 1000.0, 'metodo': null},
      ]);
      expect(r.efectivo, 5000); // 4000 + 1000 legado sin método
      expect(r.nEfectivo, 2);
      expect(r.transferencia, 5000);
      expect(r.nTransferencia, 1);
      expect(r.sinMetodoValido, 2000);
      expect(r.nSinMetodoValido, 1);
      expect(r.total, 12000);
    });
  });

  group('registrarVentaSuplemento: método obligatorio', () {
    Future<Object?> intentar({
      String? metodoPago,
      bool esFiado = false,
    }) async {
      try {
        await registrarVentaSuplemento(
          suplementoId: 1,
          cantidad: 1,
          precioOficial: 100,
          precioVenta: 100,
          moneda: 'CUP',
          compradorTipo: esFiado ? 'cliente' : 'externo',
          clienteId: esFiado ? 5 : null,
          compradorNombre: 'Prueba',
          esFiado: esFiado,
          metodoPago: metodoPago,
        );
        return null;
      } catch (e) {
        return e;
      }
    }

    test('venta pagada sin método se rechaza antes de tocar '
        'la BD', () async {
      final e = await intentar();
      expect('$e', contains('Falta el método de pago'));
    });

    test('método no reconocido se rechaza', () async {
      final e = await intentar(metodoPago: 'mixto');
      expect('$e', contains('Falta el método de pago'));
    });

    test('el fiado CON método es una contradicción', () async {
      final e =
          await intentar(metodoPago: 'efectivo', esFiado: true);
      expect('$e', contains('El fiado no lleva método de pago'));
    });
  });

  test('payloadUpsertCompra lleva el método verdadero', () {
    final p = payloadUpsertCompra(
      id: 'c1',
      tipo: 'suplemento',
      concepto: 'Whey 2 lb',
      monto: 9000,
      fecha: '2026-12-10',
      metodo: 'transferencia',
      clienteNombre: 'Andy',
    );
    expect(p['metodo'], 'transferencia');
    expect(p['metodo_pago'], 'transferencia');
    expect(p['monto'], 9000);
  });
}
