// 20×20 T5 · Grupo 5 (nomina-contratos) — la foto guarda
// el estado real de liquidación, no convierte «no
// comprobado» en cero y la tarifa se confirma con su
// importe antes de guardar.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/adelantos.dart';
import 'package:ironbody_gym/nomina_foto.dart';

String _src(String ruta) => File(ruta).readAsStringSync();

FotoNominaMes _foto(Map<String, EstadoLiquidacionNomina> estados) => (
      tarifa: 150,
      comisionesCalculadas: true,
      comisionDosis: const {},
      personas: const {
        'duany': (id: 'd', telegramId: 1, nombre: 'Duany'),
        'gabriel': (id: 'g', telegramId: 2, nombre: 'Gabriel'),
      },
      eventosPorEnt: const {},
      libroMes: const {},
      liquidadas: estados,
      confirmaciones: const {},
    );

void main() {
  group('M08-03 · la foto distingue confirmada de solo en cola', () {
    test('los dos estados existen y no son el mismo valor', () {
      expect(EstadoLiquidacionNomina.confirmada,
          isNot(EstadoLiquidacionNomina.pendienteSync));
      expect(EstadoLiquidacionNomina.pendienteSync,
          isNot(EstadoLiquidacionNomina.noLiquidada));
    });

    test('confirmada y pendienteSync excluyen del «a pagar», '
        'sin fundirse en la foto', () {
      final confirmada = _foto(const {
        'duany': EstadoLiquidacionNomina.confirmada,
        'gabriel': EstadoLiquidacionNomina.noLiquidada,
      });
      final enCola = _foto(const {
        'duany': EstadoLiquidacionNomina.pendienteSync,
        'gabriel': EstadoLiquidacionNomina.noLiquidada,
      });
      expect(
          netoTotalDueno(confirmada, clientesPagados: 40, bonos: const []),
          6000);
      expect(netoTotalDueno(enCola, clientesPagados: 40, bonos: const []),
          6000);
      expect(confirmada.liquidadas['duany'],
          EstadoLiquidacionNomina.confirmada);
      expect(enCola.liquidadas['duany'],
          EstadoLiquidacionNomina.pendienteSync);
    });

    test('la foto se arma con estadoLiquidacionNomina, no con el bool', () {
      final f = _src('lib/nomina_foto.dart');
      expect(
          f.contains(
              'Map<String, EstadoLiquidacionNomina> liquidadas'),
          isTrue);
      expect(f.contains('.estadoLiquidacionNomina(pref, e.value.id)'),
          isTrue);
      expect(f.contains('.nominaLiquidada(pref, e.value.id)'), isFalse);
    });

    test('el cierre de mes no da por confirmada la que solo está en cola',
        () {
      final c = _src('lib/cierre_mes.dart');
      expect(c.contains('pendientesConfirmar'), isTrue);
      expect(
          c.contains('EstadoLiquidacionNomina.pendienteSync'), isTrue);
      expect(c.contains('pendiente de sincronizar'), isTrue);
    });
  });

  group('M08-04 · el libro no fuerza el mes final en cero', () {
    test('sin datos ni deuda, hastaMes no aparece', () {
      expect(
          libroAdelantos(
            eventos: const [],
            brutoPorMes: const {},
            comisionesPorMes: const {},
            hastaMes: '2026-10',
          ),
          isEmpty);
    });

    test('con deuda viva, el mes final sí aparece por la deuda', () {
      final libro = libroAdelantos(
        eventos: [
          {'mes_nomina': '2026-09', 'monto': 500},
        ],
        brutoPorMes: const {'2026-09': 100},
        comisionesPorMes: const {},
        hastaMes: '2026-10',
      );
      expect(libro.map((m) => m.mes), contains('2026-10'));
      expect(libro.last.deudaEntrante, 400);
    });
  });

  group('M08-05 · sin id no hay persona de nómina en la foto', () {
    test('el ensamblado salta la fila sin id y lo deja en bitácora', () {
      final f = _src('lib/nomina_foto.dart');
      expect(f.contains("idPersona.isEmpty || idPersona == 'null'"),
          isTrue);
      expect(f.contains("'persona_sin_id'"), isTrue);
      expect(f.contains("id: '\${m['id'] ?? ''}'"), isFalse);
    });
  });

  group('S13-52/53 · la tarifa tecleada sobrevive y se confirma', () {
    final a = _src('lib/ui/ajustes.dart');

    test('S13-52: la recarga solo adopta el valor si el campo está limpio',
        () {
      expect(a.contains('final campoLimpio ='), isTrue);
      expect(a.contains('if (campoLimpio) {'), isTrue);
    });

    test('S13-53: el decimal se rechaza, no se trunca en silencio', () {
      expect(a.contains('tarifa != tarifa.truncateToDouble()'), isTrue);
      expect(a.contains('importe entero en CUP'), isTrue);
      expect(a.contains('centavos: revisa el importe'), isTrue);
    });

    test('S13-53: el cambio se confirma nombrando anterior y nuevo', () {
      expect(a.contains("'¿Cambiar la tarifa de nómina?'"), isTrue);
      expect(a.contains('Tarifa anterior:'), isTrue);
      expect(a.contains('Tarifa nueva: \$nuevaTarifa CUP'), isTrue);
      expect(a.contains("aceptar: 'Guardar tarifa'"), isTrue);
    });
  });
}
