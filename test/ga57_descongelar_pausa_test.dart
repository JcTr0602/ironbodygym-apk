// 1.39 · G-A-57 — Descongelar CIERRA la pausa aprobada.
//
// El defecto: la lista de Congelados (y la ficha) ofrecían
// «Descongelar» por la vía legada (op cambiar_estado) sin
// cerrar la congelación APROBADA del cliente: la pausa
// seguía viva en el servidor y materializaba sus días
// sobre un cliente ya activo, mientras la bandeja de
// Congelaciones la seguía enseñando como aprobada.
//
// Contrato que fijan estos tests:
// · Con pausa aprobada, el diálogo lo dice y el botón es
//   «Descongelar y cerrar»: primero va el cierre por la
//   vía oficial (admin_cerrar_congelacion) y SOLO si el
//   cierre sale bien se encola cambiar_estado. En el
//   arnés el servidor está caído (127.0.0.1:9), así que el
//   cierre sale mal y la prueba de fuego es que NO se
//   encola nada y el cliente sigue congelado: las dos
//   pantallas siguen de acuerdo.
// · Sin pausa aprobada, la vía legada de siempre intacta:
//   se encola cambiar_estado → activo y el espejo se
//   actualiza.
// · El servicio nuevo (aprobadasDeCliente/cerrarAprobadas)
//   cumple su triestado y su conteo.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/congelaciones_gestion.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/congelados.dart';

import 'jornada_ayudas.dart';

String _iso(DateTime d) => isoHabana(d).substring(0, 10);

Future<void> _sembrarClienteCongelado(int id, String nombre) async {
  final hoy = ahoraHabana();
  await LocalDb.instance.upsertMirror('clientes', id, {
    'id': id,
    'nombre': nombre,
    'estado': 'congelado',
    'pagado_hasta': _iso(hoy.add(const Duration(days: 20))),
    'telefono': '58112233',
    'carnet': '900115',
    'sexo': 'M',
  }, 1);
}

Future<void> _sembrarPausa(
  String id,
  int clienteId, {
  required DateTime desde,
  required DateTime hasta,
}) async {
  // El espejo de congelaciones es de id TEXT (uuid): la
  // siembra fiel usa upsertMirrorTexto, como el pull real.
  await LocalDb.instance.upsertMirrorTexto('cliente_congelaciones', id, {
    'id': id,
    'cliente_id': clienteId,
    'cliente_nombre': 'Cliente $clienteId',
    'motivo_categoria': 'viaje',
    'motivo': 'Viaje de trabajo',
    'estado': 'aprobada',
    'desde': _iso(desde),
    'hasta': _iso(hasta),
    'inicio_efectivo': _iso(desde),
    'hasta_efectivo': null,
    'dias_a_extender': 10,
  }, 1);
}

