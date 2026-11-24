/// Correcciones del veredicto de Argón M3A (Servicios, 1.39)
/// — cazadores de los helpers PUROS que nacen con la
/// corrección (adjudicación en
/// cola-123/gestion/139_argon_servicios/ADJUDICACION_M3A.md).
/// Contra la base no compilan (los helpers no existen): es el
/// rojo de esta batería; con la corrección, todo verde.
///
///  03c · precioBotonVentaServicio: primer método ACTIVO con
///        precio > 0 (no el primer activo a secas).
///  04  · comisionMostradaVentaMultiple: el entrenador ve SU
///        comisión en el resumen, no un 0 falso.
///  07a · ventasParaFranjaDelDia: la franja «Hoy» no suma
///        ventas de protegidos cuando mira el entrenador.
///  07b · ventasHoyDesdeCola con tidSesion (paridad S-4): la
///        venta offline sin telegram_id en la op no
///        desaparece de «Ventas de hoy».
///  08  · pareceDuplicadaVentaSimple/Multiple: el Consumo
///        Casa del dueño SÍ avisa al repetirse, y entre dosis
///        no se exige igualdad exacta de cantidad.
///  10a · solicitudesRellenoAtendidasEnCola: lo atendido se
///        deriva de la cola viva (reponer_pomo), no de la
///        memoria de la pantalla.
///  10b · pomoSeleccionadoEntre: una selección cuyo pomo se
///        desactivó se recalcula al pomo por defecto.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque3.dart';
import 'package:ironbody_gym/servicios.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/servicios.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('M3A-03c · precioBotonVentaServicio', () {
    test('agua: efectivo activo en 0 y transferencia en 400 '
        '→ el botón enseña 400 y queda habilitado', () {
      final aj = <String, dynamic>{
        'servicio_precios_metodo': {
          'agua': {
            'efectivo': 0,
            'transferencia': 400,
            'activo_efectivo': true,
            'activo_transferencia': true,
          },
        },
      };
      expect(precioBotonVentaServicio(aj, 'agua_suelta'), 400,
          reason: 'antes precioDe resolvía el primer método '
              'activo (efectivo, 0) y el botón moría en '
              '«Precio sin fijar» siendo vendible');
    });

    test('ambos métodos apagados → 0 (botón apagado)', () {
      final aj = <String, dynamic>{
        'servicio_precios_metodo': {
          'racion': {
            'efectivo': 600,
            'transferencia': 800,
            'activo_efectivo': false,
            'activo_transferencia': false,
          },
        },
      };
      expect(precioBotonVentaServicio(aj, 'dosis_sin_agua'), 0,
          reason: 'antes caía al legacy de efectivo (600) y '
              'el botón se habilitaba para rebotar al tocarlo');
    });

    test('caso normal: efectivo activo con precio manda', () {
      expect(precioBotonVentaServicio(const {}, 'dosis_sin_agua'),
          600);
      expect(precioBotonVentaServicio(const {}, 'agua_suelta'), 0);
    });
  });

  group('M3A-04 · comisionMostradaVentaMultiple', () {
    test('el entrenador ve SU comisión (50), no 0', () {
      expect(
          comisionMostradaVentaMultiple(
            esDueno: false,
            vendedorSel: 222222,
            miTid: 222222,
            esCasa: false,
            comisionBase: 50,
          ),
          50,
          reason: 'vendedorSel == miTid también en el '
              'entrenador: sin mirar _esDueno el resumen '
              'pintaba «Comisión: 0 CUP» y al cobrar eran 50');
    });

    test('dueño a su nombre → 0; dueño a nombre de otro → '
        'la base; Casa → 0', () {
      expect(
          comisionMostradaVentaMultiple(
            esDueno: true,
            vendedorSel: 111,
            miTid: 111,
            esCasa: false,
            comisionBase: 50,
          ),
          0);
      expect(
          comisionMostradaVentaMultiple(
            esDueno: true,
            vendedorSel: 222222,
            miTid: 111,
            esCasa: false,
            comisionBase: 50,
          ),
          50);
      expect(
          comisionMostradaVentaMultiple(
            esDueno: true,
            vendedorSel: 222222,
            miTid: 111,
            esCasa: true,
            comisionBase: 50,
          ),
          0);
    });
  });

  group('M3A-07a · ventasParaFranjaDelDia', () {
    final ventas = <Map<String, dynamic>>[
      {
        'cliente_id': 5,
        'tipo': 'dosis_con_agua',
        'cantidad': 1,
        'precio_unitario': 900,
        'metodo': 'efectivo',
      },
      {
        'cliente_id': 6,
        'tipo': 'agua_suelta',
        'cantidad': 1,
        'precio_unitario': 200,
        'metodo': 'efectivo',
      },
    ];

    test('el entrenador NO suma la venta protegida en la '
        'franja', () {
      final visibles = ventasParaFranjaDelDia(ventas,
          esDueno: false, protegidosIds: {5});
      expect(visibles, hasLength(1));
      final (_, efectivo, _) = resumenFranjaDelDia(visibles);
      expect(efectivo, 200,
          reason: 'la fila sale con candado pero el total de '
              'la franja filtraba los 900 de la protegida');
    });

    test('el dueño suma todo', () {
      final visibles = ventasParaFranjaDelDia(ventas,
          esDueno: true, protegidosIds: {5});
      final (_, efectivo, _) = resumenFranjaDelDia(visibles);
      expect(efectivo, 1100);
    });
  });

  group('M3A-07b · ventasHoyDesdeCola con tidSesion', () {
    test('op de agua sin telegram_id: el autor cae a la '
        'sesión y la venta se ve', () {
      final hoy = hoyHabanaIso();
      final out = ventasHoyDesdeCola(
        ops: [
          {
            'tipo': 'venta_servicio',
            'op_uuid': 'op-agua-sin-autor',
            'telegram_id': null,
            'payload': jsonEncode({
              'tipo': 'agua_suelta',
              'cantidad': 1,
              'precio_unitario': 300,
              'metodo': 'efectivo',
              'fecha': hoy,
            }),
          },
        ],
        uuidsEspejo: const {},
        fechaIso: hoy,
        nombresCliente: const {},
        personas: const {222222: 'Gabriel'},
        tidSesion: 222222,
      );
      expect(out, hasLength(1));
      expect(out.single['vendedor_id'], 222222,
          reason: 'sin el fallback S-4, autor null → la fila '
              'no satisface visibleParaMi y la venta offline '
              'desaparece hasta sincronizar');
      expect(out.single['registrado_por'], 222222);
    });

    test('con telegram_id en la op, ese manda sobre la '
        'sesión', () {
      final hoy = hoyHabanaIso();
      final out = ventasHoyDesdeCola(
        ops: [
          {
            'tipo': 'venta_servicio',
            'op_uuid': 'op-con-autor',
            'telegram_id': 111,
            'payload': jsonEncode({
              'tipo': 'agua_suelta',
              'cantidad': 1,
              'precio_unitario': 300,
              'metodo': 'efectivo',
              'fecha': hoy,
            }),
          },
        ],
        uuidsEspejo: const {},
        fechaIso: hoy,
        nombresCliente: const {},
        personas: const {},
        tidSesion: 222222,
      );
      expect(out.single['registrado_por'], 111);
    });
  });

  group('M3A-08 · matching de duplicados', () {
    test('simple: el Consumo Casa del dueño repetido SÍ '
        'parece duplicado', () {
      final p = <String, dynamic>{
        'tipo': 'dosis_sin_agua',
        'cantidad': 1,
        'casa': true,
        'beneficiario': 'dueno',
      };
      expect(
          pareceDuplicadaVentaSimple(p,
              tipo: 'dosis_sin_agua',
              cantidad: 1,
              clienteId: null,
              casa: true),
          isTrue,
          reason: 'sin cliente la rama de casa era '
              'inalcanzable: el doble registro del consumo '
              'propio nunca avisaba');
    });

    test('simple: dosis de 3 tras una múltiple mixta previa '
        '(parciales 1+2) SÍ parece duplicada', () {
      final parcial = <String, dynamic>{
        'tipo': 'dosis_con_agua',
        'cantidad': 2,
        'cliente_id': 5,
      };
      expect(
          pareceDuplicadaVentaSimple(parcial,
              tipo: 'dosis_sin_agua',
              cantidad: 3,
              clienteId: 5,
              casa: false),
          isTrue,
          reason: 'la igualdad exacta de cantidad dejaba '
              'pasar el duplicado contra ops parciales');
    });

    test('simple: sin cliente y sin Casa NO avisa (comercio '
        'normal)', () {
      final p = <String, dynamic>{
        'tipo': 'dosis_sin_agua',
        'cantidad': 1,
      };
      expect(
          pareceDuplicadaVentaSimple(p,
              tipo: 'dosis_sin_agua',
              cantidad: 1,
              clienteId: null,
              casa: false),
          isFalse);
    });

    test('simple: otro cliente u otro tipo NO avisa', () {
      final p = <String, dynamic>{
        'tipo': 'dosis_sin_agua',
        'cantidad': 1,
        'cliente_id': 9,
      };
      expect(
          pareceDuplicadaVentaSimple(p,
              tipo: 'dosis_sin_agua',
              cantidad: 1,
              clienteId: 5,
              casa: false),
          isFalse);
      expect(
          pareceDuplicadaVentaSimple(p,
              tipo: 'agua_suelta',
              cantidad: 1,
              clienteId: 9,
              casa: false),
          isFalse);
    });

    test('múltiple: el Consumo Casa repetido SÍ parece '
        'duplicado; sin cliente y sin Casa, no', () {
      final casa = <String, dynamic>{
        'tipo': 'dosis_sin_agua',
        'casa': true,
        'beneficiario': 'dueno',
      };
      expect(
          pareceDuplicadaVentaMultiple(casa,
              clienteId: null, casa: true),
          isTrue);
      final sinCliente = <String, dynamic>{
        'tipo': 'dosis_sin_agua',
      };
      expect(
          pareceDuplicadaVentaMultiple(sinCliente,
              clienteId: null, casa: false),
          isFalse);
      final deOtro = <String, dynamic>{
        'tipo': 'dosis_con_agua',
        'cliente_id': 9,
      };
      expect(
          pareceDuplicadaVentaMultiple(deOtro,
              clienteId: 5, casa: false),
          isFalse);
    });
  });

  group('M3A-10a · solicitudesRellenoAtendidasEnCola', () {
    const solicitud = SolicitudRelleno(
      id: 'sol-1',
      estado: 'pendiente',
      entrenadorTelegramId: 222222,
      suplementoId: 7,
      creadoEn: '2026-11-07T10:00:00',
    );
    final pomos = <Map<String, dynamic>>[
      {
        'id': 20,
        'titular_telegram_id': 222222,
        'suplemento_id': 7,
        'es_principal': 0,
      },
      {
        'id': 21,
        'titular_telegram_id': 111111,
        'suplemento_id': 7,
        'es_principal': 0,
      },
    ];

    Map<String, dynamic> opRelleno(int destino, String ts) => {
          'tipo': 'reponer_pomo',
          'estado': 'pendiente',
          'op_uuid': 'op-r-$destino',
          'creada_ts': ts,
          'payload': jsonEncode({
            'pomo_destino_id': destino,
            'suplemento_id': 7,
            'dosis': 5,
          }),
        };

    test('relleno encolado DESPUÉS de la solicitud → '
        'atendida (aunque la pantalla se desmonte)', () {
      final out = solicitudesRellenoAtendidasEnCola(
        solicitudes: [solicitud],
        ops: [opRelleno(20, '2026-11-07T11:00:00')],
        pomos: pomos,
      );
      expect(out, {'sol-1'});
    });

    test('relleno ANTERIOR a la solicitud no la tapa', () {
      final out = solicitudesRellenoAtendidasEnCola(
        solicitudes: [solicitud],
        ops: [opRelleno(20, '2026-11-06T09:00:00')],
        pomos: pomos,
      );
      expect(out, isEmpty,
          reason: 'ese relleno no respondió a ESTA petición');
    });

    test('relleno al pomo de OTRO entrenador no la tapa', () {
      final out = solicitudesRellenoAtendidasEnCola(
        solicitudes: [solicitud],
        ops: [opRelleno(21, '2026-11-07T11:00:00')],
        pomos: pomos,
      );
      expect(out, isEmpty);
    });
  });

  group('M3A-10b · pomoSeleccionadoEntre', () {
    final pomos = <Map<String, dynamic>>[
      {'id': 1, 'es_principal': 1},
      {'id': 2, 'es_principal': 0},
    ];

    test('selección viva se conserva', () {
      expect(pomoSeleccionadoEntre(pomos, 2, esDueno: true), 2);
    });

    test('selección cuyo pomo se desactivó → el de por '
        'defecto (principal del dueño)', () {
      expect(pomoSeleccionadoEntre(pomos, 99, esDueno: true), 1,
          reason: 'antes _pomoSel conservaba el id muerto y '
              'el selector y el desglose quedaban '
              'desalineados del pomo real');
    });

    test('sin selección: dueño → principal; entrenador → '
        'el primero; sin pomos → null', () {
      expect(pomoSeleccionadoEntre(pomos, null, esDueno: true), 1);
      expect(
          pomoSeleccionadoEntre(pomos, null, esDueno: false), 1);
      expect(pomoSeleccionadoEntre(const [], null, esDueno: true),
          isNull);
    });
  });
}
