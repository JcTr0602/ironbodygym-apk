/// 1.39 · Carril corr139-g7 — correcciones adjudicadas de la
/// oleada G7 (Papelera / respaldos / exportaciones):
///
/// - nº 21 (G7-01): filaNominaMes con clientesBase del mes
///   exportado — la tarifa viva de hoy no reescribe la base.
/// - nº 25 (G7-02): la exclusión de protegidos en la
///   exportación es independiente del rol.
/// - nº 45 (G7-03): helpers de revalidación viva de Papelera
///   (fila sigue inactiva + carnet duplicado activo).
/// - nº 46 (G7-05) y nº 47 (G7-04): contratos de fuente de
///   Papelera (lista congelada, aviso de deuda no comprobada,
///   candado al entrar, error de carga visible) + widget del
///   candado al entrar.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/adelantos.dart';
import 'package:ironbody_gym/cliente_protegido.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/ui/exportar_excel.dart';
import 'package:ironbody_gym/ui/papelera.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('nº 21 · filaNominaMes con la base del mes exportado', () {
    const libro = MesLibroAdelantos(
      mes: '2026-09',
      bruto: 13500,
      comisiones: 0,
      adelantos: 0,
      deudaEntrante: 0,
      items: [],
    );

    test('sin conteo: cae a bruto ÷ tarifa (comportamiento previo)',
        () {
      // 13500 ÷ 200 (tarifa viva) = 68: el dato que mentía.
      expect(filaNominaMes('Duany', libro, 200)[1], '68');
    });

    test('con clientesBase del mes: manda el conteo, no la tarifa viva',
        () {
      // El mes se liquidó a 150: 13500 ÷ 150 = 90 clientes.
      final fila =
          filaNominaMes('Duany', libro, 200, clientesBase: 90);
      expect(fila[1], '90');
      expect(fila[2], '13500');
    });

    test('clientesBase 0 se respeta (mes sin pagadores)', () {
      expect(
          filaNominaMes('Duany', libro, 200, clientesBase: 0)[1],
          '0');
    });
  });

  group('nº 25 · protegidos fuera de la exportación, sea quien sea',
      () {
    test('clienteEstaProtegido no depende del rol', () {
      final protegido = {'protegido': 1};
      expect(clienteEstaProtegido(protegido), isTrue);
      // El predicado viejo: para el dueño la vista NO es
      // protegida — por eso la exportación del dueño (el único
      // que puede exportar) no excluía a nadie.
      expect(esVistaProtegida(protegido, esDueno: true), isFalse);
      expect(esVistaProtegida(protegido, esDueno: false), isTrue);
      expect(clienteEstaProtegido({'protegido': 0}), isFalse);
      expect(clienteEstaProtegido({}), isFalse);
    });

    test('la fuente de la exportación usa el predicado sin rol',
        () {
      final fuente =
          File('lib/ui/exportar_excel.dart').readAsStringSync();
      expect(fuente.contains('clienteEstaProtegido(c)'), isTrue);
      expect(fuente.contains('esVistaProtegida(c)'), isFalse);
    });
  });

  group('nº 45 · revalidación viva al recuperar', () {
    test('filaVivaSigueEnPapelera: solo la fila viva inactiva', () {
      expect(filaVivaSigueEnPapelera(null), isFalse);
      expect(
          filaVivaSigueEnPapelera({'estado': 'inactivo'}), isTrue);
      expect(
          filaVivaSigueEnPapelera({'estado': 'activo'}), isFalse);
      expect(
          filaVivaSigueEnPapelera({'estado': 'eliminado'}),
          isFalse);
      expect(filaVivaSigueEnPapelera({}), isFalse);
    });

    test('otroActivoConMismoCarnet: duplicado activo bloquea', () {
      final clientes = <Map<String, dynamic>>[
        {'id': 7, 'estado': 'inactivo', 'carnet': '95010112345'},
        {'id': 9, 'estado': 'activo', 'carnet': '950101-12345'},
      ];
      // El mismo carnet con guion normaliza igual: bloquea.
      expect(otroActivoConMismoCarnet(clientes, 7, '95010112345'),
          isTrue);
      // Otro inactivo con el mismo carnet no bloquea.
      final sinActivo = <Map<String, dynamic>>[
        {'id': 7, 'estado': 'inactivo', 'carnet': '95010112345'},
        {'id': 9, 'estado': 'inactivo', 'carnet': '95010112345'},
      ];
      expect(otroActivoConMismoCarnet(sinActivo, 7, '95010112345'),
          isFalse);
      // Él mismo no se bloquea; carnet vacío no bloquea.
      final solo = <Map<String, dynamic>>[
        {'id': 7, 'estado': 'activo', 'carnet': '95010112345'},
      ];
      expect(otroActivoConMismoCarnet(solo, 7, '95010112345'),
          isFalse);
      expect(otroActivoConMismoCarnet(clientes, 7, ''), isFalse);
      expect(otroActivoConMismoCarnet(clientes, 7, null), isFalse);
      // Carnet distinto no bloquea.
      expect(otroActivoConMismoCarnet(clientes, 7, '96020254321'),
          isFalse);
    });
  });

  group('nº 46/47 · contratos de fuente de Papelera', () {
    final fuente = File('lib/ui/papelera.dart').readAsStringSync();

    test('nº 46: los ids se congelan antes del primer diálogo '
        'del borrado y los bucles iteran la copia', () {
      final iCongela = fuente.indexOf('List<int>.of(_seleccionados)');
      final iFuncion = fuente.indexOf('_eliminarDefinitivoConfirmado(idsCongelados)');
      expect(iCongela, greaterThanOrEqualTo(0));
      expect(iFuncion, greaterThan(iCongela));
      final cuerpo = fuente.substring(
          fuente.indexOf('Future<void> _eliminarDefinitivoConfirmado'));
      expect(cuerpo.contains('for (final id in _seleccionados)'),
          isFalse);
      expect(cuerpo.contains('for (final id in ids)'), isTrue);
    });

    test('nº 46: fallo de lectura de fiados = aviso de deuda '
        'no comprobada, no silencio', () {
      expect(fuente.contains('deudaNoComprobada = true'), isTrue);
      expect(fuente.contains('No se pudo comprobar si estos clientes'),
          isTrue);
      expect(fuente.contains("catch (_) {}"), isFalse);
    });

    test('nº 47: el candado de recuperar se toma antes del '
        'diálogo de confirmación', () {
      final iCandado = fuente.indexOf('if (!_enCurso.add(idPre)) return;');
      final iDialogo = fuente.indexOf("titulo: 'Recuperar cliente'");
      expect(iCandado, greaterThanOrEqualTo(0));
      expect(iDialogo, greaterThan(iCandado));
    });

    test('nº 47: el error de recarga con lista se pinta con '
        'reintento', () {
      expect(
          fuente.contains('No se pudo actualizar la lista:'), isTrue);
      expect(fuente.contains('_genCarga'), isTrue);
    });
  });

  group('nº 47 · widget: candado al entrar en Recuperar', () {
    setUpAll(() async {
      await jornadaSetUpAll();
      await jornadaCargarRoboto();
    });

    testWidgets(
        'al tocar Recuperar la fila ya muestra «Trabajando…» '
        'con el diálogo abierto, y confirmar encola UNA op',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await tester.runAsync(() async {
        await LocalDb.instance.upsertMirror('clientes', 701, {
          'id': 701,
          'nombre': 'Candado G7',
          'estado': 'inactivo',
          'carnet': '90010199999',
          'telefono': '58116701',
          'pagado_hasta': '2026-10-01',
        }, 1);
      });
      jornadaViewport(tester);
      await tester.pumpWidget(
          const MaterialApp(home: PapeleraScreen()));
      await jornadaDrenar(tester, vueltas: 12);
      await jornadaEsperar(tester, find.text('Candado G7'));
      await tester.tap(find.text('Recuperar'));
      await jornadaDrenar(tester, vueltas: 6);
      // El diálogo está abierto Y el candado ya se tomó:
      // la fila enseña «Trabajando…» (antes el candado nacía
      // recién tras confirmar).
      await jornadaEsperar(tester, find.text('Recuperar cliente'));
      expect(find.text('Trabajando…'), findsOneWidget);
      // Confirmar: una sola op cambiar_estado.
      await tester.tap(find.descendant(
          of: find.byType(Dialog), matching: find.text('Recuperar')));
      await jornadaDrenar(tester, vueltas: 10);
      final ops = await jornadaOpsTodas('cambiar_estado');
      expect(ops, hasLength(1));
      expect(jornadaPayloadDe(ops.single)['cliente_id'], 701);
      expect(tester.takeException(), isNull);
      // Cierre de cáscara: el push de sync deja temporizadores
      // latiendo que hay que drenar antes de desmontar.
      await jornadaCerrarCascara(tester);
    });
  });
}
