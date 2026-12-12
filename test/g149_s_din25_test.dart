/// Gestión 1.49 · Oleada 2 fase SEGURAS · paquete S-DIN2-5
/// (cadena del importe). Tests puros de las piezas cerradas
/// en este paquete; las piezas con causa van en el informe,
/// no aquí.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/cobro_parcial.dart';
import 'package:ironbody_gym/ui/confirmacion_cobro.dart'
    show montoConfirmacionDifiereDeOp;
import 'package:ironbody_gym/tipos_pago.dart';
import 'package:ironbody_gym/ui/dialogo_pago.dart';
import 'package:ironbody_gym/precio_cobro.dart';
import 'package:ironbody_gym/tarifa_especial.dart';

Map<String, dynamic> _fila({
  required String id,
  required int clienteId,
  double? transferencia,
  int activa = 1,
  String ts = '2026-12-10T10:00:00-04:00',
}) =>
    {
      'id': id,
      'cliente_id': clienteId,
      'nombre': 'X',
      'monto_efectivo': null,
      'monto_transferencia': transferencia,
      'periodo': 'mensual',
      'vigente_desde': '2026-10-24',
      'vigente_hasta': null,
      'motivo': 'pactada',
      'activa': activa,
      'historial': '[]',
      'creada_ts': ts,
      'actualizada_ts': ts,
    };

Map<String, dynamic> _espejo({
  required String id,
  required int clienteId,
  double? transferencia,
  int activa = 1,
  String ts = '2026-12-01T08:00:00-04:00',
}) =>
    {
      'id': id,
      'cliente_id': clienteId,
      'nombre': 'Del servidor',
      'monto_efectivo': null,
      'monto_transferencia': transferencia,
      'periodo': 'mensual',
      'vigente_desde': '2026-11-01',
      'vigente_hasta': null,
      'motivo': 'otorgada',
      'activa': activa,
      'historial': <dynamic>[],
      'creada_ts': ts,
      'actualizada_ts': ts,
    };

