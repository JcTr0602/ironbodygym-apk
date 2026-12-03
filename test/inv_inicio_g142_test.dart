// 1.42 (INV-INICIO-G142): la tarjeta «Invitados · App Plus»
// de Inicio — piezas F1/F20/F22+§3, C1/C2/C6, F21 y las de
// diseño D1/D2/D11·HD9/HD10/HD1/ND7/D12.
//
// Alcance de estos tests: la foto pura (celdas, segmentos,
// textos, cero verificado) y el widget de la tarjeta
// (colapso ND7, orden D1, dinero D2, toques con filtro
// F22, línea plegada por segmentos, «sin verificar» por
// fuente con reintento, dianas ≥48 y cifra de 4 dígitos a
// 360 dp). La integración en Home (segundo pase, slot en
// 3.ª posición) se verifica por compilación/analyze y por
// los tests de la bandeja; el ensamblado completo de Home
// no se ejercita aquí.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/invitados.dart';
import 'package:ironbody_gym/plus_reportes.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/tarjeta_invitados_plus.dart';

final _ahora = DateTime(2026, 12, 1, 12);

ReportePlus _reporte(String id, double monto,
        {DateTime? creadoEn, DateTime? resueltoEn}) =>
    ReportePlus(
      id: id,
      invitadoId: 'inv-$id',
      nombre: 'Invitado $id',
      telefono: '58191577',
      monto: monto,
      referencia: 'REF$id',
      banco: 'BANDEC',
      movilOrigen: '58191577',
      creadoEn: creadoEn ?? _ahora.subtract(const Duration(hours: 2)),
      resueltoEn: resueltoEn,
    );

/// Centinela del helper (panel Neon 1.42, P3-H1): sin él,
/// `pendientes: null` era indistinguible de «no se pasó el
/// argumento» y el `??` inyectaba 2 reportes — el null que
/// ND7 promete probar NUNCA llegaba a la foto, y el test
/// pasaba por los reportes, no por la rama null. Con el
/// centinela, null es null de verdad, también en vencidos.
const Object _sinPasar = Object();

FotoInvitadosInicio _foto({
  InvitadosConteos? resumen = const InvitadosConteos(
      total: 9, plus: 2, plusPorVencer: 1, porExpirar: 3, nuevos: 4),
  bool resumenDeFoto = false,
  bool resumenSinVerificar = false,
  Object? pendientes = _sinPasar,
  bool pendientesSinVerificar = false,
  Object? vencidos = _sinPasar,
  bool vencidosSinVerificar = false,
}) =>
    FotoInvitadosInicio(
      resumen: resumen,
      resumenDeFoto: resumenDeFoto,
      resumenSinVerificar: resumenSinVerificar,
      pendientes: identical(pendientes, _sinPasar)
          ? [_reporte('1', 1000), _reporte('2', 2000)]
          : (pendientes as List?)?.cast<ReportePlus>(),
      pendientesSinVerificar: pendientesSinVerificar,
      vencidos: identical(vencidos, _sinPasar)
          ? const []
          : (vencidos as List?)?.cast<ReportePlus>(),
      vencidosSinVerificar: vencidosSinVerificar,
    );

Widget _envolver(TarjetaInvitadosPlus t, {bool oscuro = false}) =>
    MaterialApp(
      theme: oscuro ? ThemeData.dark() : ThemeData.light(),
      home: Scaffold(body: SingleChildScrollView(child: t)),
    );

TarjetaInvitadosPlus _tarjeta(
  FotoInvitadosInicio foto, {
  void Function(String)? onLista,
  VoidCallback? onReportes,
  VoidCallback? onReintentar,
}) =>
    TarjetaInvitadosPlus(
      foto: foto,
      ahora: _ahora,
      onAbrirLista: onLista ?? (_) {},
      onAbrirReportes: onReportes ?? () {},
      onReintentar: onReintentar ?? () {},
    );

