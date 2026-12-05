/// YUNQUE 1.37 · Correcciones COBRO-CARNET (E-01, E-02, E-03).
///
/// E-01 (ALTA): el aviso «Cliente en congelación» (137-26) solo
/// vivía en la ficha y solo para la pausa NUEVA. Todo cobro pasa
/// por el embudo `pagoDialogo` (ficha, Listas, pantalla Cobrar
/// del Dock, Directorio/Buscar y Papelera): el aviso central,
/// con el predicado fusionado (pausa nueva O estado legado
/// 'congelado'), debe aparecer UNA vez, ANTES del Paso 1, y
/// cancelar no cobra nada.
///
/// E-02 (ALTA): unicidad de carnet sobre el valor COMPLETO
/// (contrato aprobado por Jc): el de 6 dígitos también bloquea
/// en la edición (motivoBloqueoEdicion); el de 11 ya bloqueaba;
/// el propio cliente nunca se bloquea a sí mismo; compartir
/// solo la fecha (6 contra 11) NO es duplicado exacto.
///
/// E-03 (ALTA en la 1.37; DEROGADO por la 1.37.1,
/// rectificación de Jc 2026-11-20): la edición ya no juzga
/// el formato del carnet en ningún caso — ni intacto ni
/// cambiado: un carnet cambiado a 9 dígitos guarda igual;
/// sin cambios se responde «Sin cambios».
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/buscar.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/dialogo_pago.dart';
import 'package:ironbody_gym/ui/ficha.dart';
import 'package:ironbody_gym/ui/listas.dart';
import 'package:ironbody_gym/ui/pago.dart';

import 'jornada_ayudas.dart';

String _iso(DateTime d) => isoHabana(d).substring(0, 10);

Future<void> _sembrarCliente(int id, Map<String, dynamic> fila) async {
  await LocalDb.instance.upsertMirror('clientes', id, fila, 1);
}

Future<void> _sembrarPausaNueva(int clienteId) async {
  final hoy = ahoraHabana();
  await LocalDb.instance.upsertMirror('cliente_congelaciones', 1, {
    'id': 'cg-yunque-$clienteId',
    'cliente_id': clienteId,
    'cliente_nombre': 'Cliente $clienteId',
    'motivo_categoria': 'viaje',
    'motivo': 'Viaje',
    'estado': 'aprobada',
    'desde': _iso(hoy.subtract(const Duration(days: 2))),
    'hasta': _iso(hoy.add(const Duration(days: 8))),
    'inicio_efectivo': _iso(hoy.subtract(const Duration(days: 2))),
    'hasta_efectivo': _iso(hoy.add(const Duration(days: 8))),
    'dias_a_extender': 10,
  }, 1);
}

/// Abre pagoDialogo desde un botón y devuelve su futuro.
Future<Future<Map<String, dynamic>?>> _abrirPagoDialogo(
    WidgetTester tester, Map<String, dynamic> cliente) async {
  late Future<Map<String, dynamic>?> fut;
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(fontFamily: 'Roboto'),
    home: Builder(
      builder: (ctx) => ElevatedButton(
        onPressed: () {
          fut = pagoDialogo(ctx, cliente);
        },
        child: const Text('cobrar-yunque'),
      ),
    ),
  ));
  await tester.tap(find.text('cobrar-yunque'));
  return fut;
}

