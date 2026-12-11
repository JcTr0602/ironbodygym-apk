/// 1.49 · Oleada 2 · ALTA-A10b: equivalencias de las
/// optimizaciones SEGURAS del paquete — la salida debe
/// ser IDÉNTICA a la del mecanismo anterior.
import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/ui/auditoria_silenciosa.dart'
    show turnosCortosDeEspejos;
import 'package:ironbody_gym/ui/exportar_excel.dart'
    show
        csvBasicosExportacion,
        csvDeExportacion,
        filasSuplementos,
        filasVentasMes,
        pagoExportable;

Map<String, dynamic> _apertura({
  String? turnoId,
  String fecha = '2026-11-20',
  String turno = 'mañana',
  int telegram = 222,
  String nombre = 'Gabriel',
  String hora = '2026-11-20T08:00:00-05:00',
}) =>
    {
      if (turnoId != null) 'turno_id': turnoId,
      'fecha_turno': fecha,
      'turno': turno,
      'telegram_id': telegram,
      'entrenador_nombre': nombre,
      'hora_apertura': hora,
    };

Map<String, dynamic> _cierre({
  String? turnoId,
  String fecha = '2026-11-20',
  String turno = 'mañana',
  int telegram = 222,
  String nombre = 'Gabriel',
  String hora = '2026-11-20T08:10:00-05:00',
}) =>
    {
      if (turnoId != null) 'turno_id': turnoId,
      'fecha': fecha,
      'turno': turno,
      'telegram_id': telegram,
      'entrenador_nombre': nombre,
      'hora_cierre': hora,
    };

