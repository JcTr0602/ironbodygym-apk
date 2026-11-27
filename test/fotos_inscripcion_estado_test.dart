/// 1.39 (fotos-inscripción, C1) — cazadores del estado
/// conjunto honesto de la foto en la Cola.
///
/// Hasta la 1.38 el estado de la foto era el PEOR de sus
/// variantes: con la miniatura y la display ya subidas y
/// vinculadas, la foto se leía «pendiente» mientras la
/// 'original' esperaba la puerta QoS — la app declaraba
/// no-subida una foto que ya se veía en el servidor
/// (informe 139_fotos_lentas §5-C1).
///
/// La corrección: la variante que enlaza es la display
/// (al completarse escribe el espejo y encola la op
/// 'foto', SP-01). Con ella completada, el estado
/// conjunto es 'subida' y la espera de la original queda
/// como nota (originalEsperaQos); los conteos del panel
/// dejan de contarla como pendiente.
///
/// FOTO-IMPL-4 (adjudicación del frente Fotos) afina el
/// contrato: 'subida' exige que la op 'foto' conste
/// APLICADA en el servidor (confirmadaEnServidor); con la
/// display vinculada pero la op sin confirmar, el estado
/// es 'confirmando' — ese caso vive en
/// foto_impl4_estado_honesto_test.dart.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/cola.dart';

Map<String, dynamic> _variante(String tipo, String estado,
        {String opUuid = 'op-estado', int? clienteId = 42}) =>
    {
      'op_uuid': opUuid,
      'tipo': tipo,
      'estado': estado,
      'cliente_id': clienteId,
      'intentos': 0,
      'forzar_qos': 0,
      'creado_en': '2026-11-23T10:00:00-04:00',
    };

void main() {
  test('C1 · display arriba y vinculada con la original '
      'en espera QoS: la foto se lee SUBIDA, no '
      'pendiente', () {
    // FOTO-IMPL-4: «subida» exige además que la op 'foto'
    // conste APLICADA en el servidor (confirmadaEnServidor);
    // la vinculación local sola ya no basta (ver el cazador
    // nuevo de foto_impl4_estado_honesto_test.dart).
    final g = GrupoFotoCola('op-estado', [
      _variante('thumb', 'completada'),
      _variante('display', 'completada'),
      _variante('original', 'pendiente'),
    ], confirmadaEnServidor: true);
    expect(g.displayVinculada, isTrue);
    expect(g.estadoConjunto, 'subida',
        reason: 'en la base el estado conjunto era el '
            'peor de las variantes: «pendiente» por la '
            'original, aunque la foto ya se veía en el '
            'servidor');
    expect(g.originalEsperaQos, isTrue,
        reason: 'la espera de la grande sigue sabiéndose: '
            'pasa a ser la NOTA de la fila, no su estado');
  });

  test('C1 · los conteos del panel no cuentan como '
      'pendiente la foto ya subida', () {
    final filas = [
      _variante('thumb', 'completada'),
      _variante('display', 'completada'),
      _variante('original', 'pendiente'),
    ];
    final c = conteosFotosPorFoto(filas, confirmadas: {'op-estado'});
    expect(c.pendientes, 0,
        reason: 'el héroe del panel decía «1 por subir» '
            'de una foto que ya estaba en el servidor');
    expect(c.subiendo, 0);
    expect(c.error, 0);
    // FOTO-IMPL-4: la misma foto SIN la confirmación del
    // servidor cuenta como en curso (confirmando), no como
    // subida ni como pendiente.
    final c2 = conteosFotosPorFoto(filas);
    expect(c2.pendientes, 0);
    expect(c2.subiendo, 1,
        reason: 'confirmando = en curso de confirmación');
    expect(c2.error, 0);
  });

  test('C1 · sin display vinculada la foto sigue '
      'pendiente (la nota no tapa un atasco real)', () {
    final g = GrupoFotoCola('op-estado', [
      _variante('thumb', 'completada'),
      _variante('display', 'pendiente'),
      _variante('original', 'pendiente'),
    ]);
    expect(g.displayVinculada, isFalse);
    expect(g.estadoConjunto, 'pendiente');
    final c = conteosFotosPorFoto([
      _variante('thumb', 'completada'),
      _variante('display', 'pendiente'),
      _variante('original', 'pendiente'),
    ]);
    expect(c.pendientes, 1);
  });

  test('C1 · el error y la subida en curso siguen '
      'mandando sobre el «subida»', () {
    final conError = GrupoFotoCola('op-estado', [
      _variante('thumb', 'error'),
      _variante('display', 'completada'),
      _variante('original', 'pendiente'),
    ]);
    expect(conError.estadoConjunto, 'error',
        reason: 'una variante muerta no se esconde tras '
            'la display vinculada');
    final subiendo = GrupoFotoCola('op-estado', [
      _variante('display', 'completada'),
      _variante('original', 'subiendo'),
    ]);
    expect(subiendo.estadoConjunto, 'subiendo');
  });
}
