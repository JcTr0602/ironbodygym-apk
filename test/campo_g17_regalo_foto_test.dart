/// CAMPO-G17 (1.38, reporte de Jc 2026-11-21): la felicitación
/// del regalo de cumpleaños salía SOLO como texto por wa.me,
/// sin ninguna foto. Aquí se prueba la mitad nueva:
///
/// - La tarjeta póster CON foto establecida pinta la foto
///   (FileImage), el saludo, el mes regalado y el nuevo
///   vencimiento protagonista.
/// - SIN foto, la tarjeta pinta el panel del logo de la casa
///   (nunca un hueco) y la línea «Válida hasta» cuando no
///   había vencimiento anterior.
/// - El diálogo del regalo de la ficha ofrece las DOS vías
///   («Abrir WhatsApp» de siempre y «Enviar con tarjeta») y
///   el texto del mensaje es el de siempre, intacto.
///
/// Arnés: el de la Jornada (jornada_ayudas) con drenajes
/// acotados — la ficha deja latir ciclos con Timer.periodic
/// y pumpAndSettle no asienta nunca sobre ella.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/ficha.dart';
import 'package:ironbody_gym/ui/tarjetas_wa.dart';

import 'jornada_ayudas.dart';

/// PNG válido de 1×1 para la foto establecida del cliente.
const _png1x1 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8'
    'z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

late File _fotoCliente;

Future<void> _pintarTarjeta(WidgetTester tester, Widget tarjeta) async {
  tester.view.physicalSize = const Size(420, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: Center(child: tarjeta)),
    ),
  );
  await tester.pump();
}

bool _esImagenDeArchivo(Widget w) => w is Image && w.image is FileImage;

bool _esLogoGrande(Widget w) =>
    w is Image && w.image is AssetImage && (w.width ?? 0) > 100;

String _sumarDias(String iso, int dias) => DateTime.parse(iso)
    .add(Duration(days: dias))
    .toIso8601String()
    .substring(0, 10);

const _meses = [
  '',
  'enero',
  'febrero',
  'marzo',
  'abril',
  'mayo',
  'junio',
  'julio',
  'agosto',
  'septiembre',
  'octubre',
  'noviembre',
  'diciembre',
];

/// «21 de diciembre» — la fecha larga de la ficha
/// (_fmtFechaLarga: día y mes, sin año).
String _largaSinAnio(String iso) {
  final d = DateTime.parse(iso);
  return '${d.day} de ${_meses[d.month]}';
}

Future<void> _sembrarCliente(int id, {required String pagadoHasta}) async {
  await LocalDb.instance.upsertMirror('clientes', id, {
    'id': id,
    'nombre': 'Regalo Caso $id',
    'estado': 'activo',
    'pagado_hasta': pagadoHasta,
    'telefono': '58112233',
    'carnet': '900115',
    'sexo': 'M',
  }, 1);
}

/// Cierre de cada caso que monta la ficha: deja vencer los
/// temporizadores de una sola vez (pauta de cortesia_136).
Future<void> _cerrar(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump(const Duration(seconds: 65));
  }
}

