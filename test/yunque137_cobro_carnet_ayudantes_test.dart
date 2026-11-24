/// YUNQUE 1.37 · Correcciones COBRO-CARNET — ayudantes puros
/// nuevos (E-01/E-02/E-03). Contra el código base este archivo
/// no compila (los ayudantes no existen): ese es su rojo A/B;
/// el rojo de comportamiento vive en
/// yunque137_cobro_carnet_test.dart.
///
/// 1.37.1 (rectificación de Jc 2026-11-20): el ayudante de
/// E-03 (carnetEdicionBloqueaPorFormato) DESAPARECE — sin
/// puerta de formato no hay guarda de edición que probar;
/// su regresión vive en la ficha (yunque137_cobro_carnet_
/// test.dart, grupo E-03) y en la inscripción del caso real
/// (carnet_1371_inscripcion_test.dart).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/ui/dialogo_pago.dart';

void main() {
  group('E-01 · clienteEnCongelacionParaCobro (fusionado)', () {
    test('legado: estado congelado dispara sin espejo', () {
      expect(
          clienteEnCongelacionParaCobro(
              {'id': 1, 'estado': 'congelado'}),
          isTrue);
    });

    test('nueva: id en el conjunto de pausas en curso dispara '
        'con estado activo', () {
      expect(
          clienteEnCongelacionParaCobro({'id': 2, 'estado': 'activo'},
              idsPausaNueva: {2}),
          isTrue);
    });

    test('sin ninguna de las dos fuentes: no dispara', () {
      expect(
          clienteEnCongelacionParaCobro({'id': 3, 'estado': 'activo'},
              idsPausaNueva: {2}),
          isFalse);
      expect(clienteEnCongelacionParaCobro({'estado': 'activo'}),
          isFalse);
      expect(
          clienteEnCongelacionParaCobro({'id': 'x', 'estado': null}),
          isFalse);
    });

    test('id como texto no rompe ni dispara en falso', () {
      expect(
          clienteEnCongelacionParaCobro({'id': 7, 'estado': 'activo'},
              idsPausaNueva: {7}),
          isTrue);
    });
  });

  group('E-02 · carnetBloqueaInscripcion', () {
    Map<String, dynamic> dup(String motivo) =>
        {'nombre': 'Otro', '_motivo': motivo};

    test('6 dígitos con «mismo carnet» bloquea', () {
      expect(
          carnetBloqueaInscripcion('950220', [dup('mismo carnet')]),
          isTrue);
    });

    test('11 dígitos con «mismo carnet» bloquea', () {
      expect(
          carnetBloqueaInscripcion(
              '95022012345', [dup('mismo carnet')]),
          isTrue);
    });

    test('«misma fecha de carnet» (6 contra 11) NO bloquea: es '
        'aviso', () {
      expect(
          carnetBloqueaInscripcion(
              '950220', [dup('misma fecha de carnet')]),
          isFalse);
    });

    test('sin duplicados o con otros motivos no bloquea', () {
      expect(carnetBloqueaInscripcion('950220', const []), isFalse);
      expect(
          carnetBloqueaInscripcion(
              '950220', [dup('nombre parecido')]),
          isFalse);
    });

    test('otras longitudes SÍ bloquean si el duplicado es '
        'exacto (1.39 G2-01: unicidad sobre el valor completo, '
        'cualquier longitud); el vacío no bloquea', () {
      expect(
          carnetBloqueaInscripcion('95022', [dup('mismo carnet')]),
          isTrue);
      expect(
          carnetBloqueaInscripcion(
              '0809062234', [dup('mismo carnet')]),
          isTrue,
          reason: 'el caso real de 10 dígitos de la adjudicación');
      expect(carnetBloqueaInscripcion('', [dup('mismo carnet')]),
          isFalse);
    });
  });
}
