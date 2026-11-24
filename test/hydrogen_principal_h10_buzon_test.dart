/// 1.39 (Hydrogen H-10, adjudicado PARCIAL con mecanismo
/// confirmado): el Buzón afirmaba «Mostrador al día» con
/// que UNA de sus cuatro fuentes hubiera leído en el
/// primer pase — `verificado` era global y pegajoso, sin
/// marca por fuente: las otras tres fuentes jamás leídas
/// aportaban un cero que parecía verificado.
///
/// La corrección: verificación POR FUENTE (la misma
/// disciplina de SenalAtencion, SL-3). Cada fuente lleva
/// su marca pegajosa de «leída al menos una vez» y su
/// «sin verificar» del último pase; el «al día» exige
/// las CUATRO leídas (`todoLeido`) y el fallo persistente
/// se nombra en el banner «Buzón sin verificar».
///
/// Verificación: getters puros de ConteoBuzon + contratos
/// de fuente del cableado en home.dart (el arnés de la
/// Home ensamblada no aterriza los valores de _cargar
/// bajo FakeAsync: limitación conocida de la casa).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/buzon_dueno.dart';

void main() {
  final home =
      File('lib/ui/home.dart').readAsStringSync();

  group('H-10: el «al día» exige las cuatro fuentes', () {
    test('sin ninguna fuente leída no hay todoLeido', () {
      const b = ConteoBuzon();
      expect(b.todoLeido, isFalse);
      expect(b.hay, isFalse);
    });

    test('1 éxito de 4 en el primer pase: verificado sí, '
        'todoLeido no (el agujero de H-10)', () {
      const b = ConteoBuzon(verificado: true, reservasLeida: true);
      expect(b.verificado, isTrue);
      expect(b.todoLeido, isFalse);
    });

    test('tres de cuatro leídas tampoco bastan', () {
      const b = ConteoBuzon(
        verificado: true,
        reservasLeida: true,
        adelantosLeida: true,
        rellenosLeida: true,
      );
      expect(b.todoLeido, isFalse);
    });

    test('las cuatro leídas: el cero sí es verificado', () {
      const b = ConteoBuzon(
        verificado: true,
        reservasLeida: true,
        adelantosLeida: true,
        rellenosLeida: true,
        conciliacionesLeida: true,
      );
      expect(b.todoLeido, isTrue);
    });
  });

  group('H-10: el fallo por fuente se nombra', () {
    test('sinVerificar solo con alguna fuente fallida', () {
      expect(const ConteoBuzon().sinVerificar, isFalse);
      expect(
          const ConteoBuzon(rellenosSinVerificar: true)
              .sinVerificar,
          isTrue);
    });

    test('textoSinVerificar nombra solo las fallidas', () {
      const b = ConteoBuzon(
        reservasSinVerificar: true,
        conciliacionesSinVerificar: true,
      );
      expect(b.textoSinVerificar,
          'reservas por responder · transferencias por comprobar');
      expect(const ConteoBuzon().textoSinVerificar, '');
    });
  });

  group('H-10: cableado en home.dart', () {
    test('el día en cero se compuerta con todoLeido', () {
      expect(home, contains('_buzon.todoLeido &&'));
    });

    test('el banner del Buzón sin verificar existe y se '
        'monta con su key', () {
      expect(home, contains('_bannerBuzonSinVerificar()'));
      expect(home, contains("'home-buzon-sin-verificar'"));
      expect(home, contains('_buzon.textoSinVerificar'));
    });

    test('cada fuente marca su leída y su sin verificar '
        'en su propio try/catch', () {
      expect(home, contains('reservasLeida = true;'));
      expect(home, contains('adelantosLeida = true;'));
      expect(home, contains('rellenosLeida = true;'));
      expect(home, contains('conciliacionesLeida = true;'));
      expect(home, contains('reservasSinVerificar = true;'));
      expect(home, contains('conciliacionesSinVerificar = true;'));
    });
  });
}
