/// Jornada 1.37 · Bloque A — S-01…S-05: cobros e inscripción
/// (flujos COMPLETOS de día real sobre pantallas ENSAMBLADAS).
///
/// Fuente: cola-123/gestion/137_jornadas/GUIONES.md (S-01…S-05).
/// Paso 0 (citas verificadas en el árbol integra-137 @ 6ef4e19):
/// - BotonCobroRapidoFila: lib/ui/componentes.dart:459; uso en
///   Listas lib/ui/listas.dart:1904 y en Directorio
///   lib/ui/buscar.dart:2837 (FilaCliente.accionCobro).
/// - Tarjeta «Datos para transferir»: lib/ui/transferencia.dart
///   (~:151), montada en lib/ui/dialogo_pago.dart:1202; las 4
///   claves salen de los ajustes (dialogo_pago.dart:323).
/// - Embudo único pagoDialogo: lib/ui/dialogo_pago.dart:296;
///   pregunta del vencido «¿Siguió viniendo?» en el mismo
///   archivo (:462/:476/:480) con base explícita en el payload.
///
/// Convención de toques del arnés (1 tap en control o 1 foco en
/// campo; el tecleo no cuenta). Cada guion verifica el dato en
/// espejo Y en cola (jornadaOpsTodas), no solo la pintura.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/buscar.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/ficha.dart';
import 'package:ironbody_gym/ui/listas.dart';

import 'jornada_ayudas.dart';

String _hoy() => hoyHabanaIso();

String _enDias(int n) => DateTime.parse(_hoy())
    .add(Duration(days: n))
    .toIso8601String()
    .substring(0, 10);

Future<Map<String, dynamic>?> _cliente(int id) async {
  final todos = await LocalDb.instance.allMirror('clientes');
  for (final c in todos) {
    if (c['id'] == id) return c;
  }
  return null;
}

Future<void> _sembrar(
  int id,
  String nombre, {
  String? pagadoHasta,
  String? telefono = '58112233',
  String estado = 'activo',
  bool casa = false,
  int? protegido,
}) async {
  await LocalDb.instance.upsertMirror('clientes', id, {
    'id': id,
    'nombre': nombre,
    if (telefono != null) 'telefono': telefono,
    'estado': estado,
    'pagado_hasta': pagadoHasta,
    'fecha_inscripcion': _enDias(-120),
    if (casa) 'cuenta_casa': 1,
    if (protegido != null) 'protegido': protegido,
  }, 1);
}

/// Paso compartido diálogo → Preview → Recibo (la pauta de
/// jornada1_cobros): Continuar, Confirmar cobro, Entendido.
Future<void> _completarCobro(
    WidgetTester tester, ContadorToques toques) async {
  await jornadaEsperar(tester, find.text('Continuar'));
  await toques.tap(tester, find.text('Continuar'));
  await tester.pumpAndSettle();
  await jornadaEsperar(tester, find.text('Revisar cobro'));
  await toques.tap(tester, find.text('Confirmar cobro'));
  await tester.pumpAndSettle();
  await jornadaEsperar(tester, find.text('Entendido'));
  await tester.ensureVisible(find.text('Entendido'));
  await tester.pumpAndSettle();
  await toques.tap(tester, find.text('Entendido'));
  await tester.pumpAndSettle();
}

