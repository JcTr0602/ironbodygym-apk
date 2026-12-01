/// JORNADA 1.37 · Bloque B — S-07 (recogida en mano, H4).
/// S-08 vive en jornada137_recogida_anulacion_test.dart
/// (agrupación justificada allí: dos `jornadaPreparar` en un
/// mismo proceso dejan ciclos de sync zombis contra la BD
/// borrada y el segundo test se arrastra sin CPU).
///
/// Guion (GUIONES.md S-07/S-08), sobre la pantalla ENSAMBLADA
/// PendienteScreen con sesión de dueño y viewport 420×800:
/// - S-07: la puerta «Registrar recogida…» está siempre visible;
///   el selector trae el roster COMPLETO, incluido Gabriel, que
///   NO tiene ningún pago reportado («Sin pendiente»). Registrar
///   2000 → libro de entregas con marca anticipada + op
///   `liquidar_entrega_efectivo` en cola; el exceso se ve como
///   «Recogido sin aplicar». Cuando el pago del entrenador llega
///   después (espejo), el pendiente nace ya descontado (FIFO):
///   el exceso baja a 0 y el neto es 0.
/// - S-08: «Anular recogida» (solo dueño) con diálogo de monto y
///   entrenador; al confirmar, la op `anular_entrega_efectivo`
///   queda en cola y la recogida deja de descontar EN EL ACTO en
///   el lector local (el exceso desaparece de la pantalla).
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque2_resto.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/pendiente.dart';

import 'jornada_ayudas.dart';

const _tidGabriel = 222222;

Future<void> _sembrarRoster() async {
  await LocalDb.instance.setMeta(
    'usuarios_apk',
    jsonEncode([
      {'telegram_id': _tidGabriel, 'nombre': 'Gabriel', 'username': 'gabriel'},
      {'telegram_id': 333333, 'nombre': 'Duany', 'username': 'duany'},
    ]),
  );
}

Future<void> _montarPendiente(WidgetTester tester) async {
  jornadaViewport(tester);
  await tester.runAsync(() async {
    await tester.pumpWidget(const MaterialApp(home: PendienteScreen()));
  });
  await jornadaDrenar(tester, vueltas: 10);
}

