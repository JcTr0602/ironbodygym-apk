/// JORNADA 1.37 · Bloque B — S-13: fiado de suplementos SIN promo.
///
/// Guion (GUIONES.md S-13; regla de Jc 2026-11-16): con la promo
/// de suplementos ACTIVA en ajustes, una venta FIADA a un cliente:
/// - NO nace mes gratis: ni op de promo ni extensión del
///   `pagado_hasta` del cliente en el espejo.
/// - La puerta de la UI (`conPromoVentaSuplemento`, la que usan
///   la vista previa y el comprobante de la pantalla de venta)
///   da NO para el fiado y SÍ para la misma venta pagada.
/// - El comprobante del fiado marca «Fiado (pendiente de pago)»,
///   sin «Promoción aplicada» y sin sello de pagado.
/// - Al SALDAR la deuda después (pantalla ensamblada de Fiados:
///   la fila sale y «Cobrar» encola `saldar_fiado_suplemento`),
///   TAMPOCO nace la promo: el `pagado_hasta` queda intacto y
///   no aparece ninguna op de promo en la cola.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/cuentas_por_cobrar.dart';
import 'package:ironbody_gym/ui/venta_suplemento.dart';

import 'jornada_ayudas.dart';

const _clienteId = 30;
const _supId = 5;

String _iso(DateTime d) => isoHabana(d).substring(0, 10);

Future<void> _sembrar() async {
  final hoy = ahoraHabana();
  await LocalDb.instance.upsertMirror('clientes', _clienteId, {
    'id': _clienteId,
    'nombre': 'Fiado Jornada',
    'estado': 'activo',
    'pagado_hasta': _iso(hoy.add(const Duration(days: 10))),
    'telefono': '58113344',
    'carnet': '900115',
    'sexo': 'M',
  }, 1);
  await LocalDb.instance.upsertMirror('suplementos', _supId, {
    'id': _supId,
    'nombre': 'Whey Jornada',
    'stock': 10,
    'precio': 5000,
    'moneda': 'CUP',
  }, 1);
  // La promo de suplementos ACTIVA: es el contraste del guion
  // (sin promo activa, «no nace promo» no probaría nada).
  await LocalDb.instance.setAjustes({'promo_suplementos': true});
}

Future<String?> _pagadoHasta() async {
  final todos = await LocalDb.instance.allMirror('clientes');
  for (final c in todos) {
    if ((c['id'] as num?)?.toInt() == _clienteId) {
      return c['pagado_hasta'] as String?;
    }
  }
  return null;
}

Future<List<Map<String, dynamic>>> _opsPromo() async {
  final d = await LocalDb.instance.db;
  final todas = await d.query('ops_queue');
  return todas.where((o) {
    final t = '${o['tipo']}';
    return t.contains('promo') || t == 'pago_mensual';
  }).toList();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'S-13 · venta fiada con promo activa: sin mes gratis ni al '
      'vender ni al saldar; comprobante de fiado sin promo',
      (tester) async {
    final toques = ContadorToques();
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(_sembrar);
    final hastaAntes = await tester.runAsync(_pagadoHasta);

    // La puerta que la pantalla de venta consulta para la
    // vista previa y el comprobante: fiado → sin promo;
    // la misma venta pagada en el acto → con promo.
    expect(
        conPromoVentaSuplemento(
            promoActiva: true, tipoComprador: 'cliente', esFiado: true),
        isFalse,
        reason: 'el fiado nunca promete el mes gratis');
    expect(
        conPromoVentaSuplemento(
            promoActiva: true, tipoComprador: 'cliente', esFiado: false),
        isTrue,
        reason: 'contraste: pagada en el acto, la promo sí nace');

    // La venta fiada por el camino único que usa la UI.
    final opUuid = await tester.runAsync(() => registrarVentaSuplemento(
          suplementoId: _supId,
          cantidad: 1,
          precioOficial: 5000,
          precioVenta: 5000,
          moneda: 'CUP',
          compradorTipo: 'cliente',
          clienteId: _clienteId,
          compradorNombre: 'Fiado Jornada',
          esFiado: true,
        ));
    expect(opUuid, isNotNull);
    final ventas = await tester.runAsync(
        () => jornadaOpsTodas('venta_suplemento'));
    expect(ventas, hasLength(1));
    final payload = jornadaPayloadDe(ventas!.single);
    expect(payload['es_fiado'], 1);
    expect(payload.containsKey('promo_mes'), isFalse,
        reason: 'la op de venta fiada no lleva marca de promo');
    expect(await tester.runAsync(() => _opsPromo()), isEmpty,
        reason: 'ninguna op de promo/pago nace de la venta fiada');
    expect(await tester.runAsync(_pagadoHasta), hastaAntes,
        reason: 'el pagado_hasta NO se extendió al vender fiado');

    // El comprobante del fiado: marca de fiado, sin promo y
    // sin darlo por pagado.
    final comprobante = textoComprobanteCompra(
      nombreProducto: 'Whey Jornada',
      cantidad: 1,
      precio: 5000,
      moneda: 'CUP',
      total: 5000,
      nombreComprador: 'Fiado Jornada',
      fechaIso: hoyHabanaIso(),
      esFiado: true,
      conPromo: conPromoVentaSuplemento(
          promoActiva: true, tipoComprador: 'cliente', esFiado: true),
    );
    expect(comprobante, contains('Fiado (pendiente de pago)'));
    expect(comprobante, isNot(contains('Promoción aplicada')));
    expect(comprobante, isNot(contains('PAGADO')));

    // El fiado aparece en la pantalla ensamblada de Fiados…
    await tester.runAsync(() async {
      await LocalDb.instance.upsertMirror('ventas_suplementos', 77, {
        'id': 77,
        'suplemento_id': _supId,
        'cantidad': 1,
        'precio': 5000,
        'moneda': 'CUP',
        'fecha': hoyHabanaIso(),
        'es_fiado': 1,
        'fiado_cliente_id': _clienteId,
        'comprador_nombre': 'Fiado Jornada',
        'registrado_por': 735772141,
      }, 2);
    });
    jornadaViewport(tester);
    await tester.pumpWidget(
        const MaterialApp(home: CuentasPorCobrarScreen()));
    await jornadaDrenar(tester, vueltas: 10);
    await jornadaEsperar(tester, find.text('Fiado Jornada'));
    expect(find.text('Fiado Jornada'), findsWidgets);

    // …y al saldarla desde la pantalla, tampoco nace la promo.
    await toques.tap(tester, find.text('Cobrar').first);
    await jornadaDrenar(tester, vueltas: 8);
    // El diálogo de saldar pide método: se confirma con el
    // botón de cobro del diálogo si aparece.
    if (find.text('Cobrar').evaluate().length > 1) {
      await toques.tap(tester, find.text('Cobrar').last);
      await jornadaDrenar(tester, vueltas: 8);
    }
    final saldar = await tester.runAsync(
        () => jornadaOpsTodas('saldar_fiado_suplemento'));
    expect(saldar, hasLength(1),
        reason: 'saldar encola su op, y solo esa');
    expect(await tester.runAsync(() => _opsPromo()), isEmpty,
        reason: 'ni al saldar nace la promo (regla de Jc)');
    expect(await tester.runAsync(_pagadoHasta), hastaAntes,
        reason: 'el pagado_hasta queda intacto tras saldar');
    // ignore: avoid_print
    print('S-13 toques: ${toques.n}');
    await jornadaCerrarCascara(tester);
  });
}
