/// 1.51 · Pieza A de campo (orden expresa de Jc, 2026-12-15):
/// «Eliminar definitivamente» en el Panel del dueño de la
/// ficha, reutilizando la maquinaria viva de la Papelera
/// (doble confirmación + elegirModoEliminacion + op
/// eliminar_cliente con payloadOpEliminarCliente).
///
/// - entrenador: el Panel del dueño no existe y la entrada
///   tampoco;
/// - dueño, modo 'conservar' (el preseleccionado del diálogo
///   compartido): se encola eliminar_cliente con el payload
///   exacto y el espejo queda como cáscara 'eliminado';
/// - dueño, modo 'todo': se encola con modo 'todo' y el
///   espejo desaparece;
/// - al terminar, la ficha se cierra (como al ir a papelera).
///
/// Arnés: el de la Jornada (jornada_ayudas), como en
/// cortesia_136_test.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/ficha.dart';

import 'jornada_ayudas.dart';

String _sumarDias(String iso, int dias) => DateTime.parse(iso)
    .add(Duration(days: dias))
    .toIso8601String()
    .substring(0, 10);

Future<void> _sembrarCliente(int id, {required String pagadoHasta}) async {
  await LocalDb.instance.upsertMirror('clientes', id, {
    'id': id,
    'nombre': 'Eliminar Caso $id',
    'estado': 'activo',
    'pagado_hasta': pagadoHasta,
    'telefono': '58112233',
    'carnet': '900115',
    'sexo': 'M',
  }, 1);
}

Future<void> _cerrar(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump(const Duration(seconds: 65));
  }
}

Future<void> _asentar(WidgetTester tester) =>
    jornadaDrenar(tester, vueltas: 24, ms: 100);

/// Lanzadera: la ficha se EMPUJA como ruta (como en la app
/// real, sobre la portada) — si fuera la ruta raíz, el
/// Navigator.pop del cierre no podría sacarla y la aserción
/// de «la ficha se cierra» no probaría nada.
class _Lanzadera extends StatelessWidget {
  const _Lanzadera(this.clienteId);
  final int clienteId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ElevatedButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => FichaScreen(clienteId: clienteId),
            ),
          ),
          child: const Text('Abrir ficha'),
        ),
      ),
    );
  }
}

Future<void> _abrirFicha(WidgetTester tester, int id) async {
  jornadaViewport(tester);
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(fontFamily: 'Roboto'),
    home: _Lanzadera(id),
  ));
  await _asentar(tester);
  await tester.tap(find.text('Abrir ficha'));
  await _asentar(tester);
}

/// Va a la pestaña «App y gestión», abre el Panel del dueño
/// (nace plegado) y deja la fila «Eliminar definitivamente»
/// a la vista y tocable.
Future<void> _irAEliminar(WidgetTester tester) async {
  await jornadaEsperar(tester, find.text('App y gestión'));
  await tester.tap(find.text('App y gestión'));
  await _asentar(tester);
  final scrollable2 = find.descendant(
      of: find.byKey(const PageStorageKey<String>('ficha-pestana-2')),
      matching: find.byType(Scrollable));
  await tester.scrollUntilVisible(find.text('Panel del dueño'), 120,
      scrollable: scrollable2);
  await tester.drag(scrollable2, const Offset(0, -200));
  await _asentar(tester);
  await tester.tap(find.text('Panel del dueño'));
  await _asentar(tester);
  // La fila es la PRIMERA del panel: basta asegurarla
  // visible (un arrastre fijo la dejaría bajo la cabecera
  // compacta y el toque no caería en ella).
  await tester.ensureVisible(find.text('Eliminar definitivamente'));
  await _asentar(tester);
}

/// Recorre las dos confirmaciones de la Papelera, en su
/// orden y con sus textos.
Future<void> _confirmarDosVeces(WidgetTester tester) async {
  await jornadaEsperar(tester, find.text('Eliminar para siempre'));
  await tester.tap(find.text('Eliminar para siempre'));
  await _asentar(tester);
  await jornadaEsperar(tester, find.text('Sí, eliminar'));
  await tester.tap(find.text('Sí, eliminar'));
  await _asentar(tester);
  await jornadaEsperar(tester, find.text('¿Cómo eliminar?'));
}

