/// 1.38 · Propuestas DES de la zona TUR, aprobadas por Jc
/// el 2026-11-21 e implementadas en la rama
/// gestion-138-desprop-tur:
///
/// - DES-TU-06: fuera la tarjeta «Hoy trabajan» del hub
///   de turnos (quién trabaja lo dicen la línea de tiempo
///   y las tarjetas de franja).
/// - DES-TU-07: en Mi Turno, la tarjeta de entregar
///   conserva solo el total (lo cobrado ya se desglosa en
///   «Cobrado hoy») y la explicación del reinicio se
///   pliega tras «¿Por qué no baja mi pendiente?».
/// - DES-TU-08: en el calendario, el día pasado no se
///   apaga con opacidad (solo su número en secundario) y
///   la tarjeta final de precedencia sale.
/// - DES-TU-09: en Control de Acceso, los conteos son
///   chips compactos de una línea, no tarjetas de ~110 dp.
/// - DES-TU-10: en Cumpleaños, con cero felicitados el
///   contador dice «N por felicitar».
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/control_acceso.dart';
import 'package:ironbody_gym/ui/cumpleanos.dart';
import 'package:ironbody_gym/ui/hub_turnos.dart';
import 'package:ironbody_gym/ui/mi_turno.dart';
import 'package:ironbody_gym/ui/turnos_calendario.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'DES-TU-06 · el hub de turnos ya no pinta la tarjeta '
      '«Hoy trabajan»', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(
        const MaterialApp(home: HubTurnosScreen()));
    await jornadaDrenar(tester, vueltas: 14);
    expect(find.text('Hoy trabajan:'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-TU-07 · Mi Turno: la tarjeta de entregar solo '
      'dice el total y la explicación nace plegada',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(
        const MaterialApp(home: MiTurnoScreen()));
    await jornadaDrenar(tester, vueltas: 14);

    await tester.scrollUntilVisible(
        find.text('Qué tengo que entregar'), 160,
        scrollable: find.byType(Scrollable).first);
    await jornadaDrenar(tester, vueltas: 4);
    // El total se queda; la repetición de lo cobrado, no.
    expect(find.textContaining('Total a entregar a Jc:'),
        findsOneWidget);
    expect(find.textContaining('Hoy cobraste'), findsNothing);
    // La explicación del reinicio nace plegada.
    expect(find.text('¿Por qué no baja mi pendiente?'),
        findsOneWidget);
    expect(
        find.textContaining('SOLO se reinicia cuando'),
        findsNothing);
    await tester.tap(find.text('¿Por qué no baja mi pendiente?'));
    await jornadaDrenar(tester, vueltas: 4);
    expect(find.textContaining('SOLO se reinicia cuando'),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-TU-08 · el calendario no apaga los días pasados '
      'ni repite la precedencia al final', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(
        const MaterialApp(home: CalendarioTurnosScreen()));
    await jornadaDrenar(tester, vueltas: 14);
    expect(
        find.byWidgetPredicate(
            (w) => w is Opacity && w.opacity == 0.55),
        findsNothing);
    expect(
        find.textContaining('Lo programado es lo que se '
            'muestra en las apps'),
        findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-TU-09 · Control de Acceso: los conteos son '
      'chips de una línea', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    // La foto de accesos llega por la caché persistida
    // (el mismo arnés que diseno_134_plegados): 2 accesos
    // activos.
    await tester.runAsync(() async {
      final filas = <Map<String, dynamic>>[
        {
          'cliente_id': 5,
          'nombre': 'Ana Prueba',
          'telefono': '53000005',
          'activo': true,
          'ultimo_acceso_en': '2026-11-20T10:00:00Z',
          'created_at': '2026-09-01T00:00:00Z',
          'token_version': 1,
        },
        {
          'cliente_id': 7,
          'nombre': 'Beto Ejemplo',
          'telefono': '53000007',
          'activo': true,
          'ultimo_acceso_en': '2026-11-21T09:00:00Z',
          'created_at': '2026-10-01T00:00:00Z',
          'token_version': 1,
        },
      ];
      await LocalDb.instance.setMeta(
          'acceso_app_cache_v1',
          jsonEncode({
            'filas': filas,
            'verificado_en': DateTime.now().toIso8601String(),
          }));
    });
    jornadaViewport(tester);
    await tester.pumpWidget(
        const MaterialApp(home: ControlAccesoScreen()));
    await jornadaDrenar(tester, vueltas: 10);
    // El hub abre en «Entrenadores»: los conteos viven en
    // la pestaña «Clientes».
    await tester.tap(find.text('Clientes'));
    await jornadaDrenar(tester, vueltas: 8);
    final chip = find.text('Todos · 2');
    expect(chip, findsOneWidget);
    expect(find.text('Activos · 2'), findsOneWidget);
    // Una línea: el texto del chip mide mucho menos que
    // la tarjeta de ~110 dp que sustituye.
    expect(tester.getSize(chip).height, lessThan(30));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-TU-10 · Cumpleaños: sin felicitados, el contador '
      'dice «N por felicitar»', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      // H-10a (Argón 1.38): la fecha sembrada se deriva
      // del día actual — cumpleaños dentro de 3 días,
      // dentro de la ventana de 7 que pinta la pantalla.
      // Con la fecha fija '1975-11-21' el test solo
      // pasaba hasta el propio 21-nov y fallaba el resto
      // del año.
      final cumple =
          ahoraHabana().add(const Duration(days: 3));
      final fechaNac = '1975-'
          '${cumple.month.toString().padLeft(2, '0')}-'
          '${cumple.day.toString().padLeft(2, '0')}';
      await LocalDb.instance.upsertMirror('clientes', 501, {
        'id': 501,
        'nombre': 'Cumpleañero De Hoy',
        'carnet': '75112112345',
        'fecha_nacimiento': fechaNac,
        'estado': 'activo',
        'telefono': '58112233',
        'pagado_hasta': '2027-01-01',
      }, 1);
    });
    jornadaViewport(tester);
    await tester.pumpWidget(
        const MaterialApp(home: CumpleanosScreen()));
    await jornadaDrenar(tester, vueltas: 14);
    expect(
        find.text('1 por felicitar en los próximos 7 días'),
        findsOneWidget);
    expect(find.textContaining('0 de 1 felicitados'),
        findsNothing);
    expect(tester.takeException(), isNull);
  });
}
