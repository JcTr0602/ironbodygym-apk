// JORNADA 1.37 · BLOQUE C — S-15 y S-20.
//
// S-15: editar un cliente con carnet LEGADO de 9 dígitos.
// Editar SOLO el teléfono guarda sin bloqueo y el carnet
// queda intacto en la op y en el espejo; cambiar el carnet
// a 6 dígitos con fecha real guarda; y desde la 1.37.1
// (rectificación de Jc 2026-11-20) cambiarlo a 7 dígitos
// TAMBIÉN guarda: el formato del carnet ya no es una
// puerta en ninguna pantalla.
// S-20: pendiente a entregar y CAMPO-15 en la raíz. El
// entrenador cobra en efectivo → su pendiente suma SOLO
// efectivo (la transferencia no); el DUEÑO cobra en
// efectivo → NO genera pendiente ni liquidación posible
// (registrarEntregaEfectivo a su nombre lanza); liquidar
// la entrega del entrenador baja el pendiente FIFO (la
// fila más vieja primero).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/bloque2_resto.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/ficha.dart';
import 'package:ironbody_gym/ui/pendiente.dart';

import 'jornada_ayudas.dart';

const _tidGabriel = 1403501391;
const _tidDueno = 735772141;

// ── S-15 ──

Future<void> _sembrarLegado() async {
  final hasta = isoHabana(ahoraHabana().add(const Duration(days: 30)))
      .substring(0, 10);
  await LocalDb.instance.upsertMirror('clientes', 20, {
    'id': 20,
    'nombre': 'Legado Nueve',
    'estado': 'activo',
    'pagado_hasta': hasta,
    'telefono': '58112233',
    // Carnet legado de 9 dígitos (anterior al contrato
    // único): sus 6 primeros forman fecha real (900115).
    'carnet': '900115123',
    'sexo': 'M',
  }, 1);
}

Future<void> _abrirEdicion(WidgetTester tester, ContadorToques toques) async {
  // E3-F: Editar es el icono de la cabecera (AppBar).
  final editarCabecera = find.descendant(of: find.byType(AppBar), matching: find.byIcon(Icons.edit_rounded));
  await jornadaEsperar(tester, editarCabecera);
  await toques.scrollHasta(tester, editarCabecera);
  await toques.tap(tester, editarCabecera);
  // Sin pumpAndSettle: la ficha trae animación continua
  // (indicador de sync) y el settle nunca llega; manda
  // el drenaje del arnés.
  await jornadaDrenar(tester, vueltas: 6);
  await jornadaEsperar(tester, find.text('Carnet'));
}

Finder _campoDe(String etiqueta) => find.ancestor(
    of: find.text(etiqueta), matching: find.byType(TextField));

Future<Map<String, dynamic>> _espejo20() async =>
    (await LocalDb.instance.allMirror('clientes'))
        .firstWhere((c) => c['id'] == 20);

// ── S-20 ──

