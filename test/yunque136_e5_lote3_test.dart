// Yunque 1.36 exhaustivo — correcciones E5, lote 3 (datos y
// comunicación): EB-01 (el panel encuentra por `movil`),
// EB-03 (avisosWaContactados lee solo los ids de las marcas),
// EC-03/ED-04 (compartir suplemento con descripción y línea
// automática), ED-02/ED-03 (campañas: guarda de dueño y línea
// en los textos por defecto) y EE-8 (descripcionOp genérica).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/auditoria.dart';
import 'package:ironbody_gym/ui/panel_buscador.dart';

void main() {
  group('EB-01 · buscarClientesPanel encuentra por movil', () {
    final clientes = <Map<String, dynamic>>[
      {
        'id': 1,
        'nombre': 'Migrado Uno',
        'telefono': '',
        'movil': '53112233',
      },
      {
        'id': 2,
        'nombre': 'Clasico Dos',
        'telefono': '55443322',
        'movil': '',
      },
    ];

    test('un tramo del movil encuentra al cliente migrado', () {
      final r = buscarClientesPanel('1122', clientes);
      expect(r.map((c) => c['id']), [1]);
    });

    test('el teléfono de siempre sigue encontrando', () {
      final r = buscarClientesPanel('4433', clientes);
      expect(r.map((c) => c['id']), [2]);
    });

    test('sin match a caballo entre los dos números', () {
      // '2233' cierra el movil del 1... y '5544' abre el del 2:
      // una consulta que solo casa uniendo campos no existe
      // como número de nadie.
      final cruzados = <Map<String, dynamic>>[
        {
          'id': 3,
          'nombre': 'Cruce Tres',
          'telefono': '11112222',
          'movil': '33334444',
        },
      ];
      // 22223333 solo casa si se unen telefono+movil.
      expect(buscarClientesPanel('22223333', cruzados), isEmpty);
    });
  });

  group('EE-8 · descripcionOp', () {
    test('un tipo conocido conserva su etiqueta', () {
      expect(descripcionOp('pago_mensual'), 'Pago de mensualidad');
    });

    test('un tipo futuro sin caso no se pinta desguionado', () {
      expect(descripcionOp('op_del_futuro_x'),
          'Operación sin etiquetar');
    });
  });

  group('EB-03 / EC-03 / ED-02 / ED-03 / ED-04 · censos de fuente',
      () {
    test('EB-03: avisosWaContactados usa mirrorPorIds', () {
      final s = File('lib/localdb.dart').readAsStringSync();
      final i = s.indexOf('Future<Set<String>> avisosWaContactados');
      final cuerpo = s.substring(i, i + 2600);
      expect(
          cuerpo.contains(
              "mirrorPorIds('clientes', idsMarcas.toList())"),
          isTrue);
      expect(cuerpo.contains("allMirror('clientes')"), isFalse);
    });

    test('EC-03/ED-04: compartirSuplemento lleva descripción '
        'y línea automática', () {
      final s = File('lib/ui/detalle_suplemento.dart').readAsStringSync();
      final i = s.indexOf('Future<void> compartirSuplemento');
      final cuerpo = s.substring(i, i + 2400);
      expect(cuerpo.contains("s['descripcion']"), isTrue);
      expect(cuerpo.contains('\$lineaMensajeAutomatico'), isTrue);
    });

    test('ED-04: el catálogo compartido cierra con la línea', () {
      final s = File('lib/ui/suplementos.dart').readAsStringSync();
      expect(
          s.contains("buf.write('\\n\\n\$lineaMensajeAutomatico')"),
          isTrue);
    });

    test('ED-02/ED-03: campañas con guarda de dueño en el '
        'envío y línea en los textos por defecto', () {
      final s = File('lib/ui/campana_wa.dart').readAsStringSync();
      final i = s.indexOf('Future<void> _iniciarTandaFlujo()');
      expect(
          s.substring(i, i + 400)
              .contains('if (!AuthService().isOwner) return;'),
          isTrue);
      final j = s.indexOf('Future<void> _abrirWhatsApp');
      expect(
          s.substring(j, j + 200)
              .contains('if (!AuthService().isOwner) return;'),
          isTrue);
      // Los dos textos por defecto cierran con la línea.
      expect(
          '\$lineaMensajeAutomatico'
              .allMatches(s)
              .length,
          greaterThanOrEqualTo(2));
    });
  });
}
