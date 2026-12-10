/// P-GES-33 (1.48 · B03-P18/P19/P20 + B13-P17): el recibo
/// de «Mi nómina» sale del resumen único de la pantalla
/// (netoResumen) e imprime la deuda que pasa al mes
/// siguiente; con el libro en fallo, la explicación va
/// ANTES de la cifra parcial. Y los totales de «Mis
/// ventas» cuentan la bolsa de filas sin monto/sin fecha
/// y las USD en su moneda, con el reverso de suplemento
/// neteando el conteo como el de dosis.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/mi_nomina.dart';

String recibo({
  int clientes = 90,
  double comision = 500,
  double adelantos = 3000,
  double deuda = 1000,
  bool libroFallo = false,
  double? netoResumen,
}) =>
    textoReciboNomina(
      pref: '2026-11',
      clientesPagados: clientes,
      tarifa: 150,
      dosis: 10,
      comision: comision,
      adelantosMes: adelantos,
      deudaEntrante: deuda,
      sello: 'VISTA PREVIA',
      syncTexto: 'Sync: hoy 08:00',
      libroFallo: libroFallo,
      netoResumen: netoResumen,
    );

void main() {
  group('P-GES-33 · recibo desde el resumen único', () {
    test('sin netoResumen conserva el cálculo de siempre', () {
      final r = recibo();
      expect(r, contains('NETO ESTIMADO: 10.000 CUP'));
    });

    test('con netoResumen imprime EL neto de la pantalla', () {
      // La pantalla ya compuso su neto (p. ej. desde la
      // foto de liquidación): el recibo no recalcula otro.
      final r = recibo(netoResumen: 7777);
      expect(r, contains('NETO ESTIMADO: 7.777 CUP'));
      expect(r, isNot(contains('NETO ESTIMADO: 10.000 CUP')));
    });

    test('el exceso se imprime como deuda al mes siguiente', () {
      // Base 150 − adelantos 5000: neto 0 y deuda 4850.
      final r = recibo(clientes: 1, comision: 0, adelantos: 5000, deuda: 0);
      expect(r, contains('NETO ESTIMADO: 0 CUP'));
      expect(r, contains('Deuda que pasa al mes siguiente: 4.850 CUP'));
    });

    test('sin exceso no nace la línea de deuda restante', () {
      final r = recibo();
      expect(r, isNot(contains('Deuda que pasa al mes siguiente')));
    });

    test('con libro en fallo, el aviso va ANTES del neto parcial', () {
      final r = recibo(libroFallo: true);
      final iAviso = r.indexOf('Este neto NO descuenta');
      final iNeto = r.indexOf('NETO PARCIAL');
      expect(iAviso, greaterThanOrEqualTo(0));
      expect(iNeto, greaterThan(iAviso));
    });
  });

  group('P-GES-33 · totales de mis ventas', () {
    test('la bolsa cuenta sin monto y sin fecha, fuera de totales', () {
      final t = totalesVentasMesPorTipo([
        {
          'origen': 'servicio',
          'fecha': '2026-11-03',
          'precio_unitario': 600,
          'cantidad': 1
        },
        // Sin precio/cantidad: no es venta contable.
        {'origen': 'servicio', 'fecha': '2026-11-04'},
        // Sin fecha: no se puede ubicar en el mes.
        {'origen': 'servicio', 'precio_unitario': 600, 'cantidad': 1},
        // Suplemento sin total ni precio: monto 0 fingido.
        {'origen': 'suplemento', 'fecha': '2026-11-05', 'cantidad': 2},
      ], '2026-11');
      expect(t.dosis, 600);
      expect(t.nDosis, 1);
      expect(t.nSuplementos, 0);
      expect(t.nSinMonto, 2);
      expect(t.nSinFecha, 1);
    });

    test('las USD se cuentan en su moneda, fuera del CUP', () {
      final t = totalesVentasMesPorTipo([
        {
          'origen': 'suplemento',
          'fecha': '2026-11-06',
          'precio': 20,
          'cantidad': 1,
          'total': 20,
          'moneda': 'USD'
        },
        {
          'origen': 'suplemento',
          'fecha': '2026-11-07',
          'precio': 30,
          'cantidad': 2,
          'total': 60,
          'moneda': 'USD'
        },
      ], '2026-11');
      expect(t.suplementos, 0);
      expect(t.nSuplementos, 0);
      expect(t.nUsd, 2);
      expect(t.usd, 80);
    });

    test('el reverso de suplemento netea el conteo (no suma 2)', () {
      final t = totalesVentasMesPorTipo([
        {
          'origen': 'suplemento',
          'fecha': '2026-11-05',
          'precio': 1000,
          'cantidad': 1,
          'total': 1000
        },
        {
          'origen': 'suplemento',
          'fecha': '2026-11-06',
          'precio': 1000,
          'cantidad': -1,
          'total': -1000,
          'reverso_de': 9
        },
      ], '2026-11');
      expect(t.suplementos, 0);
      expect(t.nSuplementos, 0);
    });
  });
}
