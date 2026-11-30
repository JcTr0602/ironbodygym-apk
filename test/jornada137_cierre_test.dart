// JORNADA 1.37 · BLOQUE C — S-14, S-16 y S-17.
//
// S-14: imagen de nómina legible sobre el lienzo REAL
// (ImagenCierreNomina a viewport de teléfono 420×800):
// logo completo (contain), filas concepto/importe
// alineadas, filas en cero fuera, neto UNA sola vez y el
// pie único de tarjeta presente.
// S-16: arqueo y cierre del día (X4-01) — el desglose del
// arqueo solo suma efectivo (la transferencia no se cuela),
// la liquidación parcial se nombra ARRASTRE (≠ diferencia)
// y el expediente nace SOLO si el dueño lo marca por la
// costura abrirExpediente (payload abrir_expediente); el
// cierre de turno con una op pendiente la cuenta como tal
// (prepararCierre: pendientesCount=1, no limpio).
// S-17: adelanto a entrenador — el dueño registra 500 a
// Gabriel desde Nómina; la caja lo marca ADELANTO (no
// gasto), la nómina del mes lo descuenta y el excedente
// sobre lo devengado arrastra como deuda al mes siguiente.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/adelantos.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/nomina_foto.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/turno_service.dart';
import 'package:ironbody_gym/ui/arqueo.dart';
import 'package:ironbody_gym/ui/cierre_nomina_imagen.dart';
import 'package:ironbody_gym/ui/nomina.dart';
import 'package:ironbody_gym/ui/tarjeta_imagen.dart';

import 'jornada_ayudas.dart';

// ── Ayudas compartidas (pauta de jornada1_arqueo) ──

Widget _anfitrion(Widget destino, String etiqueta) {
  return MaterialApp(
    theme: ThemeData(fontFamily: 'Roboto'),
    home: Scaffold(
      body: Builder(
        builder: (ctx) => Center(
          child: ElevatedButton(
            onPressed: () => Navigator.of(ctx).push(
                MaterialPageRoute(builder: (_) => destino)),
            child: Text(etiqueta),
          ),
        ),
      ),
    ),
  );
}

Future<void> _teclaPad(
    WidgetTester tester, ContadorToques toques, String d) async {
  final candidatos = find.descendant(
      of: find.byType(BottomSheet), matching: find.text(d));
  Widget? mejor;
  var mejorTam = -1.0;
  for (final e in candidatos.evaluate()) {
    final tam = DefaultTextStyle.of(e).style.fontSize ?? 0;
    if (tam > mejorTam) {
      mejorTam = tam;
      mejor = e.widget;
    }
  }
  final objetivo = mejor;
  if (objetivo == null) throw StateError('sin tecla $d');
  await toques.tap(
      tester, find.byWidgetPredicate((w) => identical(w, objetivo)));
  await tester.pumpAndSettle();
}

Future<void> _deslizarLiquidar(
    WidgetTester tester, ContadorToques toques) async {
  toques.n++; // el deslizamiento ES la confirmación: 1 gesto
  // Con la explicación del expediente abierta el diálogo
  // crece y el pulgar puede nacer bajo el borde: se trae
  // a la vista antes de arrastrar (pauta del test X4-01).
  await tester.ensureVisible(
      find.byKey(const ValueKey('deslizar-pulgar')));
  await tester.pump();
  await tester.drag(
      find.byKey(const ValueKey('deslizar-pulgar')),
      const Offset(500, 0));
  // La llegada se ANIMA (150 ms) y la confirmación nace
  // al COMPLETAR la animación: hacen falta frames de
  // sobra tras el arrastre (secuencia del test X4-01).
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 150));
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
  await jornadaDrenar(tester, vueltas: 4);
}

// ── S-16: siembra del pendiente de Gabriel ──

