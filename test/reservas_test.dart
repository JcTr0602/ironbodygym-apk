// Reservas v2 — bandeja de Gestión: agrupación, orden, joins
// con los espejos y bloqueo por op encolada (helpers puros de
// lib/ui/reservas.dart).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/reservas.dart';

Map<String, dynamic> _reserva(
  int id, {
  int cliente = 7,
  int suplemento = 3,
  int cantidad = 1,
  double precio = 3000,
  String estado = 'solicitada',
  String creada = '2026-10-21T10:00:00-04:00',
  String? expira,
  String? nota,
  String? monedaReserva,
  String? suplementoNombre,
}) =>
    {
      'id': id,
      'cliente_id': cliente,
      'suplemento_id': suplemento,
      'cantidad': cantidad,
      'precio_unitario': precio,
      'estado': estado,
      'creada_ts': creada,
      'expira_en': expira,
      'nota_resolucion': nota,
      if (monedaReserva != null) 'moneda': monedaReserva,
      if (suplementoNombre != null)
        'suplemento_nombre': suplementoNombre,
    };

final _clientes = [
  {'id': 7, 'nombre': 'Ana'},
  {'id': 8, 'nombre': 'Luis'},
];
final _suplementos = [
  {'id': 3, 'nombre': 'Creatina', 'precio_oficial': 3200.0},
];