void main() {
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  group('1.51 · Eliminar definitivamente desde la ficha', () {
    testWidgets(
        'entrenador: el Panel del dueño no existe y la entrada '
        '«Eliminar definitivamente» tampoco', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionEntrenador(tester);
      final hoy = hoyHabanaIso();
      await _sembrarCliente(70, pagadoHasta: _sumarDias(hoy, 10));
      await _abrirFicha(tester, 70);

      expect(find.text('Panel del dueño'), findsNothing);
      expect(find.text('Eliminar definitivamente'), findsNothing);
      expect(await jornadaOpsTodas('eliminar_cliente'), isEmpty);
      await _cerrar(tester);
    });

    testWidgets(
        'dueño + modo conservar: encola eliminar_cliente con '
        'payloadOpEliminarCliente(id, conservar), el espejo '
        'queda eliminado y la ficha se cierra', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      final hoy = hoyHabanaIso();
      await _sembrarCliente(71, pagadoHasta: _sumarDias(hoy, 10));
      await _abrirFicha(tester, 71);
      await _irAEliminar(tester);

      await tester.tap(find.text('Eliminar definitivamente'));
      await _confirmarDosVeces(tester);
      // El diálogo compartido preselecciona 'conservar': su
      // botón de peligro lo nombra.
      await jornadaEsperar(tester, find.text('Eliminar conservando'));
      await tester.tap(find.text('Eliminar conservando'));
      await jornadaDrenar(tester, vueltas: 10);

      final ops = await jornadaOpsTodas('eliminar_cliente');
      expect(ops, hasLength(1));
      expect(
          jornadaPayloadDe(ops.single),
          payloadOpEliminarCliente(clienteId: 71, modo: 'conservar'),
          reason: 'el payload es EXACTAMENTE el de la Papelera');
      final espejo = (await LocalDb.instance.allMirror('clientes'))
          .firstWhere((c) => c['id'] == 71);
      expect(espejo['estado'], 'eliminado',
          reason: 'en modo conservar el espejo queda como '
              'cáscara eliminada, como en la Papelera');
      // La ruta tarda un drenaje más en salir del árbol
      // (transición de pop en curso al medir la op).
      await _asentar(tester);
      expect(find.byType(FichaScreen), findsNothing,
          reason: 'al terminar, la ficha se cierra');
      await _cerrar(tester);
    });

    testWidgets(
        'dueño + modo todo: encola eliminar_cliente con '
        'payloadOpEliminarCliente(id, todo) y el espejo '
        'desaparece', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      final hoy = hoyHabanaIso();
      await _sembrarCliente(72, pagadoHasta: _sumarDias(hoy, 10));
      await _abrirFicha(tester, 72);
      await _irAEliminar(tester);

      await tester.tap(find.text('Eliminar definitivamente'));
      await _confirmarDosVeces(tester);
      // Se elige la opción «Eliminar todo» del diálogo de
      // modo y se confirma con el botón de peligro, que pasa
      // a llamarse igual: se toca el último (el botón).
      await tester.tap(find.text('Eliminar todo').first);
      await _asentar(tester);
      await tester.tap(find.text('Eliminar todo').last);
      await jornadaDrenar(tester, vueltas: 10);

      final ops = await jornadaOpsTodas('eliminar_cliente');
      expect(ops, hasLength(1));
      expect(jornadaPayloadDe(ops.single),
          payloadOpEliminarCliente(clienteId: 72, modo: 'todo'));
      final espejo = (await LocalDb.instance.allMirror('clientes'))
          .where((c) => c['id'] == 72);
      expect(espejo, isEmpty,
          reason: 'en modo todo el espejo se borra, como en '
              'la Papelera');
      await _asentar(tester);
      expect(find.byType(FichaScreen), findsNothing);
      await _cerrar(tester);
    });
  });
}