Future<void> _esperarTexto(WidgetTester tester, String texto) async {
  for (var i = 0; i < 60 && find.text(texto).evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

void main() {
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  group('E-01 · aviso de congelación en el embudo pagoDialogo', () {
    testWidgets('legado (estado congelado): avisa una vez, antes '
        'del Paso 1, y cancelar devuelve null sin cobrar',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      jornadaViewport(tester);
      final futuro =
          _iso(ahoraHabana().add(const Duration(days: 20)));
      final fut = await _abrirPagoDialogo(tester, {
        'id': 30,
        'nombre': 'Legado Congelado',
        'estado': 'congelado',
        'pagado_hasta': futuro,
        'carnet': '900115',
      });
      await _esperarTexto(tester, 'Cliente en congelación');
      expect(find.text('Cliente en congelación'), findsOneWidget,
          reason: 'E-01: el legado también dispara el aviso '
              'fusionado en el embudo');
      expect(find.textContaining('ya no se le devolverán'),
          findsOneWidget);
      expect(find.text('Pago — Legado Congelado'), findsNothing,
          reason: 'el aviso va ANTES del diálogo de pago');
      await tester.tap(find.text('Cancelar'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(await fut, isNull,
          reason: 'cancelar en el aviso no cobra nada');
      expect(find.text('Pago — Legado Congelado'), findsNothing);
      await jornadaCerrarCascara(tester);
    });

    testWidgets('pausa NUEVA en curso (espejo): avisa una vez y '
        'aceptar abre el Paso 1 sin segundo aviso', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      jornadaViewport(tester);
      await tester.runAsync(() async {
        await _sembrarPausaNueva(31);
      });
      final futuro =
          _iso(ahoraHabana().add(const Duration(days: 20)));
      final fut = await _abrirPagoDialogo(tester, {
        'id': 31,
        'nombre': 'Pausa Nueva',
        'estado': 'activo',
        'pagado_hasta': futuro,
        'carnet': '900115',
      });
      await _esperarTexto(tester, 'Cliente en congelación');
      expect(find.text('Cliente en congelación'), findsOneWidget);
      expect(find.text('Pago — Pausa Nueva'), findsNothing);
      await tester.tap(find.text('Cobrar de todos modos'));
      await _esperarTexto(tester, 'Pago — Pausa Nueva');
      expect(find.text('Pago — Pausa Nueva'), findsOneWidget,
          reason: 'aceptado el aviso, el cobro sigue su curso');
      expect(find.text('Cliente en congelación'), findsNothing,
          reason: 'exactamente UN aviso por cobro');
      // Cerrar el Paso 1 por la vía de cancelar del propio paso:
      // se descarta la ruta para no dejar diálogos colgados.
      Navigator.of(tester.element(find.byType(Navigator).first))
          .pop();
      await tester.pump(const Duration(milliseconds: 400));
      expect(await fut, isNull);
      await jornadaCerrarCascara(tester);
    });

    testWidgets('sin congelación: no hay aviso y el Paso 1 abre '
        'directo', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      jornadaViewport(tester);
      final futuro =
          _iso(ahoraHabana().add(const Duration(days: 20)));
      final fut = await _abrirPagoDialogo(tester, {
        'id': 32,
        'nombre': 'Cliente Normal',
        'estado': 'activo',
        'pagado_hasta': futuro,
        'carnet': '900115',
      });
      await _esperarTexto(tester, 'Pago — Cliente Normal');
      expect(find.text('Pago — Cliente Normal'), findsOneWidget);
      expect(find.text('Cliente en congelación'), findsNothing);
      Navigator.of(tester.element(find.byType(Navigator).first))
          .pop();
      await tester.pump(const Duration(milliseconds: 400));
      expect(await fut, isNull);
      await jornadaCerrarCascara(tester);
    });
  });

  group('E-01 · costuras de pantallas ensambladas', () {
    testWidgets('Ficha de un legado congelado: Cobrar avisa '
        'antes del diálogo de pago', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      jornadaViewport(tester);
      final futuro =
          _iso(ahoraHabana().add(const Duration(days: 20)));
      await tester.runAsync(() async {
        await _sembrarCliente(33, {
          'id': 33,
          'nombre': 'Ficha Legado',
          'estado': 'congelado',
          'pagado_hasta': futuro,
          'telefono': '58112233',
          'carnet': '900115',
          'sexo': 'M',
        });
      });
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: const FichaScreen(clienteId: 33),
      ));
      await jornadaEsperar(tester, find.text('Cobrar'));
      await tester.tap(find.text('Cobrar'));
      await jornadaEsperar(
          tester, find.text('Cliente en congelación'));
      expect(find.text('Cliente en congelación'), findsOneWidget,
          reason: 'E-01: la ficha ya no es la única vía con '
              'aviso, y el legado también lo recibe');
      expect(find.text('Pago — Ficha Legado'), findsNothing);
      await tester.tap(find.text('Cancelar'));
      for (var i = 0;
          i < 40 &&
              find.text('Cliente en congelación').evaluate().isNotEmpty;
          i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(find.text('Cliente en congelación'), findsNothing);
      expect(find.text('Pago — Ficha Legado'), findsNothing);
      await jornadaCerrarCascara(tester);
    });

    testWidgets('Listas (pestaña «Al día») con pausa nueva: '
        'la fila vive sin botón rápido (G1-09)',
        (tester) async {
      // Re-fijado (suite 1.39): el guion original suponía el
      // botón rápido en la fila del pausado de «Al día» y el
      // aviso previo al tocarlo. G1-09 (nº77 del consolidado,
      // oleada) retiró de «Al día» las acciones de
      // vencimiento del pausado y de la Casa
      // (sinAccionesVencimiento): no hay botón que tocar.
      // El aviso previo de congelación sigue cazado donde
      // el cobro sí existe: la Pantalla Cobrar del Dock y
      // el Directorio, en los guiones hermanos de este
      // mismo grupo E-01.
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      jornadaViewport(tester);
      // Al día y en pausa: la fila vive en «Al día» (en
      // atrasados la pausa queda fuera por el cortocircuito
      // de vencidos).
      final futuro =
          _iso(ahoraHabana().add(const Duration(days: 20)));
      await tester.runAsync(() async {
        await _sembrarCliente(34, {
          'id': 34,
          'nombre': 'Lista Pausa',
          'estado': 'activo',
          'pagado_hasta': futuro,
          'telefono': '58112233',
          'carnet': '900115',
          'sexo': 'M',
        });
        await _sembrarPausaNueva(34);
      });
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: const ListasScreen(),
      ));
      await jornadaEsperar(tester, find.byType(TabBar));
      // La TabBar es desplazable y «Al día» nace fuera del
      // viewport de 420 dp: se trae a la vista y se toca la
      // pestaña (el Tab, no su texto animado).
      await tester.ensureVisible(find.byType(Tab).last);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byType(Tab).last);
      await jornadaEsperar(tester, find.text('Lista Pausa'));
      expect(find.text('Lista Pausa'), findsOneWidget,
          reason: 'la fila del pausado sí vive en «Al día»');
      expect(find.byType(BotonCobroRapidoFila), findsNothing,
          reason: 'G1-09: en «Al día» el pausado no lleva '
              'cobro rápido — sin acción fantasma de cobro');
      await jornadaCerrarCascara(tester);
    });

    testWidgets('Pantalla Cobrar del Dock con pausa nueva: '
        '«Pagar» avisa antes del diálogo de pago', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      jornadaViewport(tester);
      final futuro =
          _iso(ahoraHabana().add(const Duration(days: 20)));
      await tester.runAsync(() async {
        await _sembrarCliente(35, {
          'id': 35,
          'nombre': 'Dock Pausa',
          'estado': 'activo',
          'pagado_hasta': futuro,
          'telefono': '58112233',
          'carnet': '900115',
          'sexo': 'M',
        });
        await _sembrarPausaNueva(35);
      });
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: const PagoScreen(),
      ));
      await jornadaEsperar(tester, find.text('Dock Pausa'));
      await jornadaEsperar(tester, find.text('Pagar'));
      await tester.tap(find.text('Pagar').first);
      await jornadaEsperar(
          tester, find.text('Cliente en congelación'));
      expect(find.text('Cliente en congelación'), findsOneWidget,
          reason: 'E-01: la pantalla Cobrar cobraba en pausa '
              'sin aviso');
      expect(find.text('Pago — Dock Pausa'), findsNothing);
      await tester.tap(find.text('Cancelar'));
      await jornadaCerrarCascara(tester);
    });

    testWidgets('Directorio (Buscar) con pausa nueva: el menú '
        'rápido («COBRAR MES») avisa antes del diálogo de pago',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      jornadaViewport(tester);
      final futuro =
          _iso(ahoraHabana().add(const Duration(days: 20)));
      await tester.runAsync(() async {
        await _sembrarCliente(36, {
          'id': 36,
          'nombre': 'Directorio Pausa',
          'estado': 'activo',
          'pagado_hasta': futuro,
          'telefono': '58112233',
          'carnet': '900115',
          'sexo': 'M',
        });
        await _sembrarPausaNueva(36);
      });
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: const BuscarScreen(),
      ));
      await jornadaEsperar(tester, find.byType(TextField));
      await tester.enterText(find.byType(TextField).first,
          'Directorio Pausa');
      await jornadaEsperar(
          tester, find.text('Directorio Pausa'));
      // El menú rápido (pulsación larga) ofrece el cobro
      // sin mirar la pausa: es la vía silenciosa del
      // Directorio (el botón circular y la pastilla sí se
      // ocultan en pausa; el menú y el swipe, no). En la
      // 1.45 la hoja es la de Acciones rápidas A y el
      // cobro es su héroe «COBRAR MES» (antes, la fila
      // «Cobrar mes»); la acción que dispara es la misma
      // ('cobrar') y el aviso de E-01 vive tras ella.
      // El nombre aparece dos veces (campo de búsqueda y
      // fila): la pulsación va sobre la FILA (la última
      // coincidencia).
      await tester.longPress(find.text('Directorio Pausa').last);
      await jornadaEsperar(tester, find.text('COBRAR MES'));
      // La hoja del menú es alta y el héroe puede nacer
      // bajo el borde: se trae a la vista dentro de la hoja.
      await tester.ensureVisible(find.text('COBRAR MES'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('COBRAR MES'));
      await jornadaEsperar(
          tester, find.text('Cliente en congelación'));
      expect(find.text('Cliente en congelación'), findsOneWidget,
          reason: 'E-01: el Directorio cobraba en pausa sin '
              'aviso por menú rápido/swipe');
      expect(find.text('Pago — Directorio Pausa'), findsNothing);
      await tester.tap(find.text('Cancelar'));
      await jornadaCerrarCascara(tester);
    });
  });

  group('E-02 · motivoBloqueoEdicion: unicidad sobre el valor '
      'completo', () {
    Map<String, dynamic> fila(int id, String carnet,
            {String tel = ''}) =>
        {'id': id, 'nombre': 'Otro', 'carnet': carnet, 'telefono': tel};

    test('carnet de 6 idéntico en OTRO cliente bloquea', () {
      expect(
          motivoBloqueoEdicion(fila(2, '950220'), 1, '950220', ''),
          'carnet',
          reason: 'E-02: el contrato aprobado aplica la '
              'unicidad también a los 6 dígitos');
    });

    test('carnet de 11 idéntico en OTRO cliente bloquea (como '
        'hoy)', () {
      expect(
          motivoBloqueoEdicion(
              fila(2, '95022012345'), 1, '95022012345', ''),
          'carnet');
    });

    test('el MISMO cliente no se bloquea por su propio carnet '
        '(ni de 6 ni de 11)', () {
      expect(
          motivoBloqueoEdicion(fila(1, '950220'), 1, '950220', ''),
          isNull);
      expect(
          motivoBloqueoEdicion(
              fila(1, '95022012345'), 1, '95022012345', ''),
          isNull);
    });

    test('compartir solo la fecha (6 contra 11 ajeno) NO es '
        'duplicado exacto', () {
      expect(
          motivoBloqueoEdicion(
              fila(2, '95022012345'), 1, '950220', ''),
          isNull,
          reason: 'la unicidad es sobre el valor completo: '
              '950220 ≠ 95022012345');
      expect(
          motivoBloqueoEdicion(
              fila(2, '950220'), 1, '95022012345', ''),
          isNull);
    });

    test('otro carnet distinto no bloquea; el teléfono sigue '
        'bloqueando', () {
      expect(
          motivoBloqueoEdicion(fila(2, '960101'), 1, '950220', ''),
          isNull);
      expect(
          motivoBloqueoEdicion(
              fila(2, '960101', tel: '58112233'), 1, '950220',
              '58112233'),
          'teléfono');
    });
  });

  group('E-03 · ficha: el formato del carnet no bloquea la '
      'edición (1.37.1)', () {
    Future<void> abrirFichaEditar(
        WidgetTester tester, int id) async {
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: FichaScreen(clienteId: id),
      ));
      // E3-F: Editar es el icono de la cabecera.
      final editarCabecera = find.descendant(of: find.byType(AppBar), matching: find.byIcon(Icons.edit_rounded));
      await jornadaEsperar(tester, editarCabecera);
      await tester.scrollUntilVisible(editarCabecera, 120,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(editarCabecera);
      await jornadaEsperar(tester, find.text('Editar cliente'));
    }

    testWidgets('carnet de 7 intacto: cambiar el nombre guarda '
        'y el carnet sale tal cual en el payload', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      jornadaViewport(tester);
      final futuro =
          _iso(ahoraHabana().add(const Duration(days: 20)));
      await tester.runAsync(() async {
        await _sembrarCliente(40, {
          'id': 40,
          'nombre': 'Legado Siete',
          'estado': 'activo',
          'pagado_hasta': futuro,
          'telefono': '58112233',
          'carnet': '9502201',
          'sexo': 'M',
        });
      });
      await abrirFichaEditar(tester, 40);
      final campoNombre = find
          .descendant(
              of: find.byType(Dialog),
              matching: find.byType(TextField))
          .at(0);
      await tester.enterText(campoNombre, 'Legado Siete Editado');
      await tester.tap(find.text('Guardar'));
      await jornadaEsperar(tester, find.text('Cambios guardados'));
      expect(find.text('Cambios guardados'), findsOneWidget,
          reason: 'E-03: el carnet legado intacto no puede '
              'bloquear el resto de la edición');
      await tester.runAsync(() async {
        final espejo = await LocalDb.instance.allMirror('clientes');
        final fila =
            espejo.singleWhere((c) => c['id'] == 40);
        expect(fila['nombre'], 'Legado Siete Editado');
        expect(fila['carnet'], '9502201',
            reason: 'el carnet legado sale tal cual');
        final d = await LocalDb.instance.db;
        final ops = await d.query('ops_queue',
            where: 'tipo = ?', whereArgs: ['editar_cliente']);
        expect(ops, hasLength(1));
        final payload =
            jsonDecode(ops.first['payload'] as String) as Map;
        expect(payload['carnet'], '9502201');
      });
      await jornadaCerrarCascara(tester);
    });

    testWidgets('carnet legado intacto y SIN cambios: responde '
        '«Sin cambios», no «Carnet inválido»', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      jornadaViewport(tester);
      final futuro =
          _iso(ahoraHabana().add(const Duration(days: 20)));
      await tester.runAsync(() async {
        await _sembrarCliente(41, {
          'id': 41,
          'nombre': 'Legado Nueve',
          'estado': 'activo',
          'pagado_hasta': futuro,
          'telefono': '58112233',
          'carnet': '950220123',
          'sexo': 'F',
        });
      });
      await abrirFichaEditar(tester, 41);
      await tester.tap(find.text('Guardar'));
      await jornadaEsperar(tester, find.text('Sin cambios'));
      expect(find.text('Sin cambios'), findsOneWidget,
          reason: 'sin cambios reales se responde «Sin '
              'cambios»; el formato ya ni se juzga (1.37.1)');
      expect(find.textContaining('Carnet inválido'), findsNothing);
      await jornadaCerrarCascara(tester);
    });

    testWidgets('carnet CAMBIADO a 9 dígitos TAMPOCO bloquea: '
        'guarda y sale tal cual (regresión 1.37.1)',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      jornadaViewport(tester);
      final futuro =
          _iso(ahoraHabana().add(const Duration(days: 20)));
      await tester.runAsync(() async {
        await _sembrarCliente(42, {
          'id': 42,
          'nombre': 'Legado Diez',
          'estado': 'activo',
          'pagado_hasta': futuro,
          'telefono': '58112233',
          'carnet': '9502201234',
          'sexo': 'M',
        });
      });
      await abrirFichaEditar(tester, 42);
      final campoCarnet = find
          .descendant(
              of: find.byType(Dialog),
              matching: find.byType(TextField))
          .at(2);
      await tester.enterText(campoCarnet, '950220123');
      await tester.tap(find.text('Guardar'));
      await jornadaEsperar(tester, find.text('Cambios guardados'));
      expect(find.text('Cambios guardados'), findsOneWidget,
          reason: '1.37.1: cambiar el carnet a una longitud '
              'fuera de 6/11 ya no bloquea la edición — el '
              'formato nunca es una puerta');
      expect(find.textContaining('Carnet inválido'), findsNothing);
      await tester.runAsync(() async {
        final d = await LocalDb.instance.db;
        final ops = await d.query('ops_queue',
            where: 'tipo = ?', whereArgs: ['editar_cliente']);
        expect(ops, hasLength(1));
        final payload =
            jsonDecode(ops.first['payload'] as String) as Map;
        expect(payload['carnet'], '950220123',
            reason: 'el carnet de 9 dígitos sale tal cual');
      });
      await jornadaCerrarCascara(tester);
    });
  });
}
