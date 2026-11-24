/// Correcciones 1.39 del carril G3 (cumpleaños/comunicación):
/// Nº68 G3-02 (candado anual fail-closed), Nº69 G3-04 (tarjeta
/// de aviso marca atendido solo tras compartir + confirmar),
/// Nº70 G3-05 (WhatsApp no abre → no queda «abierto») y
/// Nº71 G3-08 (campañas excluyen teléfonos de banco).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/ui/bandeja_whatsapp.dart';
import 'package:ironbody_gym/ui/campana_wa.dart';
import 'package:ironbody_gym/ui/cumpleanos.dart';

void main() {
  group('Nº68 G3-02: regaloAplicadoDesdeLecturas es fail-closed', () {
    test('meta dice sí → aplicado, sin consultar cortesías', () async {
      var cortesiasLeidas = false;
      final r = await regaloAplicadoDesdeLecturas(
        leerMeta: () async => true,
        leerCortesias: () async {
          cortesiasLeidas = true;
          return false;
        },
      );
      expect(r, isTrue);
      expect(cortesiasLeidas, isFalse);
    });

    test('meta no, cortesías sí → aplicado', () async {
      final r = await regaloAplicadoDesdeLecturas(
        leerMeta: () async => false,
        leerCortesias: () async => true,
      );
      expect(r, isTrue);
    });

    test('ninguna fuente → no aplicado', () async {
      final r = await regaloAplicadoDesdeLecturas(
        leerMeta: () async => false,
        leerCortesias: () async => false,
      );
      expect(r, isFalse);
    });

    test('error leyendo la meta → la excepción SUBE (no false)',
        () async {
      await expectLater(
        regaloAplicadoDesdeLecturas(
          leerMeta: () async => throw StateError('sqlite roto'),
          leerCortesias: () async => false,
        ),
        throwsStateError,
      );
    });

    test('error leyendo cortesías → la excepción SUBE (no false)',
        () async {
      await expectLater(
        regaloAplicadoDesdeLecturas(
          leerMeta: () async => false,
          leerCortesias: () async => throw StateError('sqlite roto'),
        ),
        throwsStateError,
      );
    });
  });

  group('Nº69 G3-04: marcar atendido tras tarjeta compartida', () {
    test('compartió y confirmó → marca', () {
      expect(
          debeMarcarAtendidoTrasTarjeta(compartio: true, confirmado: true),
          isTrue);
    });
    test('compartió pero NO confirmó → no marca', () {
      expect(
          debeMarcarAtendidoTrasTarjeta(compartio: true, confirmado: false),
          isFalse);
    });
    test('cerró la previa sin compartir → no marca', () {
      expect(
          debeMarcarAtendidoTrasTarjeta(compartio: false, confirmado: true),
          isFalse);
    });
  });

  group('Nº70 G3-05: estado del ítem de campaña tras abrir WhatsApp',
      () {
    test('abrió → abierto', () {
      expect(estadoItemTrasAbrirWa(abrio: true), 'abierto');
    });
    test('no abrió (false o excepción) → vuelve a pendiente', () {
      expect(estadoItemTrasAbrirWa(abrio: false), 'pendiente');
    });
  });

  group('Nº71 G3-08: esClienteDePrueba cubre los rangos de banco',
      () {
    test('teléfono 500000xx con id distinto de prueba → prueba', () {
      expect(esClienteDePrueba({'id': 999, 'telefono': '50000012'}),
          isTrue);
    });
    test('teléfono 510000xx con prefijo 53 → prueba', () {
      expect(esClienteDePrueba({'id': 999, 'movil': '5351000099'}),
          isTrue);
    });
    test('ids de prueba 238/239/241 → prueba', () {
      for (final id in [238, 239, 241]) {
        expect(esClienteDePrueba({'id': id, 'telefono': '58191577'}),
            isTrue);
      }
    });
    test('cliente real → no es prueba', () {
      expect(esClienteDePrueba({'id': 100, 'telefono': '58191577'}),
          isFalse);
    });
  });
}
