/// 1.41 (G41-FICHA): contratos de la cabecera rediseñada
/// por la adjudicación de la auditoría
/// (ficha_cabecera/ADJUDICACION_FICHA.md) — retícula de
/// dos rieles, sello único con los días dentro y
/// vocabulario único, anclas de vigencia y teléfono
/// tocable, avatar de iniciales, botón de foto solo
/// icono, barra única de 4 dp y el aviso de foto en el
/// marco (AvisoFotoFicha).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/ficha_secciones.dart';

Widget _cabecera({
  int? dias = 20,
  bool esCasa = false,
  bool congelado = false,
  bool esMenor = false,
  String? telefonoTexto,
  bool telefonoEsWa = true,
  VoidCallback? onTelefonoTap,
  double? fraccionPeriodo,
  String? pagadoHastaTexto = '05/12/2026',
}) =>
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: CabeceraFicha(
            nombre: 'Ana Pérez',
            foto: null,
            colorMarco: Colors.green,
            esCasa: esCasa,
            dias: dias,
            congelado: congelado,
            heroTag: null,
            onFotoTap: null,
            onCambiarFoto: () {},
            fraccionPeriodo: fraccionPeriodo,
            pagadoHastaTexto: pagadoHastaTexto,
            telefonoTexto: telefonoTexto,
            telefonoEsWa: telefonoEsWa,
            onTelefonoTap: onTelefonoTap,
            esMenor: esMenor,
          ),
        ),
      ),
    );

