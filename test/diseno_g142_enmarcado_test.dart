/// 1.42 · DISENO-C11-ENMARCADO-SYNC — cazador del enmarcado de
/// tarjetas en Gestión (reflejo de DISENO-C11 de Clientes 1.2).
///
/// Fija: el token `bordeTarjeta` (oscuro 0x40FFFFFF = blanco 25 %,
/// claro 0xFFA9B4C4), que `Tarjeta` y el `cardTheme` lo usan por
/// defecto, que `colorBorde` explícito sigue ganando, que `borde`
/// conserva su rol (controles/entradas/divisores) sin cambiar, y
/// que los 16 contenedores de sección que no pasaban por `Tarjeta`
/// ni `Card` usan el marco visible.
///
/// Lo que NO fija: el aspecto en captura real (lo juzga el banco
/// Android + la compuerta visual); las superficies solo-dueño no
/// se capturan en banco (identidad de entrenador).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

/// Colores de borde de TODOS los Container del árbol con un
/// `BoxDecoration` con borde (la Tarjeta pinta el suyo ahí).
List<Color> _bordes(WidgetTester tester) {
  final colores = <Color>[];
  for (final c in tester.widgetList<Container>(find.byType(Container))) {
    final dec = c.decoration;
    if (dec is BoxDecoration && dec.border is Border) {
      colores.add((dec.border as Border).top.color);
    }
  }
  return colores;
}

Future<BuildContext> _bombear(
  WidgetTester tester,
  ThemeData tema,
  Widget hijo,
) async {
  late BuildContext ctx;
  await tester.pumpWidget(MaterialApp(
    theme: tema,
    home: Builder(builder: (c) {
      ctx = c;
      return Scaffold(body: hijo);
    }),
  ));
  // MaterialApp anima el cambio de tema: sin avanzar el
  // reloj, Theme.of seguiría devolviendo el tema anterior
  // en los re-bombeos del mismo test.
  await tester.pump(const Duration(seconds: 1));
  return ctx;
}

