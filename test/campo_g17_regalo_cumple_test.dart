/// CAMPO-G17 · pieza hermana (1.38): la puerta de la tarjeta
/// en la pantalla de Cumpleaños. El carril G17 cubrió la
/// ficha; Cumpleaños NO comparte su diálogo — su flujo 2C
/// aplica el regalo y abría wa.me directo. Aquí se prueba:
///
/// - Tras aplicar el regalo, la puerta ofrece las DOS vías
///   («Abrir WhatsApp» de siempre y «Enviar con tarjeta 🎂»)
///   más «Ahora no».
/// - La vía de texto abre wa.me con el mensaje CANÓNICO de
///   esta pantalla (mensajeCumpleConRegalo) intacto, byte a
///   byte tras decodificar la URL capturada.
/// - La vía de tarjeta enseña la vista previa de
///   TarjetaWaRegaloCumple con la foto ESTABLECIDA del
///   cliente (resuelta por el helper compartido, desde
///   foto_local) y el nuevo vencimiento protagonista; no se
///   lanza ninguna URL wa.me.
/// - En las tres salidas, el regalo se aplica UNA sola vez:
///   una op regalar_mes_cumpleanos y el pagado_hasta avanza
///   una sola vez (la tarjeta es solo el canal de envío).
///
/// Arnés: el de la Jornada (jornada_ayudas) + el canal de
/// url_launcher simulado para capturar el wa.me, como en
/// jornada1_bandeja_test.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/cumpleanos.dart';
import 'package:ironbody_gym/ui/tarjetas_wa.dart';

import 'jornada_ayudas.dart';

/// PNG válido de 1×1 para la foto establecida del cliente.
const _png1x1 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8'
    'z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

late File _fotoCliente;
final List<String> _urlsLanzadas = [];

String _hoyMas(int dias) => ahoraHabana()
    .add(Duration(days: dias))
    .toIso8601String()
    .substring(0, 10);

/// Fecha de nacimiento que cumple HOY (la pantalla lista
/// «Próximos 7 días» e incluye el propio día). Año 2000 para
/// que un 29-feb también sea fecha real.
String _fechaNacHoy() {
  final hoy = ahoraHabana();
  final mm = hoy.month.toString().padLeft(2, '0');
  final dd = hoy.day.toString().padLeft(2, '0');
  return '2000-$mm-$dd';
}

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

/// «21 de diciembre» — la fecha larga de Cumpleaños
/// (_fechaLarga: día y mes, sin año).
String _largaSinAnio(String iso) {
  final d = DateTime.parse(iso);
  return '${d.day} de ${_meses[d.month]}';
}

Future<void> _sembrarCliente(int id,
    {required String pagadoHasta, String? fotoLocal}) async {
  await LocalDb.instance.upsertMirror('clientes', id, {
    'id': id,
    'nombre': 'Cumple Caso $id',
    'estado': 'activo',
    'pagado_hasta': pagadoHasta,
    'telefono': '58112233',
    'carnet': '900115',
    'sexo': 'M',
    'fecha_nac': _fechaNacHoy(),
    if (fotoLocal != null) 'foto_local': fotoLocal,
  }, 1);
}

/// Monta la pantalla, toca «Regalar mes + felicitar» y
/// confirma el regalo; deja el guión en la puerta de canal
/// («🎁 Regalo aplicado») que sigue a la aplicación.
Future<void> _hastaLaPuerta(WidgetTester tester, int id) async {
  jornadaViewport(tester);
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(fontFamily: 'Roboto'),
    home: const CumpleanosScreen(),
  ));
  await jornadaDrenar(tester, vueltas: 24, ms: 100);
  await jornadaEsperar(tester, find.text('Cumple Caso $id'));
  final boton = find.byIcon(Icons.redeem_rounded);
  await jornadaEsperar(tester, boton);
  await tester.tap(boton);
  await jornadaEsperar(tester, find.text('🎁 Regalar mensualidad'));
  await tester.tap(find.text('Regalar'));
  await jornadaDrenar(tester, vueltas: 12, ms: 100);
  await jornadaEsperar(tester, find.text('🎁 Regalo aplicado'));
  // La puerta ofrece las dos vías y la salida sin enviar.
  expect(find.text('Abrir WhatsApp'), findsOneWidget,
      reason: 'la vía de solo texto por wa.me se queda');
  expect(find.text('Enviar con tarjeta 🎂'), findsOneWidget,
      reason: 'la vía nueva: felicitación con su tarjeta');
  expect(find.text('Ahora no'), findsOneWidget);
}