void main() {
  group('foto pura (D1, D2, §3, F21)', () {
    test('D1: celdas por urgencia — vence primero, volumen al final',
        () {
      final celdas = celdasInvitadosInicio(_foto());
      expect(celdas.map((c) => c.id),
          ['plus_por_vencer', 'por_expirar', 'todos', 'nuevos', 'plus']);
      expect(celdas.map((c) => c.filtro), [
        'plus_por_vencer',
        'por_expirar',
        'todos',
        'nuevos',
        'plus',
      ]);
    });

    test('reglas de cero de §3: la cifra en cero no produce celda', () {
      final celdas = celdasInvitadosInicio(_foto(
          resumen: const InvitadosConteos(total: 5)));
      expect(celdas.map((c) => c.id), ['todos']);
    });

    test('sin resumen no hay celdas (nada inventado)', () {
      expect(celdasInvitadosInicio(_foto(resumen: null)), isEmpty);
    });

    test('D2: la frase de reportes lleva el dinero en juego', () {
      expect(textoReportesPorConfirmar(_foto()),
          '2 reportes · 3.000 CUP por confirmar');
      expect(
          textoReportesPorConfirmar(
              _foto(pendientes: [_reporte('1', 1000)])),
          '1 reporte · 1.000 CUP por confirmar');
    });

    test('B-06 (1.43): el conteo es el exacto de la lista '
        'paginada, coherente con el monto (fuera el «100+» de F2)',
        () {
      final cien = [for (var i = 0; i < 100; i++) _reporte('$i', 1000)];
      final foto = _foto(pendientes: cien);
      expect(foto.reportesTxt, '100');
      expect(textoReportesPorConfirmar(foto),
          '100 reportes · 100.000 CUP por confirmar');
    });

    test('F21/HD1: segmentos solo si hay; vencidos solo recientes (7 días)',
        () {
      final reciente = _reporte('9', 1000,
          resueltoEn: _ahora.subtract(const Duration(days: 2)));
      final viejo = _reporte('8', 1000,
          resueltoEn: _ahora.subtract(const Duration(days: 30)));
      final segs = segmentosPlegadosInvitados(
          _foto(
            resumen: const InvitadosConteos(
                total: 9, caducados: 2, convertidos: 1),
            vencidos: [reciente, viejo],
          ),
          _ahora);
      expect(segs.map((s) => s.texto),
          ['2 caducados', '1 ya es cliente', '1 reporte vencido']);
      expect(segs.map((s) => s.filtro), ['caducados', 'convertidos', null]);
    });

    test('F10: caducados/convertidos null (servidor sin la clave) no se pintan',
        () {
      final segs = segmentosPlegadosInvitados(
          _foto(resumen: const InvitadosConteos(total: 9)), _ahora);
      expect(segs, isEmpty);
    });

    test('ND7: todo en cero verificado colapsa; sin verificar, no', () {
      const cero = InvitadosConteos();
      expect(
          _foto(resumen: cero, pendientes: const [])
              .todoEnCeroVerificado(_ahora),
          isTrue);
      expect(
          _foto(resumen: cero, pendientes: null)
              .todoEnCeroVerificado(_ahora),
          isFalse,
          reason: 'P3-H1: con el centinela, este null SÍ '
              'llega a la foto (antes el helper lo cambiaba '
              'por 2 reportes y el test pasaba por ellos)');
      expect(
          _foto(
                  resumen: cero,
                  pendientes: const [],
                  pendientesSinVerificar: true)
              .todoEnCeroVerificado(_ahora),
          isFalse);
      // Un invitado (volumen) ya no es «todo en cero».
      expect(
          _foto(
                  resumen: const InvitadosConteos(total: 1),
                  pendientes: const [])
              .todoEnCeroVerificado(_ahora),
          isFalse);
    });

    // Panel Neon 1.42 (P3-H1): cada fuente sin verificar,
    // AISLADA, impide afirmar el cero — la suite solo
    // ejercía pendientesSinVerificar sola y las demás
    // combinadas.
    test('ND7 (P3-H1): resumenSinVerificar aislado tampoco '
        'colapsa', () {
      const cero = InvitadosConteos();
      expect(
          _foto(
                  resumen: cero,
                  pendientes: const [],
                  resumenSinVerificar: true)
              .todoEnCeroVerificado(_ahora),
          isFalse,
          reason: 'el resumen no se verificó: no se afirma '
              '«Todo en orden»');
      // Y el resumen nunca leído (null), con todo lo demás
      // en cero verificado, tampoco.
      expect(
          _foto(resumen: null, pendientes: const [])
              .todoEnCeroVerificado(_ahora),
          isFalse);
    });

    test('ND7 (P3-H1): un vencido reciente leído impide el '
        'colapso; vencidos sin leer, no consta', () {
      const cero = InvitadosConteos();
      final reciente = _reporte('9', 1000,
          resueltoEn: _ahora.subtract(const Duration(days: 2)));
      expect(
          _foto(
                  resumen: cero,
                  pendientes: const [],
                  vencidos: [reciente])
              .todoEnCeroVerificado(_ahora),
          isFalse,
          reason: 'la línea plegada tiene algo: no es «todo '
              'en cero»');
      // DEF-P3H1-01 (corregido): con vencidos NUNCA leídos
      // (null) y su marca sin verificar, el getter no puede
      // afirmar el cero — la tarjeta no colapsa a «Todo en
      // orden ✓» sin haber leído la fuente de vencidos
      // (ND7 estricta: «ningún cero sin verificar»).
      expect(
          _foto(
                  resumen: cero,
                  pendientes: const [],
                  vencidos: null,
                  vencidosSinVerificar: true)
              .todoEnCeroVerificado(_ahora),
          isFalse,
          reason: 'los vencidos no se verificaron: no se '
              'afirma «Todo en orden»');
    });

    // YUNQUE 1.42 (B-01): la alimentación del resumen en
    // Home — resumen() devuelve null en fallo (nunca
    // lanza); con foto previa en cero, el pase fallido
    // dejaba resumenSinVerificar en falso y la tarjeta
    // colapsaba sobre un resumen no verificado en ese
    // pase. El resolvedor puro marca SIEMPRE sin
    // verificar cuando el pase no trajo lectura.
    group('B-01: resolverResumenPaseInvitados', () {
      const cero = InvitadosConteos();

      test('con lectura buena manda ella, verificada', () {
        final r = resolverResumenPaseInvitados(
            leido: cero, previo: null, previoDeFoto: false, cache: null);
        expect(r.resumen, cero);
        expect(r.deFoto, isFalse);
        expect(r.sinVerificar, isFalse);
      });

      test('pase fallido con previo en cero: se conserva '
          'pero SIN VERIFICAR (no colapsa ND7)', () {
        final r = resolverResumenPaseInvitados(
            leido: null,
            previo: cero,
            previoDeFoto: false,
            cache: null);
        expect(r.resumen, cero);
        expect(r.sinVerificar, isTrue);
        final foto = _foto(
            resumen: r.resumen,
            resumenDeFoto: r.deFoto,
            resumenSinVerificar: r.sinVerificar,
            pendientes: const []);
        expect(foto.todoEnCeroVerificado(_ahora), isFalse,
            reason: 'el cero del pase anterior no se afirma '
                'en un pase que no leyó');
      });

      test('sin previo, la caché sostiene como foto y sin '
          'verificar', () {
        final r = resolverResumenPaseInvitados(
            leido: null, previo: null, previoDeFoto: false, cache: cero);
        expect(r.resumen, cero);
        expect(r.deFoto, isTrue);
        expect(r.sinVerificar, isTrue);
      });

      test('sin lectura, sin previo y sin caché: null y '
          'sin verificar', () {
        final r = resolverResumenPaseInvitados(
            leido: null, previo: null, previoDeFoto: false, cache: null);
        expect(r.resumen, isNull);
        expect(r.sinVerificar, isTrue);
      });
    });
  });

  group('widget de la tarjeta', () {
    testWidgets('ND7: colapsa a una línea tocable que abre la lista',
        (tester) async {
      String? filtro;
      await tester.pumpWidget(_envolver(_tarjeta(
        _foto(resumen: const InvitadosConteos(), pendientes: const []),
        onLista: (f) => filtro = f,
      )));
      expect(find.byKey(const ValueKey('invitados-inicio-colapsada')),
          findsOneWidget);
      expect(
          find.text('Invitados · App Plus — Todo en orden ✓'),
          findsOneWidget);
      expect(find.byKey(const ValueKey('invitados-inicio-tarjeta')),
          findsNothing);
      await tester.tap(find.text('Invitados · App Plus — Todo en orden ✓'));
      expect(filtro, 'todos');
    });

    testWidgets(
        'D1+D2: reportes primero con su dinero; rejilla por urgencia; '
        'cada toque abre su filtro (F22)', (tester) async {
      final filtros = <String>[];
      var reportes = 0;
      await tester.pumpWidget(_envolver(_tarjeta(
        _foto(),
        onLista: filtros.add,
        onReportes: () => reportes++,
      )));
      // La fila de reportes va SOBRE la rejilla (urgencia).
      final yReportes = tester
          .getTopLeft(find.byKey(const ValueKey('invitados-inicio-reportes')))
          .dy;
      final yCelda = tester
          .getTopLeft(
              find.byKey(const ValueKey('invitados-inicio-celda-todos')))
          .dy;
      expect(yReportes, lessThan(yCelda));
      expect(find.text('2 reportes · 3.000 CUP por confirmar'),
          findsOneWidget);
      await tester
          .tap(find.byKey(const ValueKey('invitados-inicio-reportes')));
      expect(reportes, 1);
      await tester
          .tap(find.byKey(const ValueKey('invitados-inicio-celda-plus')));
      await tester.tap(
          find.byKey(const ValueKey('invitados-inicio-celda-por_expirar')));
      await tester.tap(
          find.byKey(const ValueKey('invitados-inicio-cabecera')));
      expect(filtros, ['plus', 'por_expirar', 'todos']);
    });

    testWidgets('D11·HD9: las celdas miden al menos 48 de alto',
        (tester) async {
      await tester.pumpWidget(_envolver(_tarjeta(_foto())));
      for (final id in [
        'plus_por_vencer',
        'por_expirar',
        'todos',
        'nuevos',
        'plus'
      ]) {
        final size = tester.getSize(
            find.byKey(ValueKey('invitados-inicio-celda-$id')));
        expect(size.height, greaterThanOrEqualTo(48),
            reason: 'celda $id');
      }
      final cab = tester.getSize(
          find.byKey(const ValueKey('invitados-inicio-cabecera')));
      expect(cab.height, greaterThanOrEqualTo(48));
    });

    testWidgets('HD10: cifra de 4 dígitos a 360 dp sin desbordar',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_envolver(_tarjeta(_foto(
        resumen: const InvitadosConteos(
            total: 1234, plus: 2345, plusPorVencer: 3456,
            porExpirar: 4567, nuevos: 5678),
      ))));
      expect(tester.takeException(), isNull);
      expect(find.text('1234'), findsOneWidget);
      expect(find.text('3456'), findsOneWidget);
    });

    testWidgets(
        'C1/C2: una fuente caída se dice «sin verificar» con reintento '
        'y no afirma ceros de esa fuente', (tester) async {
      var reintentos = 0;
      await tester.pumpWidget(_envolver(_tarjeta(
        _foto(
          resumen: null,
          resumenSinVerificar: true,
          pendientes: null,
          pendientesSinVerificar: true,
        ),
        onReintentar: () => reintentos++,
      )));
      expect(find.text('Invitados: sin verificar'), findsOneWidget);
      expect(
          find.text('Reportes por confirmar: sin verificar'), findsOneWidget);
      // Sin rejilla de ceros ni colapso «todo en orden».
      expect(find.byKey(const ValueKey('invitados-inicio-colapsada')),
          findsNothing);
      expect(find.text('0'), findsNothing);
      await tester.tap(find.text('Reintentar').first);
      expect(reintentos, 1);
    });

    // Panel Neon 1.42 (P3-H1): la degradación es POR
    // FUENTE — el test C1/C2 de arriba tumba resumen y
    // pendientes a la vez; aquí cae UNA sola y la otra se
    // pinta con sus cifras.
    testWidgets(
        'C1 (P3-H1): solo el resumen caído — los reportes '
        'se pintan con su dinero', (tester) async {
      await tester.pumpWidget(_envolver(_tarjeta(
        _foto(
          resumen: null,
          resumenSinVerificar: true,
          pendientes: [_reporte('1', 1000)],
        ),
      )));
      expect(find.text('Invitados: sin verificar'), findsOneWidget);
      expect(find.text('1 reporte · 1.000 CUP por confirmar'),
          findsOneWidget,
          reason: 'la fuente viva pinta su cifra y su dinero');
      expect(find.text('Reportes por confirmar: sin verificar'),
          findsNothing);
      expect(find.byKey(const ValueKey('invitados-inicio-colapsada')),
          findsNothing,
          reason: 'sin colapso «Todo en orden» con una '
              'fuente sin verificar');
    });

    testWidgets(
        'C2 (P3-H1): solo los reportes caídos — la rejilla '
        'del resumen se pinta entera', (tester) async {
      await tester.pumpWidget(_envolver(_tarjeta(
        _foto(
          pendientes: null,
          pendientesSinVerificar: true,
        ),
      )));
      expect(find.text('Reportes por confirmar: sin verificar'),
          findsOneWidget);
      expect(find.text('Invitados: sin verificar'), findsNothing);
      // La rejilla del resumen (vivo) pinta sus celdas.
      expect(
          find.byKey(const ValueKey('invitados-inicio-celda-todos')),
          findsOneWidget);
      expect(find.text('9'), findsOneWidget,
          reason: 'el total del resumen vivo se pinta');
      expect(find.byKey(const ValueKey('invitados-inicio-colapsada')),
          findsNothing);
    });

    testWidgets('C1: la foto guardada se pinta marcada como foto',
        (tester) async {
      await tester.pumpWidget(_envolver(_tarjeta(_foto(
        resumenDeFoto: true,
        resumenSinVerificar: true,
        pendientes: null,
        pendientesSinVerificar: true,
      ))));
      expect(
          find.text('Sin conexión: cifras de la última foto guardada.'),
          findsOneWidget);
      // El bloque resumen SÍ pinta sus cifras (son la foto).
      expect(find.text('Invitados'), findsOneWidget);
      expect(find.text('9'), findsOneWidget);
    });

    testWidgets('F21: la línea plegada abre cada segmento a su destino',
        (tester) async {
      final filtros = <String>[];
      var reportes = 0;
      final reciente = _reporte('9', 1000,
          resueltoEn: _ahora.subtract(const Duration(days: 1)));
      await tester.pumpWidget(_envolver(_tarjeta(
        _foto(
          resumen: const InvitadosConteos(
              total: 9, caducados: 2, convertidos: 3),
          vencidos: [reciente],
        ),
        onLista: filtros.add,
        onReportes: () => reportes++,
      )));
      await tester.tap(find.text('2 caducados'));
      await tester.tap(find.text('3 ya son clientes'));
      await tester.tap(find.text('1 reporte vencido'));
      expect(filtros, ['caducados', 'convertidos']);
      expect(reportes, 1);
    });

    testWidgets('D12: en oscuro el dorado Plus usa su par declarado',
        (tester) async {
      await tester.pumpWidget(_envolver(_tarjeta(_foto()), oscuro: true));
      final icono = tester.widget<Icon>(
          find.byIcon(Icons.workspace_premium_rounded).first);
      expect(icono.color, AppColores.doradoPlusOscuro);
    });

    testWidgets('D12: en claro el dorado Plus es el de siempre',
        (tester) async {
      await tester.pumpWidget(_envolver(_tarjeta(_foto())));
      final icono = tester.widget<Icon>(
          find.byIcon(Icons.workspace_premium_rounded).first);
      expect(icono.color, AppColores.doradoPlus);
    });
  });
}