/// Espera barata: giros cortos de E/S real + frames, en vez de
/// jornadaDrenar entero por vuelta (bajo contención de carriles
/// hermanos, cada vuelta de drenar cuesta segundos de reloj y
/// la espera se comía el presupuesto del archivo).
Future<void> _esperar(WidgetTester tester, Finder f) async {
  for (var i = 0; i < 120 && f.evaluate().isEmpty; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(f, findsWidgets);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'S-07 · recogida anticipada a entrenador SIN pagos: roster '
      'completo, libro + op en cola, «Recogido sin aplicar» y '
      'descuento FIFO al llegar el pago', (tester) async {
    final toques = ContadorToques();
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(_sembrarRoster);
    await _montarPendiente(tester);

    // La puerta existe aunque no haya NADA pendiente.
    await _esperar(tester, find.text('Registrar recogida…'));
    expect(find.text('Nada pendiente de recoger.'), findsOneWidget);

    // 1 toque: la puerta de pantalla abre el selector del roster.
    await toques.tap(tester, find.text('Registrar recogida…'));
    await jornadaDrenar(tester, vueltas: 6);
    await _esperar(tester, find.text('Sin pendiente'));
    // El caso central: Gabriel sale SIN ningún pago reportado.
    expect(find.text('Gabriel'), findsWidgets);
    expect(find.text('Duany'), findsWidgets);
    expect(find.text('Sin pendiente'), findsWidgets,
        reason: 'ambos entrenadores sin pagos: «Sin pendiente»');

    // 1 toque: elegir a Gabriel.
    await toques.tap(tester, find.text('Gabriel').first);
    await jornadaDrenar(tester, vueltas: 6);
    await _esperar(tester, find.text('Pendiente visible: 0 CUP'));

    // 1 toque (foco+tecleo): el monto. La confirmación:
    // 1.41 (pieza 9) — el diálogo confirma con el
    // deslizador de la casa, no con un botón «Registrar»:
    // se arrastra el pulgar hasta el final del carril
    // (cuenta como el toque de confirmar de siempre).
    await toques.campo(tester, find.byType(TextField), '2000');
    // El deslizador vive en el CONTENIDO del diálogo
    // (pieza 9c), que en la superficie del test se
    // desplaza: hay que traerlo a la vista antes de
    // arrastrar (el botón viejo vivía en las acciones,
    // siempre visibles).
    await tester
        .ensureVisible(find.byKey(const ValueKey('deslizar-pulgar')));
    await tester.pump();
    await tester.drag(find.byKey(const ValueKey('deslizar-pulgar')),
        const Offset(600, 0));
    toques.n++;
    // La confirmación del deslizador corre en el reloj
    // falso (200 ms): se avanza antes de leer.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    // Dato en su sitio: libro local con marca anticipada y op en
    // cola. La lectura va tras registrar, sondeando en
    // tiempo real hasta que la fila aterriza: el ciclo
    // de sync del arnés corre contra un servidor muerto y, al
    // procesar el «rechazo», la fila optimista del libro se
    // limpia (el mismo trato que una rechazada real); la op
    // queda en la cola con su estado de fallo.
    List<Map<String, Object?>>? libro;
    for (var i = 0; i < 25; i++) {
      libro = await tester.runAsync(() async {
        final d = await LocalDb.instance.db;
        return d.query('entregas_efectivo');
      });
      if (libro != null && libro.isNotEmpty) break;
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(libro, hasLength(1), reason: 'una fila en el libro de entregas');
    final ops = await tester.runAsync(
        () => jornadaOpsTodas('liquidar_entrega_efectivo'));
    expect(ops, hasLength(1), reason: 'la op de recogida quedó encolada');
    final payload = jornadaPayloadDe(ops!.single);
    expect(payload['anticipada'], isTrue,
        reason: 'sin pagos previos, la recogida nace anticipada');
    expect((payload['monto_entregado'] as num).toDouble(), 2000);

    // La pantalla enseña el exceso como «Recogido sin aplicar».
    await _montarPendiente(tester);
    await _esperar(tester, find.text('Gabriel'));
    await toques.tap(tester, find.text('Gabriel').first);
    await jornadaDrenar(tester, vueltas: 6);
    await _esperar(tester, find.text('Recogido sin aplicar'));
    expect(find.text('Recogido sin aplicar'), findsOneWidget);
    // E1-G3: las cifras se pintan con fmtMonto.
    expect(find.textContaining('2.000 CUP'), findsWidgets);
    // Lector local: todo lo recogido está sin aplicar (no hay pagos).
    final deltaAntes = await tester
        .runAsync(() => pendienteDeltaC1(_tidGabriel));
    expect(deltaAntes, 0,
        reason: 'sin pagos, el pendiente neto es 0: lo recogido '
            'es exceso sin aplicar, no un negativo');

    // El servidor CONFIRMA la recogida (lo que el pull real
    // haría): la fila baja al espejo y la op queda aplicada.
    // Sin este paso, el ciclo del arnés — contra un servidor
    // muerto que devuelve 400 — procesa la op como rechazada
    // y limpia la fila optimista del libro, y el FIFO no se
    // puede observar (artefacto del arnés, no del producto:
    // la batería recogida_137 usa servidor falso 201 por esto).
    await tester.runAsync(() async {
      final d = await LocalDb.instance.db;
      final fila = libro!.single;
      await LocalDb.instance.upsertMirror('espejo_entregas_efectivo', 1, {
        'op_uuid': fila['op_uuid'],
        'entrenador_telegram_id': _tidGabriel,
        'monto_entregado': 2000.0,
        'fecha_habana': fila['fecha_habana'],
        'autor_dueno_id': 735772141,
        'creada_ts': fila['creada_ts'],
        'op_ids_json': fila['op_ids_json'],
        'resto_sin_ids': 2000.0,
      }, 9001);
      await d.update('ops_queue', {'estado': 'aplicada'},
          where: 'op_uuid = ?', whereArgs: [fila['op_uuid']]);
    });

    // Llega el pago del entrenador DESPUÉS (espejo): el pendiente
    // nace ya descontado — el exceso baja a 0 y el neto sigue en 0.
    await tester.runAsync(() async {
      await LocalDb.instance.upsertMirror('pagos_diarios', 1, {
        'fecha': '2026-11-20',
        'total': 2000,
        'metodo': 'efectivo',
        'registrado_por': _tidGabriel,
        'registrado_por_nombre': 'Gabriel',
      }, 9000);
    });
    final deltaDespues = await tester
        .runAsync(() => pendienteDeltaC1(_tidGabriel));
    expect(deltaDespues, 0,
        reason: 'pago de 2000 − recogida de 2000 (FIFO) = 0');
    await _montarPendiente(tester);
    await _esperar(tester, find.text('Gabriel'));
    await toques.tap(tester, find.text('Gabriel').first);
    await jornadaDrenar(tester, vueltas: 6);
    expect(find.text('Recogido sin aplicar'), findsNothing,
        reason: 'cubierta la recogida, el exceso desaparece');
    // ignore: avoid_print
    print('S-07 toques: ${toques.n}');
    await jornadaCerrarCascara(tester);
  });

}
