// ARGÓN M2-01 (BLOQUEANTE, confirmado pleno) — editar un
// pago convertía «2.000» en 2.0: el diálogo precargaba el
// monto con fmtMonto (miles con punto, formato de la casa)
// y _corregirPago lo re-parseaba como decimal. Editar un
// pago solo para cambiar la fecha o el método, sin tocar
// el monto, encolaba editar_pago con el monto destruido.
//
// Cazador: (a) ida y vuelta de los helpers puros
// fmtMontoEditable/parseMontoEditable, incluido el texto
// agrupado heredado; (b) el flujo REAL de la ficha: abrir
// «Editar pago» de un pago de 2000 y de 14000, NO tocar el
// monto, confirmar, y afirmar que la op editar_pago
// encolada conserva el monto idéntico.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/ficha.dart';

import 'jornada_ayudas.dart';

String _iso(DateTime d) => isoHabana(d).substring(0, 10);

Future<void> _sembrarPago(WidgetTester tester,
    {required int pagoId, required int monto}) async {
  final hoy = ahoraHabana();
  await tester.runAsync(() async {
    await LocalDb.instance.upsertMirror('clientes', 60, {
      'id': 60,
      'nombre': 'Editar Pago M2',
      'estado': 'activo',
      'pagado_hasta': _iso(hoy.add(const Duration(days: 20))),
      'telefono': '58112233',
      'carnet': '900115',
      'sexo': 'M',
    }, 1);
    await LocalDb.instance.upsertMirror('pagos', pagoId, {
      'id': pagoId,
      'cliente_id': 60,
      'fecha': _iso(hoy.subtract(const Duration(days: 5))),
      'monto': monto,
      'metodo': 'efectivo',
      'telegram_user_id': 735772141,
    }, 1);
  });
}

// La ficha nunca «se asienta» (animaciones vivas del
// banner de sync): el arnés de la casa drena con vueltas
// acotadas runAsync+pump, como argonfix_ficha_test.
Future<void> _drenar(WidgetTester tester,
    {int vueltas = 10, int ms = 100}) async {
  for (var i = 0; i < vueltas; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(Duration(milliseconds: ms));
    });
    await tester.pump(const Duration(milliseconds: 50));
  }
}

// Al cerrar: el ciclo de sync que dispara la edición deja
// temporizadores fake (reintento de pull de 2 s y el latido
// de 60 s); hay que quemarlos con tiempo falso mientras las
// ventanas runAsync dejan que el ciclo termine y los
// cancele, o el invariante del arnés tumba el test.
//
// FIX-TIMERS (1.48): la variante de 14000 cerraba con UN
// temporizador pendiente — probado en aislado: el latido
// periódico de 60 s de SyncEngine._conLock (sync.dart:5039)
// de un ciclo solo_push que NUNCA terminaba. La cadena
// probada, eslabón a eslabón: el ciclo llegaba a
// ComprobantesService.procesar → purgarSubidosViejos →
// _conCandadoMutaciones (P-GES-11 B-08), cuya cadena de
// Futures guardada quedó varada entre tests — el eslabón
// creado en la zona FakeAsync del test de 2000 nunca
// entregó su terminación en la zona del test de 14000
// (sonda: un .then sobre la cadena jamás disparó), así que
// la purga ni empezaba y el ciclo quedaba vivo para
// siempre con la op ya 'rechazada'. La corrección va en el
// candado (bool + cola de Completer por esperante, misma
// semántica FIFO), no en este test: aquí solo se refuerza
// la quema de cierre a condición (abajo). Aserciones
// intactas.
Future<bool> _syncLibre() async {
  final db = await LocalDb.instance.db;
  final rows =
      await db.query('meta', where: 'k = ?', whereArgs: ['sync_lock']);
  return rows.isEmpty;
}

Future<void> _quemarTimers(WidgetTester tester) async {
  // FIX-TIMERS (1.48): la quema queda como red de cierre —
  // vueltas runAsync+pump hasta ver el candado persistente
  // de sync libre en 3 sondeos seguidos (techo 60), la
  // condición real de «el ciclo alcanzó el finally de
  // _conLock y canceló su latido». Con el candado de
  // mutaciones de comprobantes reparado (ver
  // _conCandadoMutaciones en comprobantes.dart), el ciclo
  // de la segunda variante ya termina dentro de estas
  // vueltas; la dosis fija original (10) quedaba corta
  // porque el ciclo varado NUNCA terminaba, no por dosis.
  var libresSeguidos = 0;
  for (var i = 0; i < 60 && libresSeguidos < 3; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 120));
    });
    await tester.pump(const Duration(seconds: 10));
    final libre = await tester.runAsync(_syncLibre) ?? false;
    libresSeguidos = libre ? libresSeguidos + 1 : 0;
  }
}

