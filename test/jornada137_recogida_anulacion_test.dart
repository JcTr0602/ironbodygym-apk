/// JORNADA 1.37 · Bloque B — S-08: anular una recogida.
///
/// Guion (GUIONES.md S-08), sobre la pantalla ENSAMBLADA
/// PendienteScreen con sesión de dueño, 420×800: «Anular
/// recogida» (solo dueño) abre el diálogo con monto y
/// entrenador; al confirmar, la op `anular_entrega_efectivo`
/// queda en cola y la recogida deja de descontar EN EL ACTO
/// en los lectores locales (la pantalla la enseña «Anulada»
/// y el «Recogido sin aplicar» desaparece).
///
/// Archivo aparte (agrupación justificada): S-07 y S-08 en un
/// solo archivo obligan a un segundo `jornadaPreparar`
/// (borrado de la BD + resetParaTest) con los ciclos de sync
/// del primer test aún vivos — la trampa documentada en
/// recogida_137_test («el ciclo en segundo plano muere contra
/// la BD cerrada»): el segundo test se arrastraba >10 min sin
/// CPU. Cada situación en su archivo corre en su proceso.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque2_resto.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/pendiente.dart';

import 'jornada_ayudas.dart';

const _tidGabriel = 222222;

/// Espera barata: giros cortos de E/S real + frames (ver la
/// nota en jornada137_recogida_test).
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
      'S-08 · anular la recogida: diálogo con monto y entrenador, '
      'op en cola y deja de descontar en el acto', (tester) async {
    final toques = ContadorToques();
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await LocalDb.instance.setMeta(
        'usuarios_apk',
        jsonEncode([
          {
            'telegram_id': _tidGabriel,
            'nombre': 'Gabriel',
            'username': 'gabriel'
          },
          {'telegram_id': 333333, 'nombre': 'Duany', 'username': 'duany'},
        ]),
      );
      // Pago reportado de 200 (la tarjeta sigue viva tras anular)
      // y la recogida anticipada de 2000 registrada por el dueño.
      await LocalDb.instance.upsertMirror('pagos_diarios', 1, {
        'fecha': '2026-11-20',
        'total': 200,
        'metodo': 'efectivo',
        'registrado_por': _tidGabriel,
        'registrado_por_nombre': 'Gabriel',
      }, 9000);
      await registrarEntregaEfectivo(
        entrenadorTelegramId: _tidGabriel,
        montoEntregado: 2000,
        autorDuenoId: 735772141,
        permitirAnticipada: true,
      );
      // El servidor CONFIRMA la recogida (lo que el pull real
      // haría): fila al espejo + op aplicada. Sin este paso, el
      // ciclo del arnés — contra un servidor muerto que
      // devuelve 400 — procesa la op como RECHAZADA y limpia
      // la fila del libro, y anular rebota con «ya no está en
      // el libro» (artefacto del arnés: la batería
      // recogida_anulacion usa servidor falso 201 por esto).
      final d = await LocalDb.instance.db;
      final fila = (await d.query('entregas_efectivo')).single;
      await LocalDb.instance.upsertMirror('espejo_entregas_efectivo', 1, {
        'op_uuid': fila['op_uuid'],
        'entrenador_telegram_id': _tidGabriel,
        'monto_entregado': 2000.0,
        'fecha_habana': fila['fecha_habana'],
        'autor_dueno_id': 735772141,
        'creada_ts': fila['creada_ts'],
        'op_ids_json': fila['op_ids_json'],
        'resto_sin_ids': 1800.0,
      }, 9001);
      await d.update('ops_queue', {'estado': 'aplicada'},
          where: 'op_uuid = ?', whereArgs: [fila['op_uuid']]);
    });
    jornadaViewport(tester);
    await tester.runAsync(() async {
      await tester.pumpWidget(const MaterialApp(home: PendienteScreen()));
    });
    await jornadaDrenar(tester, vueltas: 10);
    await _esperar(tester, find.text('Gabriel'));
    await toques.tap(tester, find.text('Gabriel').first);
    await jornadaDrenar(tester, vueltas: 6);
    await _esperar(tester, find.text('Anular recogida'));
    expect(find.text('Recogido sin aplicar'), findsOneWidget);

    // 1 toque: abrir la anulación. El diálogo nombra monto y entrenador.
    await toques.tap(tester, find.text('Anular recogida'));
    await jornadaDrenar(tester, vueltas: 6);
    await _esperar(tester, find.text('Entrenador: Gabriel'));
    // E1-G3: las cifras se pintan con fmtMonto.
    expect(find.textContaining('Recogida: 2.000 CUP'), findsOneWidget);

    // Confirmar DESLIZANDO (1.41 pieza 9c: la anulación
    // dejó el botón por el DeslizarConfirmar de la casa).
    // A 420×800 el deslizador queda bajo el pliegue: hay
    // que traerlo a la vista antes de arrastrar.
    await tester.ensureVisible(
        find.byKey(const ValueKey('deslizar-pulgar')));
    await jornadaDrenar(tester, vueltas: 3);
    await tester.drag(
        find.byKey(const ValueKey('deslizar-pulgar')),
        const Offset(600, 0));
    await jornadaDrenar(tester, vueltas: 6);
    // La confirmación del deslizador y la salida del
    // diálogo son animaciones del reloj falso: hay que
    // avanzar el reloj para que la ruta termine de salir
    // (con el botón viejo el sondeo posterior acumulaba
    // ese tiempo sin notarlo).
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 350));

    // La op de anulación quedó en cola (la escritura va
    // serializada con las demás liquidaciones: se sondea la
    // cola hasta que cae, con tope).
    List<Map<String, dynamic>>? opsAnul;
    for (var i = 0; i < 60; i++) {
      opsAnul = await tester.runAsync(
          () => jornadaOpsTodas('anular_entrega_efectivo'));
      if (opsAnul!.isNotEmpty) break;
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(opsAnul, hasLength(1),
        reason: 'la op anular_entrega_efectivo quedó encolada');

    // En el acto: la pantalla ya no enseña el exceso ni el botón.
    for (var i = 0;
        i < 120 && find.text('Anulada').evaluate().isEmpty;
        i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      });
      await tester.pump(const Duration(milliseconds: 100));
      if (i == 40 && find.text('Gabriel').evaluate().isNotEmpty) {
        await tester.tap(find.text('Gabriel').first);
      }
    }
    expect(find.text('Anulada'), findsOneWidget);
    expect(find.text('Anular recogida'), findsNothing);
    expect(find.text('Recogido sin aplicar'), findsNothing,
        reason: 'anulada, la recogida deja de descontar en el acto');
    // ignore: avoid_print
    print('S-08 toques: ${toques.n}');
    await jornadaCerrarCascara(tester);
  });
}
