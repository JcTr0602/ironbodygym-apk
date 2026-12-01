/// INV-RESTOS-G142 — tres restos de APP de Invitados/Plus
/// destapados por el carril de servidor (INV-SERVIDOR-G142,
/// INFORME.md + result.json en
/// ~/workspace/cola-123/gestion/inv_servidor_1.42/):
///
/// - F4 (app): la app republicaba plus_venta_cripto='1' a
///   info_publica desde Ajustes y revertía el arreglo de
///   servidor. El pago cripto no existe (descartado por Jc
///   el 2026-11-30): la publicación lleva cripto en '0'
///   aunque el estado local diga otra cosa.
/// - N4 (app): clavesPrecioSinFijar inyectaba 1000 si
///   faltaba precio_app_plus; ahora cuenta como sin fijar
///   y la franja «Por revisar» lo nombra «Precio del Plus
///   sin fijar». La app no inventa el precio.
/// - F12 (app): el Dashboard cuenta los Plus vigentes
///   desde invitados_resumen().plus (la fuente de la
///   lista), no desde la página de listar(): un convertido
///   con Plus residual NO suma.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque2_resto.dart';
import 'package:ironbody_gym/invitados.dart';
import 'package:ironbody_gym/ui/panel_por_revisar.dart';

void main() {
  group('F4 — el cripto nunca se publica encendido', () {
    test('el payload publicado lleva cripto en 0 aunque el '
        'ajuste local diga 1', () {
      final pub = ajustesComoInfoPublica(const {
        'plus_venta_activa': 1,
        'plus_venta_transferencia': 1,
        'plus_venta_cripto': 1,
      });
      expect(pub['plus_venta_cripto'], '0');
      expect(pub['plus_venta_activa'], '1');
      expect(pub['plus_venta_transferencia'], '1');
    });

    test('el payload también fuerza 0 con el ajuste en texto',
        () {
      final pub = ajustesComoInfoPublica(const {
        'plus_venta_cripto': '1',
      });
      expect(pub['plus_venta_cripto'], '0');
    });

    test('la reconciliación re-marca el 1 público con el 0 '
        'forzado (se autocorrige en la siguiente sync)', () {
      final locales = ajustesComoInfoPublica(const {
        'plus_venta_cripto': 1,
      });
      final deriva = derivaInfoPublica(
        locales: locales,
        publicos: const {'plus_venta_cripto': '1'},
      );
      expect(deriva, {'plus_venta_cripto': '0'});
    });

    test('el estado leído de ajustes nunca enciende cripto',
        () {
      expect(
          ventaPlusDesdeAjustes(const {'plus_venta_cripto': 1})
              .cripto,
          isFalse);
      expect(
          textoEstadoVentaPlus(const {'plus_venta_cripto': 1}),
          isNot(contains('Cripto')));
    });
  });

  group('N4 — precio del Plus sin fijar, sin 1000 inventado',
      () {
    test('sin precio_app_plus en el móvil cuenta como sin '
        'fijar', () {
      expect(clavesPrecioSinFijar(const {'mensualidad': 4000}),
          contains('precio_app_plus'));
    });

    test('con precio_app_plus válido no cuenta', () {
      expect(
          clavesPrecioSinFijar(const {'precio_app_plus': 1200}),
          isNot(contains('precio_app_plus')));
    });

    test('precio_app_plus en cero o texto inválido cuenta',
        () {
      expect(clavesPrecioSinFijar(const {'precio_app_plus': 0}),
          contains('precio_app_plus'));
      expect(
          clavesPrecioSinFijar(const {'precio_app_plus': 'x'}),
          contains('precio_app_plus'));
    });

    test('la franja Por revisar lo nombra «Precio del Plus '
        'sin fijar»', () {
      final items = pendientesPorModulo(const FotoPendientesModulos(
          preciosSinFijar: ['precio_app_plus']))[ModuloPanel.configuracion]!;
      expect(items, hasLength(1));
      expect(items.single.titulo, 'Precio del Plus sin fijar');
    });
  });

  group('F12 — Plus vigentes desde invitados_resumen', () {
    // Escenario: 3 invitados con Plus en la lista, uno de
    // ellos CONVERTIDO con Plus residual (la página vieja de
    // listar lo marcaba plus_activo y el conteo local daba
    // 3). El resumen del servidor — la fuente de la lista —
    // dice plus=2: el convertido no cuenta.
    InvitadosService servicioEscenario() => InvitadosService(
          rpc: (nombre, params) async {
            if (nombre == 'invitados_resumen') {
              return {
                'total': 9,
                'plus': 2,
                'plus_por_vencer': 0,
                'por_expirar': 0,
                'nuevos': 4,
                'caducados': 0,
                'convertidos': 4,
              };
            }
            if (nombre == 'invitados_listar') {
              return {
                'invitados': [
                  {
                    'id': '1',
                    'nombre': 'Activo Uno',
                    'estado': 'activo',
                    'plus_activo': true,
                  },
                  {
                    'id': '2',
                    'nombre': 'Activo Dos',
                    'estado': 'activo',
                    'plus_activo': true,
                  },
                  {
                    'id': '3',
                    'nombre': 'Convertido Con Plus',
                    'estado': 'convertido',
                    'plus_activo': true,
                  },
                ],
              };
            }
            throw StateError('RPC inesperada: $nombre');
          },
        );

    test('la cifra del Dashboard (resumen) no cuenta al '
        'convertido con Plus', () async {
      final svc = servicioEscenario();
      final resumen = await svc.resumen();
      expect(resumen, isNotNull);
      expect(resumen!.plus, 2);
    });

    test('control: el conteo viejo sobre la página sí '
        'sobrecontaba (3) — por eso se migró la fuente',
        () async {
      final svc = servicioEscenario();
      final lista = await svc.listar(filtro: 'todos', limite: 500);
      expect(lista.where((i) => i.plusActivo).length, 3,
          reason: 'la página incluye al convertido: contar '
              'desde listar() era el defecto F12');
    });
  });
}