void main() {
  group('DIN2-5-14 · semilla legacy subordinada en la fusión', () {
    test('la revocación del espejo (mismo id, más vieja) gana '
        'a la semilla legacy recién sembrada', () {
      final out = fusionarTarifasEspeciales(
        [_fila(id: 'seed_legacy_900', clienteId: 900, transferencia: 2000)],
        [
          _espejo(
              id: 'seed_legacy_900',
              clienteId: 900,
              transferencia: 2000,
              activa: 0),
        ],
      );
      expect(out, hasLength(1));
      expect(out.first['activa'], 0,
          reason: 'la especial revocada no resucita por el '
              'sello de instalación de la semilla');
    });

    test('el espejo con otra fila del mismo cliente descarta '
        'la semilla legacy local', () {
      final out = fusionarTarifasEspeciales(
        [_fila(id: 'seed_legacy_900', clienteId: 900, transferencia: 2000)],
        [_espejo(id: 'srv-9', clienteId: 900, transferencia: 3000)],
      );
      expect(out.map((f) => f['id']), ['srv-9']);
    });

    test('un pull de OTROS clientes NO descarta la semilla '
        'legacy (su fila canónica aún no bajó)', () {
      final out = fusionarTarifasEspeciales(
        [_fila(id: 'seed_legacy_900', clienteId: 900, transferencia: 2000)],
        [_espejo(id: 'srv-1', clienteId: 999, transferencia: 1500)],
      );
      expect(out.map((f) => f['id']),
          containsAll(['seed_legacy_900', 'srv-1']));
    });

    test('sin pull (espejo vacío) la semilla legacy se conserva',
        () {
      final out = fusionarTarifasEspeciales(
          [_fila(id: 'seed_legacy_900', clienteId: 900, transferencia: 2000)],
          const []);
      expect(out, hasLength(1));
    });
  });

  group('DIN2-5-15 · un solo reloj de vigencia (día de La Habana)',
      () {
    const precios = {
      'mensual': 2000.0,
      'menores': 1500.0,
      'transfer': 2500.0,
      'semanal': 600.0,
      'quincenal': 1200.0,
    };
    Map<String, dynamic> especialHasta(String hasta) => {
          'periodo': 'mensual',
          'monto_efectivo': 1000.0,
          'monto_transferencia': 1200.0,
          'vigente_desde': '2026-11-01',
          'vigente_hasta': hasta,
        };

    test('sello 2026-12-01T02:30Z = 30-nov en La Habana: el '
        '30-nov la especial AÚN rige y el 1-dic ya venció', () {
      final r30 = calcularPrecioCobro(
        periodo: 'mensual',
        metodo: 'efectivo',
        esCasa: false,
        esMenor: false,
        precios: precios,
        especial: especialHasta('2026-12-01T02:30:00Z'),
        hoyHabana: '2026-11-30',
      );
      expect(r30.escalon, 'especial');
      expect(r30.monto, 1000);
      final r01 = calcularPrecioCobro(
        periodo: 'mensual',
        metodo: 'efectivo',
        esCasa: false,
        esMenor: false,
        precios: precios,
        especial: especialHasta('2026-12-01T02:30:00Z'),
        hoyHabana: '2026-12-01',
      );
      expect(r01.escalon, 'estandar',
          reason: 'con el truncado viejo el motor la aplicaba '
              'también el 1-dic, contra la revisión');
      expect(r01.avisos.join(' '), contains('vencida el 2026-11-30'));
    });

    test('fecha sola se respeta tal cual (sin cambio)', () {
      final r = calcularPrecioCobro(
        periodo: 'mensual',
        metodo: 'efectivo',
        esCasa: false,
        esMenor: false,
        precios: precios,
        especial: especialHasta('2026-12-01'),
        hoyHabana: '2026-12-01',
      );
      expect(r.escalon, 'especial');
    });

    test('diaHabanaDeSelloTarifa: fecha sola, sello UTC y vacío',
        () {
      expect(diaHabanaDeSelloTarifa('2026-12-01'), '2026-12-01');
      expect(diaHabanaDeSelloTarifa('2026-12-01T02:30:00Z'),
          '2026-11-30');
      expect(diaHabanaDeSelloTarifa(null), '');
      expect(diaHabanaDeSelloTarifa('no-fecha'), '');
    });
  });

  group('DIN2-5-09 · detector de importe divergente', () {
    test('ticket y op con el mismo importe: sin divergencia',
        () {
      expect(montoConfirmacionDifiereDeOp(2000, 2000), isFalse);
      expect(montoConfirmacionDifiereDeOp(null, 2000), isFalse);
      expect(montoConfirmacionDifiereDeOp(2000, null), isFalse);
    });
    test('ticket 2500 contra op 2000: divergencia', () {
      expect(montoConfirmacionDifiereDeOp(2500, 2000), isTrue);
      expect(montoConfirmacionDifiereDeOp(double.nan, 2000),
          isTrue);
    });
  });

  group('DIN2-5-20 · la especial se juzga a la fecha del pago',
      () {
    const tipoMensual =
        TipoPago(id: 'mensual', nombre: 'Mensualidad', monto: 2000, dias: 30);
    final filas = <Map<String, dynamic>>[
      {
        'activa': 1,
        'periodo': 'mensual',
        'monto_efectivo': 1000.0,
        'monto_transferencia': 1200.0,
        'vigente_desde': '2026-11-01',
        'vigente_hasta': '2026-11-30',
      },
    ];
    PeriodoSel sel(String? fecha) => periodoSelDeCobro(
          tipoSel: tipoMensual,
          metodo: 'efectivo',
          meses: 1,
          diasTexto: '',
          montoTexto: '',
          esCasa: false,
          esMenor: false,
          preciosMapa: const {
            'mensual': 2000.0,
            'menores': 1500.0,
            'transfer': 2500.0,
            'semanal': 600.0,
            'quincenal': 1200.0,
          },
          filasEspecial: filas,
          fechaCobro: fecha,
        );

    test('pago fechado al 30-nov (especial vigente): precio '
        'especial aunque hoy ya venció', () {
      final r = sel('2026-11-30');
      expect(r.escalon, 'especial');
      expect(r.monto, 1000);
    });

    test('pago fechado al 5-dic (especial vencida): estándar',
        () {
      final r = sel('2026-12-05');
      expect(r.escalon, 'estandar');
      expect(r.monto, 2000);
    });
  });

  group('DIN2-5-24 · la foto duplicada no compone dos veces',
      () {
    test('la misma (tabla,id) dos veces suma una sola y '
        'viaja una sola en opIds', () {
      FilaCobro f(int id, double m) => FilaCobro(
          tabla: 'pagos', id: id, monto: m, fecha: DateTime(2026, 12, 1));
      final r = componerCobroParcial(
          filasFifo: [f(1, 500), f(1, 500), f(2, 500)],
          arrastre: 0,
          monto: 1000);
      expect(r, isNotNull);
      expect(r!.opIds['pagos'], [1, 2]);
      expect(r.montoEsperado, 1000);
      expect(r.nuevoArrastre, 0);
    });
  });

  group('DIN2-5-07 · pareja venta/reverso en las dos '
      'direcciones', () {
    test('reverso consumido arrastra a su venta posterior: '
        'la pareja viaja junta', () {
      // Foto desordenada: el reverso (-600) sale ANTES que
      // su venta (600). El monto cubre el reverso y la
      // primera fila; sin la cura, la venta quedaba huérfana
      // y recogible después sin su reverso.
      final filas = [
        FilaCobro(
            tabla: 'servicio_ventas',
            id: 50,
            monto: -600,
            fecha: DateTime(2026, 12, 1),
            reversoDe: 40),
        FilaCobro(
            tabla: 'pagos',
            id: 1,
            monto: 1000,
            fecha: DateTime(2026, 12, 1)),
        FilaCobro(
            tabla: 'servicio_ventas',
            id: 40,
            monto: 600,
            fecha: DateTime(2026, 12, 2)),
      ];
      final r = componerCobroParcial(
          filasFifo: filas, arrastre: 0, monto: 400);
      expect(r, isNotNull);
      expect(r!.opIds['servicio_ventas'], containsAll([50, 40]),
          reason: 'venta y reverso viajan juntos');
      expect(r.opIds['pagos'], [1]);
    });
  });

  group('DIN2-5-05 · el compositor no compone con cifras no '
      'finitas', () {
    FilaCobro fila(int id, double monto) => FilaCobro(
        tabla: 'pagos', id: id, monto: monto, fecha: DateTime(2026, 12, 1));

    test('fila con monto Na/Infinity → null, pendiente intacto',
        () {
      expect(
          componerCobroParcial(
              filasFifo: [fila(1, double.nan)],
              arrastre: 0,
              monto: 100),
          isNull);
      expect(
          componerCobroParcial(
              filasFifo: [fila(1, 500)],
              arrastre: double.infinity,
              monto: 100),
          isNull);
    });

    test('la composición normal no cambia', () {
      final r = componerCobroParcial(
          filasFifo: [fila(1, 500), fila(2, 500)],
          arrastre: 0,
          monto: 700);
      expect(r, isNotNull);
      expect(r!.montoEsperado, 1000);
      expect(r.nuevoArrastre, 300);
    });
  });

  group('DIN2-5-26 · montos de tarifa validados en la frontera',
      () {
    test('monto 0, negativo o no finito lanzan ArgumentError', () {
      expect(
          () => validarMontosTarifaEspecial(montoEfectivo: 0),
          throwsArgumentError);
      expect(
          () => validarMontosTarifaEspecial(
              montoTransferencia: -100),
          throwsArgumentError);
      expect(
          () => validarMontosTarifaEspecial(
              montoEfectivo: double.infinity),
          throwsArgumentError);
    });

    test('montos válidos y ausentes (solo un método) pasan', () {
      validarMontosTarifaEspecial(
          montoEfectivo: 1000, montoTransferencia: null);
      validarMontosTarifaEspecial();
    });
  });

  group('DIN2-5-25 · resumenExtracto: anulada tolerante', () {
    test("anulada como '1'/'true' (texto) tampoco suma", () {
      final r = resumenExtracto([
        {'tipo': 'servicio', 'monto': 500.0, 'anulada': '1'},
        {'tipo': 'servicio', 'monto': 700.0, 'anulada': 'true'},
        {'tipo': 'servicio', 'monto': 300.0, 'anulada': 0},
      ]);
      expect(r.total['CUP'], 300);
      expect(r.servicios['CUP'], 300);
    });
  });

  group('DIN2-5-22 · Casa tolerante en la ruta de listas', () {
    test("cuenta_casa como '1' (texto) también rige Casa (0)",
        () {
      final r = precioCobroConEspecial(
        cliente: const {'id': 7, 'cuenta_casa': '1'},
        periodo: 'mensual',
        metodo: 'efectivo',
        precios: const {
          'mensual': 2000.0,
          'menores': 1500.0,
          'transfer': 2500.0,
          'semanal': 600.0,
          'quincenal': 1200.0,
        },
      );
      expect(r.escalon, 'casa');
      expect(r.monto, 0);
    });
  });

  group('DIN2-5-19 · método corrupto en el escalón especial', () {
    test('método no reconocido lanza PrecioNoDisponible, no '
        'cobra el monto de efectivo', () {
      expect(
        () => calcularPrecioCobro(
          periodo: 'mensual',
          metodo: 'tarjeta',
          esCasa: false,
          esMenor: false,
          precios: const {
            'mensual': 2000.0,
            'menores': 1500.0,
            'transfer': 2500.0,
            'semanal': 600.0,
            'quincenal': 1200.0,
          },
          especial: const {
            'periodo': 'mensual',
            'monto_efectivo': 1000.0,
            'monto_transferencia': 1200.0,
          },
          hoyHabana: '2026-12-01',
        ),
        throwsA(isA<PrecioNoDisponible>()),
      );
    });
  });
}
