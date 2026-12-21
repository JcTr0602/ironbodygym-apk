import 'package:flutter/material.dart';

import '../negocio.dart';
import '../tiempo.dart';
import 'componentes.dart';

/// 1.36 H-C2 (136-714, pura): el «hace X min» del aviso —
/// todo sello se normaliza a pared Habana con
/// `aHabana(creada.toUtc())` (un ISO sin offset parsea en
/// la zona del teléfono y la diferencia salía corrida) y
/// la antigüedad se acota a 0: nunca «hace -3 min»; lo
/// muy reciente es «hace un momento».
String haceTextoDuplicado(DateTime? creada, DateTime ahora) {
  if (creada == null) return '';
  final creadaHab = aHabana(creada.toUtc());
  final mins = ahora.difference(creadaHab).inMinutes;
  if (mins <= 0) return ' (hace un momento)';
  return ' (hace $mins min)';
}

/// 1.49 DIN2-4-03 (a) / DIN2-4-05 (b): huella de duplicado de la
/// venta de suplemento. Antes solo comparaba suplemento +
/// cantidad + precio en centavos: dos ventas legítimas iguales
/// en importe pero a distinto cliente, método o fiado disparaban
/// el aviso (y una repetida real con otro cliente pasaba por
/// «distinta» solo en apariencia). La huella completa compara
/// también cliente, método y fiado contra el payload asentado.
bool huellaVentaSuplementoCoincide(
  Map<String, dynamic> payload, {
  required int suplementoId,
  required int cantidad,
  required int precioVentaCentavos,
  required int? clienteId,
  required String? metodoPago,
  required bool esFiado,
}) {
  if ((payload['suplemento_id'] as num?)?.toInt() != suplementoId) {
    return false;
  }
  if ((payload['cantidad'] as num?)?.toInt() != cantidad) return false;
  if ((payload['precio_venta_centavos'] as num?)?.toInt() !=
      precioVentaCentavos) {
    return false;
  }
  if ((payload['cliente_id'] as num?)?.toInt() != clienteId) return false;
  final metodoPayload = payload['metodo_pago'] as String?;
  if (metodoPayload != metodoPago) return false;
  final fiadoPayload = payload['es_fiado'];
  final fiado = fiadoPayload == 1 || fiadoPayload == true;
  return fiado == esFiado;
}

/// 20×20 T3 · m035-03: el SONDEO del duplicado sin
/// diálogo — para flujos que ya tienen su propia
/// confirmación (la vista previa de la venta completa)
/// y quieren PLEGAR el aviso en ella en vez de abrir un
/// segundo diálogo. Devuelve el estado triestado; con
/// `parecida`, [aviso] trae el texto listo para enseñar
/// dentro de la otra confirmación; con `noVerificable`,
/// el llamador decide con su propio diálogo (es otra
/// decisión: continuar sin comprobar).
Future<
    ({
      EstadoParecida estado,
      String? aviso,
      String? motivoNoVerificable
    })> sondearDuplicado({
  required String tipo,
  required bool Function(Map<String, dynamic> payload) coincide,
  required String descripcion,
}) async {
  final r =
      await buscarOpRecienteParecida(tipo: tipo, coincide: coincide);
  if (r.estado == EstadoParecida.sinParecida) {
    return (
      estado: r.estado,
      aviso: null,
      motivoNoVerificable: null
    );
  }
  if (r.estado == EstadoParecida.noVerificable) {
    return (
      estado: r.estado,
      aviso: null,
      motivoNoVerificable: r.motivoNoVerificable
    );
  }
  final op = r.op!;
  final creada = DateTime.tryParse('${op['creada_ts'] ?? ''}');
  final haceTxt = haceTextoDuplicado(creada, ahoraHabana());
  final resumen =
      r.payload == null ? '' : resumenCoincidenciaParecida(r.payload!);
  return (
    estado: r.estado,
    aviso: 'Ojo: hace pocos minutos se registró una '
        'operación muy parecida: $descripcion$haceTxt.'
        '${resumen.isEmpty ? '' : ' Coincide en: $resumen.'} '
        'Si fue un doble toque o un reintento, cancela; si '
        'es una operación distinta y legítima, confirma.',
    motivoNoVerificable: null
  );
}

/// T16 (1.20): si en la cola hay una operación casi
/// idéntica de hace pocos minutos, avisa y pide confirmar
/// antes de registrar otra igual. Devuelve true si se
/// puede continuar (no hay parecida, o el usuario confirma
/// que es una operación distinta y legítima).
Future<bool> confirmarSiPareceDuplicado(
  BuildContext context, {
  required String tipo,
  required bool Function(Map<String, dynamic> payload) coincide,
  required String descripcion,
}) async {
  // P-GES-05 (1.48): comprobación triestado — «no se pudo
  // comprobar» ya no pasa por «no hay duplicado».
  final r =
      await buscarOpRecienteParecida(tipo: tipo, coincide: coincide);
  if (r.estado == EstadoParecida.sinParecida) return true;
  if (!context.mounted) return false;
  if (r.estado == EstadoParecida.noVerificable) {
    // No se afirma que no haya duplicado: se dice que la
    // comprobación falló y el usuario decide sabiéndolo.
    return DialogoApp.confirmar(
      context,
      titulo: 'No se pudo comprobar',
      mensaje: 'No se pudo comprobar si ya existe una '
          'operación igual a esta ($descripcion): '
          '${r.motivoNoVerificable == 'payload_ilegible' ? 'hay registros recientes que no se pudieron leer' : 'la cola no se pudo leer'}.\n\n'
          'Si sigues y ya existía, quedará duplicada. Si fue '
          'un doble toque o un reintento, cancela.',
      aceptar: 'Continuar sin comprobar',
      cancelar: 'Cancelar',
      icono: Icons.help_outline_rounded,
      peligro: true,
    );
  }
  final op = r.op!;
  final creada = DateTime.tryParse('${op['creada_ts'] ?? ''}');
  // 1.36 H-C2 (136-714): normalización y clamp en el
  // helper puro haceTextoDuplicado.
  final haceTxt = haceTextoDuplicado(creada, ahoraHabana());
  // P-GES-05: el diálogo enseña QUÉ coincide, no solo que
  // «se parece».
  final resumen =
      r.payload == null ? '' : resumenCoincidenciaParecida(r.payload!);
  return DialogoApp.confirmar(
    context,
    titulo: '¿Operación duplicada?',
    mensaje: 'Hace pocos minutos se registró una operación '
        'muy parecida: $descripcion$haceTxt.'
        '${resumen.isEmpty ? '' : '\nCoincide en: $resumen.'}\n\n'
        'Si fue un doble toque o un reintento, cancela. Si '
        'es una operación distinta y legítima, continúa.',
    aceptar: 'Continuar igual',
    cancelar: 'Cancelar',
    icono: Icons.warning_amber_rounded,
    peligro: true,
  );
}
