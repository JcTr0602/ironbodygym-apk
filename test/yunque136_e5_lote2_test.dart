// Yunque 1.36 exhaustivo — correcciones E5, lote 2 (sync y
// mostrador): EA-1 (cabecera con ramas de novedades y sin
// conexión), EA-2 (la emisión ligera hereda fueraCola),
// EA-3/EA-3b (motivos filtrados) y EE-7 (el «hoy» del
// Dashboard sale de la vía canónica cobradoHoyPorMetodo).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/widgets.dart';

void main() {
  final ahora = DateTime(2026, 11, 19, 12, 0);

  group('EA-1 · estadoSyncCabecera', () {
    test('con novedades por bajar NO dice «Al día»', () {
      final e = estadoSyncCabecera(
          SyncStatus(
            phase: SyncPhase.idle,
            pending: 0,
            hayNovedades: true,
            enLinea: true,
            ultimoSincronizado:
                ahora.subtract(const Duration(minutes: 5)),
          ),
          ahora: ahora);
      expect(e.texto, 'Hay novedades por bajar');
      expect(e.color, isNot(AppColores.exito));
    });

    test('sin conexión NO dice «Al día»', () {
      final e = estadoSyncCabecera(
          SyncStatus(
            phase: SyncPhase.idle,
            pending: 0,
            hayNovedades: false,
            enLinea: false,
            ultimoSincronizado:
                ahora.subtract(const Duration(minutes: 5)),
          ),
          ahora: ahora);
      expect(e.texto, 'Sin conexión');
      expect(e.icono, Icons.cloud_off_rounded);
      expect(e.color, isNot(AppColores.exito));
    });

    test('sin conexión manda sobre novedades (precedencia del banner)',
        () {
      final e = estadoSyncCabecera(
          const SyncStatus(
            phase: SyncPhase.idle,
            pending: 0,
            hayNovedades: true,
            enLinea: false,
          ),
          ahora: ahora);
      expect(e.texto, 'Sin conexión');
    });

    test('el verde sigue existiendo cuando todo está verificado',
        () {
      final e = estadoSyncCabecera(
          SyncStatus(
            phase: SyncPhase.idle,
            pending: 0,
            hayNovedades: false,
            enLinea: true,
            ultimoSincronizado:
                ahora.subtract(const Duration(minutes: 5)),
          ),
          ahora: ahora);
      expect(e.texto, startsWith('Al día'));
      expect(e.color, AppColores.exito);
    });
  });

  group('EA-2 / EA-3 / EA-3b / EE-7 · censos de fuente', () {
    test('EA-2: _aplicarLigera hereda fueraCola y fueraColaSinLeer',
        () {
      final s = File('lib/sync.dart').readAsStringSync();
      final i = s.indexOf('void _aplicarLigera');
      final cuerpo = s.substring(i, i + 2200);
      expect(cuerpo.contains('fueraCola: _current.fueraCola'), isTrue);
      expect(
          cuerpo.contains(
              'fueraColaSinLeer: _current.fueraColaSinLeer'),
          isTrue);
    });

    test('EA-3: _motivoOp filtra el texto técnico', () {
      final s = File('lib/ui/cola.dart').readAsStringSync();
      final i = s.indexOf('String _motivoOp');
      final cuerpo = s.substring(i, i + 1600);
      expect(cuerpo.contains('pareceTextoTecnicoCrudo(motivo)'), isTrue);
      expect(cuerpo.contains('explicacionOp('), isTrue);
    });

    test('EA-3b: el Centro filtra op.motivo al pintarlo', () {
      final s = File('lib/ui/centro_sync.dart').readAsStringSync();
      expect(
          s.contains('pareceTextoTecnicoCrudo(op.motivo!)'), isTrue);
    });

    test('EE-7: fotoIngresosDashboard sustituye su «hoy» por la '
        'vía canónica', () {
      final s = File('lib/negocio.dart').readAsStringSync();
      final i = s.indexOf('Future<FotoIngresos> fotoIngresosDashboard()');
      final cuerpo = s.substring(i, i + 9000);
      expect(cuerpo.contains('await cobradoHoyPorMetodo()'), isTrue);
      expect(cuerpo.contains('porDia[hoyIso] ='), isTrue);
    });
  });
}
