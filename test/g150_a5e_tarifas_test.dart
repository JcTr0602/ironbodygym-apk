/// 1.50 · A5e-11…A5e-17/A5e-19 — contratos de fuente de
/// tarifas_especiales.dart.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String get _src =>
    File('lib/ui/tarifas_especiales.dart').readAsStringSync();

void main() {
  test('A5e-11: el selector multi captura el fallo de listaClientes',
      () {
    expect(_src, contains('bool _errorCargaSel = false;'));
    expect(_src, contains("AppLog.error('tarifas', "
        "'selector_clientes_fallo'"));
    expect(_src, contains('Future<void> _cargarClientes()'));
  });

  test('A5e-11: el selector pinta EstadoError reintentable', () {
    expect(_src, contains('_errorCargaSel'));
    expect(_src, contains('onReintentar: _cargarClientes'));
  });

  test('A5e-12: la precarga de un cliente se captura y aborta', () {
    expect(_src, contains("'precarga_fallo'"));
    expect(_src,
        contains('No se pudo cargar la tarifa actual:'));
  });

  test('A5e-12: la precarga multi se captura y aborta', () {
    expect(_src, contains("'precarga_multi_fallo'"));
    expect(_src,
        contains('No se pudieron cargar las tarifas actuales:'));
  });

  test('A5e-13: tras el bucle de afectados, desmonte = abortar',
      () {
    final i = _src.indexOf('for (final cid in clienteIds)');
    final j = _src.indexOf('if (!context.mounted) return false;', i);
    final k = _src.indexOf('if (afectados.isNotEmpty)', i);
    expect(i, greaterThanOrEqualTo(0));
    expect(j, greaterThan(i));
    expect(k, greaterThan(j));
    expect(_src,
        isNot(contains('afectados.isNotEmpty && context.mounted')));
  });

  test('A5e-14: guarda síncrona con try/finally en la puerta del '
      'modal', () {
    expect(_src, contains('bool _modalTarifaEnCurso = false;'));
    final i = _src.indexOf('Future<bool> mostrarModalTarifaEspecial(');
    final trozo = _src.substring(i, i + 900);
    expect(trozo, contains('if (_modalTarifaEnCurso) return false;'));
    expect(trozo, contains('_modalTarifaEnCurso = true;'));
    expect(trozo, contains('_modalTarifaEnCurso = false;'));
    expect(trozo, contains('await _abrirModalTarifaEspecial('));
  });

  test('A5e-15: token de generación en la carga de TarifasScreen',
      () {
    expect(_src, contains('int _genCarga = 0;'));
    expect(_src, contains('await _cargarDatos(gen);'));
    expect(_src, contains('Future<void> _cargarDatos(int gen)'));
    expect(_src, contains('if (!mounted || gen != _genCarga) return;'));
  });

  test('A5e-16: _cargarPrevia descarta previas obsoletas', () {
    expect(_src, contains('int _genPrevia = 0;'));
    expect(_src, contains('final gen = ++_genPrevia;'));
    expect(_src, contains('final periodoPedido = _periodo;'));
    expect('gen != _genPrevia'.allMatches(_src).length,
        greaterThanOrEqualTo(2));
    expect(_src, contains('periodoPedido != _periodo'));
  });

  test('A5e-17: nombres reales con fallback «Cliente sin nombre»',
      () {
    expect(_src, isNot(contains("'Cliente \$cid:")));
    // 20×20 T5 · S05-128: el fallback distingue por id
    // («Cliente sin nombre (id N)») — dos sin-nombre a
    // secas eran indistinguibles en la confirmación.
    expect(_src, contains("?? 'Cliente sin nombre (id \$cid)'"));
    expect(_src,
        contains("nombresMulti[cid] ?? 'Cliente sin nombre (id \$cid)'"));
    expect(_src, contains("nombreC.isEmpty"));
    // 20×20 T3 · S05-122 (ya en la base de este grupo: la
    // expectativa vieja quedó desfasada): sin nombre manda
    // el teléfono y solo sin ambos, «Cliente sin nombre».
    expect(_src, contains("'Cliente sin nombre · tel. \$tel'"));
  });

  test('A5e-19: corregir un campo limpia su error en el acto', () {
    expect(_src, contains('void _limpiarErrorDe(String campo)'));
    expect(_src, contains("if (!_errorCargaPrevia) _error = null;"));
    expect(_src, contains("_alCorregirCampo('nombre')"));
    expect(_src, contains("_alCorregirCampo('montos')"));
    expect(_src, contains("_alCorregirCampo('motivo')"));
    expect(_src, contains("_limpiarErrorDe('desde');"));
    expect(_src, contains("_limpiarErrorDe('hasta');"));
  });
}
