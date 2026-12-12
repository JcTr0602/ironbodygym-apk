/// Gestión 1.49 · Oleada 2 · Fase SEGURAS · Paquetes
/// S-DIN2-2 + S-DIN2-3: evidencia de las piezas puras
/// construidas en esta fase (las de UI/BD se ejercitan en
/// el banco y en las suites dirigidas existentes).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/caja_dia.dart';
import 'package:ironbody_gym/caja_reglas.dart';
import 'package:ironbody_gym/cierre_mes.dart';
import 'package:ironbody_gym/models/pendiente.dart';
import 'package:ironbody_gym/ui/historial_caja.dart';
import 'package:ironbody_gym/ui/recogida.dart';

MovimientoCajaDia _mov({
  String uuid = 'u1',
  String moneda = 'CUP',
  String metodo = 'efectivo',
  double monto = 100,
}) =>
    MovimientoCajaDia(
      tipo: TipoMovimientoCajaDia.pago,
      subtipo: 'pago',
      opUuid: uuid,
      metodo: metodo,
      moneda: moneda,
      monto: monto,
      fecha: '2026-12-10',
      telegramId: 111,
      clienteId: 5,
      descripcion: 'x',
      origen: OrigenMovimientoCajaDia.espejo,
    );

void main() {
  group('DIN2-2-01 · tryFromMap normaliza antes de juzgar', () {
    Map<String, dynamic> base() => {
          'id': 7,
          'tipo': 'mensual',
          'monto': 2000,
          'creada_en': '2026-12-01T10:00:00',
          'moneda': 'CUP',
        };

    test('moneda en minúsculas ya no descarta la fila', () {
      final p = PagoPendiente.tryFromMap(base()..['moneda'] = 'usd');
      expect(p, isNotNull);
      expect(p!.moneda, 'USD');
    });

    test('tipo con espacios/mayúsculas se lee canónico', () {
      final p = PagoPendiente.tryFromMap(base()..['tipo'] = ' Mensual ');
      expect(p, isNotNull);
      expect(p!.tipo, 'mensual');
    });

    test('moneda de verdad desconocida sigue descartando', () {
      expect(PagoPendiente.tryFromMap(base()..['moneda'] = 'EUR'),
          isNull);
    });
  });

  group('DIN2-2-10 · exceso sin aplicar con techo', () {
    test('adelantos que superan la base no inventan dinero en mano',
        () {
      // Recogido 1.000, adelantos 2.000, lista ya en 0:
      // la fórmula cruda afirmaba 2.500 en mano.
      expect(
        excesoRecogidoSinAplicar(
          contribucionLibro: 1000,
          listadoCup: 0,
          arrastreCup: 0,
          adelantos: 2000,
        ),
        1000,
      );
    });

    test('el caso normal no cambia', () {
      expect(
        excesoRecogidoSinAplicar(
          contribucionLibro: 2500,
          listadoCup: 3000,
          arrastreCup: 0,
          adelantos: 1000,
        ),
        500,
      );
    });
  });

  group('DIN2-3-02 · op de cola sin monto congelado', () {
    test('pago_mensual sin monto cae a tarifa vigente', () {
      expect(opDeColaSinMontoCongelado('pago_mensual', {}), isTrue);
      expect(
          opDeColaSinMontoCongelado('pago_mensual', {'monto': 2000}),
          isFalse);
    });

    test('diario manda su total; venta_suplemento no aplica', () {
      expect(opDeColaSinMontoCongelado('pago_diario', {}), isTrue);
      expect(
          opDeColaSinMontoCongelado('pago_diario', {'total': 200}),
          isFalse);
      expect(opDeColaSinMontoCongelado('venta_suplemento', {}),
          isFalse);
    });
  });

  group('DIN2-3-04 · foto con movimientos sin uuid', () {
    test('se detecta para no afirmar la foto como exacta', () {
      final foto = FotoCajaDia(
        fecha: '2026-12-10',
        movimientos: [_mov(uuid: '')],
        fallosPorSeccion: const {},
        opsNoValoradas: 0,
      );
      expect(foto.tieneMovimientosSinUuid, isTrue);
      final foto2 = FotoCajaDia(
        fecha: '2026-12-10',
        movimientos: [_mov(uuid: 'abc')],
        fallosPorSeccion: const {},
        opsNoValoradas: 0,
      );
      expect(foto2.tieneMovimientosSinUuid, isFalse);
    });
  });

  group('DIN2-3-05 · totales con moneda canónica', () {
    test('un «usd» en minúsculas suma a USD, no a CUP', () {
      final t = totalesCajaDia([_mov(moneda: 'usd', monto: 50)]);
      expect(t.efectivoUsd, 50);
      expect(t.efectivoCup, 0);
    });

    test('método desconocido en el espejo es transferencia', () {
      final m = movimientoPagoEspejoCajaDia(
        {
          'id': 1,
          'monto': 2000,
          'metodo': 'tarjeta',
          'fecha': '2026-12-10',
          'telegram_user_id': 111,
        },
        anuladosEnCola: const {},
        casas: const {},
      );
      expect(m, isNotNull);
      expect(m!.metodo, 'transferencia');
    });
  });

  group('DIN2-3-10 · veredictoCobros con pendiente negativo', () {
    test('una sobre-entrega no es «cuadrado»', () {
      expect(
        veredictoCobros(
          pendienteCup: -500,
          pendienteUsd: 0,
          sinAplicarCup: 0,
          sinAplicarUsd: 0,
          fuentesVerificadas: true,
        ),
        VeredictoCobros.pendiente,
      );
    });
  });

  group('DIN2-3-12 · constancia invalidada', () {
    PasoCierreMes paso(bool ok) => PasoCierreMes(
          id: 'arqueo',
          titulo: 'Arqueo',
          detalle: '',
          verificado: ok,
          esManual: false,
        );

    test('cerrado con un paso en rojo = constancia invalidada', () {
      final e = EstadoCierreMes(
        pref: '2026-11',
        pasos: [paso(true), paso(false)],
        cerradoEn: DateTime(2026, 12, 1),
      );
      expect(e.constanciaInvalidada, isTrue);
    });

    test('cerrado con todo verde sigue siendo constancia', () {
      final e = EstadoCierreMes(
        pref: '2026-11',
        pasos: [paso(true)],
        cerradoEn: DateTime(2026, 12, 1),
      );
      expect(e.constanciaInvalidada, isFalse);
    });
  });

  group('DIN2-3-15 · variación grande de precio', () {
    test('un cero de más pide confirmación; un ajuste normal no',
        () {
      expect(variacionPrecioGrande(anterior: 1500, nuevo: 15000),
          isTrue);
      expect(variacionPrecioGrande(anterior: 1500, nuevo: 2000),
          isFalse);
      expect(variacionPrecioGrande(anterior: null, nuevo: 15000),
          isFalse);
      expect(variacionPrecioGrande(anterior: 1500, nuevo: 400),
          isTrue);
    });
  });

  group('DIN2-3-09 · historial: respaldo declarado y registrado_por',
      () {
    test('la fila sin hora marca su clave incierta y el pago '
        'sin telegram_user_id cae a registrado_por', () {
      final cierres = [
        {'fecha': '2026-10-30', 'turno': 'manana', 'telegram_id': 111},
        {'fecha': '2026-10-30', 'turno': 'tarde', 'telegram_id': 111},
      ];
      final keys = clavesDeCierres(cierres);
      final inciertas = <String>{};
      final res = agruparCobradosPorFranja(
        clavesInciertasOut: inciertas,
        paresDia: keys.paresDia,
        claves: keys.claves,
        primerTurno: keys.primerTurno,
        pagos: [
          // Sin hora → respaldo al primer turno (incierto).
          {
            'metodo': 'efectivo',
            'fecha': '2026-10-30',
            'telegram_user_id': 111,
            'monto': 600,
          },
          // Sin telegram_user_id, con registrado_por.
          {
            'metodo': 'efectivo',
            'fecha': '2026-10-30',
            'hora': '15:00',
            'registrado_por': 111,
            'monto': 900,
          },
        ],
        diarios: const [],
        ventasCup: const [],
        ventasUsd: const [],
        ventasServicio: const [],
      );
      expect(res.cup['2026-10-30|manana|111'], 600);
      expect(res.cup['2026-10-30|tarde|111'], 900);
      expect(inciertas, contains('2026-10-30|manana|111'));
      expect(inciertas, isNot(contains('2026-10-30|tarde|111')));
    });
  });
}