void main() {
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  group('G-A-57 · descongelar cierra la pausa', () {
    testWidgets(
        'con pausa aprobada en curso y el cierre rechazado '
        '(sin servidor): NO se encola cambiar_estado y el '
        'cliente sigue congelado', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      final hoy = ahoraHabana();
      await _sembrarClienteCongelado(30, 'Pausa Al Descongelar');
      await _sembrarPausa('cg-ga57-1', 30,
          desde: hoy.subtract(const Duration(days: 2)),
          hasta: hoy.add(const Duration(days: 8)));
      jornadaViewport(tester);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: const CongeladosScreen(),
      ));
      await jornadaEsperar(tester, find.text('Pausa Al Descongelar'));
      // La fila sabe que hay pausa en curso.
      expect(find.textContaining('Congelación hasta'), findsOneWidget);

      await tester.tap(find.text('Descongelar'));
      await jornadaDrenar(tester, vueltas: 6);
      // El diálogo dice la verdad completa y el botón
      // nombra los dos actos.
      await jornadaEsperar(tester, find.text('Descongelar y cerrar'));
      expect(find.textContaining('Tiene una congelación en curso'),
          findsOneWidget);
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Descongelar y cerrar')));
      await jornadaDrenar(tester);
      // El cierre no salió (servidor caído): se dice y NO
      // se afirma «descongelado».
      await jornadaEsperar(
          tester, find.textContaining('No se pudo descongelar'));
      expect(find.textContaining('descongelado · congelación cerrada'),
          findsNothing);

      await tester.runAsync(() async {
        final ops = await jornadaOpsTodas('cambiar_estado');
        expect(
            ops.where((o) => jornadaPayloadDe(o)['cliente_id'] == 30),
            isEmpty,
            reason: 'con la pausa viva no puede encolarse '
                'el cambio de estado legado');
        final filas = await LocalDb.instance.allMirror('clientes');
        final c30 = filas.firstWhere((f) => f['id'] == 30);
        expect(c30['estado'], 'congelado',
            reason: 'el espejo no se toca si el cierre falló');
      });
      // Y la lista lo sigue enseñando como congelado.
      expect(find.text('Pausa Al Descongelar'), findsOneWidget);
      await jornadaCerrarCascara(tester);
    });

    testWidgets(
        'sin pausa aprobada: la vía legada de siempre '
        'encola cambiar_estado y actualiza el espejo',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await _sembrarClienteCongelado(31, 'Legado Sin Pausa');
      jornadaViewport(tester);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: const CongeladosScreen(),
      ));
      await jornadaEsperar(tester, find.text('Legado Sin Pausa'));

      await tester.tap(find.text('Descongelar'));
      await jornadaDrenar(tester, vueltas: 6);
      await jornadaEsperar(
          tester,
          find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text('Descongelar')));
      // Sin pausa, el diálogo es el de siempre (sin la
      // frase del cierre).
      expect(find.textContaining('Tiene una congelación'),
          findsNothing);
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Descongelar')));
      await jornadaDrenar(tester);
      await jornadaEsperar(
          tester, find.text('Legado Sin Pausa descongelado'));

      await tester.runAsync(() async {
        final ops = await jornadaOpsTodas('cambiar_estado');
        final deEl = ops
            .where((o) => jornadaPayloadDe(o)['cliente_id'] == 31)
            .toList();
        expect(deEl, hasLength(1));
        expect(jornadaPayloadDe(deEl.single)['estado'], 'activo');
        final filas = await LocalDb.instance.allMirror('clientes');
        expect(filas.firstWhere((f) => f['id'] == 31)['estado'],
            'activo');
      });
      await jornadaCerrarCascara(tester);
    });

    testWidgets(
        'servicio: aprobadasDeCliente distingue la pausa '
        'real del vacío y cerrarAprobadas cuenta y falla '
        'sin servidor', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      final hoy = ahoraHabana();
      await _sembrarClienteCongelado(32, 'Servicio Pausa');
      // Programada (aún no empieza): también es aprobada
      // viva y también hay que cerrarla al descongelar.
      await _sembrarPausa('cg-ga57-2', 32,
          desde: hoy.add(const Duration(days: 3)),
          hasta: hoy.add(const Duration(days: 12)));

      await tester.runAsync(() async {
        final svc = CongelacionesService.instance;
        final de32 = await svc.aprobadasDeCliente(32);
        expect(de32.ok, isTrue);
        expect(de32.datos, hasLength(1));
        expect(de32.datos.single.id, 'cg-ga57-2');

        final deNadie = await svc.aprobadasDeCliente(999);
        expect(deNadie.ok, isTrue);
        expect(deNadie.datos, isEmpty);

        final vacio = await svc.cerrarAprobadas(const [],
            cerradoPorNombre: 'Dueño Test');
        expect(vacio.ok, isTrue);
        expect(vacio.cerradas, 0);

        // Sin servidor, el cierre de la real sale mal y
        // no cuenta ninguna como cerrada.
        final fallo = await svc.cerrarAprobadas(de32.datos,
            cerradoPorNombre: 'Dueño Test');
        expect(fallo.ok, isFalse);
        expect(fallo.cerradas, 0);
      });
      await jornadaCerrarCascara(tester);
    });
  });
}
