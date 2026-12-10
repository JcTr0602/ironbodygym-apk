import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/caja_reglas.dart';

void main() {
  group('P-GES-17 veredictoCobros', () {
    test('USD sin aplicar bloquea el «todo cuadrado»', () {
      expect(
          veredictoCobros(
              pendienteCup: 0,
              pendienteUsd: 0,
              sinAplicarCup: 0,
              sinAplicarUsd: 50,
              fuentesVerificadas: true),
          VeredictoCobros.sinAplicar);
    });
    test('sin verificar nunca es cuadrado', () {
      expect(
          veredictoCobros(
              pendienteCup: 0,
              pendienteUsd: 0,
              sinAplicarCup: 0,
              sinAplicarUsd: 0,
              fuentesVerificadas: false),
          VeredictoCobros.sinVerificar);
    });
    test('todo en cero y verificado sí es cuadrado', () {
      expect(
          veredictoCobros(
              pendienteCup: 0,
              pendienteUsd: 0,
              sinAplicarCup: 0,
              sinAplicarUsd: 0,
              fuentesVerificadas: true),
          VeredictoCobros.cuadrado);
    });
  });

  group('P-GES-19 entregado cero imposible (titular 12)', () {
    test('0 con pendiente positivo se rechaza', () {
      expect(motivoEntregadoInvalido(entregado: 0, esperado: 100),
          isNotNull);
    });
    test('0 sin pendiente vale (recogida anticipada en cero no aplica)', () {
      expect(motivoEntregadoInvalido(entregado: 0, esperado: 0), isNull);
    });
    test('superar lo esperado se rechaza', () {
      expect(motivoEntregadoInvalido(entregado: 150, esperado: 100),
          isNotNull);
    });
  });

  group('P-GES-21 historial honesto', () {
    test('ausente no es 0', () {
      expect(montoHistorial(null), isNull);
      expect(montoHistorial(''), isNull);
    });
    test('estado desconocido nunca es Liquidado', () {
      expect(etiquetaEstadoLiquidacion('raro'), 'Estado por revisar');
      expect(etiquetaEstadoLiquidacion('anulado'), 'Anulado');
      expect(etiquetaEstadoLiquidacion(null), 'Estado por revisar');
    });
    test('la parcial dice cuánto falta', () {
      expect(faltaLiquidacion(esperado: 100, entregado: 40), 60);
      expect(faltaLiquidacion(esperado: null, entregado: 40), isNull);
    });
  });

  test('P-GES-24 sin preselección no hay resolución', () {
    expect(resolucionDiferenciaElegida(null), isFalse);
    expect(resolucionDiferenciaElegida('vuelto'), isTrue);
  });

  test('P-GES-26 el valor guardado se verifica', () {
    expect(valorGuardadoVerificado(esperado: 4000, leido: 4000), isTrue);
    expect(valorGuardadoVerificado(esperado: 4000, leido: 2000), isFalse);
  });

  group('P-GES-28 validación de transferencia', () {
    test('8 dígitos y 53+8 valen; el resto no', () {
      expect(telefonoTransferenciaValido('51234567'), '51234567');
      expect(telefonoTransferenciaValido('+53 5123 4567'), '51234567');
      expect(telefonoTransferenciaValido('123'), isNull);
    });
    test('tarjeta de 16 dígitos', () {
      expect(tarjetaValida('9225 1234 5678 9012'), '9225123456789012');
      expect(tarjetaValida('1234'), isNull);
    });
  });

  test('P-GES-29 sin tarifa cargada no se registra', () {
    expect(pagoDiarioListo(null), isFalse);
    expect(pagoDiarioListo(0), isFalse);
    expect(pagoDiarioListo(500), isTrue);
  });

  test('P-GES-25 dedupe por (opUuid, subtipo) sin borrar sin llave', () {
    final r = dedupeMovimientosCaja([
      {'op_uuid': 'a', 'subtipo': 'pago', 'monto': 1},
      {'op_uuid': 'a', 'subtipo': 'pago', 'monto': 1},
      {'op_uuid': 'a', 'subtipo': 'suplemento', 'monto': 2},
      {'monto': 3},
    ]);
    expect(r.length, 3);
  });

  test('P-GES-30 el resumen nombra la nómina ausente y excluidos', () {
    final r = resumenExportacion(
        hojas: 3, filas: 40, excluidos: 2, incluyeNomina: false);
    expect(r, contains('sin nómina'));
    expect(r, contains('2 excluidos'));
  });

  group('P-GES-25 motivoNoCobrableFila', () {
    test('cobrable: sin motivo', () {
      expect(
          motivoNoCobrableFila(
              tieneId: true, protegido: false, esCasa: false, enPausa: false),
          isNull);
    });
    test('cada bloqueo dice su porqué', () {
      expect(
          motivoNoCobrableFila(
              tieneId: false, protegido: false, esCasa: false, enPausa: false),
          contains('Sin ficha'));
      expect(
          motivoNoCobrableFila(
              tieneId: true, protegido: true, esCasa: false, enPausa: false),
          contains('protegido'));
      expect(
          motivoNoCobrableFila(
              tieneId: true, protegido: false, esCasa: true, enPausa: false),
          contains('Casa'));
      expect(
          motivoNoCobrableFila(
              tieneId: true, protegido: false, esCasa: false, enPausa: true),
          contains('pausa'));
    });
  });
}
