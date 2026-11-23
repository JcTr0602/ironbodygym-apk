/// Gestión 1.39 · G-B-06 — la fusión F-18 no pisa lo
/// pendiente (caza G-B, familia 3: sincronización).
///
/// La guarda F-18 (1.32) preservaba solo `pagado_hasta` y
/// `ultimo_pago_op_uuid` en clientes y `anulado` en pagos,
/// con semántica «copiar si está presente». Quedaban fuera
/// llaves con op viva y reflejo optimista cuyo pisado sí
/// mueve dinero o privacidad: `estado` (cambiar_estado /
/// eliminar_cliente), la familia `cuenta_casa`,
/// `protegido`, y el `monto`/`fecha`/`metodo` de
/// editar_pago; y la AUSENCIA de `pagado_hasta` que deja
/// update_cliente_sensible no se podía preservar con
/// «copiar si está»: la bajada resucitaba la fecha que el
/// dueño acababa de limpiar.
///
/// Este archivo fija, contra el doble de la Jornada 137
/// (ciclo real del motor, no la costura aislada):
///
/// · cambiar_estado viva → el estado local manda (el
///   cliente no resucita cobrable en la ventana).
/// · editar_pago viva → monto/fecha/metodo locales (el
///   arqueo no lee el monto viejo).
/// · cuenta_casa viva → marca, motivo, fecha y autor
///   locales.
/// · set_cliente_protegido viva → el interruptor local.
/// · update_cliente_sensible limpiando pagado_hasta → la
///   fecha NO resucita.
/// · sin ops vivas → mandan los valores del servidor (la
///   fusión no congela el espejo).
/// · recálculo por página: una op encolada DURANTE una
///   bajada larga entra en la guarda antes de que la
///   página comitee.
///
/// Las llaves de editar_cliente NO se fijan aquí a
/// propósito: su ventana transitoria está adjudicada
/// aceptable en ASYNC-09 y fijada en
/// jornada137_sync_test.dart.
///
/// Alcance: todo local/doble. La convergencia en vivo
/// contra el servidor real es del banco Android.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'jornada137_doble.dart';
import 'jornada_ayudas.dart';

final doble = DobleJ137();

/// Cliente del doble que demora el GET de sync_clientes
/// lo que diga [demoraSyncClientes] (cero = sin demora).
/// Se instala desde setUpAll porque el `_httpClient`
/// estático del motor se crea una sola vez por proceso:
/// la demora vive en un estático conmutable, no en
/// cambiar HttpOverrides a mitad de corrida.
class ClienteRedirigidoConDemora extends ClienteRedirigidoDoble {
  ClienteRedirigidoConDemora(HttpClient interno, int puerto)
      : super(interno, puerto);

  static Duration demoraSyncClientes = Duration.zero;

  Future<void> _demorar(String method, Uri url) async {
    final d = demoraSyncClientes;
    if (d > Duration.zero &&
        method == 'GET' &&
        url.path == '/rest/v1/sync_clientes') {
      await Future<void>.delayed(d);
    }
  }

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    await _demorar(method, url);
    return super.openUrl(method, url);
  }

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    await _demorar('GET', url);
    return super.getUrl(url);
  }
}

class RedirigirConDemora extends RedirigirDoble {
  RedirigirConDemora(int puerto) : super(puerto);

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    HttpOverrides.global = null;
    try {
      return ClienteRedirigidoConDemora(
          HttpClient(context: context), puerto);
    } finally {
      HttpOverrides.global = this;
    }
  }
}

Future<void> _bdFresca() async {
  await LocalDb.resetParaTest();
  final db = LocalDb.instance;
  await db.db;
  // Montaje declarado (como la Jornada 137): el doble no
  // implementa la RPC del manifiesto; la meta de hoy
  // evita esa pierna, que no es el objeto de esta caza.
  await db.setMeta('ultimo_manifiesto', hoyHabanaIso());
  doble.filas.clear();
  doble.opsRecibidas.clear();
  doble.aplicaciones.clear();
  doble.postsPorUuid.clear();
}

