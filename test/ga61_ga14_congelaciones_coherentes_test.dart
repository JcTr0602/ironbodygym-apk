/// 1.39 · Carril «congelaciones coherentes» (caza G-A):
/// G-A-61 + G-A-14.
///
/// G-A-61: con varias pausas aprobadas del mismo cliente,
/// Congelados se quedaba con la aprobada MÁS VIEJA (el
/// espejo llega por creadoEn descendente y cada fila
/// sobrescribía el mapa). La pausa que manda es la EN
/// CURSO si la hay; si no, la de fin efectivo más próximo.
///
/// G-A-14: textoCierreCongelacion afirmaba «terminó ayer»
/// cuando la pausa empieza hoy (dias = 0), y la vista de
/// staff de la ficha imprimía «+0 días ya aplicados».
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/congelaciones_gestion.dart';
import 'package:ironbody_gym/ui/congelados.dart';
import 'package:ironbody_gym/ui/ficha_congelacion.dart';

CongelacionGestion _cong({
  required String id,
  int clienteId = 7,
  String estado = 'aprobada',
  String? desde,
  String? hasta,
  String? inicioEfectivo,
  String? hastaEfectivo,
  String creadoEn = '2026-11-01T10:00:00Z',
}) {
  return CongelacionGestion.fromJson({
    'id': id,
    'cliente_id': clienteId,
    'cliente_nombre': 'Prueba',
    'motivo_categoria': 'viaje',
    'motivo': 'Motivo de prueba',
    'estado': estado,
    'desde': desde ?? inicioEfectivo,
    'hasta': hasta ?? hastaEfectivo,
    'inicio_efectivo': inicioEfectivo,
    'hasta_efectivo': hastaEfectivo,
    'creado_en': creadoEn,
  });
}

