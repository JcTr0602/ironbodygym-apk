// ARGÓN M2-10 (CONFIRMADO PLENO) — el estado de cuenta
// salía mal por tres vías:
//  a) WhatsApp leía solo el campo 'telefono' viejo: con
//     el número bueno en 'movil', decía «sin teléfono» o
//     salía al número viejo. Ahora: telefonoEfectivoWa.
//  b) Los pagos se leían SOLO del espejo: un pago cobrado
//     sin conexión no aparecía. Ahora: pagosDe (fusión
//     espejo+cola).
//  c) El filtro de ventas de suplementos usaba ?? : una
//     venta FIADA a este cliente pero con cliente_id de
//     otro quedaba fuera. Ahora: OR.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/estado_cuenta.dart';
import 'package:uuid/uuid.dart';

import 'jornada_ayudas.dart';

Future<void> _drenar(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _quemarTimers(WidgetTester tester) async {
  await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 3)));
  await tester.pump();
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

Future<void> _abrir(WidgetTester tester, int id) async {
  await tester.pumpWidget(MaterialApp(
    theme: AppTema.claro(),
    home: EstadoCuentaScreen(clienteId: id),
  ));
  await tester.pump();
  await _drenar(tester);
}

String _textoPintado(WidgetTester tester) {
  final w = tester.widget<SelectableText>(find.byType(SelectableText));
  return w.data ?? '';
}

void main() {
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'M2-10a · el WhatsApp usa el móvil efectivo aunque '
      'el campo viejo venga vacío', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await LocalDb.instance.upsertMirror('clientes', 91, {
        'id': 91,
        'nombre': 'Movil M2',
        'estado': 'activo',
        'pagado_hasta': '2027-06-01',
        'telefono': '',
        'movil': '58112233',
      }, 1);
    });
    jornadaViewport(tester);
    await _abrir(tester, 91);

    // Sin plugin en el entorno de test, launchUrl
    // lanzaría MissingPluginException: se simula el
    // canal respondiendo «no se pudo abrir» (false).
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/url_launcher'),
            (call) async => call.method == 'canLaunch' ? true : false);
    addTearDown(() =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
                const MethodChannel('plugins.flutter.io/url_launcher'),
                null));

    await tester.tap(find.text('Enviar por WhatsApp'));
    await _drenar(tester);

    expect(find.text('Este cliente no tiene teléfono registrado.'),
        findsNothing,
        reason: 'el móvil válido manda: no es «sin '
            'teléfono»');
    expect(find.text('No se pudo abrir WhatsApp'), findsOneWidget,
        reason: 'intentó abrir wa.me con el número '
            'efectivo (en test no hay app que lo reciba)');
    await _quemarTimers(tester);
  });

  testWidgets(
      'M2-10b · un pago cobrado SIN conexión (solo en la '
      'cola) aparece en el estado de cuenta', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await LocalDb.instance.upsertMirror('clientes', 92, {
        'id': 92,
        'nombre': 'Offline M2',
        'estado': 'activo',
        'pagado_hasta': '2027-06-01',
        'telefono': '58112233',
      }, 1);
      // El cobro vive SOLO en la cola (sin espejo aún).
      await LocalDb.instance.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'pago_mensual',
        payload: {
          'cliente_id': 92,
          'monto': 2000,
          'metodo': 'efectivo',
          'periodo': 'mensual',
          'meses': 1,
          'fecha': '2026-11-20',
        },
      );
    });
    jornadaViewport(tester);
    await _abrir(tester, 92);

    final texto = _textoPintado(tester);
    expect(texto, contains('*Pagos* (1)'),
        reason: 'el pago offline entra por pagosDe');
    expect(texto, contains('Total pagado: 2.000 CUP'));
    await _quemarTimers(tester);
  });

  testWidgets(
      'M2-10c · la venta FIADA a este cliente entra '
      'aunque su cliente_id sea otro', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await LocalDb.instance.upsertMirror('clientes', 93, {
        'id': 93,
        'nombre': 'Fiado M2',
        'estado': 'activo',
        'pagado_hasta': '2027-06-01',
        'telefono': '58112233',
      }, 1);
      await LocalDb.instance.upsertMirror('ventas_suplementos', 700, {
        'id': 700,
        'cliente_id': 999,
        'fiado_cliente_id': 93,
        'suplemento_nombre': 'Proteína M2',
        'cantidad': 1,
        'total': 5000,
        'fecha': '2026-11-20',
        'metodo': 'fiado',
      }, 1);
    });
    jornadaViewport(tester);
    await _abrir(tester, 93);

    final texto = _textoPintado(tester);
    expect(texto, contains('*Compras de suplementos* (1)'),
        reason: 'fiado_cliente_id == cliente basta (OR)');
    expect(texto, contains('Proteína M2'));
    await _quemarTimers(tester);
  });
}