void main() {
  testWidgets('G41 · el sello lleva los días dentro, con '
      'singular/plural correctos', (t) async {
    await t.pumpWidget(_cabecera(dias: 20));
    expect(find.text('AL DÍA · 20 DÍAS'), findsOneWidget);
    await t.pumpWidget(_cabecera(dias: 1));
    expect(find.text('VENCE EN 1 DÍA'), findsOneWidget);
    await t.pumpWidget(_cabecera(dias: 5));
    expect(find.text('VENCE EN 5 DÍAS'), findsOneWidget);
    await t.pumpWidget(_cabecera(dias: 0));
    expect(find.text('VENCE HOY'), findsOneWidget);
    await t.pumpWidget(_cabecera(dias: -1));
    expect(find.text('VENCIDO 1 DÍA'), findsOneWidget);
    await t.pumpWidget(_cabecera(dias: -14));
    expect(find.text('VENCIDO 14 DÍAS'), findsOneWidget);
    await t.pumpWidget(_cabecera(dias: null));
    expect(find.text('SIN PAGOS'), findsOneWidget);
    await t.pumpWidget(_cabecera(congelado: true));
    expect(find.text('CONGELADO'), findsOneWidget);
    await t.pumpWidget(_cabecera(esCasa: true, dias: null));
    expect(find.text('CUENTA A LA CASA'), findsOneWidget);
  });

  testWidgets('G41 · la tira de tercios muere: no hay '
      'celda «Días que quedan» en ningún estado', (t) async {
    await t.pumpWidget(_cabecera(dias: -14));
    expect(find.text('Días que quedan'), findsNothing);
    // La vigencia se dice una vez, en su ancla.
    expect(find.text('Venció el'), findsOneWidget);
    expect(find.text('05/12/2026'), findsOneWidget);
    await t.pumpWidget(_cabecera(dias: 20));
    expect(find.text('Pagado hasta'), findsOneWidget);
    expect(find.text('Días que quedan'), findsNothing);
  });

  testWidgets('G41 · sin teléfono, la vigencia no se '
      'mueve de su riel (misma posición y ancho)', (t) async {
    await t.pumpWidget(_cabecera(telefonoTexto: '58191577'));
    final conTel = t.getTopLeft(find.text('Pagado hasta'));
    final anchoConTel = t.getSize(find.byType(CabeceraFicha)).width;
    await t.pumpWidget(_cabecera());
    final sinTel = t.getTopLeft(find.text('Pagado hasta'));
    expect(sinTel, conTel);
    expect(t.getSize(find.byType(CabeceraFicha)).width, anchoConTel);
  });

  testWidgets('G41 · el ancla del teléfono es tocable y '
      'su etiqueta dice la verdad (M2)', (t) async {
    var toques = 0;
    await t.pumpWidget(_cabecera(
        telefonoTexto: '58191577', onTelefonoTap: () => toques++));
    expect(find.text('WhatsApp'), findsOneWidget);
    await t.tap(find.text('58191577'));
    expect(toques, 1);
    await t.pumpWidget(_cabecera(
        telefonoTexto: '42212345',
        telefonoEsWa: false,
        onTelefonoTap: () => toques++));
    expect(find.text('Teléfono'), findsOneWidget);
    expect(find.text('WhatsApp'), findsNothing);
    await t.tap(find.text('42212345'));
    expect(toques, 2);
  });

  testWidgets('G41 · sin foto, el avatar son las '
      'iniciales (muere el logo recortado)', (t) async {
    await t.pumpWidget(_cabecera());
    expect(find.text('AP'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('G41 · la micro-etiqueta MENOR solo nace '
      'si el cliente es menor', (t) async {
    await t.pumpWidget(_cabecera(esMenor: true));
    expect(find.text('MENOR'), findsOneWidget);
    await t.pumpWidget(_cabecera());
    expect(find.text('MENOR'), findsNothing);
  });

  testWidgets('G41 · la barra sin período mide 4 dp '
      '(única en todos los estados)', (t) async {
    await t.pumpWidget(_cabecera(dias: null));
    final linea = find.byWidgetPredicate((w) =>
        w is Container &&
        w.constraints?.maxHeight == 4 &&
        w.color == Colors.green);
    expect(linea, findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await t.pumpWidget(_cabecera(fraccionPeriodo: 0.5));
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(t.getSize(find.byType(LinearProgressIndicator)).height,
        4);
  });

  testWidgets('G41 · el aviso de foto vive en el marco: '
      'error compacto de 48 con reintento y curso en una '
      'línea discreta', (t) async {
    var reintentos = 0;
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AvisoFotoFicha(
            estado: 'error', onReintentar: () => reintentos++),
      ),
    ));
    expect(find.text('La foto no se pudo subir'), findsOneWidget);
    expect(
        t.getSize(find.byType(AvisoFotoFicha)).height,
        greaterThanOrEqualTo(48));
    await t.tap(find.text('Reintentar'));
    expect(reintentos, 1);
    await t.pumpWidget(const MaterialApp(
      home: Scaffold(body: AvisoFotoFicha(estado: 'en_cola')),
    ));
    expect(find.text('Foto en cola de subida'), findsOneWidget);
    await t.pumpWidget(const MaterialApp(
      home: Scaffold(body: AvisoFotoFicha(estado: 'subiendo')),
    ));
    expect(find.text('Subiendo la foto…'), findsOneWidget);
  });

  testWidgets('G41 · alto típico de la cabecera: el de '
      'la adjudicación (~159 dp)', (t) async {
    await t.pumpWidget(_cabecera(telefonoTexto: '58191577'));
    final alto = t.getSize(find.byType(CabeceraFicha)).height;
    expect(alto, inInclusiveRange(148, 168));
  });

  // Contratos de fuente de la pieza 10 y de las muertes
  // de clases (el envoltorio de la banda es privado de
  // ficha.dart: su cableado se fija en el código).
  test('G41 · pieza 10 (fuente): la banda de la ficha '
      'pasa por el envoltorio fino y las clases muertas '
      'no existen', () {
    final ficha = File('lib/ui/ficha.dart').readAsStringSync();
    expect(ficha, contains('class _BandaSyncFicha'));
    // La banda principal conserva su llave histórica
    // pasando por el envoltorio.
    expect(ficha, contains("'ficha-banda-sync'"));
    final secciones =
        File('lib/ui/ficha_secciones.dart').readAsStringSync();
    expect(secciones, isNot(contains('class Resumen360Ficha')));
    expect(secciones, isNot(contains('class BarraMesFicha')));
  });
}
