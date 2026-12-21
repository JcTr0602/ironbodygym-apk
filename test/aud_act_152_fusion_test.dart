/// Auditoría de Actividad 1.52 (AUDITORIA_ACTIVIDAD_152.md)
/// — tests EXTREMO A EXTREMO de la fusión feed↔cola sobre
/// la pantalla real (arnés jornada, BD ffi):
///
/// - A-01 (CONDICIONADA: este es el test del caso que la
///   sostiene): dos cobros del mismo cliente/día/categoría,
///   uno ya publicado en el feed y otro 'enviada' aún no
///   publicado, con su copia gemela también en cola. El
///   segundo cobro NO puede desaparecer de la lista ni del
///   «Total cobrado» hasta el siguiente pull. Dos caminos:
///   el de la llave GRUESA (pago_mensual, cuyo subtipo no
///   casa con el de la acción del feed) y el de la llave
///   FINA (venta_suplemento, subtipo idéntico).
/// - A-02: un fiado SALDADO en cola cuenta como cobrado
///   (su fila no va marcada fiado ni fuera del subtotal).
/// - A-03: la marca «Pendiente de subir» no contamina la
///   fila ya publicada: ni por una op RECHAZADA de la misma
///   llave gruesa, ni por otra op pendiente con la misma
///   llave gruesa pero distinta llave fina (otro monto).
/// - A-08: la venta FIADA en cola enseña su importe con la
///   marca «· fiado» (sin entrar en el cobrado).
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/actividad.dart';

import 'jornada_ayudas.dart';

Future<void> _cliente() async {
  await LocalDb.instance.upsertMirror('clientes', 7, {
    'id': 7,
    'nombre': 'Cliente Siete',
    'estado': 'activo',
  }, 1);
}

Future<void> _feed(List<Map<String, dynamic>> filas) async {
  await LocalDb.instance
      .setMeta('sync_estado_actividad', jsonEncode(filas));
}

Map<String, dynamic> _filaFeedPago(String hoy, {double monto = 2000}) => {
      'ts': '${hoy}T09:00:00-05:00',
      'captura_ts': '${hoy}T09:00:00-05:00',
      'actor': 'Duany',
      'rol': '',
      'accion': 'pago_mensualidad',
      'detalle': 'Cliente Siete — 2000 CUP (mensual, efectivo)',
      'cliente_id': 7,
      'monto_cup': monto,
      'monto_usd': 0,
    };

Future<void> _op(String uuid, String tipo, String estado,
    Map<String, dynamic> payload, String creadaTs) async {
  final db = await LocalDb.instance.db;
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': tipo,
    'payload': jsonEncode(payload),
    'estado': estado,
    'creada_ts': creadaTs,
    'telegram_id': 735772141,
  });
}