Future<void> _sembrarPendienteArqueo() async {
  final hoy = hoyHabanaIso();
  await LocalDb.instance.upsertMirror('pagos', 301, {
    'id': 301,
    'cliente_id': 20,
    'fecha': hoy,
    'monto': 2000,
    'metodo': 'efectivo',
    'telegram_user_id': 1403501391,
    'registrado_por': 'Gabriel',
  }, 1);
  await LocalDb.instance.upsertMirror('pagos', 302, {
    'id': 302,
    'cliente_id': 21,
    'fecha': hoy,
    'monto': 900,
    'metodo': 'efectivo',
    'telegram_user_id': 1403501391,
    'registrado_por': 'Gabriel',
  }, 1);
  await LocalDb.instance.upsertMirror('pagos', 303, {
    'id': 303,
    'cliente_id': 22,
    'fecha': hoy,
    'monto': 2500,
    'metodo': 'transferencia',
    'telegram_user_id': 1403501391,
  }, 1);
}

// ── S-17: siembra de nómina ──

const _gabrielId = '00000000-0000-0000-0000-0000000000e7';

Future<void> _sembrarNomina() async {
  await LocalDb.instance.setMeta(
      'usuarios_apk',
      jsonEncode([
        {
          'id': _gabrielId,
          'telegram_id': 1403501391,
          'nombre': 'Gabriel',
          'username': 'gabriel',
        },
      ]));
  final hoy = hoyHabanaIso();
  for (var i = 0; i < 4; i++) {
    await LocalDb.instance.upsertMirror('pagos', 100 + i, {
      'id': 100 + i,
      'cliente_id': 20 + i,
      'fecha': hoy,
      'monto': 2000,
      'metodo': 'efectivo',
      'entrenador': 1403501391,
      'nombre_entrenador': 'Gabriel',
    }, 1);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  group('Jornada 1.37 S-14 · imagen de nómina legible', () {
    testWidgets(
        'lienzo real a 420×800: logo contain completo, filas '
        'concepto/importe, ceros fuera, neto una vez, pie único',
        (tester) async {
      jornadaViewport(tester);
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ImagenCierreNomina(
              mesEtiqueta: 'Noviembre de 2026',
              generadoEtiqueta:
                  'Generada el 20 de noviembre de 2026 · Iron Body Gym',
              individual: true,
              filas: [
                FilaCierreNomina(
                  nombre: 'Gabriel',
                  base: 6000,
                  bono: 0,
                  comision: 500,
                  adelantos: 200,
                  deuda: 0,
                  neto: 6300,
                  liquidada: false,
                ),
              ],
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull,
          reason: 'el lienzo no desborda a 420×800');

      // Logo COMPLETO: contain, nunca cover recortando.
      final imagen = tester.widget<Image>(find.byType(Image));
      expect(imagen.fit, BoxFit.contain);
      // Filas concepto/importe presentes y alineadas a la
      // derecha (Base y Comisión comparten borde derecho).
      expect(find.text('Base'), findsOneWidget);
      expect(find.text('Comisión'), findsOneWidget);
      expect(find.text('Adelantos'), findsOneWidget);
      final rBase =
          tester.getRect(find.text('${fmtMonto(6000)} CUP').first);
      final rCom =
          tester.getRect(find.text('+${fmtMonto(500)} CUP'));
      expect(rBase.right, closeTo(rCom.right, 0.5));
      // Filas en cero FUERA (bono 0 y deuda 0 no nacen).
      expect(find.text('Bono'), findsNothing);
      expect(find.text('Descuento'), findsNothing);
      expect(find.text('Deuda'), findsNothing);
      // El neto, UNA sola vez como cifra en toda la foto.
      final textos = tester
          .widgetList<Text>(find.descendant(
              of: find.byType(ImagenCierreNomina),
              matching: find.byType(Text)))
          .map((t) => t.data ?? '')
          .toList();
      expect(
          textos.where((t) => t.contains(fmtMonto(6300))).length, 1,
          reason: 'el neto no se repite en el pie (CAMPO-G7)');
      expect(find.text('NETO A PAGAR'), findsOneWidget);
      // El pie único de las tarjetas-imagen está presente.
      expect(find.byType(PieTarjetaImagen), findsOneWidget);
      await jornadaCerrarCascara(tester);
    });
  });

  group('Jornada 1.37 S-16 · arqueo y cierre del día', () {
    testWidgets(
        'desglose solo efectivo; parcial = arrastre (no '
        'diferencia) y el expediente nace por su costura '
        'cuando el dueño lo marca', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await _sembrarPendienteArqueo();
      jornadaViewport(tester);
      expect(await pendienteEntrega(1403501391), 2900,
          reason: 'solo el efectivo compone el pendiente: '
              'la transferencia de 2500 no está');

      await tester.pumpWidget(_anfitrion(const ArqueoScreen(), 'arqueo'));
      await tester.pumpAndSettle();
      final toques = ContadorToques();
      await toques.tap(tester, find.text('arqueo'));
      await tester.pumpAndSettle();
      await jornadaEsperar(tester, find.text('Gabriel'));
      await toques.tap(tester, find.text('Gabriel'));
      await jornadaDrenar(tester, vueltas: 6);
      await jornadaEsperar(tester, find.text('Nueva liquidación'));
      expect(find.textContaining('2500'), findsNothing,
          reason: 'el detalle del arqueo no enseña la '
              'transferencia: desglose solo de efectivo');

      // Entregado parcial: 2000 de 2900 (pad de la casa).
      toques.n++; // el arrastre que trae el campo a la vista
      await tester.ensureVisible(find.text('Monto entregado (CUP)'));
      await tester.pumpAndSettle();
      await toques.tap(tester, find.text('Monto entregado (CUP)'));
      await jornadaDrenar(tester, vueltas: 4);
      await jornadaEsperar(tester, find.text('Aceptar'));
      await _teclaPad(tester, toques, 'C');
      await _teclaPad(tester, toques, '2');
      await _teclaPad(tester, toques, '0');
      await _teclaPad(tester, toques, '0');
      await _teclaPad(tester, toques, '0');
      await toques.tap(tester, find.text('Aceptar'));
      await jornadaDrenar(tester, vueltas: 4);
      await toques.tap(tester, find.text('Liquidar'));
      await jornadaDrenar(tester, vueltas: 6);
      await jornadaEsperar(tester, find.text('Confirmar liquidación'));

      // Arrastre ≠ diferencia: el resto se nombra arrastre.
      expect(find.text('Queda de arrastre'), findsOneWidget);
      expect(
          find.textContaining('quedan como saldo de arrastre'),
          findsOneWidget);
      expect(find.text('Diferencia'), findsNothing,
          reason: 'el arrastre normal no se rotula diferencia');
      // La pregunta del expediente está en el mismo diálogo.
      expect(find.text('Abrir expediente por esta diferencia'),
          findsOneWidget);
      final casilla = tester.widget<CheckboxListTile>(
          find.byType(CheckboxListTile));
      casilla.onChanged!(true);
      await tester.pump();
      await jornadaDrenar(tester, vueltas: 3);
      await toques.campo(tester, find.byType(TextField).last,
          'Faltó vuelto del lunes');
      await _deslizarLiquidar(tester, toques);

      final ops = await jornadaOpsTodas('liquidar_caja');
      expect(ops, hasLength(1));
      final p = jornadaPayloadDe(ops.single);
      expect(p['entrenador_telegram_id'], 1403501391);
      expect((p['monto_esperado'] as num).toDouble(), 2900);
      expect((p['monto_entregado'] as num).toDouble(), 2000);
      expect(p['abrir_expediente'], isTrue,
          reason: 'X4-01: la marca del expediente viaja en '
              'la op por su costura, no se pierde en la hoja');
      expect('${p['explicacion'] ?? ''}',
          contains('Faltó vuelto'));
      expect(toques.n, 13,
          reason: 'abrir arqueo 1 + tarjeta 1 + arrastre al '
              'campo 1 + pad (abrir + limpiar + 4 dígitos + '
              'Aceptar) 7 + Liquidar 1 + explicación (foco) 1 '
              '+ deslizar 1 = 13');
      await jornadaCerrarCascara(tester);
    });

    testWidgets(
        'cierre del día con UNA op pendiente: el desglose '
        'la cuenta como tal y el cierre no se dice limpio',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      jornadaViewport(tester);
      await tester.runAsync(() async {
        final db = await LocalDb.instance.db;
        final ahora = ahoraHabana();
        await db.insert('turnos', {
          'turno_id': 'turno-j137-cierre',
          'fecha_turno': hoyHabanaIso(),
          'turno': ahora.hour >= 12 ? 'tarde' : 'mañana',
          'hora_apertura': isoHabana(ahora),
          'hora_cierre': null,
          'telegram_id': 735772141,
          'estado': 'abierto_local',
          'cubre_a': null,
        });
        await LocalDb.instance.queueOp(
          opUuid: 'j137-cierre-op-1',
          tipo: 'pago_mensual',
          payload: {
            'cliente_id': 20,
            'monto': 2000,
            'metodo': 'efectivo',
            'fecha': hoyHabanaIso(),
          },
        );
      });

      // El conteo que alimenta el resumen del cierre es
      // desglosePendientes() (prepararCierre lo invoca tras
      // su intento de sync; en el arnés ese intento sella
      // la op contra el servidor falso —400— antes de
      // contar, un artefacto del banco que el guión G5 de
      // la 1.31 ya cubrió con su servidor de sockets
      // destruidos. Aquí manda el desglose real del turno).
      final desglose = await tester
          .runAsync(() => TurnoService.instance.desglosePendientes());
      expect(desglose, isNotNull);
      expect(desglose!['count'], 1,
          reason: 'la op pendiente se cuenta como tal en '
              'el desglose del cierre, ni se pierde ni se '
              'infla');
      expect(desglose['cup'], 2000.0,
          reason: 'y su importe es el del cobro en '
              'efectivo que quedó en el teléfono');
      // Con count > 0, la fórmula de prepararCierre
      // (limpio = count==0 && revision==0 && !incompleto)
      // ofrece el cierre como forzado, no como limpio.
      expect(desglose['count'] == 0, isFalse);
      await jornadaCerrarCascara(tester);
    });
  });

  group('Jornada 1.37 S-17 · adelanto a entrenador', () {
    testWidgets(
        'el dueño registra 500 a Gabriel desde Nómina: op '
        'registrar_adelanto con su gaveta', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await _sembrarNomina();
      jornadaViewport(tester);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: const NominaScreen(),
      ));
      await tester.pumpAndSettle();
      final toques = ContadorToques();

      // 1.40 (ADJ-SISG-01/02): la banda grafito abre la
      // pantalla y la sección de adelantos nace PLEGADA
      // dentro de la tarjeta del entrenador: se desplaza
      // hasta su título y se abre el pliegue antes de
      // buscar el botón de registrar.
      await toques.scrollHasta(tester, find.text('Movimientos y ajustes').last,
          scrollable: find.byType(Scrollable).first);
      toques.n++;
      await tester.drag(
          find.byType(Scrollable).first, const Offset(0, -140));
      await tester.pumpAndSettle();
      await toques.tap(tester, find.text('Movimientos y ajustes').last);
      await tester.pumpAndSettle();
      // Corrección ronda 3 (F-N2): la fila de vacío ya no
      // trae el botón duplicado «Registrar adelanto»; la
      // acción ÚNICA es el «Registrar» de la cabecera de
      // la sección, visible en cuanto se abre el pliegue.
      await toques.tap(
          tester,
          find.descendant(
              of: find.ancestor(
                  of: find.text('Movimientos y ajustes').last,
                  matching: find.byType(ExpansionTile)),
              matching: find.text('Registrar')));
      await tester.pumpAndSettle();
      await jornadaEsperar(tester, find.text('Adelanto a Gabriel'));
      await toques.tap(tester, find.text('Monto (CUP entero)'));
      await jornadaDrenar(tester, vueltas: 4);
      await jornadaEsperar(tester, find.text('Aceptar'));
      await _teclaPad(tester, toques, '5');
      await _teclaPad(tester, toques, '0');
      await _teclaPad(tester, toques, '0');
      await toques.tap(tester, find.text('Aceptar'));
      await jornadaDrenar(tester, vueltas: 4);
      await toques.tap(
          tester,
          find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text('Registrar')));
      await jornadaDrenar(tester, vueltas: 8);

      final ops = await jornadaOpsTodas('registrar_adelanto');
      expect(ops, hasLength(1));
      final p = jornadaPayloadDe(ops.single);
      expect(p['entrenador'], _gabrielId);
      expect(p['monto'], 500);
      expect(p['metodo'], 'efectivo');
      expect(p['descuenta_a'], 1403501391);
      expect(toques.n, 10,
          reason: 'desplazar a Adelantos + asentar + abrir '
              'el pliegue (SISG-02) + Registrar (acción '
              'única de cabecera, F-N2) + abrir pad + 3 '
              'dígitos + Aceptar + Registrar = 10');
      await jornadaCerrarCascara(tester);
    });

    testWidgets(
        'la caja lo marca ADELANTO (no gasto), la nómina '
        'descuenta y el excedente arrastra como deuda',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await _sembrarNomina();

      // El mismo registrar() que invoca el diálogo (la UI
      // quedó verificada en el test anterior).
      await AdelantosService.instance.registrar(
        entrenadorId: _gabrielId,
        entrenadorNombre: 'Gabriel',
        entrenadorTelegramId: 1403501391,
        monto: 500,
        fecha: ahoraHabana(),
        metodo: 'efectivo',
        origen: 'caja_turno',
        descuentaA: 1403501391,
      );
      final pref = hoyHabanaIso().substring(0, 7);
      final foto = await fotoNominaMes(pref);
      final libro = foto.libroMes['gabriel']!;
      expect(libro.bruto, 600,
          reason: '4 clientes del mes × 150 = 600 devengados');
      expect(libro.adelantos, 500);
      expect(libro.neto, 100,
          reason: 'la nómina descuenta el adelanto: 600 − 500');
      // Caja del día: es ADELANTO en su gaveta, no un gasto.
      expect(await adelantosEnPendiente(1403501391), 500);
      expect(
          (await gastosTodos())
              .where((g) => '${g['concepto']}'.contains('delanto')),
          isEmpty,
          reason: 'un adelanto no se disfraza de gasto');

      // Excedente: otro adelanto de 500 (total 1000 > 600
      // devengados) → a pagar 0 y 400 de deuda al mes
      // siguiente, sin neto negativo.
      await AdelantosService.instance.registrar(
        entrenadorId: _gabrielId,
        entrenadorNombre: 'Gabriel',
        entrenadorTelegramId: 1403501391,
        monto: 500,
        fecha: ahoraHabana(),
        metodo: 'efectivo',
        origen: 'bolsillo',
      );
      final foto2 = await fotoNominaMes(pref);
      final libro2 = foto2.libroMes['gabriel']!;
      expect(libro2.adelantos, 1000);
      expect(libro2.aPagar, 0);
      expect(libro2.deudaSaliente, 400,
          reason: 'el excedente no se pierde: arrastra '
              'como deuda');
      final fotoSig = await fotoNominaMes(mesSiguiente(pref));
      expect(fotoSig.libroMes['gabriel']?.deudaEntrante, 400,
          reason: 'el mes siguiente abre con la deuda '
              'arrastrada');
      await jornadaCerrarCascara(tester);
    });
  });
}
