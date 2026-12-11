// 1.39 · Carril corr139-g9 — Congelados (bandeja y lista).
//
// Ítems del consolidado (ADJUDICACION_OLEADA_GESTION.md):
// · nº27 (G9-03): la bandeja comprueba el rol ANTES de
//   cargar: sin dueño, ni el nombre ni el motivo de una
//   pausa sembrada en el espejo se pintan ni se cargan
//   en la vista.
// · nº35 (G9-01): la bandeja parte por VIGENCIA REAL —
//   materializada, cerrada o con el fin efectivo pasado
//   van a «Historial» y solo la vigente conserva
//   «Cerrar ahora» en «Aprobadas».
// · nº36 (G9-02): «Descongelar» con candado por cliente
//   desde antes del diálogo: el doble toque no apila
//   diálogos ni duplica la op cambiar_estado.
// · nº102 (G9-07): la tarjeta de una pausa cerrada a los
//   4 días anuncia 4 días y el rango efectivo, no los
//   20 días pedidos.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/congelaciones_gestion.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/congelaciones.dart';
import 'package:ironbody_gym/ui/congelados.dart';

import 'jornada_ayudas.dart';

String _iso(DateTime d) => isoHabana(d).substring(0, 10);

CongelacionGestion _cong({
  required String id,
  String estado = 'aprobada',
  DateTime? desde,
  DateTime? hasta,
  DateTime? inicioEfectivo,
  DateTime? hastaEfectivo,
  String? cerradoEn,
  String? cerradoPorNombre,
  int? diasMaterializados,
}) {
  return CongelacionGestion.fromJson({
    'id': id,
    'cliente_id': 7,
    'cliente_nombre': 'Cliente $id',
    'motivo_categoria': 'viaje',
    'motivo': 'Motivo $id',
    'estado': estado,
    'desde': desde == null ? null : _iso(desde),
    'hasta': hasta == null ? null : _iso(hasta),
    'inicio_efectivo':
        inicioEfectivo == null ? null : _iso(inicioEfectivo),
    'hasta_efectivo': hastaEfectivo == null ? null : _iso(hastaEfectivo),
    'cerrado_en': cerradoEn,
    'cerrado_por_nombre': cerradoPorNombre,
    'dias_materializados': diasMaterializados,
    'creado_en': '2026-11-01T10:00:00Z',
  });
}

Future<void> _sembrarPausaEspejo(
  String id,
  int clienteId, {
  required String nombre,
  required Map<String, Object?> fila,
}) async {
  await LocalDb.instance.upsertMirrorTexto('cliente_congelaciones', id, {
    'id': id,
    'cliente_id': clienteId,
    'cliente_nombre': nombre,
    'motivo_categoria': 'viaje',
    'motivo': 'Motivo de $nombre',
    'creado_en': '2026-11-01T10:00:00Z',
    ...fila,
  }, 1);
}

