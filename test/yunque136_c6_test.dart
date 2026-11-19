/// Yunque de cambios 1.36 · familia C6 — ningún error crudo
/// del sistema llega a pantalla (la vara de la casa que
/// UI136-01 vino a cerrar y que quedó incompleta):
///
/// - C6-01: la pantalla de error de arranque NUEVA de la
///   1.36 pintaba la excepción cruda de Supabase.initialize.
/// - C6-03: cinco interpolaciones crudas a superficie
///   visible en archivos tocados por el diff.
/// - C6-04: `explicacionOp` juzgaba «motivo de negocio» con
///   4 marcadores frente a los 13 del detector del mismo
///   archivo: «Bad state:…», «Null check…» y «OS Error…
///   errno» pasaban a la cola visible tal cual.
/// - C6-06: los botones de rango de avisos pintaban el ISO
///   crudo y el fallback de «calculado:» devolvía el ISO.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/errores_sync.dart';

String _src(String p) => File(p).readAsStringSync();

void main() {
  group('C6-01 · arranque sin excepción cruda en pantalla', () {
    test('main.dart no entrega el \$e a PantallaErrorArranque',
        () {
      final s = _src('lib/main.dart');
      expect(s.contains("detalle: '\$e'"), isFalse);
      expect(s.contains("_detalle = '\$e'"), isFalse);
      expect(s.contains('mensajeErrorAmable(e)'), isTrue,
          reason: 'el detalle visible sale de la cura de la '
              'casa; el crudo queda solo en el debugPrint');
      expect(s.contains('PantallaErrorArranque'), isTrue);
    });
  });

  group('C6-03 · interpolaciones crudas curadas', () {
    test('congelados: el snack de descongelar no interpola '
        'el crudo', () {
      final s = _src('lib/ui/congelados.dart');
      expect(s.contains('descongelar a \$nombre: \$e'), isFalse);
      expect(s.contains('mensajeErrorAmable(e)'), isTrue);
    });

    test('diferencias_caja: fuera el replaceFirst de un solo '
        'prefijo', () {
      final s = _src('lib/ui/diferencias_caja.dart');
      expect(s.contains(".replaceFirst('Bad state: ', '')"),
          isFalse);
      expect(s.contains('mensajeErrorAmable(e)'), isTrue);
    });

    test('admin_secciones: la verificación del espejo no '
        'pinta el crudo', () {
      final s = _src('lib/ui/admin_secciones.dart');
      expect(s.contains("'No se pudo verificar: \$e'"), isFalse);
      expect(s.contains('mensajeErrorAmable(e)'), isTrue);
    });

    test('arqueo: el snack de apertura no es el \$e a pelo',
        () {
      final s = _src('lib/ui/arqueo.dart');
      expect(RegExp(r"mostrarSnack\(context,\s*'\$e'").hasMatch(s),
          isFalse);
      expect(s.contains('mensajeErrorAmable(e)'), isTrue);
    });

    test('hoja_liquidar_arqueo: la rama desconocida no pinta '
        'el crudo', () {
      final s = _src('lib/ui/hoja_liquidar_arqueo.dart');
      expect(s.contains("'No se pudo liquidar: \$e'"), isFalse);
      expect(s.contains('mensajeErrorAmable(e)'), isTrue);
    });
  });

  group('C6-04 · explicacionOp no deja pasar texto técnico '
      'como motivo de negocio', () {
    for (final crudo in [
      'Bad state: No element',
      'Null check operator used on a null value',
      'OS Error: No space left on device, errno = 28',
      'DatabaseException: no such table: secreta',
    ]) {
      test('rechazada con «$crudo» cae al motivo genérico', () {
        final r = explicacionOp(estado: 'rechazada', error: crudo);
        expect(r.motivo, isNot(contains(crudo.split(':').first)),
            reason: 'el texto técnico no es el motivo visible');
        expect(r.motivo, 'El servidor rechazó esta operación.');
      });
    }

    test('el motivo de negocio del servidor sí pasa tal cual',
        () {
      const motivo = 'El cliente ya tiene un pago este mes';
      final r = explicacionOp(estado: 'rechazada', error: motivo);
      expect(r.motivo, motivo);
    });

    test('los marcadores históricos (http/timeout) siguen '
        'filtrando', () {
      final r = explicacionOp(
          estado: 'rechazada', error: 'timeout al contactar');
      expect(r.motivo, 'El servidor rechazó esta operación.');
    });
  });

  group('C6-05 · censo de plurales perezosos «(s)»', () {
    test('ningún texto de lib/ (fuera de comentarios) usa la '
        'forma «palabra(s)»', () {
      final patron = RegExp(r'(día|transferencia|pendiente|'
          r'movimiento|teléfono|tabla|foto|archivo|pomo|bote|'
          r'reserva|venta|turno|cliente|vale|producto|'
          r'suplemento|seleccionado|protegido|avisado|medida|'
          r'elegido|aprobado|registrada)\(s\)|existe\(n\)|'
          r' op\(s\)');
      final ofensores = <String>[];
      for (final f in Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()) {
        if (!f.path.endsWith('.dart')) continue;
        final lineas = f.readAsStringSync().split('\n');
        for (var i = 0; i < lineas.length; i++) {
          if (lineas[i].trimLeft().startsWith('//')) continue;
          if (patron.hasMatch(lineas[i])) {
            ofensores.add('${f.path}:${i + 1}');
          }
        }
      }
      expect(ofensores, isEmpty,
          reason: 'plurales perezosos vivos: '
              '${ofensores.join(', ')}');
    });
  });

  group('C6-06 · nada de ISO crudo en textos al usuario', () {
    test('avisos_entrenador pinta el rango con fmtFecha', () {
      final s = _src('lib/ui/avisos_entrenador.dart');
      expect(s.contains("'Desde \$_desde'"), isFalse);
      expect(s.contains("'Hasta \$_hasta'"), isFalse);
      expect(s.contains('fmtFecha'), isTrue);
    });

    test('panel_resto_caja: el fallback de «calculado:» no '
        'devuelve el ISO', () {
      final s = _src('lib/ui/panel_resto_caja.dart');
      expect(s.contains('if (c == null) return _calculadoEn;'),
          isFalse);
    });
  });
}