Future<Map<String, dynamic>> _espejoCliente(int id) async {
  final espejo = await LocalDb.instance.allMirror('clientes');
  return espejo.singleWhere((c) => c['id'] == id);
}

Future<Map<String, dynamic>> _espejoPago(int id) async {
  final espejo = await LocalDb.instance.allMirror('pagos');
  return espejo.singleWhere((c) => c['id'] == id);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    const canalEventos = EventChannel('com.llfbandit.app_links/events');
    const canalMensajes =
        MethodChannel('com.llfbandit.app_links/messages');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
            canalEventos, MockStreamHandler.inline(onListen: (_, __) {}));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(canalMensajes, (_) async => null);
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    await doble.arrancar();
    HttpOverrides.global = RedirigirConDemora(doble.puerto);
    await Supabase.initialize(
      url: 'https://mjttljkfzntwnzgwjnkk.supabase.co',
      publishableKey: 'test-anon-key',
    );
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'jctr0602@ironbody.gym',
      password: 'x',
    );
    await jornadaCargarRoboto();
  });

  tearDownAll(() async {
    HttpOverrides.global = null;
    await doble.cerrar();
  });

  group('G-B-06 · la fusión F-18 ampliada (contra el doble)', () {
    test(
        'cambiar_estado viva: la bajada no resucita al '
        'cliente inactivo', () async {
      await _bdFresca();
      final db = LocalDb.instance;
      await db.upsertMirror('clientes', 7, {
        'id': 7,
        'nombre': 'Cliente Siete',
        'estado': 'activo',
        'pagado_hasta': '2026-12-01',
      }, 1);
      // Reflejo optimista real + op viva (la vía de
      // Congelados/ficha): el cliente quedó inactivo en
      // este teléfono y la op aún no se confirma.
      await db.updateMirrorEstado(7, 'inactivo');
      await db.queueOp(
        opUuid: 'f18-estado',
        tipo: 'cambiar_estado',
        payload: {'cliente_id': 7, 'estado': 'inactivo'},
      );
      // El servidor aún publica la fila vieja.
      doble.seq = 101;
      doble.filas['sync_clientes'] = [
        {
          'id': 7,
          'sync_seq': 101,
          'data': {
            'id': 7,
            'nombre': 'Cliente Siete',
            'estado': 'activo',
            'pagado_hasta': '2026-12-01',
          },
        },
      ];
      await SyncEngine.instance.pull();
      final fila = await _espejoCliente(7);
      expect(fila['estado'], 'inactivo',
          reason: 'con cambiar_estado viva, el estado '
              'local manda: el cliente no resucita activo '
              'y cobrable en la ventana del pull');
    }, timeout: const Timeout(Duration(minutes: 5)));

    test(
        'editar_pago viva: el arqueo no lee el monto '
        'viejo (monto/fecha/metodo locales)', () async {
      await _bdFresca();
      final db = LocalDb.instance;
      await db.upsertMirror('pagos', 55, {
        'id': 55,
        'cliente_id': 7,
        'monto': 2000,
        'fecha': '2026-11-19',
        'metodo': 'efectivo',
        'anulado': 0,
      }, 1);
      // Reflejo optimista real de la edición + op viva.
      await db.reflejarEditarPagoEnEspejo(55,
          monto: 2500, fecha: '2026-11-20', metodo: 'transferencia');
      await db.queueOp(
        opUuid: 'f18-editar-pago',
        tipo: 'editar_pago',
        payload: {
          'pago_id': 55,
          'monto': 2500,
          'fecha': '2026-11-20',
          'metodo': 'transferencia',
        },
      );
      doble.seq = 101;
      doble.filas['sync_pagos'] = [
        {
          'id': 55,
          'sync_seq': 101,
          'data': {
            'id': 55,
            'cliente_id': 7,
            'monto': 2000,
            'fecha': '2026-11-19',
            'metodo': 'efectivo',
            'anulado': 0,
          },
        },
      ];
      await SyncEngine.instance.pull();
      final fila = await _espejoPago(55);
      expect(fila['monto'], 2500,
          reason: 'con editar_pago viva, el monto local '
              'manda sobre el de la bajada');
      expect(fila['fecha'], '2026-11-20');
      expect(fila['metodo'], 'transferencia');
    }, timeout: const Timeout(Duration(minutes: 5)));

    test(
        'cuenta_casa viva: marca, motivo, fecha y autor '
        'locales no se pisan', () async {
      await _bdFresca();
      final db = LocalDb.instance;
      await db.upsertMirror('clientes', 7, {
        'id': 7,
        'nombre': 'Cliente Siete',
        'estado': 'activo',
        'pagado_hasta': '2026-12-01',
        'cuenta_casa': 0,
      }, 1);
      await db.updateMirrorCuentaCasa(7,
          activar: true,
          motivo: 'Hermana del dueño',
          enIso: '2026-11-01T00:00:00',
          por: 'Jc');
      await db.queueOp(
        opUuid: 'f18-casa',
        tipo: 'cuenta_casa',
        payload: {
          'cliente_id': 7,
          'activar': true,
          'motivo': 'Hermana del dueño',
        },
      );
      doble.seq = 101;
      doble.filas['sync_clientes'] = [
        {
          'id': 7,
          'sync_seq': 101,
          'data': {
            'id': 7,
            'nombre': 'Cliente Siete',
            'estado': 'activo',
            'pagado_hasta': '2026-12-01',
            'cuenta_casa': 0,
          },
        },
      ];
      await SyncEngine.instance.pull();
      final fila = await _espejoCliente(7);
      expect(fila['cuenta_casa'], 1,
          reason: 'la marca Casa gobierna cobro y '
              'vencimiento: sin ella el cliente se vería '
              'vencido y cobrable en la ventana');
      expect(fila['cuenta_casa_motivo'], 'Hermana del dueño');
      expect(fila['cuenta_casa_en'], '2026-11-01T00:00:00');
      expect(fila['cuenta_casa_por'], 'Jc');
    }, timeout: const Timeout(Duration(minutes: 5)));

    test(
        'set_cliente_protegido viva: el interruptor de '
        'privacidad no se invierte en la ventana', () async {
      await _bdFresca();
      final db = LocalDb.instance;
      await db.upsertMirror('clientes', 7, {
        'id': 7,
        'nombre': 'Cliente Siete',
        'estado': 'activo',
        'pagado_hasta': '2026-12-01',
        'protegido': 0,
      }, 1);
      await db.updateMirrorProtegido(7, activar: true);
      await db.queueOp(
        opUuid: 'f18-protegido',
        tipo: 'set_cliente_protegido',
        payload: {'cliente_id': 7, 'protegido': true},
      );
      doble.seq = 101;
      doble.filas['sync_clientes'] = [
        {
          'id': 7,
          'sync_seq': 101,
          'data': {
            'id': 7,
            'nombre': 'Cliente Siete',
            'estado': 'activo',
            'pagado_hasta': '2026-12-01',
            'protegido': 0,
          },
        },
      ];
      await SyncEngine.instance.pull();
      final fila = await _espejoCliente(7);
      expect(fila['protegido'], 1,
          reason: 'el dueño acaba de fijar el interruptor: '
              'la bajada no puede afirmar lo contrario '
              'mientras la op viva');
    }, timeout: const Timeout(Duration(minutes: 5)));

    test(
        'update_cliente_sensible limpiando pagado_hasta: '
        'la fecha limpiada NO resucita', () async {
      await _bdFresca();
      final db = LocalDb.instance;
      await db.upsertMirror('clientes', 7, {
        'id': 7,
        'nombre': 'Cliente Siete',
        'estado': 'activo',
        'pagado_hasta': '2026-12-01',
      }, 1);
      // La limpieza real: null BORRA la llave del espejo.
      await db.updateMirrorBasico(7, {'pagado_hasta': null});
      await db.queueOp(
        opUuid: 'f18-sensible',
        tipo: 'update_cliente_sensible',
        payload: {'cliente_id': 7, 'pagado_hasta': null},
      );
      doble.seq = 101;
      doble.filas['sync_clientes'] = [
        {
          'id': 7,
          'sync_seq': 101,
          'data': {
            'id': 7,
            'nombre': 'Cliente Siete',
            'estado': 'activo',
            'pagado_hasta': '2026-12-01',
          },
        },
      ];
      await SyncEngine.instance.pull();
      final fila = await _espejoCliente(7);
      expect(fila.containsKey('pagado_hasta'), isFalse,
          reason: 'la ausencia local también es estado: '
              'con la op viva, la bajada no resucita la '
              'fecha que el dueño acababa de limpiar');
    }, timeout: const Timeout(Duration(minutes: 5)));

    test(
        'control negativo: sin ops vivas mandan los '
        'valores del servidor (la fusión no congela el '
        'espejo)', () async {
      await _bdFresca();
      final db = LocalDb.instance;
      await db.upsertMirror('clientes', 7, {
        'id': 7,
        'nombre': 'Cliente Siete',
        'estado': 'inactivo',
        'pagado_hasta': '2026-01-01',
      }, 1);
      doble.seq = 101;
      doble.filas['sync_clientes'] = [
        {
          'id': 7,
          'sync_seq': 101,
          'data': {
            'id': 7,
            'nombre': 'Cliente Siete',
            'estado': 'activo',
            'pagado_hasta': '2027-01-01',
          },
        },
      ];
      await SyncEngine.instance.pull();
      final fila = await _espejoCliente(7);
      expect(fila['estado'], 'activo');
      expect(fila['pagado_hasta'], '2027-01-01');
    }, timeout: const Timeout(Duration(minutes: 5)));

    test(
        'recálculo por página: una op encolada DURANTE '
        'la bajada entra en la guarda antes de que la '
        'página comitee', () async {
      await _bdFresca();
      final db = LocalDb.instance;
      await db.upsertMirror('clientes', 7, {
        'id': 7,
        'nombre': 'Nombre Local',
        'estado': 'activo',
        'pagado_hasta': '2026-12-01',
      }, 1);
      doble.seq = 101;
      doble.filas['sync_clientes'] = [
        {
          'id': 7,
          'sync_seq': 101,
          'data': {
            'id': 7,
            'nombre': 'Nombre Servidor',
            'estado': 'activo',
            'pagado_hasta': '2026-12-01',
          },
        },
      ];
      // El GET de sync_clientes tarda ~1,5 s: el cálculo
      // inicial de ops vivas (al abrir la bajada) ocurre
      // SIN la op; la op nace a los ~500 ms, con el GET
      // aún en vuelo y la página sin comitear.
      ClienteRedirigidoConDemora.demoraSyncClientes =
          const Duration(milliseconds: 1500);
      try {
        final pull = SyncEngine.instance.pull();
        await Future<void>.delayed(
            const Duration(milliseconds: 500));
        await db.updateMirrorEstado(7, 'inactivo');
        await db.queueOp(
          opUuid: 'f18-recalculo',
          tipo: 'cambiar_estado',
          payload: {'cliente_id': 7, 'estado': 'inactivo'},
        );
        await pull;
      } finally {
        ClienteRedirigidoConDemora.demoraSyncClientes =
            Duration.zero;
      }
      final fila = await _espejoCliente(7);
      expect(fila['estado'], 'inactivo',
          reason: 'la op nació durante la bajada: sin el '
              'recálculo por página, el conjunto calculado '
              'al inicio no la veía y la página pisaba su '
              'estado al comitear');
      expect(fila['nombre'], 'Nombre Servidor',
          reason: 'el resto de la fila sí baja: la guarda '
              'solo protege las llaves con op viva');
    }, timeout: const Timeout(Duration(minutes: 5)));
  });
}
