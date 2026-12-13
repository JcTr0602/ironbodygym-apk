/// Gestión 1.50 · Oleada 6B — huecos A4A del actualizador.
///
/// Contratos de fuente sobre lib/actualizador_*.dart, con el
/// criterio de la línea: el actualizador se ejerce en el
/// banco real al cierre de la versión; aquí se fija el
/// sitio, el orden y la forma de cada corrección.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final controlador =
      File('lib/actualizador_controlador.dart').readAsStringSync();

  group('A4A-27 · la reanudación en «verificando» rescata el '
      'definitivo promovido', () {
    test('_descargarCompleta consulta _rescatarDefinitivoPromovido '
        'con fase verificando antes de descargar', () {
      expect(controlador,
          contains('Future<EstadoDescarga?> '
              '_rescatarDefinitivoPromovido('));
      final i = controlador.indexOf(
          'Future<EstadoDescarga?> _descargarCompleta(');
      final tramo = controlador.substring(i, i + 1100);
      expect(
          tramo,
          contains('if (estado.fase == FaseDescarga.verificando) {'));
      expect(tramo,
          contains('await _rescatarDefinitivoPromovido('));
    });
  });

  group('A4A-25 · el despertador de cabeceras se arma al nacer '
      'la pasada', () {
    final descarga =
        File('lib/actualizador_descarga.dart').readAsStringSync();
    test('_pasada arma _despertarCabeceras antes de la '
        'renovación y la carrera de cabeceras reusa ese '
        'completer', () {
      final i = descarga.indexOf('Future<ResultadoDescarga> _pasada({');
      final tramo = descarga.substring(i, i + 5200);
      final iArma = tramo.indexOf('_despertarCabeceras = Completer<void>();');
      final iRenueva = tramo.indexOf('renovarUrl(of)');
      expect(iArma, isNonNegative);
      expect(iRenueva, greaterThan(iArma),
          reason: 'el arma va ANTES de la renovación');
      expect(descarga,
          contains('final despertar = _despertarCabeceras ?? '
              'Completer<void>();'));
    });
  });

  group('A4A-21 · descartar espera también al run Dart en curso',
      () {
    test('tras esperarParadaNativa, descartar espera _runActivo '
        'con cota y sale sin borrar si no paró', () {
      final i = controlador.indexOf('Future<void> descartar() async {');
      final tramo = controlador.substring(i, i + 1900);
      final iNat = tramo.indexOf('esperarParadaNativa()');
      final iRun = tramo.indexOf('if (_runActivo != null) {');
      expect(iRun, greaterThan(iNat));
      expect(tramo, contains('if (_runActivo != null) return;'));
      expect(tramo.indexOf('almacen.descartar();'),
          greaterThan(iRun));
    });
  });

  group('A4A-20 · pausar/cancelar detienen la escalera de '
      'auto-reintento y su espera es monótona', () {
    test('pausar y cancelarDescarga ponen _detenerEscalera y la '
        'escalera la honra con Stopwatch', () {
      expect(controlador, contains('bool _detenerEscalera = false;'));
      expect(
          'if (_runActivo != run || _detenerEscalera) {'
              .allMatches(controlador)
              .length,
          1);
      final iPausar = controlador.indexOf('void pausar() {');
      expect(controlador.substring(iPausar, iPausar + 300),
          contains('_detenerEscalera = true;'));
      final iCanc = controlador.indexOf('void cancelarDescarga() {');
      expect(controlador.substring(iCanc, iCanc + 300),
          contains('_detenerEscalera = true;'));
      final iEsc = controlador.indexOf('const escalera = [');
      final tramo = controlador.substring(iEsc, iEsc + 2400);
      expect(tramo, contains('Stopwatch()..start()'));
      expect(tramo.contains('DateTime.now().add(espera)'), isFalse,
          reason: 'la espera ya no usa reloj de pared');
    });
  });

  group('A4A-16 · descartar no cancela la vía nativa dos veces',
      () {
    test('en descartar() la cancelación nativa llega solo vía '
        'cancelarDescarga()', () {
      final i = controlador.indexOf('Future<void> descartar() async {');
      expect(i, isNonNegative);
      final tramo = controlador.substring(i, i + 1100);
      expect(tramo, contains('cancelarDescarga();'));
      expect('descargaNativaCancelar()'.allMatches(tramo).length, 0,
          reason: 'la doble cancelación nativa literal debe '
              'desaparecer de descartar()');
    });
  });
}
