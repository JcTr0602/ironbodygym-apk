// 20×20 T5 · Grupo 2 (liquidar-y-entregar) — las curas se
// fijan con pines de fuente, el estilo de la casa para las
// invariantes de estas pantallas de dinero (ver
// g20x20_t5_g1_metodo_test). La decisión del grupo: «Nunca
// sembrar el total como contado; releer el pendiente antes
// de registrar; lo tecleado sobrevive a recargas y cambios
// de moneda».
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _src(String ruta) => File(ruta).readAsStringSync();
int _veces(String texto, String patron) => texto.split(patron).length - 1;

void main() {
  group('S01-254/259/269 · ir al Arqueo es una elección', () {
    final p = _src('lib/ui/pendiente.dart');

    test('existe el ayudante con diálogo y se usa en los 4 sitios', () {
      expect(p.contains('Future<void> _irAlArqueoConEleccion'), isTrue);
      expect(p.contains("aceptar: 'Ir al Arqueo'"), isTrue);
      // definición + moneda no-CUP + bloqueo + parcial + solo-USD
      expect(_veces(p, '_irAlArqueoConEleccion('), greaterThanOrEqualTo(5));
    });

    test('el ayudante espera el Arqueo y recarga al volver', () {
      final i = p.indexOf('Future<void> _irAlArqueoConEleccion');
      final cuerpo = p.substring(i, i + 900);
      expect(cuerpo.contains('await Navigator.push'), isTrue);
      expect(cuerpo.contains('_cargar();'), isTrue);
    });
  });

  group('S13-07 · el bloqueo en Admin también va con diálogo', () {
    final a = _src('lib/ui/admin.dart');

    test('la explicación del bloqueo va en DialogoApp, no en snack', () {
      expect(a.contains("titulo: 'Se confirma en el Arqueo'"), isTrue);
      expect(a.contains("aceptar: 'Ir al Arqueo'"), isTrue);
    });
  });

  group('S06-15/17/19/20 · el Arqueo protege lo tecleado y el vuelo', () {
    final a = _src('lib/ui/arqueo.dart');

    test('S06-15: ambos abortos activan _preservarConteo antes de recargar',
        () {
      // el setter original (reanudación) + los dos abortos
      expect(_veces(a, '_preservarConteo = true;'),
          greaterThanOrEqualTo(3));
    });

    test('S06-17: PopScope retiene también con el deshacer en vuelo', () {
      expect(a.contains('canPop: !_liquidando && !_deshaciendo'), isTrue);
    });

    test('S06-19: Liquidar se bloquea si el recogido sin aplicar no se leyó',
        () {
      expect(a.contains('(_liquidando || _falloSinAplicar)'), isTrue);
    });

    test('S06-20: el formulario marca la liquidación en cola de la moneda',
        () {
      expect(a.contains('Ya hay una liquidación en'), isTrue);
    });
  });

  group('S06-35/36/37 · la hoja de Pendiente no siembra ni disimula', () {
    final h = _src('lib/ui/hoja_liquidar.dart');

    test('S06-35: el queda del resumen va SIN clamp', () {
      expect(h.contains('queda: _esperado - entregadoTecleado,'), isTrue);
    });

    test('S06-36: el cambio de pendiente deja marca persistente', () {
      expect(h.contains('_avisoPendienteCambiado'), isTrue);
      expect(
          h.contains("'El pendiente cambió mientras confirmabas: ahora '"),
          isTrue);
    });

    test('S06-37: ni la carga ni el cambio de moneda siembran el total', () {
      expect(_veces(h, "_tecleadoPorMoneda[_moneda] ?? '';"),
          greaterThanOrEqualTo(2));
      expect(h.contains('tecleadoPrevio != semillaPrevia'), isFalse);
    });
  });

  group('S06-38/39/40/42/43 · la hoja de Arqueo cuenta de verdad', () {
    final h = _src('lib/ui/hoja_liquidar_arqueo.dart');

    test('S06-38: el contado nunca nace sembrado con el esperado', () {
      expect(h.contains("if (!esRecarga) {"), isTrue);
      expect(h.contains("_contado = '';"), isTrue);
      expect(h.contains('_contado = guardado ?? \'\';'), isTrue);
      expect(h.contains('?? (_esperado > 0 ? _fmt(_esperado)'), isFalse);
    });

    test('S06-39: la recarga no cruza lo tecleado de moneda', () {
      expect(h.contains('monedaC1Previa'), isTrue);
      expect(h.contains('_contadoPorMoneda[monedaC1Previa] = contadoPrevio;'),
          isTrue);
      expect(
          h.contains(
              '_contadoCierrePorMoneda[monedaPrevia] = contadoPrevio;'),
          isTrue);
    });

    test('S06-40: la limpieza del expediente se comparte con la recarga', () {
      expect(h.contains('void _limpiarExpedienteSiSinDiferencia()'), isTrue);
      expect(_veces(h, '_limpiarExpedienteSiSinDiferencia();'),
          greaterThanOrEqualTo(2));
    });

    test('S06-42: las monedas no cambian con la liquidación en vuelo', () {
      expect(_veces(h, 'if (_liquidando) return;'),
          greaterThanOrEqualTo(4));
    });

    test('S06-43: tras el diálogo de exceso se relee el libro', () {
      expect(h.contains('frescoTrasDialogo'), isTrue);
      expect(
          h.contains("'El pendiente del libro cambió mientras '"), isTrue);
    });
  });

  group('S06-70 · el detalle de la diferencia abierta se puede resolver', () {
    final d = _src('lib/ui/diferencias_caja.dart');

    test('el detalle ofrece Resolver y abre el diálogo de la fila', () {
      expect(d.contains('abrirResolver'), isTrue);
      expect(d.contains("texto: 'Resolver',"), isTrue);
    });
  });

  group('S08-78 · lo del dueño no es entregado del entrenador', () {
    final d = _src('lib/ui/detalle_entrenador.dart');

    test('hay cubeta propia y línea propia', () {
      expect(d.contains('double _cobradoDueno = 0;'), isTrue);
      expect(d.contains('_cobradoDueno += monto;'), isTrue);
      expect(d.contains("'Cobrado por el dueño: "), isTrue);
    });
  });

  group('S10 m043-05 · el cierre sin liquidación no revienta', () {
    final p = _src('lib/ui/pilar_negocio.dart');

    test('pilar_negocio trata el resultado sin liquidación en llano', () {
      expect(p.contains('} else if (r.liquidacion == null) {'), isTrue);
    });
  });
}
