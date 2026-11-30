/// 1.41 · G41-MOSTRADOR pieza 2 (veredicto de campo
/// de Jc, 2026-11-30): la cabecera del Mostrador.
///
/// - El aviso «La conexión está muy lenta» deja la
///   tarjeta roja enorme con espacio muerto: el
///   banner de sync pasa a una TIRA fina de una sola
///   línea (_tiraAvisoSync).
/// - La línea de fecha/turno deja de romperse a
///   mitad de frase («Turno de Gabriel hasta las /
///   act. 11:11 / 12:00»): la fecha va en su línea y
///   el turno, con la frescura, en la segunda —
///   partirLineaContexto separa las dos voces de la
///   línea compuesta.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/home.dart' show partirLineaContexto;

void main() {
  group('partirLineaContexto (pieza 2)', () {
    test('con turno: fecha y turno en sus voces', () {
      final p = partirLineaContexto(
          'sábado 14 de noviembre · Turno de Duany hasta las 12:00');
      expect(p.fecha, 'sábado 14 de noviembre');
      expect(p.turno, 'Turno de Duany hasta las 12:00');
    });

    test('sin turno abierto: la segunda voz lo dice', () {
      final p = partirLineaContexto(
          'domingo 15 de noviembre · Sin turno abierto');
      expect(p.fecha, 'domingo 15 de noviembre');
      expect(p.turno, 'Sin turno abierto');
    });

    test('sin separador: todo es fecha, turno vacío', () {
      final p = partirLineaContexto('lunes 16 de noviembre');
      expect(p.fecha, 'lunes 16 de noviembre');
      expect(p.turno, '');
    });

    test('vacía: ambas voces vacías', () {
      final p = partirLineaContexto('');
      expect(p.fecha, '');
      expect(p.turno, '');
    });
  });

  test('contrato de fuente: el banner de sync es una '
      'tira de una línea, no una tarjeta', () {
    final home = File('lib/ui/home.dart').readAsStringSync();
    expect(home, contains('_tiraAvisoSync('),
        reason: 'la tira compacta del aviso existe');
    final i = home.indexOf('Widget _bannerSync()');
    final j = home.indexOf('String _textoActCorto()', i);
    expect(i, greaterThanOrEqualTo(0));
    expect(j, greaterThan(i));
    final banner = home.substring(i, j);
    expect(banner, isNot(contains('Tarjeta(')),
        reason: 'fuera la tarjeta enorme del aviso de '
            'sync: la tira no envuelve en Tarjeta');
    final k = home.indexOf('Widget _tiraAvisoSync(');
    final tira = home.substring(k, i);
    expect(tira, contains('maxLines: 1'),
        reason: 'la tira es de UNA línea, con elipsis');
  });
}