/// El regalo quedó aplicado UNA sola vez: una op encolada y
/// el espejo con el vencimiento esperado (ni un día más).
Future<void> _verificarUnaSolaAplicacion(int id, String esperado) async {
  final ops = await jornadaOpsTodas('regalar_mes_cumpleanos');
  expect(ops, hasLength(1),
      reason: 'una sola op de regalo, elija el canal que elija');
  expect(jornadaPayloadDe(ops.single)['cliente_id'], id);
  final filas = await LocalDb.instance.mirrorPorIds('clientes', [id]);
  expect(filas.single['pagado_hasta'], esperado,
      reason: 'el vencimiento avanzó una sola vez');
}

/// Cierre de cada caso: deja vencer temporizadores de una
/// sola vez (pauta de cortesia_136 / campo_g17).
Future<void> _cerrar(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump(const Duration(seconds: 65));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/url_launcher'),
            (call) async {
      if (call.method == 'launch') {
        _urlsLanzadas.add('${call.arguments['url']}');
        return true;
      }
      if (call.method == 'canLaunch') return true;
      return null;
    });
    // ARGON-RESTO-B (B10): la hoja del sistema,
    // mockeada como en correcciones_hy4_g29 — la
    // confirmación de envío solo se pide si la imagen
    // se compartió de verdad desde la previa. Y el
    // directorio temporal (path_provider), sin el cual
    // el compartir muere antes de llegar a la hoja.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('dev.fluttercommunity.plus/share'),
            (call) async => '');
    final tempShare = await Directory.systemTemp.createTemp('g17_share');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => tempShare.path);
    final dir = await Directory.systemTemp.createTemp('g17_cumple');
    _fotoCliente = File('${dir.path}/foto_cliente.png');
    await _fotoCliente.writeAsBytes(base64Decode(_png1x1));
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/url_launcher'),
            null);
  });

  group('CAMPO-G17 hermana · puerta de Cumpleaños', () {
    testWidgets(
        'vía texto: wa.me con el mensaje canónico intacto y '
        'el regalo aplicado una vez', (tester) async {
      _urlsLanzadas.clear();
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      final vigencia = _hoyMas(10);
      final esperado = previewHastaDias(vigencia, 30);
      await _sembrarCliente(71, pagadoHasta: vigencia);

      await _hastaLaPuerta(tester, 71);
      await tester.tap(find.text('Abrir WhatsApp'));

      // WhatsApp se abrió con EL mensaje de esta pantalla.
      await jornadaEsperar(tester, find.text('¿Se envió la felicitación?'));
      expect(_urlsLanzadas, hasLength(1));
      final url = Uri.parse(_urlsLanzadas.single);
      expect(url.host, 'wa.me');
      expect(url.path, '/5358112233');
      final texto = url.queryParameters['text'];
      expect(
          texto,
          mensajeCumpleConRegalo(
            nombre: 'Cumple Caso 71',
            anteriorIso: vigencia,
            nuevoIso: esperado,
          ).trim(),
          reason: 'el mensaje canónico de Cumpleaños, intacto');

      await tester.tap(find.text('Sí, enviado'));
      await jornadaDrenar(tester, vueltas: 8, ms: 100);
      await _verificarUnaSolaAplicacion(71, esperado);
      await _cerrar(tester);
    });

    testWidgets(
        'vía tarjeta: la previa pinta la foto establecida y '
        'el regalo se aplica una vez', (tester) async {
      _urlsLanzadas.clear();
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      final vigencia = _hoyMas(10);
      final esperado = previewHastaDias(vigencia, 30);
      await _sembrarCliente(72,
          pagadoHasta: vigencia, fotoLocal: _fotoCliente.path);

      await _hastaLaPuerta(tester, 72);
      await tester.tap(find.text('Enviar con tarjeta 🎂'));
      await jornadaDrenar(tester, vueltas: 24, ms: 100);

      // La vista previa de compartir, con la tarjeta póster.
      await jornadaEsperar(tester, find.byType(TarjetaWaRegaloCumple));
      final tarjeta = find.byType(TarjetaWaRegaloCumple);
      // La foto ESTABLECIDA del cliente es la imagen del
      // póster (resuelta por el helper compartido).
      expect(
          find.descendant(
              of: tarjeta,
              matching: find.byWidgetPredicate(
                  (w) => w is Image && w.image is FileImage)),
          findsOneWidget);
      // ARGON-RESTO-B (B9): el saludo va en DOS
      // renglones desde la corrección — la felicitación
      // fija y el nombre en su propio Text (con el
      // saludo unido, un nombre largo perdía su última
      // línea por el maxLines del conjunto).
      expect(
          find.descendant(
              of: tarjeta,
              matching: find.text('¡Feliz cumpleaños!')),
          findsOneWidget);
      expect(
          find.descendant(
              of: tarjeta, matching: find.text('Cumple Caso 72')),
          findsOneWidget);
      final venc = tester.widget<Text>(find.descendant(
          of: tarjeta,
          matching:
              find.byKey(const ValueKey('vencimiento_tarjeta_regalo'))));
      expect(venc.data, 'Nuevo vencimiento: ${_largaSinAnio(esperado)}');
      // Por esta vía NO se lanza ningún wa.me.
      expect(_urlsLanzadas, isEmpty);

      // ARGON-RESTO-B (B10): la confirmación se pide
      // tras COMPARTIR de verdad desde la previa (antes
      // se pedía también al cerrar sin compartir, y el
      // diálogo afirmaba que la imagen «se compartió
      // desde la hoja del sistema»).
      await tester.tap(find.text('Compartir imagen'));
      await jornadaDrenar(tester, vueltas: 16, ms: 100);
      // Al cerrar la previa, la marca espera la confirmación
      // de siempre, con el detalle de la vía de tarjeta.
      await tester.tap(find.text('Cerrar'));
      await jornadaEsperar(tester, find.text('¿Se envió la felicitación?'));
      expect(find.textContaining('con tarjeta para Cumple Caso 72'),
          findsOneWidget);
      await tester.tap(find.text('Sí, enviado'));
      await jornadaDrenar(tester, vueltas: 8, ms: 100);
      await _verificarUnaSolaAplicacion(72, esperado);
      await _cerrar(tester);
    });

    testWidgets(
        '«Ahora no»: no sale nada y el regalo queda aplicado '
        'una sola vez', (tester) async {
      _urlsLanzadas.clear();
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      final vigencia = _hoyMas(10);
      final esperado = previewHastaDias(vigencia, 30);
      await _sembrarCliente(73, pagadoHasta: vigencia);

      await _hastaLaPuerta(tester, 73);
      await tester.tap(find.text('Ahora no'));
      await jornadaDrenar(tester, vueltas: 8, ms: 100);

      expect(_urlsLanzadas, isEmpty);
      expect(find.byType(TarjetaWaRegaloCumple), findsNothing);
      expect(find.text('¿Se envió la felicitación?'), findsNothing);
      await _verificarUnaSolaAplicacion(73, esperado);
      await _cerrar(tester);
    });
  });
}
