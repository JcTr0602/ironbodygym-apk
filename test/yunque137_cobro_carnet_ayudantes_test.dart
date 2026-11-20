/// YUNQUE 1.37 · Correcciones COBRO-CARNET — ayudantes puros
/// nuevos (E-01/E-02/E-03). Contra el código base este archivo
/// no compila (los ayudantes no existen): ese es su rojo A/B;
/// el rojo de comportamiento vive en
/// yunque137_cobro_carnet_test.dart.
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

    test('longitudes fuera del contrato no bloquean por esta '
        'vía (las juzga validarCarnet antes)', () {
      expect(
          carnetBloqueaInscripcion('95022', [dup('mismo carnet')]),
          isFalse);
      expect(carnetBloqueaInscripcion('', [dup('mismo carnet')]),
          isFalse);
    });
  });

  group('E-03 · carnetEdicionBloqueaPorFormato', () {
    test('legado intacto (7/9/10) no bloquea', () {
      expect(carnetEdicionBloqueaPorFormato('9502201', '9502201'),
          isFalse);
      expect(
          carnetEdicionBloqueaPorFormato('950220123', '950220123'),
          isFalse);
      expect(
          carnetEdicionBloqueaPorFormato(
              '9502201234', '9502201234'),
          isFalse);
    });

    test('legado intacto con formato distinto (espacios) '
        'tampoco: manda el valor normalizado', () {
      expect(
          carnetEdicionBloqueaPorFormato('9502201', '950 2201'),
          isFalse);
    });

    test('cambiado a inválido bloquea; cambiado a válido no',
        () {
      expect(carnetEdicionBloqueaPorFormato('95022012', '9502201'),
          isTrue);
      expect(carnetEdicionBloqueaPorFormato('950220', '9502201'),
          isFalse);
      expect(
          carnetEdicionBloqueaPorFormato(
              '95022012345', '9502201'),
          isFalse);
    });

    test('sin carnet guardado, uno nuevo inválido bloquea y '
        'uno válido no', () {
      expect(carnetEdicionBloqueaPorFormato('9502201', null),
          isTrue);
      expect(carnetEdicionBloqueaPorFormato('950220', null),
          isFalse);
      expect(carnetEdicionBloqueaPorFormato('9502201', ''),
          isTrue);
    });

    test('vaciar el carnet no bloquea (como hoy)', () {
      expect(carnetEdicionBloqueaPorFormato('', '9502201'),
          isFalse);
    });
  });
}