void main() {
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
    final dir = await Directory.systemTemp.createTemp('g17_foto');
    _fotoCliente = File('${dir.path}/foto_cliente.png');
    await _fotoCliente.writeAsBytes(base64Decode(_png1x1));
  });

  group('CAMPO-G17 · TarjetaWaRegaloCumple', () {
    testWidgets('con foto establecida: pinta la foto y el póster',
        (tester) async {
      await _pintarTarjeta(
        tester,
        TarjetaWaRegaloCumple(
          nombre: 'María Pérez',
          hastaFmt: '21 de diciembre',
          anteriorFmt: '21 de noviembre',
          foto: _fotoCliente,
        ),
      );
      // La foto del cliente ES la imagen del póster.
      expect(find.byWidgetPredicate(_esImagenDeArchivo), findsOneWidget);
      // Sin panel del logo cuando hay foto.
      expect(find.byWidgetPredicate(_esLogoGrande), findsNothing);
      expect(find.text('FELIZ CUMPLEAÑOS'), findsOneWidget);
      expect(find.text('¡Feliz cumpleaños, María Pérez!'), findsOneWidget);
      expect(find.text('Te hemos regalado 1 mensualidad por tu día 🎂'),
          findsOneWidget);
      expect(find.text('Vencía el'), findsOneWidget);
      expect(find.text('21 de noviembre'), findsOneWidget);
      final venc = tester.widget<Text>(
          find.byKey(const ValueKey('vencimiento_tarjeta_regalo')));
      expect(venc.data, 'Nuevo vencimiento: 21 de diciembre');
      expect(tester.takeException(), isNull);
    });

    testWidgets('sin foto: panel del logo y «Válida hasta»',
        (tester) async {
      await _pintarTarjeta(
        tester,
        const TarjetaWaRegaloCumple(
          nombre: 'María Pérez',
          hastaFmt: '21 de diciembre',
        ),
      );
      // Nunca un hueco: el logo grande de la casa ocupa el
      // lugar de la foto.
      expect(find.byWidgetPredicate(_esLogoGrande), findsOneWidget);
      expect(find.byWidgetPredicate(_esImagenDeArchivo), findsNothing);
      expect(find.text('Vencía el'), findsNothing);
      final venc = tester.widget<Text>(
          find.byKey(const ValueKey('vencimiento_tarjeta_regalo')));
      expect(venc.data, 'Válida hasta el 21 de diciembre');
      expect(tester.takeException(), isNull);
    });
  });

  group('CAMPO-G17 · diálogo del regalo en la ficha', () {
    testWidgets(
        'ofrece las dos vías y el mensaje de texto no cambia',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      final hoy = hoyHabanaIso();
      final vigencia = _sumarDias(hoy, 10);
      // Vigente: el regalo apila (vigencia + 30), como el
      // flujo de siempre.
      final esperado = _sumarDias(vigencia, 30);
      await _sembrarCliente(70, pagadoHasta: vigencia);

      jornadaViewport(tester);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: const FichaScreen(clienteId: 70),
      ));
      await jornadaDrenar(tester, vueltas: 24, ms: 100);

      // El Panel del dueño vive en el segmento «App
      // Clientes» de la ficha (la misma ruta que cortesia_136
      // usa para el «Mes de cortesía»).
      await jornadaEsperar(tester, find.text('App Clientes'));
      await tester.tap(find.text('App Clientes'));
      await jornadaDrenar(tester, vueltas: 24, ms: 100);
      // 1.38 (G13, ajuste de integración): el Panel del
      // dueño nace PLEGADO en su tarjeta — «Regalar
      // mensualidad» no existe en el árbol hasta abrirlo
      // (la costura de la pieza lo fija así).
      await tester.scrollUntilVisible(
          find.text('Panel del dueño'), 120,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('Panel del dueño'));
      await jornadaDrenar(tester, vueltas: 24, ms: 100);
      await tester.scrollUntilVisible(
          find.text('Regalar mensualidad'), 120,
          scrollable: find.byType(Scrollable).first);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -200));
      // Asentar de verdad: mientras la sección entra, su
      // envoltura lleva IgnorePointer y el toque la atraviesa
      // (la trampa documentada en cortesia_136).
      await jornadaDrenar(tester, vueltas: 24, ms: 100);
      final filaRegalo = find.ancestor(
        of: find.text('Regalar mensualidad'),
        matching: find.byType(ListTile),
      );
      await tester.ensureVisible(filaRegalo);
      await jornadaDrenar(tester, vueltas: 8);
      await tester.tap(filaRegalo);
      await jornadaEsperar(tester, find.text('🎁 Regalar mensualidad'));
      await tester.tap(find.text('Regalar'));

      // El diálogo de WhatsApp de siempre, con la vía nueva.
      await jornadaEsperar(tester, find.text('📱 Notificar por WhatsApp'));
      expect(find.text('Abrir WhatsApp'), findsOneWidget,
          reason: 'la vía de solo texto por wa.me se queda');
      expect(find.text('Copiar mensaje'), findsOneWidget);
      expect(find.text('Enviar con tarjeta 🎂'), findsOneWidget,
          reason: 'la vía nueva: felicitación con su tarjeta');

      // El texto del mensaje, intacto línea a línea.
      final selectable =
          tester.widget<SelectableText>(find.byType(SelectableText));
      final mensaje = selectable.data ?? '';
      expect(mensaje,
          contains('📩 Mensaje enviado por el sistema de gestión de Iron Body Gym:'));
      expect(mensaje, contains('¡Feliz cumpleaños, *Regalo Caso 70*! 🎂🎉'));
      expect(mensaje, contains('Te hemos regalado 1 mensualidad por tu día.'));
      expect(mensaje, contains('📅 Vencía el: *${_largaSinAnio(vigencia)}*'));
      expect(mensaje,
          contains('✅ Nuevo vencimiento: *${_largaSinAnio(esperado)}*'));
      expect(mensaje,
          contains('📲 _Si vas a responder, escríbenos al 58191577._'));

      // Y el regalo se aplicó como siempre (op encolada).
      final ops = await jornadaOpsTodas('regalar_mes_cumpleanos');
      expect(ops, hasLength(1));
      expect(jornadaPayloadDe(ops.single)['cliente_id'], 70);

      // Cierre: fuera el diálogo por la barrera.
      await tester.tapAt(const Offset(10, 10));
      await jornadaDrenar(tester, vueltas: 6);
      await _cerrar(tester);
    });
  });
}