Future<void> _editarSinTocarMonto(WidgetTester tester) async {
  final toques = ContadorToques();
  // Desplazar hasta que el ⋮ del pago entre en pantalla.
  for (var i = 0; i < 8; i++) {
    if (find.byTooltip('Más acciones').evaluate().isNotEmpty &&
        tester.getRect(find.byTooltip('Más acciones').first).bottom < 780) {
      break;
    }
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -350));
    await _drenar(tester, vueltas: 4, ms: 60);
  }
  await toques.tap(tester, find.byTooltip('Más acciones').first);
  await _drenar(tester, vueltas: 4, ms: 60);
  await jornadaEsperar(tester, find.text('Corregir pago'));
  await toques.tap(tester, find.text('Corregir pago'));
  await _drenar(tester, vueltas: 4, ms: 60);
  await jornadaEsperar(tester, find.text('Editar monto/fecha'));
  await toques.tap(tester, find.text('Editar monto/fecha'));
  await _drenar(tester, vueltas: 4, ms: 60);
  await jornadaEsperar(
      tester, find.widgetWithText(TextField, 'Motivo (obligatorio)'));
  await toques.campo(
      tester,
      find.widgetWithText(TextField, 'Motivo (obligatorio)'),
      'Corrijo solo la fecha');
  await _drenar(tester, vueltas: 4, ms: 60);
  // SIN tocar el campo de monto: Continuar y Confirmar.
  await toques.tap(tester, find.text('Continuar'));
  await _drenar(tester, vueltas: 4, ms: 60);
  await jornadaEsperar(tester, find.text('Confirmar'));
  await toques.tap(tester, find.text('Confirmar'));
  await _drenar(tester, vueltas: 6, ms: 60);
}

void main() {
  group('M2-01 · helpers de monto editable', () {
    test('la precarga cruda no agrupa miles', () {
      expect(fmtMontoEditable(2000), '2000');
      expect(fmtMontoEditable(14000), '14000');
      expect(fmtMontoEditable(1133.33), '1133,33');
      expect(fmtMontoEditable(100.5), '100,5');
    });

    test('el parseo lee el formato de la casa', () {
      expect(parseMontoEditable('2000'), 2000);
      expect(parseMontoEditable('14000'), 14000);
      // El texto agrupado heredado ya no se destruye:
      expect(parseMontoEditable('2.000'), 2000);
      expect(parseMontoEditable('14.000'), 14000);
      expect(parseMontoEditable('1.133,33'), 1133.33);
      expect(parseMontoEditable('100,5'), 100.5);
      // Un punto decimal tecleado no es miles:
      expect(parseMontoEditable('2.5'), 2.5);
      expect(parseMontoEditable(''), isNull);
      expect(parseMontoEditable('abc'), isNull);
    });

    test('ida y vuelta exacta en los montos del gym', () {
      for (final m in [2000, 2500, 14000, 1500, 600, 1200]) {
        expect(parseMontoEditable(fmtMontoEditable(m)), m.toDouble(),
            reason: 'el monto $m debe sobrevivir a la edición');
        expect(parseMontoEditable(fmtMonto(m)), m.toDouble(),
            reason: 'ni el texto con formato debe destruirse');
      }
    });
  });

  group('M2-01 · flujo real de la ficha', () {
    setUpAll(() async {
      await jornadaSetUpAll();
      await jornadaCargarRoboto();
    });

    for (final monto in [2000, 14000]) {
      testWidgets(
          'editar un pago de $monto sin tocar el monto encola '
          'editar_pago con $monto idéntico', (tester) async {
        await jornadaPreparar(tester);
        await jornadaSesionDueno(tester);
        await _sembrarPago(tester, pagoId: 700 + monto, monto: monto);
        jornadaViewport(tester);
        await tester.pumpWidget(MaterialApp(
          theme: ThemeData(fontFamily: 'Roboto'),
          home: const FichaScreen(clienteId: 60),
        ));
        await _drenar(tester);
        await _editarSinTocarMonto(tester);
        await jornadaDrenar(tester, vueltas: 6);
        final ops = await jornadaOpsTodas('editar_pago');
        expect(ops, hasLength(1),
            reason: 'debe encolarse exactamente una edición');
        final p = jornadaPayloadDe(ops.single);
        expect(p['pago_id'], 700 + monto);
        expect((p['monto'] as num).toDouble(), monto.toDouble(),
            reason: 'el monto encolado NO puede ser ${monto / 1000}: '
                'editar sin tocar el monto lo conserva entero');
        await _quemarTimers(tester);
      });
    }
  });
}