void main() {
  // Domingo de la caza: «hoy» fijo para todo el carril.
  final hoy = DateTime(2026, 11, 22);

  group('G-A-61 · pausasPorClienteCongelados', () {
    test('gana la EN CURSO aunque el espejo la traiga primero '
        '(la vieja ya no la sobrescribe)', () {
      // Orden real del espejo: creadoEn descendente — la
      // en curso se creó después que la terminada.
      final enCurso = _cong(
        id: 'curso',
        inicioEfectivo: '2026-11-20',
        hastaEfectivo: '2026-11-30',
        creadoEn: '2026-11-19T10:00:00Z',
      );
      final vieja = _cong(
        id: 'vieja',
        inicioEfectivo: '2026-10-01',
        hastaEfectivo: '2026-10-10',
        creadoEn: '2026-09-30T10:00:00Z',
      );
      final mapa = pausasPorClienteCongelados([enCurso, vieja], hoy);
      expect(mapa[7]?.id, 'curso');
    });

    test('gana la EN CURSO aunque sea la más vieja por '
        'creadoEn y haya una programada más reciente', () {
      final programada = _cong(
        id: 'programada',
        inicioEfectivo: '2026-12-01',
        hastaEfectivo: '2026-12-10',
        creadoEn: '2026-11-21T10:00:00Z',
      );
      final enCurso = _cong(
        id: 'curso',
        inicioEfectivo: '2026-11-20',
        hastaEfectivo: '2026-11-30',
        creadoEn: '2026-11-15T10:00:00Z',
      );
      final mapa =
          pausasPorClienteCongelados([programada, enCurso], hoy);
      expect(mapa[7]?.id, 'curso');
    });

    test('con varias en curso solapadas gana la que '
        'termina antes', () {
      final larga = _cong(
        id: 'larga',
        inicioEfectivo: '2026-11-18',
        hastaEfectivo: '2026-11-30',
      );
      final corta = _cong(
        id: 'corta',
        inicioEfectivo: '2026-11-20',
        hastaEfectivo: '2026-11-25',
      );
      final mapa = pausasPorClienteCongelados([larga, corta], hoy);
      expect(mapa[7]?.id, 'corta');
    });

    test('sin ninguna en curso gana la de fin efectivo '
        'más próximo a hoy', () {
      final pasadaLejana = _cong(
        id: 'pasada',
        inicioEfectivo: '2026-10-25',
        hastaEfectivo: '2026-11-02',
      );
      final futuraCercana = _cong(
        id: 'futura-cercana',
        inicioEfectivo: '2026-11-25',
        hastaEfectivo: '2026-11-27',
      );
      final futuraLejana = _cong(
        id: 'futura-lejana',
        inicioEfectivo: '2026-12-12',
        hastaEfectivo: '2026-12-20',
      );
      final mapa = pausasPorClienteCongelados(
          [futuraLejana, pasadaLejana, futuraCercana], hoy);
      expect(mapa[7]?.id, 'futura-cercana');
    });

    test('solo pasadas: gana la de fin más reciente '
        '(la más próxima mirando atrás)', () {
      final reciente = _cong(
        id: 'reciente',
        inicioEfectivo: '2026-11-15',
        hastaEfectivo: '2026-11-20',
      );
      final antigua = _cong(
        id: 'antigua',
        inicioEfectivo: '2026-09-22',
        hastaEfectivo: '2026-10-01',
      );
      final mapa =
          pausasPorClienteCongelados([antigua, reciente], hoy);
      expect(mapa[7]?.id, 'reciente');
    });

    test('las no aprobadas no entran y cada cliente se '
        'resuelve por separado', () {
      final pendiente = _cong(
        id: 'pendiente',
        estado: 'pendiente',
        inicioEfectivo: '2026-11-20',
        hastaEfectivo: '2026-11-30',
      );
      final otroCliente = _cong(
        id: 'otro',
        clienteId: 9,
        inicioEfectivo: '2026-11-21',
        hastaEfectivo: '2026-11-28',
      );
      final mapa =
          pausasPorClienteCongelados([pendiente, otroCliente], hoy);
      expect(mapa.containsKey(7), isFalse);
      expect(mapa[9]?.id, 'otro');
    });
  });

  group('G-A-14 · textoCierreCongelacion', () {
    test('empieza hoy → se cancela con 0 días devueltos, '
        'sin «terminó ayer»', () {
      final t = textoCierreCongelacion(hoy: hoy, inicio: hoy);
      expect(t, contains('empieza hoy'));
      expect(t, contains('se cancela con 0 días devueltos'));
      expect(t, isNot(contains('terminó ayer')));
      expect(t, isNot(contains('los 0 días')));
    });

    test('empezó ayer → sigue «terminó ayer» con 1 día', () {
      final t = textoCierreCongelacion(
          hoy: hoy, inicio: DateTime(2026, 11, 21));
      expect(t, contains('terminó ayer'));
      expect(t, isNot(contains('empieza hoy')));
    });

    test('en curso de varios días → texto de siempre', () {
      final t = textoCierreCongelacion(
          hoy: hoy, inicio: DateTime(2026, 11, 17));
      expect(t, contains('terminó ayer'));
      expect(t, contains('los 5 días'));
    });

    test('futura → se cancela con 0 días (rama previa intacta)',
        () {
      final t = textoCierreCongelacion(
          hoy: hoy, inicio: DateTime(2026, 12, 1));
      expect(t, contains('aún no ha empezado'));
      expect(t, contains('0 días'));
    });
  });

  group('G-A-14 · contratos de fuente de la ficha', () {
    final ficha = File('lib/ui/ficha_congelacion.dart')
        .readAsStringSync();
    final cong =
        File('lib/ui/congelados.dart').readAsStringSync();

    test('staff: «+N días ya aplicados» exige mat > 0', () {
      expect(ficha, contains('mat != null && mat > 0'));
      expect(ficha,
          isNot(contains(r"'${mat != null ? ' · +$mat")));
    });

    test('dueño: la línea de aplicados sigue decidiendo por '
        'el flag materializada (sin tocar)', () {
      // ACTUALIZADO por Argón M2-05 (1.39, con constancia):
      // la adjudicación M2-05 movió la decisión — la
      // aprobada ACCIONABLE nunca es materializada (el
      // selector las excluye) y su línea es fija de
      // extensión; la pausa materializada se pinta en su
      // propio bloque informativo con sus días aplicados.
      // El contrato viejo fijaba la forma sustituida.
      expect(ficha,
          contains("' · su vigencia se extiende al terminar'"));
      expect(ficha, contains('_materializada!.diasMaterializados'));
      expect(ficha, contains('ya aplicados a su vigencia'));
    });

    test('Congelados: el mapa se llena con el selector '
        'G-A-61, no sobrescribiendo por orden de llegada', () {
      expect(cong, contains('pausasPorClienteCongelados('));
      expect(cong,
          isNot(contains('_pausaPorCliente[f.clienteId] = f')));
    });
  });
}
