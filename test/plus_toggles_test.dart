/// PLUS-TOGGLES (orden de Jc 2026-11-26): los interruptores
/// de venta del App Plus viven en Administración (Centro de
/// Precios) y viajan como el precio editable. Estas pruebas
/// fijan las dos puras del camino:
/// - ventaPlusDesdeAjustes: defaults del comportamiento
///   vigente (venta y transferencia activas, cripto dormido)
///   y lectura tolerante de los valores guardados.
/// - ajustesComoInfoPublica: la republicación a info_publica
///   lleva los interruptores como '0'/'1' (la forma que leen
///   plus_cotizar y plus_estado), junto al precio de siempre.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque2_resto.dart';
import 'package:ironbody_gym/invitados.dart';

void main() {
  group('ventaPlusDesdeAjustes', () {
    test('sin claves: defaults del comportamiento vigente', () {
      final v = ventaPlusDesdeAjustes(const {});
      expect(v.activa, isTrue);
      expect(v.transferencia, isTrue);
      expect(v.cripto, isFalse);
    });

    test('valores numéricos 0/1 mandan (salvo cripto: F4-G142)',
        () {
      final v = ventaPlusDesdeAjustes(const {
        'plus_venta_activa': 0,
        'plus_venta_transferencia': 0,
        'plus_venta_cripto': 1,
      });
      expect(v.activa, isFalse);
      expect(v.transferencia, isFalse);
      // INV-RESTOS-G142 (F4): aunque el ajuste local diga 1,
      // el cripto sale apagado — el pago cripto no existe.
      expect(v.cripto, isFalse);
    });

    test('valores en texto y bool se leen con tolerancia', () {
      final v = ventaPlusDesdeAjustes(const {
        'plus_venta_activa': '0',
        'plus_venta_transferencia': true,
        'plus_venta_cripto': '1',
      });
      expect(v.activa, isFalse);
      expect(v.transferencia, isTrue);
      expect(v.cripto, isFalse,
          reason: 'F4-G142: ni en texto se enciende el cripto');
    });

    test('una clave en null no apaga nada: manda su default', () {
      final v = ventaPlusDesdeAjustes(const {
        'plus_venta_activa': null,
        'plus_venta_cripto': null,
      });
      expect(v.activa, isTrue);
      expect(v.cripto, isFalse);
    });

    test('las claves del frente son las tres acordadas', () {
      expect(
          kClavesVentaPlus,
          containsAll([
            'plus_venta_activa',
            'plus_venta_transferencia',
            'plus_venta_cripto',
          ]));
    });
  });

  group('republicación a info_publica', () {
    test('los interruptores entran en las claves desde ajustes',
        () {
      expect(
          kClavesInfoPublicaDesdeAjustes,
          containsAll([
            'precio_app_plus',
            'plus_venta_activa',
            'plus_venta_transferencia',
            'plus_venta_cripto',
          ]));
    });

    test('la forma publicada de un flag es su entero en texto',
        () {
      final pub = ajustesComoInfoPublica(const {
        'precio_app_plus': 1000,
        'plus_venta_activa': 0,
        'plus_venta_transferencia': 1,
        'plus_venta_cripto': 0,
      });
      expect(pub['precio_app_plus'], '1000');
      expect(pub['plus_venta_activa'], '0');
      expect(pub['plus_venta_transferencia'], '1');
      expect(pub['plus_venta_cripto'], '0');
    });

    test('sin ajuste local no se impone valor público', () {
      final pub = ajustesComoInfoPublica(const {});
      expect(pub, isEmpty);
    });
  });

  group('textoEstadoVentaPlus (ADJ-SISG-08)', () {
    test('sin claves: activa por transferencia (defaults)', () {
      expect(textoEstadoVentaPlus(const {}),
          'Activa · Transferencia');
    });

    test('venta apagada manda sobre los métodos', () {
      expect(
          textoEstadoVentaPlus(const {
            'plus_venta_activa': 0,
            'plus_venta_transferencia': 1,
            'plus_venta_cripto': 1,
          }),
          'Venta apagada');
    });

    test('el cripto ya no se nombra como método (F4-G142)', () {
      expect(
          textoEstadoVentaPlus(const {'plus_venta_cripto': 1}),
          'Activa · Transferencia');
    });

    test('solo cripto guardado = sin métodos activos (F4-G142)',
        () {
      expect(
          textoEstadoVentaPlus(const {
            'plus_venta_transferencia': 0,
            'plus_venta_cripto': 1,
          }),
          'Activa · Sin métodos activos');
    });

    test('activa sin métodos activos se dice tal cual', () {
      expect(
          textoEstadoVentaPlus(const {
            'plus_venta_transferencia': 0,
          }),
          'Activa · Sin métodos activos');
    });
  });
}
