/// Tests 1.14 (M5.2): el texto del recibo de nómina del entrenador
/// (sello de vista previa + líneas + neto con clamp a 0).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/mi_nomina.dart';

void main() {
  String recibo({
    int clientes = 90,
    int tarifa = 150,
    int dosis = 10,
    double comision = 500,
    double adelantos = 3000,
    double deuda = 1000,
  }) =>
      textoReciboNomina(
        pref: '2026-10',
        clientesPagados: clientes,
        tarifa: tarifa,
        dosis: dosis,
        comision: comision,
        adelantosMes: adelantos,
        deudaEntrante: deuda,
        sello: 'VISTA PREVIA',
        syncTexto: 'Sync: hoy 08:00',
      );

  test('líneas completas con sello y neto', () {
    final r = recibo();
    // Base 90×150=13500 + 500 − 3000 − 1000 = 10000.
    expect(r, contains('VISTA PREVIA'));
    expect(r, contains('Sync: hoy 08:00'));
    expect(r, contains('Mes: 2026-10'));
    expect(r, contains('Base: 90 clientes × 150 = 13.500 CUP'));
    expect(r, contains('Comisión dosis: 10 dosis = 500 CUP'));
    expect(r, contains('Adelantos del mes: -3.000 CUP'));
    expect(r, contains('Deuda arrastrada: -1.000 CUP'));
    expect(r, contains('NETO ESTIMADO: 10.000 CUP'));
    // 1.19 (#1 Argón + decisión Jc): el recibo del entrenador ya
    // incluye su línea de bonos en vez de "Sin bonos".
    // Yunque 1.37 (B-04): el signo sale de fmtBonoConSigno,
    // como en la pantalla — sin bono no se inventa un «+».
    // 1.53 (20×20): con bonos en cero la línea ya NO se
    // imprime — regla de la casa «filas en cero no
    // aparecen»; el resto del recibo no cambia.
    expect(r, isNot(contains('Bonos:')));
  });

  test('neto nunca negativo', () {
    final r = recibo(clientes: 1, comision: 0, adelantos: 5000);
    expect(r, contains('NETO ESTIMADO: 0 CUP'));
  });

  test('sin descuentos el neto es base + comisión', () {
    final r = recibo(adelantos: 0, deuda: 0);
    // E1-G3: separador de miles con punto (fmtMonto).
    expect(r, contains('NETO ESTIMADO: 14.000 CUP'));
  });
}
