// H-B3 (136-834/835/839) — contrato: el índice de
// Ajustes aplica el rol por fila y trae «Novedades de mi
// versión»; el error de la tarifa especial se ancla a su
// campo. (136-841 salió con P-GES-94: sus funciones eran
// código muerto sin llamador vivo.)
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/ajustes.dart';
import 'package:ironbody_gym/ui/tarifas_especiales.dart';

void main() {
  group('136-834 · seccionVisibleAjustes con rol', () {
    test('el dueño ve Datos visible buscando «exportar»', () {
      expect(
          seccionVisibleAjustes('Datos', 'exportar', esDueno: true),
          isTrue);
    });

    test('el entrenador NO: «exportar» en Datos solo vive en '
        'la fila solo-dueño («Importar respaldo» es de todos '
        'y no contiene «exportar»)', () {
      expect(
          seccionVisibleAjustes('Datos', 'exportar', esDueno: false),
          isFalse);
      // Y «respaldo» SÍ le enseña Datos, por Importar.
      expect(
          seccionVisibleAjustes('Datos', 'respaldo', esDueno: false),
          isTrue);
    });

    test('el entrenador sí encuentra filas suyas de Datos', () {
      expect(
          seccionVisibleAjustes('Datos', 'importar', esDueno: false),
          isTrue);
      expect(
          seccionVisibleAjustes('Datos', 'espacio', esDueno: false),
          isTrue);
    });

    test('Diagnóstico entero es invisible para el entrenador', () {
      expect(
          seccionVisibleAjustes('Diagnóstico', 'bitácora',
              esDueno: false),
          isFalse);
      expect(
          seccionVisibleAjustes('Diagnóstico', 'bitácora',
              esDueno: true),
          isTrue);
    });

    test('sin rol declarado (compatibilidad) se comporta '
        'como dueño', () {
      expect(seccionVisibleAjustes('Datos', 'exportar'), isTrue);
    });
  });

  group('136-835 · índice de Acerca de', () {
    // 1.47 (G147-07, AJ-02): la fila única es «Novedades»
    // (la vitrina de mi versión con el historial dentro);
    // «Novedades de mi versión» y «Lo nuevo» salieron del
    // índice con la fusión de puertas.
    test('«Novedades» está indexada y encuentra la sección',
        () {
      expect(titulosPorSeccionAjustes['Acerca de'],
          contains('Novedades'));
      expect(titulosPorSeccionAjustes['Acerca de'],
          isNot(contains('Novedades de mi versión')));
      expect(titulosPorSeccionAjustes['Acerca de'],
          isNot(contains('Lo nuevo')));
      expect(
          seccionVisibleAjustes('Acerca de', 'novedades'),
          isTrue);
    });
  });

  // P-GES-94: el grupo «136-841 · parsearCambiosMontosConErrores»
  // se retiró con las funciones (código muerto sin llamador
  // vivo; la vía real es el Centro de Precios).

  group('136-839 · campoErrorTarifaEspecial', () {
    String? campo({
      String nombre = 'Ana',
      String efectivo = '1000',
      String transfer = '',
      String desde = '2026-11-01',
      String hasta = '',
      String motivo = 'Pactado con el cliente',
    }) =>
        campoErrorTarifaEspecial(
            nombre: nombre,
            efectivo: efectivo,
            transfer: transfer,
            desde: desde,
            hasta: hasta,
            motivo: motivo);

    test('todo bien → null', () {
      expect(campo(), isNull);
    });

    test('sin nombre → campo nombre', () {
      expect(campo(nombre: ' '), 'nombre');
    });

    test('sin ningún monto válido → campo montos', () {
      expect(campo(efectivo: '', transfer: 'x'), 'montos');
      expect(campo(efectivo: '0'), 'montos');
    });

    test('sin motivo → campo motivo', () {
      expect(campo(motivo: ' '), 'motivo');
    });

    test('sin desde → campo desde; hasta anterior → hasta', () {
      expect(campo(desde: ''), 'desde');
      expect(campo(hasta: '2026-10-01'), 'hasta');
    });

    test('el campo coincide con que haya error de validación', () {
      // Si errorValidacionTarifaEspecial no ve error, el
      // campo es null; si lo ve, el campo no es null.
      for (final c in <Map<String, String>>[
        {'nombre': 'Ana'},
        {'nombre': ''},
        {'efectivo': '-3'},
        {'motivo': ''},
        {'desde': 'no-fecha'},
        {'hasta': '2020-01-01'},
      ]) {
        final nombre = c['nombre'] ?? 'Ana';
        final efectivo = c['efectivo'] ?? '1000';
        final motivo = c['motivo'] ?? 'Pactado';
        final desde = c['desde'] ?? '2026-11-01';
        final hasta = c['hasta'] ?? '';
        final err = errorValidacionTarifaEspecial(
            nombre: nombre,
            efectivo: efectivo,
            transfer: '',
            desde: desde,
            hasta: hasta,
            motivo: motivo);
        final f = campoErrorTarifaEspecial(
            nombre: nombre,
            efectivo: efectivo,
            transfer: '',
            desde: desde,
            hasta: hasta,
            motivo: motivo);
        expect(f == null, err == null,
            reason: 'caso $c: error=$err campo=$f');
      }
    });
  });
}