void main() {
  group('A10-01·n · turnosCortosDeEspejos con índices', () {
    test('apertura SIN turno_id casa con cierre CON turno_id por '
        'el fallback día+franja+telegram', () {
      final cortos = turnosCortosDeEspejos(
        aperturas: [_apertura()],
        cierres: [_cierre(turnoId: 'x1')],
        umbralMin: 30,
      );
      expect(cortos, hasLength(1));
      expect(cortos.single['minutos'], 10);
    });

    test('apertura CON turno_id casa con cierre SIN turno_id por '
        'el fallback', () {
      final cortos = turnosCortosDeEspejos(
        aperturas: [_apertura(turnoId: 't1')],
        cierres: [_cierre()],
        umbralMin: 30,
      );
      expect(cortos, hasLength(1));
    });

    test('turno_id distinto NO casa aunque coincidan día, franja '
        'y telegram', () {
      final cortos = turnosCortosDeEspejos(
        aperturas: [_apertura(turnoId: 't1')],
        cierres: [_cierre(turnoId: 't2')],
        umbralMin: 30,
      );
      expect(cortos, isEmpty);
    });

    test('el primer cierre correspondiente con hora ilegible se '
        'salta y manda el siguiente', () {
      final cortos = turnosCortosDeEspejos(
        aperturas: [_apertura(turnoId: 't1')],
        cierres: [
          _cierre(turnoId: 't1', hora: ''),
          _cierre(turnoId: 't1', hora: '2026-11-20T08:05:00-05:00'),
        ],
        umbralMin: 30,
      );
      expect(cortos, hasLength(1));
      expect(cortos.single['minutos'], 5);
    });

    test('el primer cierre válido manda: si no es corto, el '
        'segundo (corto) no se mira', () {
      final cortos = turnosCortosDeEspejos(
        aperturas: [_apertura(turnoId: 't1')],
        cierres: [
          _cierre(turnoId: 't1', hora: '2026-11-20T10:00:00-05:00'),
          _cierre(turnoId: 't1', hora: '2026-11-20T08:05:00-05:00'),
        ],
        umbralMin: 30,
      );
      expect(cortos, isEmpty);
    });

    test('otro día u otra franja no casa por el fallback', () {
      final cortos = turnosCortosDeEspejos(
        aperturas: [_apertura()],
        cierres: [
          _cierre(fecha: '2026-11-21'),
          _cierre(turno: 'tarde'),
        ],
        umbralMin: 30,
      );
      expect(cortos, isEmpty);
    });
  });

  group('A10-05·o · csvBasicosExportacion = composición directa', () {
    final clientes = <Map<String, dynamic>>[
      {'id': 1, 'nombre': 'Ana', 'carnet': 'CI1', 'telefono': '555',
        'estado': 'activo', 'pagado_hasta': '2026-12-31'},
      {'id': 2, 'nombre': 'Protegido', 'protegido': 1,
        'estado': 'activo'},
      {'id': 3, 'nombre': 'Baja', 'estado': 'eliminado'},
    ];
    final pagosMes = <Map<String, dynamic>>[
      {'fecha': '2026-12-05', 'cliente_id': 1, 'monto': 2500,
        'metodo': 'efectivo'},
      {'fecha': '2026-12-06', 'cliente_id': 2, 'monto': 2500,
        'metodo': 'efectivo'},
      {'fecha': '2026-12-07', 'cliente_id': 1, 'monto': 100,
        'metodo': 'cortesia'},
    ];
    final ventas = <Map<String, dynamic>>[
      {'fecha': '2026-12-05', 'suplemento_id': 9, 'cantidad': 2,
        'total': 1000, 'moneda': 'CUP', 'cliente_id': 1,
        'comprador_nombre': 'Ana', 'vendedor_nombre': 'Duany',
        'registrado_por_nombre': 'Duany'},
      {'fecha': '2026-11-05', 'suplemento_id': 9, 'cantidad': 1,
        'total': 500, 'moneda': 'CUP', 'cliente_id': 1},
    ];
    final suplementos = <Map<String, dynamic>>[
      {'id': 9, 'nombre': 'Proteína', 'categoria_id': 4,
        'precio_oficial': 500, 'stock': 7},
    ];
    const nombreCat = {4: 'Polvos'};

    test('las cuatro hojas salen idénticas a armarlas a mano', () {
      final r = csvBasicosExportacion((
        clientes: clientes,
        pagosMes: pagosMes,
        protegidos: {2},
        casas: <int>{},
        anuladosCola: <int>{},
        ventas: ventas,
        suplementos: suplementos,
        nombreCat: nombreCat,
        pref: '2026-12',
      ));
      final esperadoClientes = csvDeExportacion(
        ['nombre', 'carnet', 'telefono', 'estado', 'pagado_hasta'],
        [
          ['Ana', 'CI1', '555', 'activo', '2026-12-31'],
        ],
      );
      expect(r.clientes, esperadoClientes);
      final nombreCliente = {1: 'Ana', 2: 'Protegido', 3: 'Baja'};
      final esperadoPagos = csvDeExportacion(
        ['fecha', 'cliente', 'monto', 'metodo'],
        [
          for (final p in pagosMes)
            if (p['cliente_id'] != 2 &&
                pagoExportable(p, <int>{}, <int>{}))
              [
                '${p['fecha']}',
                nombreCliente[p['cliente_id']] ?? '',
                '${p['monto']}',
                '${p['metodo']}',
              ]
        ],
      );
      expect(r.pagos, esperadoPagos);
      expect(
          r.ventas,
          csvDeExportacion(
            ['fecha', 'producto', 'cantidad', 'monto', 'moneda',
              'comprador', 'vendedor'],
            filasVentasMes(ventas, const {9: 'Proteína'}, '2026-12',
                {2}),
          ));
      expect(
          r.suplementos,
          csvDeExportacion(
            ['nombre', 'categoria', 'precio_oficial', 'stock'],
            filasSuplementos(suplementos, nombreCat),
          ));
      // La venta de noviembre no viaja en la hoja de diciembre.
      expect(r.ventas.split('\n').length, 3); // cabecera + 1 + fin
    });
  });
}