Future<void> _montar(WidgetTester tester) async {
  await tester.pumpWidget(const MaterialApp(home: ActividadScreen()));
  await jornadaDrenar(tester, vueltas: 10);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets('A-01 · llave gruesa: el segundo cobro '
      'enviada no desaparece (pago_mensual)', (tester) async {
    final hoy = hoyHabanaIso();
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await _cliente();
      await _feed([_filaFeedPago(hoy)]);
      // La copia en cola del cobro YA publicado (09:05) y
      // el SEGUNDO cobro (18:30), enviada y aún no
      // publicado: misma categoría, cliente, día y monto.
      await _op('op-manana', 'pago_mensual', 'enviada', {
        'cliente_id': 7,
        'periodo': 'mensual',
        'metodo': 'efectivo',
        'monto': 2000,
      }, '${hoy}T09:05:00-05:00');
      await _op('op-tarde', 'pago_mensual', 'enviada', {
        'cliente_id': 7,
        'periodo': 'mensual',
        'metodo': 'efectivo',
        'monto': 2000,
      }, '${hoy}T18:30:00-05:00');
    });
    jornadaViewport(tester);
    await _montar(tester);
    await jornadaEsperar(tester, find.textContaining('Pago mensual'));
    // Feed (2.000) + UN cobro en cola vivo (2.000): el
    // total del día cuenta los dos cobros. Con el defecto,
    // el conjunto grueso descartaba LAS DOS copias y el
    // total se quedaba en 2.000 hasta el siguiente pull.
    expect(find.textContaining('4.000'), findsWidgets,
        reason: 'el segundo cobro enviada debe seguir '
            'visible y sumando hasta que el pull lo publique');
    expect(tester.takeException(), isNull);
  });

  testWidgets('A-01 · llave fina: el segundo cobro '
      'enviada no desaparece (venta_suplemento)',
      (tester) async {
    final hoy = hoyHabanaIso();
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await _cliente();
      await _feed([
        {
          'ts': '${hoy}T09:00:00-05:00',
          'captura_ts': '${hoy}T09:00:00-05:00',
          'actor': 'Duany',
          'rol': '',
          'accion': 'venta_suplemento',
          'detalle': 'Whey x1 — 2000 CUP',
          'cliente_id': 7,
          'monto_cup': 2000,
          'monto_usd': 0,
        }
      ]);
      await _op('op-v-manana', 'venta_suplemento', 'enviada', {
        'cliente_id': 7,
        'suplemento_nombre': 'Whey',
        'cantidad': 1,
        'precio': 2000,
        'moneda': 'CUP',
      }, '${hoy}T09:05:00-05:00');
      await _op('op-v-tarde', 'venta_suplemento', 'enviada', {
        'cliente_id': 7,
        'suplemento_nombre': 'Whey',
        'cantidad': 1,
        'precio': 2000,
        'moneda': 'CUP',
      }, '${hoy}T18:30:00-05:00');
    });
    jornadaViewport(tester);
    await _montar(tester);
    await jornadaEsperar(tester, find.textContaining('Whey'));
    expect(find.textContaining('4.000'), findsWidgets,
        reason: 'la llave fina se construía con los montos '
            'a 0 para ops con cliente y nunca consumía: las '
            'dos copias caían al descarte por conjunto');
    expect(tester.takeException(), isNull);
  });

  testWidgets('A-02 · el fiado saldado en cola cuenta '
      'como cobrado', (tester) async {
    final hoy = hoyHabanaIso();
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await _cliente();
      await LocalDb.instance.upsertMirror('ventas_suplementos', 55, {
        'id': 55,
        'total': 1500,
        'moneda': 'CUP',
        'es_fiado': 1,
      }, 1);
      await _feed([]);
      await _op('op-saldar', 'saldar_fiado_suplemento', 'pendiente',
          {'venta_id': 55}, '${hoy}T10:00:00-05:00');
    });
    jornadaViewport(tester);
    await _montar(tester);
    // La fila se titula por su acción («Suplemento», por
    // _tituloAccion) en ambos mundos: es la espera neutra.
    await jornadaEsperar(tester, find.textContaining('Suplemento'));
    // Cobrado de verdad: insignia y subtotal con «+». Con
    // el defecto, el detalle por defecto («saldar fiado
    // suplemento») lo marcaba fiado y el total lo excluía.
    expect(find.textContaining('+1.500'), findsWidgets);
    expect(find.textContaining('· fiado'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('A-03 · una op rechazada no marca '
      '«Pendiente de subir» la fila ya publicada',
      (tester) async {
    final hoy = hoyHabanaIso();
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await _cliente();
      await _feed([_filaFeedPago(hoy)]);
      await _op('op-rechazada', 'pago_mensual', 'rechazada', {
        'cliente_id': 7,
        'periodo': 'mensual',
        'metodo': 'efectivo',
        'monto': 2000,
      }, '${hoy}T11:00:00-05:00');
    });
    jornadaViewport(tester);
    await _montar(tester);
    await jornadaEsperar(tester, find.textContaining('Pago mensual'));
    expect(find.text('Pendiente de subir'), findsNothing,
        reason: 'la rechazada no deja llave y la fila '
            'publicada no es pendiente de nada');
    expect(tester.takeException(), isNull);
  });

  testWidgets('A-03 · otra op pendiente del mismo día no '
      'marca la fila publicada (llave fina distinta)',
      (tester) async {
    final hoy = hoyHabanaIso();
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await _cliente();
      await _feed([_filaFeedPago(hoy)]);
      // Misma llave GRUESA que la fila publicada (categoría,
      // cliente, día) pero OTRO monto: es otro cobro, aún
      // pendiente. Su llave fina no es la de la fila.
      await _op('op-pendiente', 'pago_mensual', 'pendiente', {
        'cliente_id': 7,
        'periodo': 'mensual',
        'metodo': 'efectivo',
        'monto': 3000,
      }, '${hoy}T12:00:00-05:00');
    });
    jornadaViewport(tester);
    await _montar(tester);
    await jornadaEsperar(tester, find.textContaining('Pago mensual'));
    // Solo la fila en cola enseña su propia marca; la
    // publicada, ninguna. Con la llave gruesa salían dos.
    expect(find.text('Pendiente de subir'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('A-08 · la venta fiada en cola enseña '
      'importe y marca, sin sumar', (tester) async {
    final hoy = hoyHabanaIso();
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await _cliente();
      await _feed([]);
      await _op('op-fiada', 'venta_suplemento', 'pendiente', {
        'cliente_id': 7,
        'suplemento_nombre': 'Whey',
        'cantidad': 2,
        'precio': 1500,
        'moneda': 'CUP',
        'es_fiado': 1,
      }, '${hoy}T10:00:00-05:00');
    });
    jornadaViewport(tester);
    await _montar(tester);
    await jornadaEsperar(tester, find.textContaining('Whey'));
    // ACT-153 P-01/P-02: la marca del fiado vive ahora en
    // R2 («Fiado» bajo el importe), no como sufijo del
    // importe: la propiedad de A-08 —la fila no es muda y
    // enseña importe + marca sin sumar— se verifica en su
    // sitio nuevo.
    expect(find.text('3.000 CUP'), findsOneWidget,
        reason: 'la fila fiada en cola no puede ser muda: '
            'su importe informativo se pinta');
    expect(find.text('Fiado'), findsOneWidget,
        reason: 'y su marca va en R2 (P-01)');
    expect(find.textContaining('+3.000'), findsNothing,
        reason: 'el fiado no entra en el cobrado');
    expect(tester.takeException(), isNull);
  });
}