void main() {
  group('construirBandeja', () {
    test('agrupa por estado y resuelve nombres y precio vigente', () {
      final b = construirBandeja([
        _reserva(1),
        _reserva(2, estado: 'reservada', expira: '2026-10-24T10:00:00-04:00'),
        _reserva(3, estado: 'pagada'),
      ], _clientes, _suplementos);
      expect(b.solicitadas.map((r) => r.id), [1]);
      expect(b.reservadas.map((r) => r.id), [2]);
      expect(b.historial.map((r) => r.id), [3]);
      final r = b.solicitadas.single;
      expect(r.clienteNombre, 'Ana');
      expect(r.suplementoNombre, 'Creatina');
      expect(r.precioVigente, 3200.0);
      expect(r.totalFoto, 3000.0);
      expect(r.diferenciaTotal, 200.0);
    });

    test('sin joins: nombres de respaldo y diferencia nula', () {
      final b = construirBandeja(
          [_reserva(9, cliente: 99, suplemento: 88)], [], []);
      final r = b.solicitadas.single;
      // G06-4 (familia): genéricos sin id crudo a pantalla.
      expect(r.clienteNombre, 'Cliente sin nombre');
      expect(r.suplementoNombre, 'Suplemento sin nombre');
      expect(r.precioVigente, isNull);
      expect(r.diferenciaTotal, isNull);
    });

    test('moneda vigente = snapshot: diferencia numérica válida '
        'y sin aviso', () {
      final b = construirBandeja([
        _reserva(1, precio: 40, monedaReserva: 'USD'),
      ], _clientes, [
        {
          'id': 3,
          'nombre': 'Creatina',
          'precio_oficial': 45.0,
          'moneda': 'USD',
        },
      ]);
      final r = b.solicitadas.single;
      expect(r.moneda, 'USD');
      expect(r.monedaVigente, 'USD');
      expect(r.diferenciaTotal, 5.0);
      expect(avisoMonedaReserva(r), isNull);
    });

    test('moneda del catálogo distinta al snapshot: sin diferencia '
        'numérica y con aviso de cobro al reservar', () {
      final b = construirBandeja([
        _reserva(1, precio: 3000), // snapshot CUP (sin clave moneda)
      ], _clientes, [
        {
          'id': 3,
          'nombre': 'Creatina',
          'precio_oficial': 45.0,
          'moneda': 'USD',
        },
      ]);
      final r = b.solicitadas.single;
      expect(r.moneda, 'CUP');
      expect(r.monedaVigente, 'USD');
      expect(r.diferenciaTotal, isNull);
      final aviso = avisoMonedaReserva(r);
      expect(aviso, isNotNull);
      expect(aviso, contains('Precio hoy'));
      expect(aviso, contains('USD'));
      expect(aviso, contains('Se cobra el precio al reservar'));
      expect(aviso, contains('CUP'));
    });

    test('sin suplemento en el espejo: monedaVigente cae a la '
        'del snapshot', () {
      final b = construirBandeja(
          [_reserva(9, suplemento: 88, monedaReserva: 'USD')],
          [],
          []);
      final r = b.solicitadas.single;
      expect(r.moneda, 'USD');
      expect(r.monedaVigente, 'USD');
      expect(avisoMonedaReserva(r), isNull);
    });

    test('solicitadas FIFO; reservadas por vencimiento; historial reciente', () {
      final b = construirBandeja([
        _reserva(2, creada: '2026-10-21T11:00:00-04:00'),
        _reserva(1, creada: '2026-10-21T09:00:00-04:00'),
        _reserva(3,
            estado: 'reservada',
            creada: '2026-10-20T09:00:00-04:00',
            expira: '2026-10-25T09:00:00-04:00'),
        _reserva(4,
            estado: 'reservada',
            creada: '2026-10-20T08:00:00-04:00',
            expira: '2026-10-23T09:00:00-04:00'),
        _reserva(5, estado: 'cancelada', creada: '2026-10-19T09:00:00-04:00'),
        _reserva(6, estado: 'expirada', creada: '2026-10-21T08:00:00-04:00'),
      ], _clientes, _suplementos);
      expect(b.solicitadas.map((r) => r.id), [1, 2]);
      expect(b.reservadas.map((r) => r.id), [4, 3]);
      expect(b.historial.map((r) => r.id), [6, 5]);
    });
  });

  group('construirBandeja · VIT-IMPL-7 (foto y producto eliminado)', () {
    test('sin suplemento en el espejo: nombre = foto de la '
        'reserva y suplementoEnEspejo = false', () {
      final b = construirBandeja([
        _reserva(9,
            suplemento: 88, suplementoNombre: 'Proteína X 2 lb'),
      ], _clientes, _suplementos);
      final r = b.solicitadas.single;
      expect(r.suplementoNombre, 'Proteína X 2 lb');
      expect(r.suplementoEnEspejo, isFalse);
      expect(r.precioVigente, isNull);
    });

    test('con suplemento en el espejo: manda el nombre vivo '
        'y suplementoEnEspejo = true', () {
      final b = construirBandeja([
        _reserva(1, suplementoNombre: 'Nombre viejo'),
      ], _clientes, _suplementos);
      final r = b.solicitadas.single;
      expect(r.suplementoNombre, 'Creatina');
      expect(r.suplementoEnEspejo, isTrue);
    });

    test('sin espejo y sin foto: genérico de la casa', () {
      final b = construirBandeja(
          [_reserva(9, suplemento: 88)], _clientes, []);
      final r = b.solicitadas.single;
      expect(r.suplementoNombre, 'Suplemento sin nombre');
      expect(r.suplementoEnEspejo, isFalse);
    });

    test('VIT-NEON-ADJ: nombre VACÍO en el espejo cae a la '
        'foto; foto vacía cae al genérico', () {
      final suplVacio = [
        {..._suplementos.first, 'nombre': ''},
      ];
      final b = construirBandeja([
        _reserva(1, suplementoNombre: 'Foto Guardada'),
      ], _clientes, suplVacio);
      expect(b.solicitadas.single.suplementoNombre, 'Foto Guardada');
      final b2 = construirBandeja([
        _reserva(1, suplementoNombre: ''),
      ], _clientes, suplVacio);
      expect(b2.solicitadas.single.suplementoNombre,
          'Suplemento sin nombre');
    });
  });

  group('confirmacionesRechazadas · VIT-IMPL-6', () {
    Map<String, dynamic> opConfirmar(
      int rid, {
      String estado = 'rechazada',
      String? resultado,
      String? error,
      String tipo = 'confirmar_reserva',
    }) =>
        {
          'tipo': tipo,
          'estado': estado,
          'payload': jsonEncode({'reserva_id': rid}),
          if (resultado != null) 'resultado_servidor': resultado,
          if (error != null) 'error': error,
        };

    test('rechazada por stock: motivo legible, sin código crudo', () {
      final m = confirmacionesRechazadas([
        opConfirmar(5,
            resultado: jsonEncode(
                {'ok': false, 'error': 'STOCK_INSUFICIENTE'})),
      ]);
      expect(m, {5: 'Sin stock al confirmar'});
    });

    test('la más reciente manda; aplicadas y otros tipos no '
        'cuentan', () {
      final m = confirmacionesRechazadas([
        opConfirmar(5,
            resultado: jsonEncode({'error': 'STOCK_INSUFICIENTE'})),
        opConfirmar(5,
            resultado: jsonEncode({'error': 'RESERVA_EXPIRADA'})),
        opConfirmar(6, estado: 'aplicada'),
        opConfirmar(7, tipo: 'cobrar_reserva'),
        opConfirmar(8, estado: 'pendiente'),
      ]);
      expect(m, {5: 'La solicitud venció antes de confirmarse'});
    });

    test('sin resultado legible: error de la cola o genérico '
        'honesto', () {
      final m = confirmacionesRechazadas([
        opConfirmar(5, resultado: 'no-es-json', error: 'timeout'),
        opConfirmar(6),
      ]);
      expect(m[5], 'timeout');
      expect(m[6], 'La confirmación no se pudo aplicar');
    });

    test('payload ilegible: no inventa motivo', () {
      final m = confirmacionesRechazadas([
        {
          'tipo': 'confirmar_reserva',
          'estado': 'rechazada',
          'payload': 'no-es-json',
        },
      ]);
      expect(m, isEmpty);
    });

    test('VIT-NEON-ADJ: sin resultado_servidor, el código '
        'del error de la cola se traduce (no llega crudo)',
        () {
      final m = confirmacionesRechazadas([
        opConfirmar(5, error: 'STOCK_INSUFICIENTE'),
        opConfirmar(6, error: 'RESERVA_EXPIRADA'),
      ]);
      expect(m[5], 'Sin stock al confirmar');
      expect(m[6], 'La solicitud venció antes de confirmarse');
    });

    test('VIT-NEON-ADJ: resultado compuesto «CODIGO: '
        'detalle» se traduce por la cabeza', () {
      final m = confirmacionesRechazadas([
        opConfirmar(5,
            resultado: jsonEncode(
                {'error': 'STOCK_INSUFICIENTE: sin unidades'})),
      ]);
      expect(m[5], 'Sin stock al confirmar');
    });

    test('VIT-NEON-ADJ: un código DESCONOCIDO jamás se '
        'pinta crudo: cae al genérico', () {
      final m = confirmacionesRechazadas([
        opConfirmar(5, error: 'CODIGO_RARO_123'),
        opConfirmar(6,
            resultado: jsonEncode({'error': 'OTRO_CODIGO'}),
            error: 'OTRO_CODIGO'),
      ]);
      expect(m[5], 'La confirmación no se pudo aplicar');
      expect(m[6], 'La confirmación no se pudo aplicar');
    });

    test('VIT-NEON-ADJ: codigosConfirmacionRechazada '
        'extrae el código tipado de la última rechazada',
        () {
      final c = codigosConfirmacionRechazada([
        opConfirmar(5,
            resultado: jsonEncode({'error': 'RESERVA_EXPIRADA'})),
        opConfirmar(5, error: 'STOCK_INSUFICIENTE'),
        opConfirmar(6, estado: 'aplicada'),
      ]);
      expect(c, {5: 'STOCK_INSUFICIENTE'});
    });
  });

  group('reservasConOpPendiente', () {
    test('extrae los ids de las ops de reserva encoladas', () {
      final ops = [
        {
          'tipo': 'cobrar_reserva',
          'payload': jsonEncode({'reserva_id': 5, 'metodo': 'efectivo'}),
        },
        {
          'tipo': 'pago_mensual',
          'payload': jsonEncode({'cliente_id': 7}),
        },
        {
          'tipo': 'confirmar_reserva',
          'payload': jsonEncode({'reserva_id': 6}),
        },
        {
          'tipo': 'cancelar_reserva',
          'payload': 'no-es-json',
        },
      ];
      expect(reservasConOpPendiente(ops), {5, 6});
    });
  });

  group('textoVenceEn', () {
    final ahora = DateTime.parse('2026-10-21T10:00:00-04:00');
    test('días y horas', () {
      expect(textoVenceEn('2026-10-23T13:00:00-04:00', ahora),
          'Vence en 2 d 3 h');
    });
    test('solo horas / minutos', () {
      expect(textoVenceEn('2026-10-21T15:00:00-04:00', ahora),
          'Vence en 5 h');
      expect(textoVenceEn('2026-10-21T10:30:00-04:00', ahora),
          'Vence en 30 min');
    });
    test('vencida o sin fecha', () {
      expect(textoVenceEn('2026-10-21T09:00:00-04:00', ahora),
          'Vencida — se libera sola');
      expect(textoVenceEn(null, ahora), '');
      expect(textoVenceEn('basura', ahora), '');
    });
  });
}