Future<void> _sembrarPendientes() async {
  final hoy = hoyHabanaIso();
  // Gabriel: efectivo viejo (2000, hace 2 días), efectivo
  // nuevo (900, hoy) y una transferencia (2500, hoy).
  await LocalDb.instance.upsertMirror('pagos', 401, {
    'id': 401,
    'cliente_id': 20,
    'fecha': '2026-11-18',
    'monto': 2000,
    'metodo': 'efectivo',
    'entregado': 0,
    'telegram_user_id': _tidGabriel,
    'registrado_por': 'Gabriel',
  }, 1);
  await LocalDb.instance.upsertMirror('pagos', 402, {
    'id': 402,
    'cliente_id': 21,
    'fecha': hoy,
    'monto': 900,
    'metodo': 'efectivo',
    'entregado': 0,
    'telegram_user_id': _tidGabriel,
    'registrado_por': 'Gabriel',
  }, 1);
  await LocalDb.instance.upsertMirror('pagos', 403, {
    'id': 403,
    'cliente_id': 22,
    'fecha': hoy,
    'monto': 2500,
    'metodo': 'transferencia',
    'entregado': 0,
    'telegram_user_id': _tidGabriel,
    'registrado_por': 'Gabriel',
  }, 1);
  // El dueño cobra en efectivo: NUNCA es pendiente (CAMPO-15).
  await LocalDb.instance.upsertMirror('pagos', 404, {
    'id': 404,
    'cliente_id': 23,
    'fecha': hoy,
    'monto': 2000,
    'metodo': 'efectivo',
    'entregado': 0,
    'telegram_user_id': _tidDueno,
    'registrado_por': 'Jc',
  }, 1);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  group('Jornada 1.37 S-15 · carnet legado de 9 dígitos', () {
    testWidgets(
        'editar solo el teléfono NO bloquea y el carnet '
        'queda intacto; a 6 válido guarda; a 7 también '
        'guarda (1.37.1)',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await _sembrarLegado();
      jornadaViewport(tester);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: const FichaScreen(clienteId: 20),
      ));
      // Sin pumpAndSettle sobre la ficha (animación
      // continua): drenaje del arnés, como jornada1_ficha.
      await jornadaDrenar(tester, vueltas: 6);
      await jornadaDescartarDialogos(tester);
      final toques = ContadorToques();

      // 1) Solo teléfono: guarda y el carnet sale intacto.
      await _abrirEdicion(tester, toques);
      await toques.campo(
          tester, _campoDe('Teléfono (8 dígitos)'), '58998877');
      await toques.tap(tester, find.text('Guardar'));
      await jornadaDrenar(tester, vueltas: 8);
      var ops = await jornadaOpsTodas('editar_cliente');
      expect(ops, hasLength(1),
          reason: 'el carnet legado intacto no bloquea la '
              'edición de otro campo (E-03)');
      var p = jornadaPayloadDe(ops.single);
      expect(p['telefono'], '58998877');
      expect(p['carnet'], '900115123',
          reason: 'el carnet legado viaja tal cual, sin '
              'recorte ni reformateo');
      expect((await _espejo20())['carnet'], '900115123');

      // 2) Carnet a 6 dígitos con fecha real (950320):
      // guarda como cualquier carnet.
      await _abrirEdicion(tester, toques);
      await toques.campo(
          tester, _campoDe('Carnet'), '950320');
      await toques.tap(tester, find.text('Guardar'));
      await jornadaDrenar(tester, vueltas: 8);
      ops = await jornadaOpsTodas('editar_cliente');
      expect(ops, hasLength(2));
      // jornadaOpsTodas no ordena: la op nueva se busca
      // por su contenido, no por posición.
      p = jornadaPayloadDe(ops.firstWhere(
          (o) => jornadaPayloadDe(o)['carnet'] == '950320'));
      expect(p['carnet'], '950320');
      // El parche optimista del espejo va tras encolar:
      // se espera su condición, no un tiempo fijo.
      for (var i = 0;
          i < 20 && (await _espejo20())['carnet'] != '950320';
          i++) {
        await jornadaDrenar(tester, vueltas: 2);
      }
      expect((await _espejo20())['carnet'], '950320',
          reason: 'el espejo refleja el carnet nuevo al '
              'momento, sin esperar a la sync');

      // 3) Carnet a 7 dígitos: desde la 1.37.1 GUARDA
      // igual (el formato ya no es una puerta): nace la
      // op con el carnet tal cual y el espejo lo refleja,
      // sin ningún aviso de «Carnet inválido».
      await _abrirEdicion(tester, toques);
      await toques.campo(
          tester, _campoDe('Carnet'), '9503201');
      await toques.tap(tester, find.text('Guardar'));
      await jornadaDrenar(tester, vueltas: 8);
      expect(find.textContaining('Carnet inválido'), findsNothing,
          reason: '1.37.1: el error de formato desapareció');
      ops = await jornadaOpsTodas('editar_cliente');
      expect(ops, hasLength(3),
          reason: 'la edición a 7 dígitos encola su op');
      p = jornadaPayloadDe(ops.firstWhere(
          (o) => jornadaPayloadDe(o)['carnet'] == '9503201'));
      expect(p['carnet'], '9503201');
      for (var i = 0;
          i < 20 && (await _espejo20())['carnet'] != '9503201';
          i++) {
        await jornadaDrenar(tester, vueltas: 2);
      }
      expect((await _espejo20())['carnet'], '9503201',
          reason: 'el espejo refleja el carnet de 7 dígitos');
      expect(toques.n, greaterThan(0));
      await jornadaCerrarCascara(tester);
    });
  });

  group('Jornada 1.37 S-20 · pendiente a entregar y CAMPO-15', () {
    testWidgets(
        'el entrenador suma SOLO efectivo; el dueño NO '
        'genera pendiente ni liquidación; liquidar baja '
        'FIFO', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await _sembrarPendientes();
      jornadaViewport(tester);

      // La raíz (CAMPO-15): el lector único ya devuelve 0
      // para el dueño nazca como nazca su fila, y 2900
      // para Gabriel (2000 + 900; la transferencia fuera).
      expect(await pendienteEntrega(_tidGabriel), 2900,
          reason: 'solo efectivo: 2000 + 900; los 2500 de '
              'transferencia no son pendiente a entregar');
      expect(await pendienteEntrega(_tidDueno), 0,
          reason: 'CAMPO-15 en la raíz: el efectivo del '
              'dueño nunca es pendiente, ni con entregado=0');

      // La pantalla ensamblada enseña a Gabriel y NO
      // ofrece tarjeta del dueño por su propio cobro.
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: const PendienteScreen(),
      ));
      await tester.pumpAndSettle();
      await jornadaDrenar(tester, vueltas: 8);
      await jornadaEsperar(tester, find.textContaining('Gabriel'));
      // E1-G3: la tarjeta pinta el pendiente con fmtMonto
      // («2.900»), no la cifra pelada.
      expect(find.textContaining('2.900'), findsWidgets,
          reason: 'la tarjeta de Gabriel suma su efectivo');

      // Liquidación posible del dueño: NO existe (la raíz
      // la corta con su motivo, no con un fallo genérico).
      await expectLater(
          registrarEntregaEfectivo(
            entrenadorTelegramId: _tidDueno,
            montoEntregado: 2000,
            autorDuenoId: _tidDueno,
          ),
          throwsA(predicate((e) =>
              '$e'.contains('no se liquida a sí mismo'))),
          reason: 'CAMPO-15: ni siquiera se puede crear la '
              'entrega del dueño');
      expect(await jornadaOpsTodas('liquidar_entrega_efectivo'),
          isEmpty);

      // Liquidar la entrega de Gabriel (2000): la op nace
      // y el pendiente baja FIFO — cubre primero la fila
      // vieja (401, 2000) y quedan los 900 de hoy.
      final uuid = await registrarEntregaEfectivo(
        entrenadorTelegramId: _tidGabriel,
        montoEntregado: 2000,
        autorDuenoId: _tidDueno,
      );
      expect(uuid, isNotEmpty);
      final ops =
          await jornadaOpsTodas('liquidar_entrega_efectivo');
      expect(ops, hasLength(1));
      final p = jornadaPayloadDe(ops.single);
      expect(p['entrenador_id'], _tidGabriel);
      expect((p['monto_entregado'] as num).toDouble(), 2000);
      expect((p['op_ids'] as Map)['pagos'], [401],
          reason: 'FIFO: la entrega marca primero la fila '
              'más vieja (401, del 2026-11-18)');
      expect(await pendienteEntrega(_tidGabriel), 900,
          reason: 'FIFO: la entrega cubre la fila más '
              'vieja (2000 del 18) y el pendiente vivo es '
              'el cobro de hoy (900)');
      await jornadaCerrarCascara(tester);
    });
  });
}