Future<void> _montarFicha(WidgetTester tester, int id) async {
  jornadaViewport(tester);
  await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: FichaScreen(clienteId: id)));
  await jornadaDrenar(tester, vueltas: 10);
  await jornadaDescartarDialogos(tester);
  await jornadaDrenar(tester, vueltas: 6);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  group('S-01 · cobro al día, efectivo, desde Listas', () {
    testWidgets(
        'pestaña «Al día»: BotonCobroRapidoFila de la fila abre '
        'el flujo completo; op pago_mensual 2000 efectivo, '
        'pagado_hasta apilado desde la cobertura, espejo y '
        'pendiente del entrenador', (tester) async {
      final toques = ContadorToques();
      await jornadaPreparar(tester);
      await jornadaSesionEntrenador(tester);
      final cobertura = _enDias(10);
      await tester.runAsync(() async {
        await _sembrar(101, 'Listas Al Dia Uno', pagadoHasta: cobertura);
      });

      jornadaViewport(tester);
      await tester.pumpWidget(MaterialApp(
          theme: ThemeData(fontFamily: 'Roboto'),
          home: const ListasScreen(inicial: 4)));
      await jornadaDrenar(tester, vueltas: 10);
      await jornadaDescartarDialogos(tester);
      await jornadaDrenar(tester, vueltas: 6);

      await jornadaEsperar(tester, find.text('Listas Al Dia Uno'));
      final boton = find.byType(BotonCobroRapidoFila);
      expect(boton, findsOneWidget,
          reason: 'la fila del cliente al día lleva el botón '
              'circular compartido de cobro (componentes:459)');
      await toques.tap(tester, boton);
      await tester.pumpAndSettle();
      // El flujo es el COMPLETO: Paso 1 del diálogo de pago.
      await jornadaEsperar(tester, find.text('Pago — Listas Al Dia Uno'));
      await _completarCobro(tester, toques);

      final ops = await jornadaOpsTodas('pago_mensual');
      expect(ops, hasLength(1));
      final payload = jornadaPayloadDe(ops.single);
      expect(payload['cliente_id'], 101);
      expect((payload['monto'] as num).toInt(), 2000);
      expect(payload['metodo'], 'efectivo');
      final nuevoHasta = '${payload['pagado_hasta']}';
      final delta = DateTime.parse(nuevoHasta)
          .difference(DateTime.parse(cobertura))
          .inDays;
      expect(delta, inInclusiveRange(28, 31),
          reason: 'apila un mes desde máx(cobertura, fecha): '
              '$cobertura → $nuevoHasta');
      final espejo = await _cliente(101);
      expect('${espejo?['pagado_hasta']}', nuevoHasta,
          reason: 'el espejo refleja el nuevo pagado_hasta');
      expect(await pendienteEntrega(1403501391), 2000,
          reason: 'el efectivo del entrenador suma a su '
              'pendiente a entregar');
      expect(toques.n, 4,
          reason: 'botón de fila + Continuar + Confirmar + '
              'Entendido = 4 toques');
      await jornadaCerrarCascara(tester);
    });
  });

  group('S-02 · cobro al día, transferencia, desde la ficha', () {
    testWidgets(
        'con datos bancarios sembrados: la tarjeta «Datos para '
        'transferir» se ve DENTRO del cobro con ambas tarjetas, '
        'titular y móvil; op transferencia 2500 y el pendiente '
        'en efectivo no se mueve', (tester) async {
      final toques = ContadorToques();
      await jornadaPreparar(tester);
      await jornadaSesionEntrenador(tester);
      await tester.runAsync(() async {
        await LocalDb.instance.setAjustes({
          'tarjeta_bandec': '9224069992732798',
          'tarjeta_bpa': '9205129975185449',
          'movil_confirmacion': '58191577',
          'titular': 'Julio Cesar Perez',
          'efectivo': 2000,
          'transferencia': 2500,
        });
        await _sembrar(102, 'Ficha Transfiere Dos',
            pagadoHasta: _enDias(5));
      });
      expect(await pendienteEntrega(1403501391), 0);

      await _montarFicha(tester, 102);
      await jornadaEsperar(tester, find.text('Cobrar'));
      await toques.tap(
          tester, find.widgetWithText(BotonPrimario, 'Cobrar'));
      await tester.pumpAndSettle();
      await jornadaEsperar(tester, find.text('Transferencia'));
      await toques.tap(tester, find.text('Transferencia'));
      await tester.pumpAndSettle();

      // La tarjeta vive dentro del Paso 1 (dialogo_pago:1202).
      await toques.scrollHasta(tester, find.text('Datos para transferir'),
          scrollable: find.byType(Scrollable).last);
      expect(find.text('Datos para transferir'), findsOneWidget);
      expect(find.text('9224 0699 9273 2798'), findsOneWidget,
          reason: 'BANDEC agrupada de los ajustes sembrados');
      expect(find.text('9205 1299 7518 5449'), findsOneWidget,
          reason: 'BPA agrupada de los ajustes sembrados');
      expect(find.textContaining('Julio Cesar Perez'), findsWidgets);
      expect(find.textContaining('58191577'), findsWidgets);

      await _completarCobro(tester, toques);

      final ops = await jornadaOpsTodas('pago_mensual');
      expect(ops, hasLength(1));
      final payload = jornadaPayloadDe(ops.single);
      expect(payload['cliente_id'], 102);
      expect(payload['metodo'], 'transferencia');
      expect((payload['monto'] as num).toInt(), 2500);
      expect(await pendienteEntrega(1403501391), 0,
          reason: 'la transferencia NO mueve el pendiente a '
              'entregar en efectivo');
      expect(toques.n, 6,
          reason: 'Cobrar + Transferencia + scroll a la tarjeta '
              '+ Continuar + Confirmar + Entendido = 6');
      await jornadaCerrarCascara(tester);
    });

    testWidgets(
        'sub-caso sin datos bancarios: la tarjeta NO se pinta y '
        'no se inventa ningún número; el cobro sigue posible',
        (tester) async {
      final toques = ContadorToques();
      await jornadaPreparar(tester);
      await jornadaSesionEntrenador(tester);
      // Sin setAjustes: ninguna clave bancaria en el teléfono.
      await tester.runAsync(() async {
        await _sembrar(103, 'Ficha Sin Banco Tres',
            pagadoHasta: _enDias(5));
      });

      await _montarFicha(tester, 103);
      await jornadaEsperar(tester, find.text('Cobrar'));
      await toques.tap(
          tester, find.widgetWithText(BotonPrimario, 'Cobrar'));
      await tester.pumpAndSettle();
      await jornadaEsperar(tester, find.text('Transferencia'));
      await toques.tap(tester, find.text('Transferencia'));
      await tester.pumpAndSettle();
      await jornadaDrenar(tester, vueltas: 4);

      expect(find.text('Datos para transferir'), findsNothing,
          reason: 'sin tarjetas configuradas la tarjeta no se '
              'pinta (comportamiento real de TarjetaDatosTransferir)');
      expect(find.textContaining('9224'), findsNothing,
          reason: 'ningún dato bancario inventado en pantalla');

      // El cobro por transferencia sigue siendo hacible.
      await _completarCobro(tester, toques);
      final ops = await jornadaOpsTodas('pago_mensual');
      expect(ops, hasLength(1));
      expect(jornadaPayloadDe(ops.single)['metodo'], 'transferencia');
      expect(toques.n, 5,
          reason: 'Cobrar + Transferencia + Continuar + '
              'Confirmar + Entendido = 5');
      await jornadaCerrarCascara(tester);
    });
  });

  group('S-03 · cobro a vencido, efectivo, desde la ficha (CAMPO-G5)', () {
    testWidgets(
        'el primario es «Cobrar»; el diálogo pregunta si siguió '
        'viniendo y con «Sí» la base es el pagado_hasta viejo: '
        'los días vencidos no se cobran dos veces', (tester) async {
      final toques = ContadorToques();
      await jornadaPreparar(tester);
      await jornadaSesionEntrenador(tester);
      final coberturaVieja = _enDias(-20);
      await tester.runAsync(() async {
        await _sembrar(104, 'Vencido Efectivo Cuatro',
            pagadoHasta: coberturaVieja);
      });

      await _montarFicha(tester, 104);
      await jornadaEsperar(tester, find.text('Cobrar'));
      expect(find.widgetWithText(BotonPrimario, 'Cobrar'),
          findsOneWidget,
          reason: 'CAMPO-G5: el primario de la ficha del '
              'vencido es «Cobrar» (diálogo completo), no el '
              'atajo «Renovar»');
      await toques.tap(
          tester, find.widgetWithText(BotonPrimario, 'Cobrar'));
      await tester.pumpAndSettle();

      await jornadaEsperar(tester, find.text('Cliente vencido'));
      await toques.tap(tester, find.text('Sí, siguió viniendo'));
      await tester.pumpAndSettle();
      await _completarCobro(tester, toques);

      final ops = await jornadaOpsTodas('pago_mensual');
      expect(ops, hasLength(1));
      final payload = jornadaPayloadDe(ops.single);
      expect(payload['metodo'], 'efectivo');
      expect((payload['monto'] as num).toInt(), 2000);
      expect(payload['siguio_viniendo'], isTrue);
      expect('${payload['base']}', coberturaVieja,
          reason: 'la base explícita es el vencimiento viejo');
      final nuevoHasta = '${payload['pagado_hasta']}';
      final delta = DateTime.parse(nuevoHasta)
          .difference(DateTime.parse(coberturaVieja))
          .inDays;
      expect(delta, inInclusiveRange(28, 31),
          reason: 'el mes corre desde la base (máx con base '
              'explícita): $coberturaVieja → $nuevoHasta; desde '
              'hoy daría ~50 días y cobraría el hueco dos veces');
      final espejo = await _cliente(104);
      expect('${espejo?['pagado_hasta']}', nuevoHasta);
      expect(toques.n, 5,
          reason: 'Cobrar + Sí siguió viniendo + Continuar + '
              'Confirmar + Entendido = 5');
      await jornadaCerrarCascara(tester);
    });
  });

  group('S-04 · cobro a vencido por TRANSFERENCIA desde la ficha', () {
    testWidgets(
        'el camino que «Renovar» cerraba en la 1.36: diálogo '
        'completo, «No, dejó de venir», método transferencia, '
        '2500, base hoy y sin pendiente en efectivo',
        (tester) async {
      final toques = ContadorToques();
      await jornadaPreparar(tester);
      await jornadaSesionEntrenador(tester);
      await tester.runAsync(() async {
        await _sembrar(105, 'Vencida Transfiere Cinco',
            pagadoHasta: _enDias(-8));
      });

      await _montarFicha(tester, 105);
      await jornadaEsperar(tester, find.text('Cobrar'));
      await toques.tap(
          tester, find.widgetWithText(BotonPrimario, 'Cobrar'));
      await tester.pumpAndSettle();
      await jornadaEsperar(tester, find.text('Cliente vencido'));
      await toques.tap(tester, find.text('No, dejó de venir'));
      await tester.pumpAndSettle();
      await jornadaEsperar(tester, find.text('Transferencia'));
      await toques.tap(tester, find.text('Transferencia'));
      await tester.pumpAndSettle();
      await _completarCobro(tester, toques);

      final ops = await jornadaOpsTodas('pago_mensual');
      expect(ops, hasLength(1));
      final payload = jornadaPayloadDe(ops.single);
      expect(payload['metodo'], 'transferencia',
          reason: 'al vencido SÍ se le cobra por transferencia '
              'desde su ficha con el diálogo completo');
      expect((payload['monto'] as num).toInt(), 2500);
      expect(payload['siguio_viniendo'], isFalse);
      final desdeHoy = DateTime.parse('${payload['pagado_hasta']}')
          .difference(DateTime.parse(_hoy()))
          .inDays;
      expect(desdeHoy, inInclusiveRange(28, 31),
          reason: 'sin «siguió viniendo», la base es la fecha '
              'del pago (hoy + un mes)');
      expect(await pendienteEntrega(1403501391), 0);
      expect(toques.n, 6,
          reason: 'Cobrar + No dejó de venir + Transferencia + '
              'Continuar + Confirmar + Entendido = 6');
      await jornadaCerrarCascara(tester);
    });
  });

  group('S-05 · cobro desde el Directorio (CAMPO-G6)', () {
    Finder filaDe(String nombre) => find.ancestor(
        of: find.text(nombre), matching: find.byType(FilaCliente));
    Finder botonDe(String nombre) => find.descendant(
        of: filaDe(nombre), matching: find.byType(BotonCobroRapidoFila));

    Future<void> montarDirectorio(WidgetTester tester) async {
      jornadaViewport(tester);
      await tester.pumpWidget(MaterialApp(
          theme: ThemeData(fontFamily: 'Roboto'),
          home: const BuscarScreen()));
      await jornadaDrenar(tester, vueltas: 10);
      await jornadaDescartarDialogos(tester);
      await jornadaDrenar(tester, vueltas: 6);
    }

    testWidgets(
        'el botón de la fila abre el MISMO flujo completo y el '
        'cobro cae en cola y espejo', (tester) async {
      final toques = ContadorToques();
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      final cobertura = _enDias(12);
      await tester.runAsync(() async {
        await _sembrar(106, 'Directorio Jornada Seis',
            pagadoHasta: cobertura);
      });
      await montarDirectorio(tester);

      await toques.campo(tester, find.byType(TextField).first,
          'Directorio Jornada');
      await jornadaDrenar(tester, vueltas: 8);
      await jornadaEsperar(tester, find.text('Directorio Jornada Seis'));
      expect(botonDe('Directorio Jornada Seis'), findsOneWidget);
      await toques.tap(tester, botonDe('Directorio Jornada Seis'));
      await tester.pumpAndSettle();
      await jornadaEsperar(
          tester, find.text('Pago — Directorio Jornada Seis'));
      await _completarCobro(tester, toques);

      final ops = await jornadaOpsTodas('pago_mensual');
      expect(ops, hasLength(1));
      final payload = jornadaPayloadDe(ops.single);
      expect(payload['cliente_id'], 106);
      expect(payload['metodo'], 'efectivo');
      expect((payload['monto'] as num).toInt(), 2000);
      final espejo = await _cliente(106);
      expect('${espejo?['pagado_hasta']}', '${payload['pagado_hasta']}');
      expect(toques.n, 5,
          reason: 'foco en la lupa + botón de fila + Continuar '
              '+ Confirmar + Entendido = 5 desde el Directorio '
              'ya abierto');
      await jornadaCerrarCascara(tester);
    });

    testWidgets(
        'guardas: sin botón para Casa, ni en pausa, ni '
        'protegido para el entrenador; el normal lleva UNO '
        'solo (círculo sin pastilla duplicada)', (tester) async {
      final toques = ContadorToques();
      await jornadaPreparar(tester);
      await jornadaSesionEntrenador(tester);
      await tester.runAsync(() async {
        await _sembrar(107, 'Guarda Casa Siete',
            pagadoHasta: null, casa: true);
        // La pausa REAL no cambia el estado del espejo (sigue
        // 'activo': _activos() solo trae ese estado y un
        // 'congelado' ni siquiera entra a la base del
        // Directorio): vive en cliente_congelaciones, que es
        // lo que Buscar carga en _pausados.
        await _sembrar(108, 'Guarda Pausa Ocho',
            pagadoHasta: _enDias(20));
        await LocalDb.instance.upsertMirror('cliente_congelaciones', 9001, {
          'id': 9001,
          'cliente_id': 108,
          'estado': 'aprobada',
          'motivo_categoria': 'salud',
          'motivo': 'pausa de la jornada',
          'desde': _enDias(-2),
          'hasta': _enDias(5),
          'inicio_efectivo': _enDias(-2),
          'hasta_efectivo': _enDias(5),
        }, 1);
        await _sembrar(109, 'Guarda Protegido Nueve',
            pagadoHasta: _enDias(15), protegido: 1);
        await _sembrar(110, 'Guarda Normal Diez',
            pagadoHasta: _enDias(15));
      });
      await montarDirectorio(tester);

      await toques.campo(
          tester, find.byType(TextField).first, 'Guarda');
      await jornadaDrenar(tester, vueltas: 8);
      // La lista es virtualizada (SliverList): cada fila se
      // trae a la vista y se juzga EN EL ACTO (al seguir
      // bajando, las de arriba se desmontan); el arrastre
      // cuenta como toque del guion.
      Future<void> juzgarFila(
          String nombre, bool conBoton, String motivo) async {
        toques.n++;
        await tester.scrollUntilVisible(find.text(nombre), 120,
            scrollable: find.byType(Scrollable).last);
        await tester.pumpAndSettle();
        await jornadaEsperar(tester, find.text(nombre));
        expect(botonDe(nombre),
            conBoton ? findsOneWidget : findsNothing,
            reason: motivo);
        if (conBoton) {
          expect(find.byType(BotonCobroRapidoFila), findsOneWidget,
              reason: 'con la fila normal a la vista, el único '
                  'botón de cobro construido es el suyo');
          expect(
              find.descendant(
                  of: filaDe(nombre),
                  matching: find.widgetWithText(TextButton, 'Cobrar')),
              findsNothing,
              reason: 'sin doble botón: cuando el círculo va, '
                  'la pastilla «Cobrar» no se pinta (buscar:2837)');
        }
      }

      await juzgarFila('Guarda Casa Siete', false,
          'la Casa no cobra mensualidad: sin botón');
      await juzgarFila('Guarda Pausa Ocho', false,
          'en pausa no hay acción fantasma de cobro (regla D-4 '
          'de esta superficie)');
      // Re-fijado (suite 1.39): el protegido ya no se juzga
      // «fila sin botón» — la corrección Nº30 del consolidado
      // (oleada) hizo su invisibilidad TOTAL para el
      // no-dueño: ni siquiera su fila existe en el
      // Directorio del entrenador (derogó el «se llega por
      // nombre»). Tras recorrer la lista filtrada por
      // «Guarda», su nombre no aparece en ninguna parte.
      expect(find.text('Guarda Protegido Nueve'), findsNothing,
          reason: 'Nº30: el protegido es invisible del todo '
              'para el entrenador, no solo sin botón');
      await juzgarFila('Guarda Normal Diez', true,
          'el cliente normal lleva su botón circular');
      expect(toques.n, 4,
          reason: 'el guion de guardas cuesta 1 foco en la lupa '
              '+ 3 arrastres (el protegido ya no trae fila que '
              'traer a la vista, Nº30)');
      await jornadaCerrarCascara(tester);
    });
  });
}
