/// 1.49 (A1-07·b): contrato ÚNICO de las tablas espejo planas.
///
/// Antes el contrato vivía declarado dos veces a mano: el
/// switch de select de `_download` y las listas de llaves de
/// `_prepararFilaMirror`. La divergencia ya costó pérdidas
/// silenciosas (G-08, H-06). Este test pinea:
///  1. La cadena de select que produce el contrato para cada
///     tabla — EXACTAMENTE la que pedían los literales
///     anteriores (comportamiento idéntico en la red).
///  2. Que el switch de `_download` y el conversor consumen
///     el contrato (si alguien vuelve a declarar una lista
///     a mano en el switch, este test lo caza).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/sync.dart';

/// Las cadenas históricas (las de los literales sustituidos).
const selectsHistoricos = <String, String>{
  'gastos':
      'id,fecha,concepto,monto,registrado_por,categoria,metodo,nota,'
      'anulado,anulado_motivo,anulado_por,anulado_en,sync_seq',
  'turnos_cierre':
      'id,entrenador_id,entrenador_nombre,telegram_id,fecha,turno,'
      'total_cobrado,total_esperado,pagos_count,nota,cerrado_en,'
      'turno_id,hora_apertura,hora_cierre,pendientes_count,'
      'pendientes_cup,pendientes_usd,revision_count,sync_seq',
  'liquidaciones_caja':
      'id,entrenador_telegram_id,entrenador_nombre,monto_esperado,'
      'monto_entregado,saldo_arrastre,moneda,estado,op_ids,creada_por,'
      'creada_en,nota,sync_seq',
  'incidencias_sync':
      'id,op_uuid,tipo,payload,error,dispositivo,user_id,creada_en,'
      'estado,resuelta_por,resuelta_en,nota_resolucion,sync_seq',
  'solicitudes_adelanto':
      'id,entrenador_telegram_id,entrenador_nombre,entrenador,monto,'
      'motivo,estado,creado_en,resuelto_en,resuelto_por,'
      'resuelto_por_nombre,motivo_resolucion,destino_resolucion,'
      'op_uuid,sync_seq',
  'solicitudes_relleno':
      'id,entrenador_telegram_id,entrenador_nombre,entrenador,'
      'suplemento_id,suplemento_nombre,estado,motivo_cierre,creado_en,'
      'resuelto_en,dosis_al_pedir,sync_seq',
  'avisos_entrenadores':
      'id,titulo,mensaje,modo,activo,vigente_desde,vigente_hasta,'
      'destinatario_telegram_id,creado_por,creada_ts,actualizada_ts,'
      'sync_seq',
  'avisos_vistos':
      'id,aviso_id,telegram_id,nombre,visto_en,descartado,sync_seq',
  'nomina_bonos':
      'id,bono_uuid,mes,entrenador,monto,nota,creado_en,eliminada,'
      'sync_seq',
  'espejo_tarifas_especiales':
      'id,cliente_id,nombre,periodo,monto_efectivo,'
      'monto_transferencia,vigente_desde,vigente_hasta,motivo,'
      'otorgado_por,activa,historial,creada_ts,actualizada_ts,sync_seq',
  'espejo_entregas_efectivo':
      'op_uuid,entrenador_telegram_id,monto_entregado,fecha_habana,'
      'autor_dueno_id,movimiento,creada_ts,op_ids_json,resto_sin_ids,'
      'moneda,sync_seq',
  'espejo_entregas_efectivo_usd':
      'op_uuid,entrenador_telegram_id,monto_entregado,fecha_habana,'
      'autor_dueno_id,movimiento,creada_ts,op_ids_json,resto_sin_ids,'
      'moneda,sync_seq',
  'espejo_recordatorio_config':
      'id,titulo,tipo,alcance,target_key,dias_anticipacion,fecha_fija,'
      'frecuencia,pausada_hasta,activa,creado_por,'
      'disparado_en_fecha_habana,creada_ts,actualizada_ts,sync_seq',
  'permisos_bandeja': 'telegram_id,otorgado_en,sync_seq',
};

void main() {
  test('A1-07·b: el contrato produce EXACTAMENTE los select '
      'históricos de cada tabla plana', () {
    expect(SyncEngine.columnasContratoPlano.keys.toSet(),
        selectsHistoricos.keys.toSet(),
        reason: 'el contrato cubre justo las tablas planas');
    for (final e in selectsHistoricos.entries) {
      expect(SyncEngine.selectContratoPlano(e.key), e.value,
          reason: 'el select de ${e.key} cambió: el pull pediría '
              'otras columnas al servidor');
    }
  });

  test('A1-07·b: el switch del pull y el conversor consumen '
      'el contrato único (nada de listas a mano)', () {
    final sync = File('lib/sync.dart').readAsStringSync();
    final iSwitch = sync.indexOf('final select = switch');
    final finSwitch = sync.indexOf("_ => 'id,data,sync_seq'", iSwitch);
    expect(iSwitch, isNonNegative);
    expect(finSwitch, greaterThan(iSwitch));
    final cuerpoSwitch = sync.substring(iSwitch, finSwitch);
    for (final tabla in selectsHistoricos.keys) {
      expect(cuerpoSwitch, contains("selectContratoPlano('$tabla')"),
          reason: 'el select de $tabla volvió a declararse a mano');
    }
    final iConv = sync.indexOf('Map<String, dynamic>? _prepararFilaMirror(');
    final finConv = sync.indexOf("  /// Devuelve la cantidad de filas nuevas bajadas.", iConv);
    expect(iConv, isNonNegative);
    expect(finConv, greaterThan(iConv));
    final conversor = sync.substring(iConv, finConv);
    expect(conversor, contains('_copiaContratoPlano'),
        reason: 'el conversor ya no copia desde el contrato único');
  });
}
