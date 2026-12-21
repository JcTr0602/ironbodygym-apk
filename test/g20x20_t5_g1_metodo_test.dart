// 20×20 T5 · Grupo 1 (metodo-no-reclasificado) — M12 H-01 se
// prueba sobre la función pura; S03-42 y S06-127/131 se fijan
// con pines de fuente, el estilo de la casa para las
// invariantes de estas pantallas (ver g20x20_t4_g1).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/clientes_cli.dart';

String _src(String ruta) => File(ruta).readAsStringSync();

void main() {
  group('M12 H-01 · metodoNormalizadoVenta es fail-closed', () {
    test('las dos formas de la casa normalizan', () {
      expect(metodoNormalizadoVenta('efectivo'), 'efectivo');
      expect(metodoNormalizadoVenta('Efectivo'), 'efectivo');
      expect(metodoNormalizadoVenta('transferencia'), 'transferencia');
      expect(metodoNormalizadoVenta('Transferencia'), 'transferencia');
      expect(metodoNormalizadoVenta(' transf. bancaria '), 'transferencia');
    });

    test('«mixto» NO pasa como método válido', () {
      expect(metodoNormalizadoVenta('mixto'), '');
      expect(metodoNormalizadoVenta('Mixto'), '');
    });

    test('cualquier otro texto desconocido devuelve sin método', () {
      expect(metodoNormalizadoVenta('tarjeta'), '');
      expect(metodoNormalizadoVenta('usd'), '');
      expect(metodoNormalizadoVenta(''), '');
      expect(metodoNormalizadoVenta(null), '');
      expect(metodoNormalizadoVenta('   '), '');
    });
  });

  group('S03-42 · el método nulo no se precarga como efectivo', () {
    final ficha = _src('lib/ui/ficha.dart');

    test('el llamador pasa el método real, sin ?? efectivo', () {
      expect(ficha.contains("metodoInicial: '\${p['metodo'] ?? ''}'"), isTrue);
      expect(ficha.contains("metodoInicial: '\${p['metodo'] ?? 'efectivo'}'"),
          isFalse);
    });

    test('Continuar exige método elegido y el diálogo lo dice', () {
      expect(ficha.contains('_metodo.isNotEmpty'), isTrue);
      expect(
          ficha.contains('Este pago no tiene método guardado'), isTrue);
    });

    test('la confirmación lee «Sin método» para el dato ausente', () {
      expect(ficha.contains("? 'Sin método'"), isTrue);
      expect(ficha.contains('metodoAntesTxt'), isTrue);
    });
  });

  group('S09 m016-01 · vaciar el costo no se pierde en silencio', () {
    final sup = _src('lib/ui/suplementos.dart');

    test('la limpieza del costo se confirma en voz alta', () {
      expect(sup.contains("titulo: 'Quitar el costo'"), isTrue);
      expect(sup.contains('costoLimpiado = true;'), isTrue);
    });

    test('confirmada, la clave viaja con null explícito', () {
      expect(sup.contains('|| costoLimpiado))'), isTrue);
    });
  });

  group('S06-127/131 · el gasto conserva lo guardado', () {
    final gasto = _src('lib/ui/dialogo_gasto.dart');

    test('la categoría guardada se conserva aunque salga de la lista', () {
      expect(gasto.contains('if (cat.isNotEmpty) _categoria = cat;'), isTrue);
      expect(
          gasto.contains(
              'if (kCategoriasGasto.contains(cat)) _categoria = cat;'),
          isFalse);
    });

    test('el método guardado fuera del par se conserva, no se reclasifica',
        () {
      expect(gasto.contains('_metodo = metGuardado;'), isTrue);
    });

    test('un null del selector no sustituye en silencio', () {
      expect(gasto.contains("_categoria = v ?? 'Otros'"), isFalse);
      expect(gasto.contains("_metodo = v ?? 'efectivo'"), isFalse);
      expect(gasto.contains('if (v != null) setState(() => _categoria = v);'),
          isTrue);
      expect(gasto.contains('if (v != null) setState(() => _metodo = v);'),
          isTrue);
    });
  });
}