void main() {
  group('G142 · token bordeTarjeta', () {
    test('oscuro es blanco al 25 % (0x40FFFFFF)', () {
      expect(AppColores.bordeTarjetaOscuro, const Color(0x40FFFFFF));
    });

    test('claro es gris acero (0xFFA9B4C4)', () {
      expect(AppColores.bordeTarjetaClaro, const Color(0xFFA9B4C4));
    });

    test('borde conserva su rol y sus valores (sin cambio)', () {
      expect(AppColores.bordeOscuro, const Color(0xFF3A3A3A));
      expect(AppColores.bordeClaro, const Color(0xFFE0E0E0));
      expect(AppTema.tacticoOscuro().colorScheme.outline,
          AppColores.bordeOscuro);
      expect(AppTema.sol().colorScheme.outline, AppColores.bordeClaro);
    });

    testWidgets('bordeTarjeta(context) por brillo y alto contraste',
        (tester) async {
      var ctx = await _bombear(
          tester, AppTema.tacticoOscuro(), const SizedBox());
      expect(AppColores.bordeTarjeta(ctx), AppColores.bordeTarjetaOscuro);
      ctx = await _bombear(tester, AppTema.sol(), const SizedBox());
      expect(AppColores.bordeTarjeta(ctx), AppColores.bordeTarjetaClaro);
      ctx = await _bombear(
          tester, AppTema.oscuroAltoContraste(), const SizedBox());
      expect(AppColores.bordeTarjeta(ctx), Colors.white);
      ctx = await _bombear(
          tester, AppTema.claroAltoContraste(), const SizedBox());
      expect(AppColores.bordeTarjeta(ctx), Colors.black);
    });
  });

  group('G142 · Tarjeta usa bordeTarjeta por defecto', () {
    testWidgets('rama sin toque, oscuro', (tester) async {
      await _bombear(tester, AppTema.tacticoOscuro(),
          const Tarjeta(child: Text('Contenido')));
      expect(_bordes(tester), contains(AppColores.bordeTarjetaOscuro));
    });

    testWidgets('rama sin toque, claro', (tester) async {
      await _bombear(tester, AppTema.sol(),
          const Tarjeta(child: Text('Contenido')));
      expect(_bordes(tester), contains(AppColores.bordeTarjetaClaro));
    });

    testWidgets('rama tocable (onTap), oscuro', (tester) async {
      await _bombear(tester, AppTema.tacticoOscuro(),
          Tarjeta(onTap: () {}, child: const Text('Contenido')));
      expect(_bordes(tester), contains(AppColores.bordeTarjetaOscuro));
    });

    testWidgets('colorBorde explícito sigue ganando', (tester) async {
      await _bombear(
          tester,
          AppTema.tacticoOscuro(),
          const Tarjeta(
              colorBorde: AppColores.error, child: Text('Contenido')));
      expect(_bordes(tester), contains(AppColores.error));
      expect(_bordes(tester), isNot(contains(
          AppColores.bordeTarjetaOscuro)));
    });
  });

  group('G142 · cardTheme', () {
    test('táctico oscuro: lado = bordeTarjeta', () {
      final forma = AppTema.tacticoOscuro().cardTheme.shape
          as RoundedRectangleBorder;
      expect(forma.side.color, AppColores.bordeTarjetaOscuro);
      expect(forma.side.width, 1);
    });

    test('Sol: lado = bordeTarjeta (1.50 B5a-05 lo unifica)', () {
      // 1.50 (B5a-05) SUSTITUYE la decisión fijada aquí en
      // la 1.42: el sobreMarca a 1,5 px era un cuarto
      // lenguaje de borde; la tarjeta de Sol habla el
      // mismo marco que el resto (bordeTarjetaClaro, 1).
      final forma =
          AppTema.sol().cardTheme.shape as RoundedRectangleBorder;
      expect(forma.side.width, 1);
      expect(forma.side.color, AppColores.bordeTarjetaClaro);
    });
  });

  group('G142 · decisiones fijadas (no regresión silenciosa)', () {
    testWidgets('AppElevacion.borde habla bordeTarjeta (B5a-05)',
        (tester) async {
      // 1.50 (B5a-05) SUSTITUYE lo fijado en la 1.42: el
      // helper de elevación usa el marco de tarjeta, no
      // luzBarra (24 % frente al 25 % del marco).
      final ctx = await _bombear(
          tester, AppTema.tacticoOscuro(), const SizedBox());
      expect(AppElevacion.borde(ctx, 1).top.color,
          AppColores.bordeTarjetaOscuro);
      expect(AppColores.luzBarra, const Color(0x3DFFFFFF));
    });

    test('contenedores de sección sueltos usan bordeTarjeta', () {
      // Conteo por archivo de los 16 contenedores auditados
      // (burbuja y gráfica de Inicio, banner y panel de
      // Administración, cabecera de ficha, comprobantes,
      // tarjeta de producto, ejercicio, resultados de
      // búsqueda, pendiente, panel de módulos, gráfica de
      // pago diario, invitado, arqueo, KPIs, cierre y
      // vista previa de campaña): 20 ocurrencias en total.
      const esperados = <String, int>{
        'lib/ui/dashboard.dart': 2,
        'lib/ui/admin.dart': 2,
        'lib/ui/ficha_secciones.dart': 1,
        'lib/ui/confirmacion_cobro.dart': 2,
        'lib/ui/suplementos.dart': 1,
        'lib/ui/editor_rutinas_gym.dart': 1,
        'lib/ui/buscar.dart': 2,
        'lib/ui/pendiente.dart': 1,
        'lib/ui/panel_modulos.dart': 1,
        'lib/ui/pago_diario.dart': 1,
        'lib/ui/invitados.dart': 1,
        'lib/ui/arqueo.dart': 1,
        'lib/ui/servicios_estadisticas.dart': 1,
        'lib/ui/reporte_margenes.dart': 1,
        'lib/ui/cierre_turno.dart': 1,
        'lib/ui/campana_wa.dart': 1,
      };
      var total = 0;
      for (final e in esperados.entries) {
        final texto = File(e.key).readAsStringSync();
        final n = 'AppColores.bordeTarjeta(context)'
            .allMatches(texto)
            .length;
        expect(n, e.value, reason: e.key);
        total += n;
      }
      expect(total, 20);
      // Las dos ramas de Tarjeta también usan el token.
      final componentes =
          File('lib/ui/componentes.dart').readAsStringSync();
      expect('AppColores.bordeTarjeta(context)'
          .allMatches(componentes)
          .length, 2);
    });
  });
}
