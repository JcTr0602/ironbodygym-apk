/// Yunque 4 — pines de L3-1 y L3-2 (patrón de fuente M6-6):
///
/// - L3-1: la vista previa de la VENTA RÁPIDA desde el
///   detalle del suplemento envuelve su contenido en un
///   desplazable (el gemelo que d2fdade dejó sin envolver
///   en Y3: el mismo comprobante completo desbordaba en
///   pantallas bajas).
/// - L3-2: la TabBar de la Vista previa del cliente (sobre
///   grafito fijo) fija su etiqueta activa en el naranja
///   local: la del tabBarTheme se resuelve por brillo y en
///   tema claro cae a 3,73:1 sobre ese grafito.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('L3-1 · la vista previa de venta del detalle va en '
      'SingleChildScrollView', () {
    // La previa se unificó en componentes.dart
    // (confirmarVentaConVistaPrevia, A8d-11): el diálogo
    // «Confirma la venta» vive ahí para la venta rápida,
    // la completa y la del detalle.
    final src = File('lib/ui/componentes.dart').readAsStringSync();
    final i = src.indexOf("titulo: 'Confirma la venta'");
    expect(i, greaterThan(0));
    final ventana = src.substring(i, i + 700);
    // E1-G3: el diálogo es hoy el DialogoApp de la casa y
    // el desplazamiento lo pone ÉL (1.36, 136-282):
    // envuelve el contenido en SingleChildScrollView
    // salvo que el llamador pase contenidoSinScroll. El
    // contrato L3-1 (contenido desplazable, sin desborde
    // en pantallas bajas) se conserva por esa vía.
    expect(ventana.contains('contenidoSinScroll: true'),
        isFalse,
        reason: 'la vista previa no debe renunciar al '
            'scroll del DialogoApp');
    final comp = File('lib/ui/componentes.dart').readAsStringSync();
    final j = comp.indexOf('class DialogoApp');
    expect(j, greaterThan(0));
    expect(
        comp
            .substring(j, j + 6000)
            .contains('SingleChildScrollView(child: contenido)'),
        isTrue,
        reason: 'DialogoApp ya no envuelve el contenido '
            'en el desplazable de la casa');
  });

  test('L3-2 · la TabBar de la vista previa fija labelColor '
      'en el naranja local', () {
    final src =
        File('lib/ui/vista_previa_cliente.dart').readAsStringSync();
    final i = src.indexOf('TabBar(');
    expect(i, greaterThan(0));
    final ventana = src.substring(i, i + 1200);
    expect(ventana.contains('labelColor: _naranja'), isTrue,
        reason: 'sobre el grafito fijo de esta pantalla la '
            'etiqueta activa no puede venir del tema');
    expect(ventana.contains('unselectedLabelColor: Colors.white70'),
        isTrue);
  });
}
