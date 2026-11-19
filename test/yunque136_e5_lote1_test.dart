// Yunque 1.36 exhaustivo — correcciones E5, lote 1 (rol y premios):
// ED-01 (fiados no exponen al protegido), ED-05 (la marca de
// protegido falla cerrado) y EC-01 (rango de vales 1..90, el del
// servidor al canjear/anular).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/cliente_protegido.dart';
import 'package:ironbody_gym/ui/cuentas_por_cobrar.dart';

void main() {
  group('ED-01 · fiadosVisiblesPara', () {
    final clientes = <int, Map<String, dynamic>>{
      1: {'id': 1, 'nombre': 'Normal', 'protegido': 0},
      2: {'id': 2, 'nombre': 'Protegido', 'protegido': 1},
    };
    Map<String, dynamic> fiado(int id, int registradoPor, int cli) => {
          'id': id,
          'registrado_por': registradoPor,
          'fiado_cliente_id': cli,
          'es_fiado': 1,
        };
    final fiados = [
      fiado(10, 111, 1), // del entrenador, cliente normal
      fiado(11, 111, 2), // del entrenador, cliente PROTEGIDO
      fiado(12, 222, 1), // de otro entrenador
      fiado(13, 111, 99), // cliente ausente del espejo
    ];

    test('el dueño ve todos', () {
      final r = fiadosVisiblesPara(fiados, clientes,
          esDueno: true, telegramId: 999);
      expect(r.length, 4);
    });

    test('el entrenador ve solo los suyos de clientes no protegidos',
        () {
      final r = fiadosVisiblesPara(fiados, clientes,
          esDueno: false, telegramId: 111);
      expect(r.map((v) => v['id']), [10]);
    });

    test('sin telegramId, un no-dueño no ve ninguno (fail-closed)',
        () {
      final r = fiadosVisiblesPara(fiados, clientes,
          esDueno: false, telegramId: null);
      expect(r, isEmpty);
    });
  });

  group('ED-05 · clienteEstaProtegido falla cerrado', () {
    test('formas conocidas', () {
      expect(clienteEstaProtegido({}), isFalse);
      expect(clienteEstaProtegido({'protegido': 0}), isFalse);
      expect(clienteEstaProtegido({'protegido': 1}), isTrue);
      expect(clienteEstaProtegido({'protegido': '0'}), isFalse);
      expect(clienteEstaProtegido({'protegido': '1'}), isTrue);
      expect(clienteEstaProtegido({'protegido': 'false'}), isFalse);
      expect(clienteEstaProtegido({'protegido': 'true'}), isTrue);
      expect(clienteEstaProtegido({'protegido': false}), isFalse);
      expect(clienteEstaProtegido({'protegido': true}), isTrue);
      expect(clienteEstaProtegido({'protegido': 1.0}), isTrue);
      expect(clienteEstaProtegido({'protegido': 0.0}), isFalse);
    });

    test('valor presente no reconocido = protegido', () {
      expect(clienteEstaProtegido({'protegido': 2}), isTrue);
      expect(clienteEstaProtegido({'protegido': 'sí'}), isTrue);
    });
  });

  group('EC-01 · rango de vales 1..90 alineado con el servidor', () {
    String src(String p) => File(p).readAsStringSync();

    test('la concesión valida 1..90', () {
      final s = src('lib/ui/panel_premios_clientes.dart');
      expect(s.contains('dias > 90'), isTrue);
      expect(s.contains('entre 1 y 90 días'), isTrue);
      expect(s.contains('dias > 365'), isFalse);
    });

    test('el catálogo valida el premio 0..90', () {
      final s = src('lib/ui/panel_premios_catalogo.dart');
      expect(s.contains('premio > 90'), isTrue);
      expect(s.contains('premio > 365'), isFalse);
    });

    test('aprobar valida el rango ANTES de encolar la op', () {
      final s = src('lib/ui/panel_premios.dart');
      final guarda = s.indexOf('v.premioDias < 1 || v.premioDias > 90');
      final llamada =
          s.indexOf('await (widget.aprobarVale ?? _aprobarReal)(v);');
      expect(guarda, greaterThanOrEqualTo(0));
      expect(llamada, greaterThan(guarda));
    });
  });
}
