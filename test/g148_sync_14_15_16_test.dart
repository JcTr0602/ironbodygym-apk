// P-GES-14/15/16 (Gestión 1.48, familia F-SYNC): batería de
// las piezas puras nuevas — descartes por diseño separados
// de los fallos y aviso antes de re-empujar (14), estado
// conjunto de foto con la confirmada mandando y consumo
// uno a uno de llaves del feed (15), partición de lote de
// incidencias por elegibilidad (16).
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/actividad.dart';
import 'package:ironbody_gym/ui/cola.dart';
import 'package:ironbody_gym/ui/confirmacion_cobro.dart';
import 'package:ironbody_gym/modelos/incidencia.dart';

void main() {
  group('P-GES-14 · descartes por diseño (B02-P17/P18)', () {
    test('CAMPO-15 (liquidación del propio dueño) es por diseño', () {
      final op = {
        'estado': 'rechazada',
        'error': 'El propio dueño no genera liquidación',
      };
      expect(opEsDescartePorDiseno(op), isTrue);
    });

    test('descarte definitivo del dueño es por diseño', () {
      final op = {
        'estado': 'rechazada',
        'error': 'Descartada por el dueño: el descarte es definitivo',
      };
      expect(opEsDescartePorDiseno(op), isTrue);
    });

    test('un rechazo ordinario NO es por diseño', () {
      final op = {
        'estado': 'rechazada',
        'error': 'cliente no existe en el servidor',
      };
      expect(opEsDescartePorDiseno(op), isFalse);
    });

    test('por diseño exige estado rechazada', () {
      final op = {
        'estado': 'pendiente',
        'error': 'Descartada por el dueño: el descarte es definitivo',
      };
      expect(opEsDescartePorDiseno(op), isFalse);
    });

    test('avisoNoReenviarOp bloquea el descarte definitivo', () {
      final op = {
        'error': 'Descartada por el dueño: el descarte es definitivo',
      };
      expect(avisoNoReenviarOp(op), isNotNull);
    });

    test('avisoNoReenviarOp bloquea CAMPO-15 y lo dice en llano', () {
      final op = {'error': 'liquidación del propio dueño rechazada'};
      final aviso = avisoNoReenviarOp(op);
      expect(aviso, isNotNull);
      expect(aviso, contains('CAMPO-15'));
    });

    test('avisoNoReenviarOp deja pasar un fallo ordinario', () {
      final op = {'error': 'sin conexión'};
      expect(avisoNoReenviarOp(op), isNull);
    });

    test('liquidar_nomina es op de dinero', () {
      expect(esOpDineroCola('liquidar_nomina'), isTrue);
    });
  });

  group('P-GES-14 · máquina de estados del deshacer (B09-P7)', () {
    test('sin verificar: comprobando', () {
      expect(
        estadoDeshacerConfirmacion(
            verificado: false, estadoOp: null, ventanaViva: true),
        EstadoDeshacerConfirmacion.comprobando,
      );
    });

    test('lectura fallida: sinComprobar', () {
      expect(
        estadoDeshacerConfirmacion(
            verificado: true,
            estadoOp: 'desconocido',
            ventanaViva: true),
        EstadoDeshacerConfirmacion.sinComprobar,
      );
    });

    test('en cola y ventana viva: puede', () {
      expect(
        estadoDeshacerConfirmacion(
            verificado: true,
            estadoOp: 'pendiente',
            ventanaViva: true),
        EstadoDeshacerConfirmacion.puede,
      );
    });

    test('en cola y ventana muerta: vencida (con palabra)', () {
      final e = estadoDeshacerConfirmacion(
          verificado: true, estadoOp: 'error', ventanaViva: false);
      expect(e, EstadoDeshacerConfirmacion.vencida);
      expect(palabraEstadoDeshacer(e), contains('venció'));
    });

    test('fuera de la cola: fueraDeCola', () {
      expect(
        estadoDeshacerConfirmacion(
            verificado: true, estadoOp: null, ventanaViva: true),
        EstadoDeshacerConfirmacion.fueraDeCola,
      );
      expect(
        estadoDeshacerConfirmacion(
            verificado: true,
            estadoOp: 'aplicada',
            ventanaViva: true),
        EstadoDeshacerConfirmacion.fueraDeCola,
      );
    });
  });

  group('P-GES-15 · estado conjunto de foto (B02-P4)', () {
    test('confirmada en servidor manda sobre error de variante', () {
      final g = GrupoFotoCola(
        'op-1',
        [
          {'estado': 'error'},
          {'estado': 'completada'},
        ],
        confirmadaEnServidor: true,
      );
      expect(g.estadoConjunto, 'subida');
    });

    test('sin confirmación, el error de variante sigue mandando', () {
      final g = GrupoFotoCola('op-2', [
        {'estado': 'error'},
        {'estado': 'pendiente'},
      ]);
      expect(g.estadoConjunto, 'error');
    });

    test('subiendo se conserva', () {
      final g = GrupoFotoCola('op-3', [
        {'estado': 'subiendo'},
      ]);
      expect(g.estadoConjunto, 'subiendo');
    });
  });

  group('P-GES-15 · llave fina y consumo uno a uno (B02-P6)', () {
    test('el subtipo distingue dos ops de la misma categoría', () {
      final a = claveEmparejarActividad(
        categoria: 'suplementos',
        clienteId: 5,
        diaHecho: '2026-12-01',
        montoCup: 300,
        montoUsd: 0,
        subtipo: 'venta_suplemento',
      );
      final b = claveEmparejarActividad(
        categoria: 'suplementos',
        clienteId: 5,
        diaHecho: '2026-12-01',
        montoCup: 300,
        montoUsd: 0,
        subtipo: 'anular_venta_suplemento',
      );
      expect(a, isNot(b));
    });

    test('sin subtipo, el formato heredado no cambia', () {
      expect(
        claveEmparejarActividad(
          categoria: 'mensualidades',
          clienteId: 5,
          diaHecho: '2026-11-23',
          montoCup: 0,
          montoUsd: 0,
        ),
        'mensualidades|5|2026-11-23',
      );
    });

    test('una fila del feed consume UNA sola copia', () {
      final restantes = {'k': 1};
      expect(consumirClaveFeed(restantes, 'k'), isTrue);
      expect(consumirClaveFeed(restantes, 'k'), isFalse);
      expect(consumirClaveFeed(restantes, 'otra'), isFalse);
    });

    test('dos filas consumen dos copias', () {
      final restantes = {'k': 2};
      expect(consumirClaveFeed(restantes, 'k'), isTrue);
      expect(consumirClaveFeed(restantes, 'k'), isTrue);
      expect(consumirClaveFeed(restantes, 'k'), isFalse);
    });
  });

  group('P-GES-16 · partición de lote por elegibilidad (B10-P7)', () {
    Incidencia inc(String id, String estado) => Incidencia(
          id: id,
          descripcion: 'Incidencia $id',
          estado: estado,
          creadaPor: 'dueno',
          creadaEn: DateTime(2026, 12, 1),
        );

    test('separa elegibles de inelegibles con motivo', () {
      final p = partirLoteIncidencias(
        [inc('a', 'pendiente'), inc('b', 'resuelta')],
        'en_proceso',
        esDueno: true,
      );
      expect(p.elegibles.map((i) => i.id), ['a']);
      expect(p.inelegibles, hasLength(1));
      expect(p.inelegibles.first.inc.id, 'b');
      expect(p.inelegibles.first.motivo, isNotEmpty);
    });

    test('resolver no es del entrenador: inelegible con motivo de rol', () {
      final p = partirLoteIncidencias(
        [inc('a', 'pendiente')],
        'resuelta',
        esDueno: false,
      );
      expect(p.elegibles, isEmpty);
      expect(p.inelegibles.first.motivo, contains('dueño'));
    });

    test('el dueño sí resuelve en lote', () {
      final p = partirLoteIncidencias(
        [inc('a', 'pendiente')],
        'resuelta',
        esDueno: true,
      );
      expect(p.elegibles, hasLength(1));
      expect(p.inelegibles, isEmpty);
    });
  });
}
