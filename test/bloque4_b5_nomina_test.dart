/// B5 (1.23, Bloque 4): Nómina con una sola cara.
///
/// Dueño (nomina.dart) y entrenador (mi_nomina.dart) pintan las
/// cifras hermanas con la misma composición y los mismos
/// colores con significado, siempre con los semánticos de
/// AppColores: a favor en exito, en contra (debe/falta) en
/// error. Antes nomina.dart era la peor pantalla en esto:
/// 9 colores sueltos de Material para las cifras, y la cara
/// del entrenador pintaba su desglose en neutro mientras la
/// del dueño lo pintaba con semánticos (y la propia barra
/// apilada del entrenador ya usaba exito/error: las líneas la
/// contradecían).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/mi_nomina.dart';

void main() {
  group('B5 colorCifraNomina — la regla compartida', () {
    test('cifra positiva (a favor: sobra) → exito', () {
      expect(colorCifraNomina(150), AppColores.exito);
      expect(colorCifraNomina(0.5), AppColores.exito);
    });

    test('cero → exito (el total/neto nunca nace como deuda)', () {
      expect(colorCifraNomina(0), AppColores.exito);
    });

    test('cifra negativa (debe/falta) → error', () {
      expect(colorCifraNomina(-1), AppColores.error);
      expect(colorCifraNomina(-500), AppColores.error);
    });
  });

  group('B5 pins de fuente — ninguna cara usa colores sueltos', () {
    final nomina = File('lib/ui/nomina.dart').readAsStringSync();
    final miNomina = File('lib/ui/mi_nomina.dart').readAsStringSync();

    test('nomina.dart: cero colores sueltos de Material', () {
      expect(nomina.contains('Colors.'), isFalse,
          reason: 'toda cifra va con AppColores o colorCifraNomina');
    });

    test('mi_nomina.dart: cero colores sueltos de Material', () {
      expect(miNomina.contains('Colors.'), isFalse);
    });

    test('los sueltos clásicos de cifras no aparecen en ninguna cara',
        () {
      for (final suelto in [
        'Colors.red',
        'Colors.green',
        'Colors.orange'
      ]) {
        expect(nomina.contains(suelto), isFalse, reason: suelto);
        expect(miNomina.contains(suelto), isFalse, reason: suelto);
      }
    });

    test('la cara del dueño usa la regla compartida y el error '
        'semántico para debe/adelantos/anulado', () {
      expect(nomina, contains('colorCifraNomina(total)'));
      // 1.32 (pin E5): la tarjeta del dueño pinta la FOTO
      // congelada de la liquidación — las cifras se llaman
      // bonoF/comisionF (F de foto), no bono/comision.total.
      // La regla que este pin protege (toda cifra con la
      // regla compartida, error semántico en descuentos)
      // sigue viva literal por literal.
      expect(nomina, contains('colorCifraNomina(bonoF)'));
      expect(nomina, contains('colorCifraNomina(comisionF)'));
      expect(nomina, contains('AppColores.error'));
    });

    test('la cara del entrenador pinta neto y descuentos con el '
        'mismo criterio que la del dueño', () {
      // Neto: la misma regla compartida (exito si no es deuda).
      expect(miNomina, contains('colorCifraNomina(_neto)'));
      // Adelantos y deuda: error cuando descuentan de verdad.
      // E1-G3: el criterio de adelantos es hoy de tres vías
      // (> 0 error · < 0 éxito, saldo a favor · 0 neutro) y
      // el literal va partido en líneas: se fija sobre la
      // fuente con el espacio colapsado.
      expect(
          miNomina.replaceAll(RegExp(r'\s+'), ' '),
          contains('_adelantosMes > 0 ? AppColores.error '
              ': _adelantosMes < 0 ? AppColores.exito : null'));
      expect(miNomina,
          contains('_deudaEntrante > 0 ? AppColores.error : null'));
      // Bono y comisión: signo con la regla compartida.
      // E1-G3: la comisión se pinta por su vista del mes
      // (_comisionVista = foto del mes ?? cálculo vivo),
      // con la misma regla compartida.
      expect(miNomina, contains('colorCifraNomina(_comisionVista)'));
      expect(miNomina, contains('colorCifraNomina(_bonosMes)'));
    });
  });
}
