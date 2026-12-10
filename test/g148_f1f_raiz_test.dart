// Gestión 1.48 · Familia E-F1F-RAIZ (F1F-14…F1F-35).
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/avisos_automaticos.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/plantilla_mensaje.dart';
import 'package:ironbody_gym/plus_reportes.dart';
import 'package:ironbody_gym/plus_residual.dart';
import 'package:ironbody_gym/salud_sync.dart';
import 'package:ironbody_gym/servicios.dart';
import 'package:ironbody_gym/tipos_pago.dart';
import 'package:ironbody_gym/turnos_resolucion.dart';

void main() {
  group('F1F-14 triestado del registro de envíos', () {
    test('ok=false ante excepción, ok=true con respuesta válida', () async {
      final roto = await leerRegistroEnviosHoyTriestado(
          puerto: () async => throw Exception('sin red'));
      expect(roto.ok, isFalse);
      expect(roto.registro, isNull);
      final malo = await leerRegistroEnviosHoyTriestado(
          puerto: () async => {'ok': false});
      expect(malo.ok, isFalse);
      final bueno = await leerRegistroEnviosHoyTriestado(
          puerto: () async => {
                'ok': true,
                'resumen': <String, dynamic>{},
                'envios': <dynamic>[],
              });
      expect(bueno.ok, isTrue);
      expect(bueno.registro, isNotNull);
    });
  });

  group('F1F-19 decisión Plus defendida en la cola', () {
    ReportePlus reporte(double monto) => ReportePlus(
          id: '7',
          invitadoId: 'inv-7',
          nombre: 'Invitado 7',
          telefono: '58190000',
          monto: monto,
          referencia: 'REF7',
          banco: '',
          movilOrigen: '',
          creadoEn: null,
        );
    test('monto por defecto 0 no se encola; rechazo sin motivo tampoco',
        () async {
      await expectLater(
          encolarDecisionPlus(LocalDb.instance,
              reporte: reporte(0), confirmar: true, opUuid: 'x1'),
          throwsArgumentError);
      await expectLater(
          encolarDecisionPlus(LocalDb.instance,
              reporte: reporte(1000), confirmar: false, opUuid: 'x2'),
          throwsArgumentError);
    });
  });

  group('F1F-20 frescura y fechas del Plus', () {
    test('avisoFrescura avisa desde las 2 h exactas', () {
      // `ahora` es hora de PARED de La Habana; el sello es
      // un instante UTC (12:30 Habana = 17:30 UTC).
      final ahora = DateTime(2026, 12, 10, 12, 30);
      final instanteAhora = DateTime.utc(2026, 12, 10, 17, 30);
      final sello =
          instanteAhora.subtract(const Duration(hours: 2, minutes: 15));
      expect(
          avisoFrescura(
              ultimoPullIso: sello.toIso8601String(),
              opsPendientes: 0,
              ahora: ahora),
          isNotNull);
      final fresco =
          instanteAhora.subtract(const Duration(hours: 1, minutes: 59));
      expect(
          avisoFrescura(
              ultimoPullIso: fresco.toIso8601String(),
              opsPendientes: 0,
              ahora: ahora),
          isNull);
    });
    test('textoPlusResidual rechaza una fecha imposible', () {
      expect(
          textoPlusResidual(
              activo: true, hasta: '2026-02-31', hoyIso: '2026-02-01'),
          isNull);
      expect(
          textoPlusResidual(
              activo: true, hasta: '2026-03-03', hoyIso: '2026-02-01'),
          contains('03/03/2026'));
    });
  });

  group('F1F-21 fecha vacía en cola cae a creada_ts', () {
    Map<String, dynamic> opVenta(String creada) => {
          'tipo': 'venta_servicio',
          'op_uuid': 'op-1',
          'creada_ts': creada,
          'payload':
              '{"tipo":"dosis_sin_agua","cantidad":1,"fecha":"","precio_unitario":100}',
        };
    test('ventasHoyDesdeCola: la venta de ayer no cuenta hoy', () {
      final ayer = ventasHoyDesdeCola(
        ops: [opVenta('2026-12-09T10:00:00')],
        uuidsEspejo: const {},
        fechaIso: '2026-12-10',
        nombresCliente: const {},
        personas: const {},
      );
      expect(ayer, isEmpty);
      final suDia = ventasHoyDesdeCola(
        ops: [opVenta('2026-12-09T10:00:00')],
        uuidsEspejo: const {},
        fechaIso: '2026-12-09',
        nombresCliente: const {},
        personas: const {},
      );
      expect(suDia, hasLength(1));
      expect(suDia.first['fecha'], '2026-12-09');
    });
  });

  group('F1F-22 reversos deduplicados por venta en el stock', () {
    test('aguaDesde: dos reversos pendientes de la misma venta '
        'restauran una sola vez', () {
      Map<String, dynamic> reverso(String uuid) => {
            'tipo': 'revertir_venta_servicio',
            'op_uuid': uuid,
            'payload': '{"venta_id": 5}',
          };
      final r = aguaDesde(
        movimientosEspejo: const [],
        ventasEspejo: const [
          {'id': 5, 'tipo': 'agua_suelta', 'cantidad': 3},
        ],
        opsPendientes: [reverso('r1'), reverso('r2')],
      );
      expect(r.saldo, 3);
    });
  });

  group('F1F-23 nómina sin casts que tumben la foto', () {
    test('reverso con cliente_id en texto no lanza y parsea', () {
      final filas = filasNominaDesdeCola(
        ventasEspejo: const [
          {
            'id': 5,
            'op_uuid': 'v5',
            'tipo': 'dosis_sin_agua',
            'cantidad': 1,
            'precio_unitario': 100,
            'cliente_id': '42',
          },
        ],
        ops: const [
          {
            'tipo': 'revertir_venta_servicio',
            'op_uuid': 'r1',
            'creada_ts': '2026-12-10T09:00:00',
            'payload': '{"venta_id": 5}',
          },
        ],
      );
      expect(filas, hasLength(1));
      expect(filas.first['cliente_id'], 42);
    });
  });

  group('F1F-24 detalle de Servicios', () {
    test('el buscador del historial encuentra sin tildes', () {
      final e = {
        'kind': 'venta',
        'tipo': 'dosis_sin_agua',
        'cliente': 'Peña',
        'registradoPor': 'duany',
      };
      expect(coincideBusquedaHistorialServicio(e, 'pena', ''), isTrue);
      expect(coincideBusquedaHistorialServicio(e, 'racion', ''), isTrue);
      expect(coincideBusquedaHistorialServicio(e, 'xyz', ''), isFalse);
    });
  });

  group('F1F-25 server_seq sin leer no compone verde', () {
    test('semaforoTabla con sinLeer jamás da verde', () {
      final s = semaforoTabla(
        hayError: false,
        corruptas: 0,
        divergente: false,
        ausente: false,
        sinPermiso: false,
        sinVerificar: false,
        watermark: 10,
        serverSeq: 0,
        filas: 25,
        sinLeer: true,
      );
      expect(s, SemaforoTabla.sinLeer);
    });
  });

  group('F1F-28 flags tolerantes de tipos de pago', () {
    test('activo 0 / "false" desactivan; solo_menores 1 marca', () {
      final inactivo = TipoPago.desdeJson({
        'id': 'mensual',
        'nombre': 'Mensualidad',
        'monto': 4000,
        'dias': 30,
        'activo': 0,
      });
      expect(inactivo.activo, isFalse);
      final deMenores = TipoPago.desdeJson({
        'id': 'menores',
        'nombre': 'Menores',
        'monto': 3000,
        'dias': 30,
        'activo': 'true',
        'solo_menores': 1,
      });
      expect(deMenores.activo, isTrue);
      expect(deMenores.soloMenores, isTrue);
    });
  });

  group('F1F-29 sin mensual, sin preselección', () {
    const oferta = TipoPago(
        id: 'oferta50', nombre: 'Oferta 50 %', monto: 2000, dias: 30);
    const semanal =
        TipoPago(id: 'semanal', nombre: 'Semana', monto: 1000, dias: 7);
    const mensual = TipoPago(
        id: 'mensual', nombre: 'Mensualidad', monto: 4000, dias: 30);
    test('adulto sin mensual no preselecciona nada (ni la oferta)',
        () {
      expect(tipoInicialPago([oferta, semanal], menor: false), isNull);
      expect(tipoInicialPago([semanal, oferta], menor: false), isNull);
    });
    test('adulto con mensual abre en mensual', () {
      expect(
          tipoInicialPago([oferta, mensual], menor: false)?.id, 'mensual');
    });
  });

  group('F1F-32 token único de franja', () {
    test('ma / mañana / manana son la misma franja; noche no es mañana',
        () {
      expect(tokenFranjaTurno('ma'), 'manana');
      expect(tokenFranjaTurno('mañana'), 'manana');
      expect(tokenFranjaTurno('tarde'), 'tarde');
      expect(tokenFranjaTurno('noche'), 'noche');
    });
    test('cierre con token corto corresponde a apertura con mañana', () {
      expect(
          cierreCorrespondeApertura(
            {
              'fecha': '2026-12-10',
              'turno': 'ma',
              'entrenador_nombre': 'Gabriel'
            },
            {
              'fecha_turno': '2026-12-10T06:00:00',
              'turno': 'mañana',
              'entrenador_nombre': 'Gabriel'
            },
          ),
          isTrue);
    });
    test('hayCierreFranja normaliza el día con hora', () {
      expect(
          hayCierreFranja([
            {'fecha': '2026-12-10T13:00:00', 'turno': 'ma'}
          ], '2026-12-10', 'manana'),
          isTrue);
    });
  });
}