void main() {
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  group('nº35 · vigencia real (función pura)', () {
    final hoy = DateTime(2026, 11, 24);

    test('vigente en curso y programada quedan cerrables', () {
      final enCurso = _cong(
          id: 'a',
          desde: hoy.subtract(const Duration(days: 2)),
          hasta: hoy.add(const Duration(days: 5)),
          inicioEfectivo: hoy.subtract(const Duration(days: 2)));
      final programada = _cong(
          id: 'b',
          desde: hoy.add(const Duration(days: 3)),
          hasta: hoy.add(const Duration(days: 12)),
          inicioEfectivo: hoy.add(const Duration(days: 3)));
      final p = partirCongelacionesBandeja([enCurso, programada], hoy);
      expect(p.aprobadas.map((c) => c.id), ['a', 'b']);
      expect(p.historial, isEmpty);
    });

    test('materializada, cerrada y fin pasado van a Historial', () {
      final materializada = _cong(
          id: 'm',
          desde: hoy.subtract(const Duration(days: 20)),
          hasta: hoy.subtract(const Duration(days: 11)),
          inicioEfectivo: hoy.subtract(const Duration(days: 20)),
          diasMaterializados: 10);
      final cerrada = _cong(
          id: 'c',
          desde: hoy.subtract(const Duration(days: 2)),
          hasta: hoy.add(const Duration(days: 17)),
          inicioEfectivo: hoy.subtract(const Duration(days: 2)),
          hastaEfectivo: hoy.subtract(const Duration(days: 1)),
          cerradoEn: '2026-11-23T09:00:00Z',
          cerradoPorNombre: 'Jc');
      final pasada = _cong(
          id: 'p',
          desde: hoy.subtract(const Duration(days: 15)),
          hasta: hoy.subtract(const Duration(days: 6)),
          inicioEfectivo: hoy.subtract(const Duration(days: 15)));
      final rechazada = _cong(id: 'r', estado: 'rechazada');
      final pendiente = _cong(id: 'q', estado: 'pendiente');
      final p = partirCongelacionesBandeja(
          [materializada, cerrada, pasada, rechazada, pendiente], hoy);
      expect(p.aprobadas, isEmpty);
      expect(p.historial.map((c) => c.id), ['m', 'c', 'p', 'r']);
      expect(p.pendientes.map((c) => c.id), ['q']);
    });

    test('el fin efectivo ES hoy: aún vigente (no ha pasado)', () {
      final c = _cong(
          id: 'h',
          desde: hoy.subtract(const Duration(days: 9)),
          hasta: hoy,
          inicioEfectivo: hoy.subtract(const Duration(days: 9)));
      expect(c.esVigenteCerrable(hoy), isTrue);
      expect(c.esVigenteCerrable(hoy.add(const Duration(days: 1))),
          isFalse);
    });
  });

  group('nº102 · rango anunciado efectivo (función pura)', () {
    test('cerrada a los 4 días anuncia el rango efectivo', () {
      final desde = DateTime(2026, 11, 10);
      final c = _cong(
          id: 'x',
          desde: desde,
          hasta: desde.add(const Duration(days: 19)),
          inicioEfectivo: desde,
          hastaEfectivo: desde.add(const Duration(days: 3)),
          cerradoEn: '2026-11-14T09:00:00Z',
          cerradoPorNombre: 'Jc');
      expect(
          diasRangoCongelacion(c.inicioAnunciado!, c.finAnunciado!), 4);
      expect(c.finAnunciado, desde.add(const Duration(days: 3)));
    });

    test('pendiente anuncia el rango pedido, no el efectivo', () {
      final desde = DateTime(2026, 12, 1);
      final c = _cong(
          id: 'y',
          estado: 'pendiente',
          desde: desde,
          hasta: desde.add(const Duration(days: 9)));
      expect(c.inicioAnunciado, desde);
      expect(c.finAnunciado, desde.add(const Duration(days: 9)));
    });
  });

  group('bandeja montada (widget)', () {
    testWidgets(
        'nº27: sin sesión del dueño la bandeja no pinta ni '
        'el nombre ni el motivo sembrados en el espejo',
        (tester) async {
      await jornadaPreparar(tester);
      // Sin jornadaSesionDueno: el arnés corre sin sesión
      // (no-dueño), como en yunque_exh_c.
      final hoy = ahoraHabana();
      await _sembrarPausaEspejo('cg-g9-27', 41,
          nombre: 'Secreto Sin Dueno',
          fila: {
            'estado': 'pendiente',
            'desde': _iso(hoy.add(const Duration(days: 1))),
            'hasta': _iso(hoy.add(const Duration(days: 10))),
          });
      jornadaViewport(tester);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: const CongelacionesScreen(),
      ));
      await jornadaDrenar(tester, vueltas: 6);
      expect(
          find.textContaining('solo las ve el dueño'), findsOneWidget);
      expect(find.text('Secreto Sin Dueno'), findsNothing);
      expect(find.text('Motivo de Secreto Sin Dueno'), findsNothing);
      await jornadaCerrarCascara(tester);
    });

    testWidgets(
        'nº35+nº102: la vigente sale en Aprobadas con '
        '«Cerrar ahora»; la cerrada a los 4 días sale en '
        'Historial anunciando 4 días, sin «Cerrar ahora»',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      final hoy = ahoraHabana();
      // Vigente: en curso, fin dentro de 5 días.
      await _sembrarPausaEspejo('cg-g9-vig', 42,
          nombre: 'Vigente G9',
          fila: {
            'estado': 'aprobada',
            'desde': _iso(hoy.subtract(const Duration(days: 2))),
            'hasta': _iso(hoy.add(const Duration(days: 5))),
            'inicio_efectivo':
                _iso(hoy.subtract(const Duration(days: 2))),
          });
      // Cerrada a los 4 días de un rango pedido de 20.
      final d0 = hoy.subtract(const Duration(days: 10));
      await _sembrarPausaEspejo('cg-g9-cer', 43,
          nombre: 'Cerrada G9',
          fila: {
            'estado': 'aprobada',
            'desde': _iso(d0),
            'hasta': _iso(d0.add(const Duration(days: 19))),
            'inicio_efectivo': _iso(d0),
            'hasta_efectivo': _iso(d0.add(const Duration(days: 3))),
            'cerrado_en': '${_iso(d0.add(const Duration(days: 4)))}'
                'T09:00:00Z',
            'cerrado_por_nombre': 'Jc',
          });
      // Materializada: días ya aplicados.
      await _sembrarPausaEspejo('cg-g9-mat', 44,
          nombre: 'Materializada G9',
          fila: {
            'estado': 'aprobada',
            'desde': _iso(hoy.subtract(const Duration(days: 30))),
            'hasta': _iso(hoy.subtract(const Duration(days: 21))),
            'inicio_efectivo':
                _iso(hoy.subtract(const Duration(days: 30))),
            'dias_materializados': 10,
          });
      jornadaViewport(tester);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: const CongelacionesScreen(),
      ));
      await jornadaEsperar(tester, find.text('Vigente G9'));
      await jornadaDrenar(tester, vueltas: 6);

      expect(find.text('Aprobadas (1)'), findsOneWidget);
      expect(find.text('Historial'), findsOneWidget);
      // Solo UNA acción de cierre en toda la bandeja: la
      // de la vigente.
      expect(find.text('Cerrar ahora'), findsOneWidget);
      // La cerrada anuncia su duración REAL.
      // 1.48 (F3B-47): el historial usa la plantilla
      // compartida FilaCongelacion (64 dp) y la duración va
      // DENTRO del subtítulo compuesto («Estado: … · fechas
      // · 4 días»), no como chip de texto exacto: el anuncio
      // se busca por contenido, no por texto entero.
      expect(find.textContaining('4 días'), findsOneWidget,
          reason: 'F3B-47: la duración real se anuncia en el '
              'subtítulo de la fila del historial');
      expect(find.textContaining('20 días'), findsNothing);
      expect(find.text('Cerrada G9'), findsOneWidget);
      expect(find.text('Materializada G9'), findsOneWidget);
      await jornadaCerrarCascara(tester);
    });
  });

  group('nº36 · candado de Descongelar (widget)', () {
    testWidgets(
        'doble toque sobre Descongelar: un solo diálogo y '
        'una sola op cambiar_estado', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      final hoy = ahoraHabana();
      await LocalDb.instance.upsertMirror('clientes', 45, {
        'id': 45,
        'nombre': 'Doble Toque G9',
        'estado': 'congelado',
        'pagado_hasta': _iso(hoy.add(const Duration(days: 20))),
        'telefono': '58112233',
        'carnet': '900115',
        'sexo': 'M',
      }, 1);
      jornadaViewport(tester);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: const CongeladosScreen(),
      ));
      await jornadaEsperar(tester, find.text('Doble Toque G9'));

      // Dos toques seguidos sin drenar entre ellos.
      await tester.tap(find.text('Descongelar'));
      await tester.tap(find.text('Descongelar'),
          warnIfMissed: false);
      await jornadaDrenar(tester, vueltas: 6);
      expect(find.byType(AlertDialog), findsOneWidget,
          reason: 'el candado impide apilar el segundo diálogo');
      await jornadaEsperar(
          tester,
          find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text('Descongelar')));
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Descongelar')));
      await jornadaDrenar(tester);
      await jornadaEsperar(
          tester, find.text('Doble Toque G9 descongelado'));

      await tester.runAsync(() async {
        final ops = await jornadaOpsTodas('cambiar_estado');
        final deEl = ops
            .where((o) => jornadaPayloadDe(o)['cliente_id'] == 45)
            .toList();
        expect(deEl, hasLength(1),
            reason: 'una sola op pese al doble toque');
      });
      await jornadaCerrarCascara(tester);
    });
  });
}
