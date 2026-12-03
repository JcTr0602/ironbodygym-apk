/// YUNQUE 1.42 → 1.43 · C-3: residuos de la autocorrección
/// F4 en la reconciliación de info_publica, adjudicados
/// contra el estado POST-Y-1 (la 1.42 reabrió el cripto:
/// la clave se publica y se lee como las demás).
///
/// (a) SUPERADO — sin código: F4 forzaba '0' y por eso un
/// '1' público heredado sin ajuste local era un residuo a
/// corregir. Y-1 retiró el forzado y fijó la regla general
/// «sin ajuste local no hay verdad que imponer» para TODAS
/// las claves gestionadas. El primer test lo documenta.
///
/// (b) VIVO — corregido aquí: una marca pendiente durable
/// con un valor VIEJO (encolada por la app anterior) no
/// entraba en la comparación de deriva: si el valor
/// público ya igualaba al local, no había deriva, nadie
/// sobrescribía la marca y esta se republicaba UNA vez
/// (oscilación de un ciclo). La deriva ahora compara
/// también contra las marcas pendientes: si la marca
/// difiere del ajuste local, hay deriva y la re-marca
/// (INSERT OR REPLACE) la sobrescribe ANTES de republicar
/// en el mismo pase.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/invitados.dart';

void main() {
  group('C-3 (a) · adjudicado SUPERADO por Y-1 (documental)', () {
    test('sin ajuste local, ninguna clave gestionada entra '
        'en el mapa — la regla Y-1, igual para el cripto que '
        'para el precio', () {
      expect(ajustesComoInfoPublica(const {}), isEmpty);
      expect(
          ajustesComoInfoPublica(const {'precio_app_plus': 1000}),
          {'precio_app_plus': '1000'},
          reason: 'la ausencia del ajuste de cripto NO es un '
              'residuo F4: es la regla vigente para todas');
      expect(
          ajustesComoInfoPublica(const {'plus_venta_cripto': 1}),
          {'plus_venta_cripto': '1'},
          reason: 'con ajuste local, el cripto se publica '
              'como las demás (Y-1)');
    });
  });

  group('C-3 (b) · la deriva mira también las marcas pendientes',
      () {
    test('marca pendiente vieja (1) con público ya en el valor '
        'local (0): hay deriva y la re-marca la sobrescribe',
        () {
      final deriva = derivaInfoPublica(
        locales: const {'plus_venta_cripto': '0'},
        publicos: const {'plus_venta_cripto': '0'},
        pendientes: const {'plus_venta_cripto': '1'},
      );
      expect(deriva, {'plus_venta_cripto': '0'},
          reason: 'sin mirar las marcas, esta deriva salía '
              'vacía y el 1 viejo se republicaba una vez');
    });

    test('marca pendiente igual al local: no hay deriva por '
        'ese lado', () {
      final deriva = derivaInfoPublica(
        locales: const {'plus_venta_cripto': '0'},
        publicos: const {'plus_venta_cripto': '0'},
        pendientes: const {'plus_venta_cripto': '0'},
      );
      expect(deriva, isEmpty);
    });

    test('sin marcas (parámetro ausente), el comportamiento '
        'histórico no cambia: manda la comparación con lo '
        'público', () {
      expect(
          derivaInfoPublica(
            locales: const {'precio_app_plus': '1000'},
            publicos: const {'precio_app_plus': '900'},
          ),
          {'precio_app_plus': '1000'});
      expect(
          derivaInfoPublica(
            locales: const {'precio_app_plus': '1000'},
            publicos: const {'precio_app_plus': '1000'},
          ),
          isEmpty);
    });

    test('marca pendiente de una clave SIN ajuste local no '
        'se toca: no hay verdad que imponer (regla Y-1)', () {
      final deriva = derivaInfoPublica(
        locales: const {'precio_app_plus': '1000'},
        publicos: const {'precio_app_plus': '1000'},
        pendientes: const {'plus_venta_cripto': '1'},
      );
      expect(deriva, isEmpty,
          reason: 'la reconciliación solo corrige marcas de '
              'claves con ajuste local; las demás marcas son '
              'guardados deliberados en vuelo');
    });
  });
}
