/// Bloque 3 (Gestión 1.12.0): Invitados + Entrenadores + sync Fase C.
///
/// Lógica compartida entre pantallas y testeable sin UI:
/// - Umbrales fijados por Jc (C2 = 3 días, E3 = 6 horas, C6 = 5 dosis).
/// - Los 3 estados del convertido (B3/B4, veredicto de Argón): en curso,
///   eliminado (con fecha) o sincronizando ficha — nunca «eliminado»
///   falso por retraso del espejo.
/// - F3: solicitudes de adelanto (tabla separada de adelantos).
/// - F4: avisos del dueño (espejo de lectura + vistos en SQLite local).
/// - E1/E2/E3: cola en sencillo, «Subir ahora» y aviso sin subir.
/// - B3/B5: sello obligatorio de vista previa de nómina.
///
/// Reglas de hierro: teléfonos en BD con 8 dígitos; fechas de negocio
/// en hora Habana (ahoraHabana/isoHabana); un aviso NUNCA bloquea una
/// venta, solo advierte; nada de DateTime.now() crudo en lógica.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:uuid/uuid.dart';

import 'auth.dart';
import 'invitados.dart';
import 'localdb.dart';
import 'sync.dart';
import 'tiempo.dart';

// ---------------------------------------------------------------------------
// Umbrales fijados por Jc (2026-10-24). Constantes parametrizables, en
// hora America/Havana. NO inventar otros valores.
//
// C2 (3 días) vive en invitados.dart (kDiasAvisoPlusPorVencer, junto
// al getter plusPorVencerPronto) para no duplicar el número.
// ---------------------------------------------------------------------------

/// 1.36 (136-325, GF-116): parseo tolerante para los
/// fromMirror de este archivo. Los datos del espejo pueden
/// traer un número como texto (o un texto como número) y el
/// cast duro (`as String?`, `as num?`) tumbaba la pantalla
/// entera con UNA fila sucia — la misma clase que la
/// migración de invitados.dart ya cerró allí.
String? _textoTolB3(dynamic v) =>
    v == null ? null : (v is String ? v : '$v');

int? _enteroTolB3(dynamic v) {
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim());
  return null;
}

double? _numTolB3(dynamic v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v.trim());
  return null;
}

/// E3: aviso si la cola lleva 6 horas o más sin subir.
const int kHorasAvisoSinSubir = 6;

/// C6: aviso de lote por agotarse cuando el saldo baja de 5 dosis.
const int kUmbralLotePorAgotarse = 5;

/// B3/B5: sello obligatorio en la vista previa y en el recibo en vivo.
const String kSelloVistaPreviaNomina =
    'VISTA PREVIA EN VIVO — SUJETA AL CIERRE DEL MES';

/// Tipos de op nuevos de la 1.12.0 (van al CHECK de sync_ops ANTES de
/// que ningún teléfono los envíe; ver SQL_CHECK_112_20261024.txt).
/// D4 (registrar_medicion_cliente) queda DIFERIDO a la 1.13.0 por
/// decisión de Jc: NO se registra aquí ni se envía en la 1.12.0.
const String kTipoOpSolicitarAdelanto = 'solicitar_adelanto';
const String kTipoOpResolverSolicitudAdelanto = 'resolver_solicitud_adelanto';

/// 1.29 (Oleada 4, FB-09): pedir relleno del pomo propio.
/// Registrada en el CHECK de sync_ops (100 tipos) ANTES de
/// que ningún teléfono la enviara, como manda la nota de
/// arriba.
const String kTipoOpSolicitarRelleno = 'solicitar_relleno';
const String kTipoOpUpsertAvisoEntrenador = 'upsert_aviso_entrenador';

/// 1.30 (D2, GEN-10): acuse de visto de un aviso. Registrada en
/// el CHECK de sync_ops (101 tipos) por el SQL de la oleada
/// ANTES de que ningún teléfono la envíe. El «visto» local
/// (avisos_vistos_local) sigue siendo la fuente inmediata que
/// apaga el PopUp; la op es solo el respaldo que baja al dueño
/// por el espejo avisos_vistos.
const String kTipoOpMarcarAvisoVisto = 'marcar_aviso_visto';

// ---------------------------------------------------------------------------
// B3/B4: los 3 estados del convertido (puros, testeables)
// ---------------------------------------------------------------------------

enum EstadoConvertido {
  /// Conversión preparada o encolada en este teléfono (B5).
  enCurso,

  /// El cliente fue eliminado: shell estado='eliminado' o registro
  /// local de tombstone consumido. Con fecha de cuando este teléfono
  /// supo de la eliminación (nunca se inventa).
  eliminado,

  /// Convertido a un cliente_id que aún no bajó al espejo local.
  sincronizandoFicha,

  /// Cliente activo en el espejo: enlace a la ficha.
  activo,
}

/// Resuelve el estado de un invitado convertido.
///
/// - [conversionEnCurso]: hay preparación local u op encolada (B5).
/// - [filaCliente]: fila del espejo `clientes` (data JSON) o null.
/// - [enRegistroEliminados]: el cliente_id está en la tabla local
///   `clientes_eliminados_vistos` (tombstone ya consumido).
/// - [fechaRegistroEliminados]: fecha ISO del registro (si la hay).
///
/// Orden de prioridad: en curso > eliminado (shell o registro) >
/// activo > sincronizando ficha. Un cliente sin fila y sin registro
/// NUNCA se declara eliminado: el espejo puede llevar retraso.
({EstadoConvertido estado, String? eliminadoEn}) resolverEstadoConvertido({
  required bool conversionEnCurso,
  required Map<String, dynamic>? filaCliente,
  required bool enRegistroEliminados,
  required String? fechaRegistroEliminados,
}) {
  if (conversionEnCurso) {
    return (estado: EstadoConvertido.enCurso, eliminadoEn: null);
  }
  // F1D-16: el registro de eliminados manda sobre activo.
  if (enRegistroEliminados) {
    return (
      estado: EstadoConvertido.eliminado,
      eliminadoEn: fechaRegistroEliminados,
    );
  }
  if (filaCliente != null) {
    if ('${filaCliente['estado'] ?? ''}' == 'eliminado') {
      return (
        estado: EstadoConvertido.eliminado,
        eliminadoEn: fechaRegistroEliminados,
      );
    }
    return (estado: EstadoConvertido.activo, eliminadoEn: null);
  }
  // A2-12·C: el segundo `if (enRegistroEliminados)` que seguía aquí era
  // inalcanzable (ese caso ya retornó arriba): eliminado.
  return (estado: EstadoConvertido.sincronizandoFicha, eliminadoEn: null);
}

// ---------------------------------------------------------------------------
// E3: horas sin subir (puro)
// ---------------------------------------------------------------------------

/// Horas (con decimales) desde [isoCreada] hasta [ahoraHabana].
/// null si el ISO no se puede leer. El aviso E3 salta cuando el
/// valor es >= [kHorasAvisoSinSubir].
double? horasSinSubirDesde(String? isoCreada, DateTime ahoraHabana) {
  if (isoCreada == null || isoCreada.isEmpty) return null;
  final creada = DateTime.tryParse(isoCreada);
  if (creada == null) return null;
  return ahoraHabana.difference(creada).inMinutes / 60.0;
}

// ---------------------------------------------------------------------------
// C6: lote por agotarse (puro)
// ---------------------------------------------------------------------------

/// Aviso no bloqueante cuando el saldo baja del umbral (5). En 5
/// exacto NO avisa: el umbral es «baja de 5».
bool avisoLotePorAgotarse(int saldo) => saldo < kUmbralLotePorAgotarse;

/// 1.32 (Oleada 2 Fase 2 · Momento 2D de Argón, blindaje):
/// la banda ámbar de «pocas dosis» SOLO existe en la vista
/// del DUEÑO. En el teléfono del ENTRENADOR jamás se pinta
/// aviso alguno ligado al nivel de su pomo: verlo cruzar el
/// umbral le deja inferir el saldo (pomo ciego, regla dura
/// de Jc). La alerta vive en «Por Decidir» y en el
/// Inventario del dueño. Hasta la 1.31 la banda C6 (v1.12.0)
/// SÍ se pintaba al entrenador con su variante de texto
/// («Te quedan pocas dosis»): el Momento 2D la revierte.
bool bandaPocasDosisVisible(
        {required bool esDueno, required int saldo}) =>
    esDueno && avisoLotePorAgotarse(saldo);

/// La acción de pedir relleno del entrenador es CIEGA y
/// PERMANENTE: se ofrece siempre, con el pomo lleno o bajo.
/// Si su visibilidad dependiera del nivel (hasta la 1.31
/// solo salía cuando NO había banda), el propio ir y venir
/// de la acción delataría que el pomo cruzó el umbral.
bool accionRellenoEntrenadorVisible({required bool esDueno}) =>
    !esDueno;

// ---------------------------------------------------------------------------
// A1–A6: búsqueda, orden y letras sobre la página cargada (puros)
// ---------------------------------------------------------------------------

/// Búsqueda por nombre o teléfono sobre la página cargada. El teléfono
/// se compara por dígitos (con o sin prefijo 53 en lo tecleado).
/// A2-09·C: regex compartida de «no dígito» (antes se creaba
/// por llamada y por invitado dentro del filtro).
final _reNoDigitoB3 = RegExp(r'\D');

List<InvitadoResumen> filtrarInvitadosBusqueda(
    List<InvitadoResumen> lista, String texto) {
  final q = texto.trim().toLowerCase();
  if (q.isEmpty) return lista;
  var digitosQ = q.replaceAll(_reNoDigitoB3, '');
  // Los teléfonos se guardan con 8 dígitos (regla de frontera);
  // si el usuario teclea el número con el prefijo 53 de Cuba
  // (10 dígitos), se quita para que la búsqueda lo encuentre.
  if (digitosQ.length == 10 && digitosQ.startsWith('53')) {
    digitosQ = digitosQ.substring(2);
  }
  return [
    for (final inv in lista)
      if (inv.nombre.toLowerCase().contains(q) ||
          (digitosQ.isNotEmpty &&
              inv.telefono.replaceAll(_reNoDigitoB3, '').contains(digitosQ)))
        inv,
  ];
}

/// Orden de la lista: 'nombre' (A–Z), 'registro' (más reciente
/// primero), 'caduca' (caduca antes primero; convertidos al
/// final) o 'plus_vence' (1.44 Invitados V3 §3.3: el Plus que
/// vence antes primero; quien no tiene Plus, al final).
List<InvitadoResumen> ordenarInvitados(
    List<InvitadoResumen> lista, String orden) {
  final out = [...lista];
  switch (orden) {
    case 'plus_vence':
      out.sort((a, b) {
        final fa = a.plusActivo ? a.plusHasta : null;
        final fb = b.plusActivo ? b.plusHasta : null;
        if (fa == null && fb == null) return 0;
        if (fa == null) return 1;
        if (fb == null) return -1;
        return fa.compareTo(fb);
      });
    case 'registro':
      out.sort((a, b) {
        final fa = a.creadoEn;
        final fb = b.creadoEn;
        if (fa == null && fb == null) return 0;
        if (fa == null) return 1;
        if (fb == null) return -1;
        return fb.compareTo(fa);
      });
    case 'caduca':
      out.sort((a, b) {
        if (a.convertido && !b.convertido) return 1;
        if (!a.convertido && b.convertido) return -1;
        final fa = a.caducaEn;
        final fb = b.caducaEn;
        if (fa == null && fb == null) return 0;
        if (fa == null) return 1;
        if (fb == null) return -1;
        return fa.compareTo(fb);
      });
    case 'nombre':
    default:
      out.sort((a, b) =>
          a.nombre.toLowerCase().compareTo(b.nombre.toLowerCase()));
  }
  return out;
}

/// Índice letra → primer puesto (misma idea que la barra discreta del
/// Bloque 1 en Buscar: solo letras presentes).
Map<String, int> letrasInvitados(List<InvitadoResumen> lista) {
  final out = <String, int>{};
  for (var i = 0; i < lista.length; i++) {
    final nombre = lista[i].nombre.trim();
    if (nombre.isEmpty) continue;
    final letra = nombre[0].toUpperCase();
    out.putIfAbsent(letra, () => i);
  }
  return out;
}

// ---------------------------------------------------------------------------
// 1.42 INV-LISTA: señales y diseño de la lista de invitados
// (F7/F13/F19 + D5 del listado de diseño de la sección)
// ---------------------------------------------------------------------------

/// 1.42 (F13): ¿es este invitado candidato a hacerse cliente?
/// Mismo criterio que pinta su insignia en la lista y en la
/// ficha: visitas locales (30 días) al umbral vigente y ni
/// convertido ni en conversión. Función pura: la UI le pasa
/// el conteo ya cargado de la tabla local de visitas.
bool esCandidatoInvitado(
  InvitadoResumen inv, {
  required int visitas,
  required int umbral,
}) =>
    !inv.convertido &&
    !inv.enConversion &&
    visitas >= umbral &&
    visitas > 0;

/// 1.42 (F13): filtro LOCAL de candidatos sobre lo cargado
/// (como la búsqueda: no pide otra página al servidor; el
/// pie «cargar más» sigue contando sobre lo cargado).
List<InvitadoResumen> filtrarInvitadosCandidatos(
  List<InvitadoResumen> lista, {
  required Map<String, int> visitasPorId,
  required int umbral,
}) =>
    [
      for (final inv in lista)
        if (esCandidatoInvitado(inv,
            visitas: visitasPorId[inv.id] ?? 0, umbral: umbral))
          inv,
    ];

/// 1.42 (F7): filtro LOCAL de invitados con un reporte Plus
/// por confirmar, sobre lo cargado. Los ids salen de la
/// misma lectura de pendientes que alimenta el contador de
/// la cabecera (`plus_reportes_listar` estado pendiente).
List<InvitadoResumen> filtrarInvitadosConReporte(
  List<InvitadoResumen> lista, {
  required Set<String> idsConReporte,
}) =>
    [for (final inv in lista) if (idsConReporte.contains(inv.id)) inv];

/// Una insignia de la fila de la lista: [clave] dice QUÉ es
/// (para que la UI pinte el candidato como botón cuando le
/// toca hueco) y [texto] lo que se lee.
typedef InsigniaFilaInvitado = ({String clave, String texto});

/// 1.42 (D5): plan de insignias de una fila — MÁXIMO 2
/// insignias; el resto baja, en el mismo orden fijo, a la
/// línea de metadatos en texto. Prioridad fija del diseño:
/// reporte pendiente > estado > conversión local >
/// auto-convertido > candidato > estado del convertido >
/// teléfono también de cliente > visitas. Función pura.
({List<InsigniaFilaInvitado> insignias, List<String> metadatos})
    planInsigniasFilaInvitado({
  String? estado,
  bool reportePendiente = false,
  String? conversionLocal,
  bool autoConvertido = false,
  bool candidato = false,
  String? estadoConvertido,
  bool telefonoYaCliente = false,
  int visitas = 0,
}) {
  final orden = <InsigniaFilaInvitado>[
    if (reportePendiente)
      (clave: 'reporte', texto: '⭐ Reporte por confirmar'),
    if (estado != null) (clave: 'estado', texto: estado),
    if (conversionLocal != null)
      (clave: 'conversion', texto: conversionLocal),
    if (autoConvertido)
      (clave: 'auto', texto: '🤖 Auto-convertido'),
    if (candidato) (clave: 'candidato', texto: '⭐ Listo para inscribirse'),
    if (estadoConvertido != null)
      (clave: 'convertido', texto: estadoConvertido),
    if (telefonoYaCliente)
      (clave: 'telefono', texto: '📱 También es cliente'),
    if (visitas > 0)
      (clave: 'visitas', texto: '👣 $visitas visitas en 30 días'),
  ];
  return (
    insignias: orden.take(2).toList(),
    metadatos: [for (final i in orden.skip(2)) i.texto],
  );
}

/// 1.44 (Invitados V3 §4.1): plan de señales de la tarjeta —
/// señal principal + UN solo secundario según la tabla
/// cerrada de la propuesta; lo demás baja a la línea de
/// metadatos, en orden fijo. La solicitud pendiente NO
/// entra en este plan: es la señal superior de la tarjeta y
/// se pinta siempre, encima del estado (§4.1). El aviso
/// «este número ya es de un cliente» tampoco: es línea
/// ámbar propia (§4.3). [estadoEspecial] es el estado que
/// no es «activo» pelado: 'Caducado', 'Caduca en N días' o
/// 'En conversión'; null si no hay nada especial que decir.
({InsigniaFilaInvitado? principal, InsigniaFilaInvitado? secundario, List<String> metadatos})
    planTarjetaInvitadoV3({
  String? estadoEspecial,
  bool reportePendiente = false,
  String? conversionLocal,
  bool autoConvertido = false,
  bool candidato = false,
  String? estadoConvertido,
  int visitas = 0,
  int? plusDiasRestantes,
}) {
  InsigniaFilaInvitado? principal;
  InsigniaFilaInvitado? secundario;
  final usados = <String>{};
  final chipEstado =
      estadoEspecial == null ? null : (clave: 'estado', texto: estadoEspecial);
  final chipVisitas = visitas > 0
      ? (clave: 'visitas', texto: '👣 $visitas visitas en 30 días')
      : null;
  if (reportePendiente) {
    // Fila 1: el reporte manda; el estado acompaña.
    principal = (clave: 'reporte', texto: '⭐ Reporte por confirmar');
    usados.add('reporte');
    secundario = chipEstado;
    if (chipEstado != null) usados.add('estado');
  } else if (conversionLocal != null) {
    // Fila 2: la conversión local manda; el estado solo si
    // no es el «activo» pelado (ya filtrado por el llamador).
    principal = (clave: 'conversion', texto: conversionLocal);
    usados.add('conversion');
    secundario = chipEstado;
    if (chipEstado != null) usados.add('estado');
  } else if (candidato) {
    // Fila 3: candidato; acompañan las visitas o el estado.
    principal = (clave: 'candidato', texto: '⭐ Listo para inscribirse');
    usados.add('candidato');
    if (chipVisitas != null) {
      secundario = chipVisitas;
      usados.add('visitas');
    } else {
      secundario = chipEstado;
      if (chipEstado != null) usados.add('estado');
    }
  } else if (plusDiasRestantes != null && plusDiasRestantes <= 3) {
    // Fila 4: el Plus a 3 días o menos es la señal.
    principal = (
      clave: 'plus',
      texto: '⭐ PLUS · vence en $plusDiasRestantes '
          '${plusDiasRestantes == 1 ? 'día' : 'días'}',
    );
    usados.add('plus');
    secundario = chipEstado;
    if (chipEstado != null) usados.add('estado');
  } else if (estadoEspecial == 'Caducado') {
    // Fila 5: caducado; acompañan las visitas.
    principal = chipEstado;
    usados.add('estado');
    secundario = chipVisitas;
    if (chipVisitas != null) usados.add('visitas');
  } else {
    // Fila 6: el estado (si lo hay) y las visitas.
    principal = chipEstado;
    if (chipEstado != null) usados.add('estado');
    secundario = chipVisitas;
    if (chipVisitas != null) usados.add('visitas');
  }
  final resto = <InsigniaFilaInvitado>[
    if (conversionLocal != null && !usados.contains('conversion'))
      (clave: 'conversion', texto: conversionLocal),
    if (autoConvertido) (clave: 'auto', texto: '🤖 Auto-convertido'),
    if (candidato && !usados.contains('candidato'))
      (clave: 'candidato', texto: '⭐ Listo para inscribirse'),
    if (estadoConvertido != null)
      (clave: 'convertido', texto: estadoConvertido),
    if (chipVisitas != null && !usados.contains('visitas')) chipVisitas,
  ];
  return (
    principal: principal,
    secundario: secundario,
    metadatos: [for (final i in resto) i.texto],
  );
}

/// 1.42 (D5): la ÚNICA plantilla de la línea Plus de la fila,
/// en orden fijo: «Plus hasta el 31/12/2026 · origen: pago».
/// Sin origen conocido, la plantilla cierra en la fecha.
String lineaPlusInvitado({
  required String fechaHasta,
  required String? origen,
}) {
  final base = 'Plus hasta el $fechaHasta';
  if (origen == null) return base;
  return '$base · origen: ${origen == 'cortesia' ? 'cortesía' : origen}';
}

// ---------------------------------------------------------------------------
// B3/B5: sello de frescura de la nómina en vivo
// ---------------------------------------------------------------------------

/// «Última sincronización con el gym: hace X (más N operaciones tuyas
/// en cola sin subir)». Si nunca hubo pull, lo dice. Si no hay ops en
/// cola, cierra con «sin operaciones en cola».
Future<String> textoUltimaSyncNomina() async {
  final db = LocalDb.instance;
  final ts = await db.getMeta('ultimo_pull_ts');
  final fecha = ts == null ? null : DateTime.tryParse(ts);
  final base = fecha == null ? 'sin registro de sincronización' : hace(fecha);
  final uid = AuthService().userId;
  final pendientes = uid == null
      ? await db.countPendingOps()
      : (await db.pendingOpsDe(uid)).length;
  if (pendientes <= 0) return 'Última sincronización con el gym: '
      '$base (sin operaciones en cola)';
  return 'Última sincronización con el gym: $base '
      '(más $pendientes ${pendientes == 1 ? 'operación tuya' : 'operaciones tuyas'} en cola sin subir)';
}

/// B2: la base explicada en sencillo (definición única de NominaCalc:
/// clientes distintos que pagaron el mes vigente; fuera Cuentas a la
/// Casa y fuera quienes vencen dentro de este mismo mes).
String textoBaseNominaExplicada(int clientesPagados, int tarifa) {
  final base = clientesPagados * tarifa;
  return 'Tu base del mes: $clientesPagados '
      '${clientesPagados == 1 ? 'cliente que pagó' : 'clientes que pagaron'} '
      'el mes vigente × $tarifa CUP = $base CUP. '
      'Cuentan los clientes distintos con pago este mes; no cuentan '
      'las Cuentas a la Casa ni quienes vencen dentro de este mismo '
      'mes (su pago todavía no es de este mes). El pago se hace el '
      'último día del mes.';
}

// ---------------------------------------------------------------------------
// F4: avisos del dueño
// ---------------------------------------------------------------------------

/// Aviso del dueño tal como baja por el espejo `avisos_entrenadores`.
/// Contrato de campos (vía del servidor): titulo, mensaje, modo
/// ('una_vez' | 'descartable'), activo (1/0), inicia_en y termina_en
/// (fechas ISO Habana, opcionales). Sin modo = 'una_vez'.
/// Aviso del dueño tal como baja por el espejo
/// `avisos_entrenadores` (contrato servidor 59f2ffd).
/// Entrenadores destino de avisos (siembra canónica; el servidor
/// valida contra trainers y rechaza cualquier otro id, así que una
/// constante desactualizada solo falla cerrada, nunca abre la puerta).
const Map<int, String> kEntrenadoresAviso = {
  969869611: 'Duany',
  1403501391: 'Gabriel',
};

/// Nombre para mostrar un destinatario de aviso (null = todos).
String nombreDestinoAviso(int? telegramId) =>
    telegramId == null ? 'Todos' : (kEntrenadoresAviso[telegramId] ?? 'Entrenador');

class AvisoEntrenador {
  final String id;
  final String titulo;
  final String mensaje;
  final String modo; // una_vez | descartable
  final bool activo;
  final String? vigenteDesde; // YYYY-MM-DD
  final String? vigenteHasta; // YYYY-MM-DD
  /// Destinatario (1.19): null = todos los entrenadores; si trae un
  /// telegram_id, solo ese entrenador lo ve como PopUp.
  final int? destinatarioTelegramId;

  const AvisoEntrenador({
    required this.id,
    required this.titulo,
    required this.mensaje,
    this.modo = 'una_vez',
    this.activo = true,
    this.vigenteDesde,
    this.vigenteHasta,
    this.destinatarioTelegramId,
  });

  factory AvisoEntrenador.fromMirror(Map<String, dynamic> m) {
    String? fecha(String? v) =>
        (v != null && v.length >= 10) ? v.substring(0, 10) : null;
    final destRaw = m['destinatario_telegram_id'];
    final dest = destRaw is num
        ? destRaw.toInt()
        : int.tryParse('$destRaw');
    return AvisoEntrenador(
      id: '${m['id'] ?? ''}',
      titulo: '${m['titulo'] ?? 'Aviso del dueño'}',
      mensaje: '${m['mensaje'] ?? ''}',
      modo: '${m['modo'] ?? 'una_vez'}',
      activo: _enteroTolB3(m['activo']) != 0 &&
          '${m['activo'] ?? ''}' != '0' &&
          m['activo'] != false,
      vigenteDesde: fecha(_textoTolB3(m['vigente_desde'] ?? m['inicia_en'])),
      vigenteHasta: fecha(_textoTolB3(m['vigente_hasta'] ?? m['termina_en'])),
      destinatarioTelegramId: dest,
    );
  }

  /// Vigente hoy (Habana) según activo + ventana opcional.
  bool vigente(String hoyHabana) {
    if (!activo) return false;
    if (vigenteDesde != null && vigenteDesde!.compareTo(hoyHabana) > 0) {
      return false;
    }
    if (vigenteHasta != null && vigenteHasta!.compareTo(hoyHabana) < 0) {
      return false;
    }
    return true;
  }

  /// ¿Este teléfono debe ver el aviso como PopUp? El dueño los ve
  /// todos (los gestiona); un entrenador solo ve los de todos y los
  /// dirigidos a él. Sin este filtro, un aviso para Duany le saldría
  /// también a Gabriel.
  bool visiblePara({required bool esDueno, required int? miTelegramId}) {
    if (esDueno) {
      return true;
    }
    if (destinatarioTelegramId == null) {
      return true;
    }
    // Argón avisos #2: si no sabemos quién es este teléfono, no ve
    // avisos dirigidos (antes el == null daba false igual, pero
    // implícito; ahora fail-closed explícito).
    if (miTelegramId == null) {
      return false;
    }
    return destinatarioTelegramId == miTelegramId;
  }

  /// JSON del espejo local (activo 1/0, como el resto de espejos).
  Map<String, dynamic> toJson() => {
        'id': id,
        'titulo': titulo,
        'mensaje': mensaje,
        'modo': modo,
        'activo': activo ? 1 : 0,
        if (vigenteDesde != null) 'vigente_desde': vigenteDesde,
        if (vigenteHasta != null) 'vigente_hasta': vigenteHasta,
        if (destinatarioTelegramId != null)
          'destinatario_telegram_id': destinatarioTelegramId,
      };
}

/// GEN-10: un «visto» de aviso tal como baja por el espejo
/// `avisos_vistos`. La identidad la selló el servidor desde el
/// dispositivo (telegram_id + nombre); el nombre visible prefiere
/// el canónico de [kEntrenadoresAviso].
class VistoAviso {
  final String avisoId;
  final int telegramId;
  final String nombreServidor;
  final String? vistoEn; // ISO Habana tal como lo guardó el servidor
  final bool descartado;

  const VistoAviso({
    required this.avisoId,
    required this.telegramId,
    this.nombreServidor = '',
    this.vistoEn,
    this.descartado = false,
  });

  factory VistoAviso.fromMirror(Map<String, dynamic> m) {
    final telRaw = m['telegram_id'];
    final tel = telRaw is num ? telRaw.toInt() : int.tryParse('$telRaw');
    return VistoAviso(
      avisoId: '${m['aviso_id'] ?? ''}',
      telegramId: tel ?? 0,
      nombreServidor: '${m['nombre'] ?? ''}',
      vistoEn: (_textoTolB3(m['visto_en'])?.isEmpty ?? true)
          ? null
          : _textoTolB3(m['visto_en']),
      descartado: _enteroTolB3(m['descartado']) == 1 ||
          '${m['descartado'] ?? ''}' == '1' ||
          m['descartado'] == true,
    );
  }

  String get nombreVisible {
    final canonico = kEntrenadoresAviso[telegramId];
    if (canonico != null) return canonico;
    return nombreServidor.isNotEmpty ? nombreServidor : 'Entrenador';
  }
}

/// A10-07·i: agrupa los vistos por aviso una sola vez
/// (el orden dentro de cada grupo es el de la lista).
Map<String, List<VistoAviso>> agruparVistosPorAviso(
    List<VistoAviso> vistos) {
  final salida = <String, List<VistoAviso>>{};
  for (final v in vistos) {
    (salida[v.avisoId] ??= []).add(v);
  }
  return salida;
}

/// Vistos de UN aviso (los demás se quedan fuera).
List<VistoAviso> vistosDeAviso(List<VistoAviso> vistos, String avisoId) =>
    [for (final v in vistos) if (v.avisoId == avisoId) v];

const List<String> _mesesVistoCorto = [
  'ene', 'feb', 'mar', 'abr', 'may', 'jun',
  'jul', 'ago', 'sep', 'oct', 'nov', 'dic',
];

/// '2026-11-08T07:42:…' → '8 nov, 07:42'. Se lee de la propia
/// cadena ISO (hora Habana guardada) sin convertir zonas; si
/// no rima con el formato, cadena vacía.
/// A2-09·C: regex compartida de la fecha ISO corta.
final _reFechaIsoCortaB3 =
    RegExp(r'^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2})');

String fechaVistoCorta(String? iso) {
  if (iso == null) return '';
  final m = _reFechaIsoCortaB3.firstMatch(iso);
  if (m == null) return '';
  final mes = int.parse(m[2]!);
  if (mes < 1 || mes > 12) return '';
  return '${int.parse(m[3]!)} ${_mesesVistoCorto[mes - 1]}, '
      '${m[4]}:${m[5]}';
}

String _uneNombres(List<String> nombres) {
  if (nombres.length <= 1) return nombres.join();
  if (nombres.length == 2) return '${nombres[0]} y ${nombres[1]}';
  return '${nombres.sublist(0, nombres.length - 1).join(', ')} '
      'y ${nombres.last}';
}

/// GEN-10: la frase «Visto por …» de la tarjeta del aviso.
/// - Dirigido: «Visto por Duany · 8 nov, 07:42» o «Aún no lo vio».
/// - Para todos: «Visto por Duany y Gabriel», «Visto por Duany
///   · falta Gabriel» o «Aún no lo vio nadie».
String textoVistoPor(AvisoEntrenador aviso, List<VistoAviso> vistos) {
  // P-GES-68: el destinatario/visto CENTINELA desaparece
  // de «Visto por» — la fila sin telegram_id (0) y sin
  // nombre no es un entrenador: antes contaba como un
  // «Entrenador» anónimo visto.
  final reales = [for (final v in vistos) if (vistoEsIdentificable(v)) v];
  final dest = aviso.destinatarioTelegramId;
  if (dest != null) {
    for (final v in reales) {
      if (v.telegramId != dest) continue;
      final fecha = fechaVistoCorta(v.vistoEn);
      return fecha.isEmpty
          ? 'Visto por ${v.nombreVisible}'
          : 'Visto por ${v.nombreVisible} · $fecha';
    }
    return 'Aún no lo vio';
  }
  if (reales.isEmpty) return 'Aún no lo vio nadie';
  final vistosPorId = {for (final v in reales) v.telegramId: v};
  final nombresVistos = <String>[];
  final faltan = <String>[];
  for (final e in kEntrenadoresAviso.entries) {
    final v = vistosPorId[e.key];
    if (v != null) {
      nombresVistos.add(v.nombreVisible);
    } else {
      faltan.add(e.value);
    }
  }
  // Vistos de alguien fuera de la siembra canónica también
  // cuentan como vistos (su nombre viaja en la fila).
  for (final v in reales) {
    if (!kEntrenadoresAviso.containsKey(v.telegramId) &&
        !nombresVistos.contains(v.nombreVisible)) {
      nombresVistos.add(v.nombreVisible);
    }
  }
  if (nombresVistos.isEmpty) return 'Aún no lo vio nadie';
  if (faltan.isEmpty) return 'Visto por ${_uneNombres(nombresVistos)}';
  return 'Visto por ${_uneNombres(nombresVistos)} · '
      'falta ${_uneNombres(faltan)}';
}

/// P-GES-68: el estado EFECTIVO de envío de un aviso,
/// cruzando el espejo con la cola de ops. Antes la lista
/// solo decía «Activo/Inactivo» (su vigencia), y un aviso
/// recién creado sin red parecía publicado estando solo
/// en este teléfono.
enum EstadoEfectivoAviso {
  /// Hay una op de guardado pendiente o en error: el
  /// aviso aún no subió.
  encolado('En cola: aún no subió'),

  /// Está en el espejo y no queda op suya pendiente.
  enviado('Enviado'),

  /// No está en el espejo ni tiene op pendiente: su
  /// guardado no se puede confirmar desde este teléfono.
  sinConfirmar('Sin confirmar');

  const EstadoEfectivoAviso(this.palabra);

  /// El estado en palabra, para el chip de la lista.
  final String palabra;
}

/// El estado efectivo de un aviso según su presencia en
/// el espejo y su op pendiente. PURA.
EstadoEfectivoAviso estadoEfectivoAviso({
  required bool enEspejo,
  required bool opPendiente,
}) {
  if (opPendiente) return EstadoEfectivoAviso.encolado;
  if (enEspejo) return EstadoEfectivoAviso.enviado;
  return EstadoEfectivoAviso.sinConfirmar;
}

/// ¿Alguna op pendiente/en error es el guardado de ESTE
/// aviso? Las ops viajan con el payload como JSON (o como
/// mapa, según la vía que las entregue). PURA.
bool avisoTieneOpPendiente(
    List<Map<String, dynamic>> opsPendientes, String avisoId) {
  if (avisoId.isEmpty) return false;
  for (final op in opsPendientes) {
    if (op['tipo'] != kTipoOpUpsertAvisoEntrenador) continue;
    final crudo = op['payload'];
    Map<String, dynamic>? p;
    if (crudo is Map) {
      p = Map<String, dynamic>.from(crudo);
    } else if (crudo is String) {
      try {
        final d = jsonDecode(crudo);
        if (d is Map) p = Map<String, dynamic>.from(d);
      } catch (_) {
        p = null;
      }
    }
    if (p != null && '${p['id'] ?? ''}' == avisoId) return true;
  }
  return false;
}

/// P-GES-68: ¿este «visto» identifica a un entrenador de
/// verdad? La fila centinela (telegram_id 0 o ausente, sin
/// nombre del servidor) NO es una persona: no puede
/// aparecer en «Visto por». PURA.
bool vistoEsIdentificable(VistoAviso v) =>
    v.telegramId != 0 ||
    v.nombreServidor.trim().isNotEmpty;

class AvisosEntrenadorService {
  AvisosEntrenadorService._();
  static final AvisosEntrenadorService instance =
      AvisosEntrenadorService._();

  /// P-GES-68: el estado efectivo de envío de cada aviso
  /// de la lista (espejo × ops pendientes), para el chip
  /// de la pantalla de avisos.
  Future<Map<String, EstadoEfectivoAviso>> estadosEfectivos(
      List<AvisoEntrenador> avisos) async {
    final db = LocalDb.instance;
    final filas = await db.allMirror('avisos_entrenadores');
    final enEspejo = {for (final f in filas) '${f['id'] ?? ''}'};
    final ops = await db.pendingOps();
    return {
      for (final a in avisos)
        a.id: estadoEfectivoAviso(
          enEspejo: enEspejo.contains(a.id),
          opPendiente: avisoTieneOpPendiente(ops, a.id),
        ),
    };
  }

  /// Avisos vigentes hoy que este teléfono aún NO vio (cruce espejo
  /// × avisos_vistos_local). El sync jamás dispara el PopUp: solo
  /// la pantalla Home observa esta lista.
  Future<List<AvisoEntrenador>> vigentesSinVer() async {
    final db = LocalDb.instance;
    final filas = await db.allMirror('avisos_entrenadores');
    final vistos = await db.avisosVistosIds();
    final hoy = hoyHabanaIso();
    final out = <AvisoEntrenador>[];
    for (final f in filas) {
      final a = AvisoEntrenador.fromMirror(f);
      if (a.id.isEmpty || vistos.contains(a.id)) continue;
      if (!a.vigente(hoy)) continue;
      if (!a.visiblePara(
          esDueno: AuthService().isOwner,
          miTelegramId: AuthService().telegramId)) {
        continue;
      }
      out.add(a);
    }
    return out;
  }

  /// Marca visto al MONTARSE el PopUp (modo 'una_vez') o al tocar
  /// «Entendido / Cerrar» (modo 'descartable'). Transacción SQLite,
  /// nunca RAM ni acoplado al sync.
  Future<void> marcarVisto(AvisoEntrenador aviso,
      {bool descartado = false}) async {
    final insertado = await LocalDb.instance
        .marcarAvisoVisto(aviso.id, descartado: descartado);
    // GEN-10: solo el primer visto sube, y solo desde un
    // entrenador (el dueño no emite acuses de sus propios
    // avisos). La op nunca bloquea el PopUp: es respaldo.
    if (!insertado || AuthService().isOwner) return;
    await LocalDb.instance.queueOp(
      opUuid: const Uuid().v4(),
      tipo: kTipoOpMarcarAvisoVisto,
      payload: {'aviso_id': aviso.id, 'descartado': descartado},
    );
    // 1.36 H-C3 (136-1080, GF-120): push inmediato, como en
    // pedir (antes el acuse esperaba al ciclo del motor).
    unawaited(SyncEngine.instance.push().then((_) {},
        onError: (_) {}));
  }

  /// Crear o editar un aviso (SOLO dueño; el servidor lo refuerza).
  /// Viaja por sync_ops para que suba aunque el dueño esté sin red;
  /// el puente lo publica en el espejo y los entrenadores lo bajan.
  /// Payload PLANO del contrato (59f2ffd): {id?, titulo, mensaje?,
  /// modo, activo?, vigente_desde?, vigente_hasta?} — NUNCA anidado
  /// bajo 'aviso'. Sin id, el servidor genera el uuid; la app manda
  /// siempre uno para que la fila optimista y la del servidor sean
  /// la misma (sin duplicados tras el pull).
  Future<void> guardar(AvisoEntrenador aviso) async {
    if (!AuthService().isOwner) {
      throw Exception('Solo el dueño puede publicar avisos');
    }
    final id = aviso.id.isNotEmpty ? aviso.id : const Uuid().v4();
    // 1.50 (A2-20·C): op + reflejo optimista en UNA transacción
    // — antes un fallo entre ambos dejaba «op sí, espejo no» y
    // el reintento con id vacío duplicaba el aviso.
    final ldb = LocalDb.instance;
    final d = await ldb.db;
    await d.transaction((txn) async {
    await ldb.queueOp(
      opUuid: const Uuid().v4(),
      tipo: kTipoOpUpsertAvisoEntrenador,
      txn: txn,
      payload: {
        'id': id,
        'titulo': aviso.titulo,
        'mensaje': aviso.mensaje,
        'modo': aviso.modo,
        'activo': aviso.activo,
        if (aviso.vigenteDesde != null)
          'vigente_desde': aviso.vigenteDesde,
        if (aviso.vigenteHasta != null)
          'vigente_hasta': aviso.vigenteHasta,
        if (aviso.destinatarioTelegramId != null)
          'destinatario_telegram_id': aviso.destinatarioTelegramId,
      },
    );
    // Optimista local: el aviso aparece en Administración sin
    // esperar al pull (el pull confirma o corrige después).
    final fila = aviso.copyWith(id: id).toJson()
      ..['creada_ts'] = isoHabana(ahoraHabana());
    await ldb.actualizarMirrorTextoOptimista(
        'avisos_entrenadores', id, fila,
        txn: txn);
    });
    // 1.36 H-C3 (136-1080, GF-120): push inmediato tras
    // encolar el aviso (otros teléfonos lo ven sin esperar
    // al ciclo del motor).
    unawaited(SyncEngine.instance.push().then((_) {},
        onError: (_) {}));
  }

  /// Desactivar un aviso (no se borra: queda el registro).
  Future<void> desactivar(AvisoEntrenador aviso) async =>
      guardar(aviso.copyWith(activo: false));

  Future<List<AvisoEntrenador>> todos() async {
    final filas = await LocalDb.instance.allMirror('avisos_entrenadores');
    final out = [for (final f in filas) AvisoEntrenador.fromMirror(f)];
    out.sort((a, b) => b.titulo.compareTo(a.titulo));
    return out;
  }

  /// GEN-10: vistos que bajaron por el espejo `avisos_vistos`
  /// (solo lo descarga el dueño; en un entrenador devuelve la
  /// lista vacía porque su teléfono ni pide la tabla).
  Future<List<VistoAviso>> vistos() async {
    final filas = await LocalDb.instance.allMirror('avisos_vistos');
    return [for (final f in filas) VistoAviso.fromMirror(f)];
  }
}

// Pública (no _CopiaAviso privada): los tests deben poder llamar a
// copyWith; una extensión privada solo es visible dentro de este archivo.
extension CopiaAviso on AvisoEntrenador {
  AvisoEntrenador copyWith(
          {bool? activo,
          String? id,
          int? destinatarioTelegramId,
          bool limpiarDestinatario = false}) =>
      AvisoEntrenador(
        id: id ?? this.id,
        titulo: titulo,
        mensaje: mensaje,
        modo: modo,
        activo: activo ?? this.activo,
        vigenteDesde: vigenteDesde,
        vigenteHasta: vigenteHasta,
        // Argón avisos #4: pasar destinatarioTelegramId: null antes
        // conservaba el viejo por ??; con limpiarDestinatario se
        // puede volver a «Todos» de verdad.
        destinatarioTelegramId: limpiarDestinatario
            ? null
            : (destinatarioTelegramId ?? this.destinatarioTelegramId),
      );
}

// ---------------------------------------------------------------------------
// F3: solicitudes de adelanto (tabla SEPARADA de adelantos)
// ---------------------------------------------------------------------------

/// 1.36 H-C3 (136-1078, GF-118): etiqueta LEGIBLE del estado
/// de una solicitud (adelanto o relleno): la UI no debe
/// pintar el código crudo («por_enviar», «atendida» salían
/// tal cual en las listas). PURA.
String etiquetaEstadoSolicitud(String estado) => switch (estado) {
      'pendiente' => 'Pendiente',
      'por_enviar' => 'Por enviar',
      'aprobado' => 'Aprobado',
      'rechazado' => 'Rechazado',
      'rechazada' => 'Rechazada',
      'atendida' => 'Atendida',
      'cerrada' => 'Cerrada',
      // 20×20 T5 · M01-07: un estado ausente o desconocido
      // NO se inventa como «Pendiente» — pendiente es un
      // dato, no el cajón de lo que no se sabe.
      _ => 'Sin estado',
    };

/// Solicitud tal como baja por el espejo `solicitudes_adelanto`
/// (contrato servidor 59f2ffd: SIN columna entrenador_id; la
/// identidad del entrenador es su telegram_id).
class SolicitudAdelanto {
  final String id;
  final int? entrenadorTelegramId;
  final String? entrenadorNombre;
  final String? entrenador; // usuario APK (etiqueta)
  final double monto;

  /// 20×20 T5 · M01-07: false si el espejo trajo el monto
  /// ilegible o ausente. [monto] conserva el 0 histórico
  /// por compatibilidad de lectura, pero ninguna superficie
  /// puede presentarlo ni decidir sobre él: manda
  /// [montoValido].
  final bool montoLegible;
  final String motivo;
  final String estado; // pendiente | aprobado | rechazado
  final String? creadoEn;
  final String? resueltoEn;
  final String? resueltoPor;
  final String? resueltoPorNombre;
  final String? motivoResolucion;

  /// Destino elegido por el dueño al aprobar (contrato F3
  /// a7556fd): 'nomina' (descuenta solo de la nómina) o
  /// 'pendiente' (descuenta del pendiente a entregar y además
  /// aparece en el libro de nómina). Null = sin dato (filas
  /// viejas o aún pendientes).
  final String? destinoResolucion;

  /// P-GES-87: método con que se pagó el adelanto aprobado
  /// ('efectivo' | 'transferencia'), tal como el servidor lo
  /// publica en el espejo (`metodo_resolucion`). Null = sin
  /// dato (filas viejas o aún pendientes): la fila resuelta
  /// muestra método+destino SOLO con dato, nunca inventado.
  final String? metodoResolucion;

  /// P-GES-87: método/destino que lleva la op de resolución
  /// AÚN EN COLA de este teléfono (overlay): la fila con la
  /// decisión encolada enseña qué se decidió, no solo que se
  /// decidió.
  final String? metodoOpResolucion;
  final String? destinoOpResolucion;

  /// 1.30 (Oleada 2): llave de la op que originó la solicitud
  /// (la publica el servidor en el espejo). Es la llave EXACTA
  /// de deduplicación contra la op aún en cola en este
  /// teléfono. Null en filas viejas (anteriores a la cadena
  /// op_uuid) o si un eslabón la pierde — para ese caso vive
  /// el fallback de [solicitudesConPendientes].
  final String? opUuid;

  /// 1.39 (Argón M6-02): estado de la op de RESOLUCIÓN que
  /// este teléfono encoló para esta solicitud, leído de la
  /// cola (overlay NO destructivo, patrón de Reservas): el
  /// espejo NUNCA se sobrescribe con el estado final, así
  /// que si el servidor rechaza la op, la fila vuelve sola
  /// a su estado real en el siguiente ciclo. Valores:
  /// 'encolada' (pendiente/enviada), 'error' (la subida
  /// falló y el motor reintenta) o 'rechazada' (el servidor
  /// la rechazó: la decisión NO se aplicó). Null = este
  /// teléfono no tiene ninguna op de resolución para ella.
  final String? estadoOpResolucion;

  /// 1.39 (Argón M6-02): la decisión que la op de resolución
  /// lleva ('aprobado' | 'rechazado'), para enseñarla junto
  /// al estado de la op sin fingir que ya es el estado de
  /// la solicitud.
  final String? decisionOpResolucion;

  /// 1.39 (Argón M6-02): motivo que el servidor devolvió al
  /// rechazar la op de resolución (de su resultado). Solo
  /// con [estadoOpResolucion] == 'rechazada' o 'error'.
  final String? motivoOpResolucion;

  const SolicitudAdelanto({
    required this.id,
    required this.monto,
    this.montoLegible = true,
    required this.motivo,
    required this.estado,
    this.entrenadorTelegramId,
    this.entrenadorNombre,
    this.entrenador,
    this.creadoEn,
    this.resueltoEn,
    this.resueltoPor,
    this.resueltoPorNombre,
    this.motivoResolucion,
    this.destinoResolucion,
    this.metodoResolucion,
    this.metodoOpResolucion,
    this.destinoOpResolucion,
    this.opUuid,
    this.estadoOpResolucion,
    this.decisionOpResolucion,
    this.motivoOpResolucion,
  });

  /// 1.39 (Argón M6-02): copia con el overlay de la op de
  /// resolución puesto (el resto de campos, intactos).
  SolicitudAdelanto conOverlayResolucion({
    required String? estadoOp,
    required String? decisionOp,
    required String? motivoOp,
    String? metodoOp,
    String? destinoOp,
  }) {
    return SolicitudAdelanto(
      id: id,
      monto: monto,
      montoLegible: montoLegible,
      motivo: motivo,
      estado: estado,
      entrenadorTelegramId: entrenadorTelegramId,
      entrenadorNombre: entrenadorNombre,
      entrenador: entrenador,
      creadoEn: creadoEn,
      resueltoEn: resueltoEn,
      resueltoPor: resueltoPor,
      resueltoPorNombre: resueltoPorNombre,
      motivoResolucion: motivoResolucion,
      destinoResolucion: destinoResolucion,
      metodoResolucion: metodoResolucion,
      metodoOpResolucion: metodoOp,
      destinoOpResolucion: destinoOp,
      opUuid: opUuid,
      estadoOpResolucion: estadoOp,
      decisionOpResolucion: decisionOp,
      motivoOpResolucion: motivoOp,
    );
  }

  factory SolicitudAdelanto.fromMirror(Map<String, dynamic> m) {
    // M01-07: monto y estado se leen SIN inventar — un
    // monto ilegible queda marcado (montoLegible=false, no
    // un 0 presentable) y un estado ausente queda vacío
    // (su etiqueta será «Sin estado», no «Pendiente»).
    final montoLeido = _numTolB3(m['monto']);
    return SolicitudAdelanto(
      id: '${m['id'] ?? ''}',
      entrenadorTelegramId: LocalDb.normalizarTelegramId(
          m['entrenador_telegram_id'] ?? m['telegram_id']),
      entrenadorNombre: _textoTolB3(m['entrenador_nombre']),
      entrenador: _textoTolB3(m['entrenador']),
      monto: montoLeido ?? 0,
      montoLegible: montoLeido != null,
      motivo: '${m['motivo'] ?? ''}',
      estado: _textoTolB3(m['estado']) ?? '',
      creadoEn: _textoTolB3(m['creado_en']),
      resueltoEn: _textoTolB3(m['resuelto_en']),
      resueltoPor: m['resuelto_por'] != null
          ? '${m['resuelto_por']}'
          : null,
      resueltoPorNombre: _textoTolB3(m['resuelto_por_nombre']),
      motivoResolucion: _textoTolB3(m['motivo_resolucion']),
      destinoResolucion: _textoTolB3(m['destino_resolucion']),
      metodoResolucion: _textoTolB3(m['metodo_resolucion']),
      opUuid: _textoTolB3(m['op_uuid']),
    );
  }

  /// Etiqueta en palabras claras del destino de un adelanto
  /// aprobado (null si no hay dato).
  String? get destinoEtiqueta => switch (destinoResolucion) {
        'nomina' => 'Nómina',
        'pendiente' => 'Pendiente a entregar',
        _ => null,
      };

  /// P-GES-87: etiqueta del método registrado del adelanto
  /// aprobado (null si no hay dato).
  String? get metodoEtiqueta => switch (metodoResolucion) {
        'efectivo' => 'Efectivo',
        'transferencia' => 'Transferencia',
        _ => null,
      };

  /// P-GES-87: etiqueta del método que lleva la op de
  /// resolución en cola (null si la op no lo trae).
  String? get metodoOpEtiqueta => switch (metodoOpResolucion) {
        'efectivo' => 'Efectivo',
        'transferencia' => 'Transferencia',
        _ => null,
      };

  /// P-GES-87: etiqueta del destino que lleva la op de
  /// resolución en cola.
  String? get destinoOpEtiqueta => switch (destinoOpResolucion) {
        'nomina' => 'Nómina',
        'pendiente' => 'Pendiente a entregar',
        _ => null,
      };

  bool get pendiente => estado == 'pendiente';

  /// M01-07: el monto solo manda si se leyó de verdad y
  /// es positivo — un monto ilegible (0 de compatibilidad)
  /// no es decidible ni presentable como cifra.
  bool get montoValido => montoLegible && monto > 0;

  Map<String, dynamic> toJson() => {
        'id': id,
        if (entrenadorTelegramId != null)
          'entrenador_telegram_id': entrenadorTelegramId,
        if (entrenadorNombre != null)
          'entrenador_nombre': entrenadorNombre,
        if (entrenador != null) 'entrenador': entrenador,
        'monto': monto,
        'motivo': motivo,
        'estado': estado,
        if (creadoEn != null) 'creado_en': creadoEn,
        if (resueltoEn != null) 'resuelto_en': resueltoEn,
        if (resueltoPor != null) 'resuelto_por': resueltoPor,
        if (resueltoPorNombre != null)
          'resuelto_por_nombre': resueltoPorNombre,
        if (motivoResolucion != null)
          'motivo_resolucion': motivoResolucion,
        if (destinoResolucion != null)
          'destino_resolucion': destinoResolucion,
        if (metodoResolucion != null)
          'metodo_resolucion': metodoResolucion,
        if (opUuid != null) 'op_uuid': opUuid,
      };
}

/// 1.30 (Oleada 2, MEDIA-02): normalización del motivo de un
/// adelanto para COMPARAR (nunca para guardar): recorta, pasa
/// a minúsculas y deja un solo espacio entre palabras.
/// «Almuerzo » y «almuerzo» son el mismo motivo — con la
/// comparación cruda, un espacio del teclado predictivo
/// burlaba la puerta anti-duplicado y el fallback de abajo.
/// A2-09·C: regex compartida de espacios (antes por llamada).
final _reEspaciosB3 = RegExp(r'\s+');

String normalizarMotivoAdelanto(String motivo) =>
    motivo.trim().toLowerCase().replaceAll(_reEspaciosB3, ' ');

/// PURO (testeable sin BD): espejo + ops `solicitar_adelanto`
/// aún VIVAS en la cola de este teléfono (los TRES estados:
/// 'pendiente', 'enviada', 'error'), como filas con estado
/// 'por_enviar'. Payload malformado o sin monto/motivo se
/// ignora (contrato histórico).
///
/// 1.30 (Oleada 2, espejo del H-03 de rellenos pero con llave
/// exacta): antes solo entraba 'pendiente' — la 'enviada' cuya
/// respuesta se perdió desaparecía de «mías» hasta el pull y
/// la 'error' se tiraba en silencio. Ahora:
/// - Deduplicación EXACTA: si el espejo ya trae una fila con
///   el mismo op_uuid que la op (cualquier estado de la fila),
///   la op ES esa fila ya aterrizada: se salta.
/// - Fallback (MEDIA-02): si la fila espejo trae op_uuid null
///   (un eslabón de la cadena columna→puente→select perdió la
///   llave), SOLO para ops en 'enviada' — la 'pendiente' aún
///   no pudo aterrizar —: misma identidad (entrenador, monto y
///   motivo normalizado) y creada_ts dentro de ±5 min del
///   creado_en del espejo ⇒ se trata como la misma y se
///   salta, avisando por [registrarDiagnostico]. El fallback
///   tapa el síntoma; el aviso delata el eslabón roto.
List<SolicitudAdelanto> solicitudesConPendientes({
  required List<SolicitudAdelanto> espejo,
  required List<Map<String, dynamic>> opsPendientes,
  void Function(String mensaje)? registrarDiagnostico,

  /// 1.39 (Argón M6-02): ops `solicitar_adelanto` que el
  /// servidor RECHAZÓ. Antes la fusión solo admitía los
  /// estados vivos y un pedido rechazado DESAPARECÍA en
  /// silencio de «mías» (el entrenador creía que seguía en
  /// curso). Ahora cada rechazada reciente se pinta como
  /// fila con estado 'rechazada' y el motivo del servidor,
  /// para que el entrenador sepa que no prosperó y por qué.
  List<Map<String, dynamic>> opsRechazadas = const [],

  /// 1.39 (Argón M6-02): instante de referencia de la
  /// ventana de recencia de las rechazadas (30 días: el
  /// ciclo de nómina y un margen; una rechazada vieja ya
  /// tuvo su momento de ser vista). Sin [ahora] no se
  /// aplica ventana (los tests puros mandan).
  DateTime? ahora,
}) {
  final out = [...espejo];
  final uuidsEspejo = <String>{
    for (final s in espejo)
      if (s.opUuid != null && s.opUuid!.isNotEmpty) s.opUuid!,
  };
  final espejoSinLlave = [
    for (final s in espejo)
      if (s.opUuid == null || s.opUuid!.isEmpty) s,
  ];
  for (final op in opsPendientes) {
    if (op['tipo'] != kTipoOpSolicitarAdelanto) continue;
    final estadoOp = '${op['estado'] ?? ''}';
    if (estadoOp != 'pendiente' &&
        estadoOp != 'enviada' &&
        estadoOp != 'error') {
      continue;
    }
    final opUuid = '${op['op_uuid'] ?? ''}';
    if (opUuid.isNotEmpty && uuidsEspejo.contains(opUuid)) continue;
    try {
      final p =
          jsonDecode(op['payload'] as String) as Map<String, dynamic>;
      final monto = (p['monto'] as num?)?.toDouble();
      final motivo = '${p['motivo'] ?? ''}'.trim();
      if (monto == null || monto <= 0 || motivo.isEmpty) continue;
      if (estadoOp == 'enviada' && espejoSinLlave.isNotEmpty) {
        final creadaOp = DateTime.tryParse('${op['creada_ts'] ?? ''}');
        final tidOp = LocalDb.normalizarTelegramId(op['telegram_id']);
        final esLaMisma = espejoSinLlave.any((s) {
          if (tidOp != null &&
              s.entrenadorTelegramId != null &&
              s.entrenadorTelegramId != tidOp) {
            return false;
          }
          if (s.monto != monto) return false;
          if (normalizarMotivoAdelanto(s.motivo) !=
              normalizarMotivoAdelanto(motivo)) {
            return false;
          }
          final creadaEspejo = DateTime.tryParse(s.creadoEn ?? '');
          if (creadaOp == null || creadaEspejo == null) return false;
          return creadaOp.difference(creadaEspejo).abs() <=
              const Duration(minutes: 5);
        });
        if (esLaMisma) {
          registrarDiagnostico?.call(
              'op_uuid ausente en espejo de adelanto: la op '
              '$opUuid (enviada) se tapó por identidad y ventana '
              'de ±5 min');
          continue;
        }
      }
      out.add(SolicitudAdelanto(
        id: 'op:$opUuid',
        monto: monto,
        motivo: motivo,
        estado: 'por_enviar',
        creadoEn: '${op['creada_ts'] ?? ''}',
      ));
    } catch (_) {}
  }
  // 1.39 (Argón M6-02): las rechazadas por el servidor se
  // enseñan, no se tragan. Una op cuyo op_uuid ya aterrizó
  // en el espejo NO fue rechazada de verdad (el servidor
  // la aceptó): se salta. Las vivas ya salieron arriba como
  // 'por_enviar' y no pueden estar también rechazadas.
  for (final op in opsRechazadas) {
    if (op['tipo'] != kTipoOpSolicitarAdelanto) continue;
    if ('${op['estado'] ?? ''}' != 'rechazada') continue;
    final opUuid = '${op['op_uuid'] ?? ''}';
    if (opUuid.isNotEmpty && uuidsEspejo.contains(opUuid)) continue;
    final creadaOp = DateTime.tryParse('${op['creada_ts'] ?? ''}');
    if (ahora != null &&
        creadaOp != null &&
        ahora.difference(creadaOp) > const Duration(days: 30)) {
      continue;
    }
    try {
      final p =
          jsonDecode(op['payload'] as String) as Map<String, dynamic>;
      final monto = (p['monto'] as num?)?.toDouble();
      final motivo = '${p['motivo'] ?? ''}'.trim();
      if (monto == null || monto <= 0 || motivo.isEmpty) continue;
      out.add(SolicitudAdelanto(
        id: 'op-rechazada:$opUuid',
        entrenadorTelegramId:
            LocalDb.normalizarTelegramId(op['telegram_id']),
        monto: monto,
        motivo: motivo,
        estado: 'rechazada',
        creadoEn: '${op['creada_ts'] ?? ''}',
        motivoResolucion: LocalDb.motivoServidorDeOp(op),
        opUuid: opUuid.isEmpty ? null : opUuid,
      ));
    } catch (_) {}
  }
  out.sort((a, b) => (b.creadoEn ?? '').compareTo(a.creadoEn ?? ''));
  return out;
}

/// PURO (testeable sin BD): 1.39 (Argón M6-02) — overlay NO
/// destructivo de las ops `resolver_solicitud_adelanto` de
/// ESTE teléfono sobre las filas del espejo (patrón de
/// Reservas: la verdad viaja en la cola, el espejo no se
/// toca). Antes [SolicitudesAdelantoService.resolver]
/// sobrescribía el espejo con el estado final conservando
/// el sync_seq viejo: si el servidor rechazaba la op, el
/// pull nunca corregía la fila y el dueño veía para
/// siempre una decisión que nunca se aplicó.
///
/// - op 'pendiente'/'enviada' → overlay 'encolada'.
/// - op 'error' → overlay 'error' (el motor la reintenta;
///   la decisión aún no es un hecho).
/// - op 'rechazada' → overlay 'rechazada' con el motivo
///   del servidor: la solicitud sigue en su estado real
///   del espejo y vuelve a ser accionable.
/// - op 'aplicada' → sin overlay: el espejo la reflejará
///   (o ya la refleja) por el pull normal.
/// Si hubiera varias ops para la misma solicitud manda la
/// ÚLTIMA por creada_ts (la lectura llega ordenada ASC).
/// Las ops de solicitudes que no están en el espejo se
/// ignoran: su fila llegará por el pull.
List<SolicitudAdelanto> solicitudesConResoluciones({
  required List<SolicitudAdelanto> espejo,
  required List<Map<String, dynamic>> opsResolucion,
}) {
  final overlayPorId = <String, SolicitudAdelanto>{};
  final porId = {for (final s in espejo) s.id: s};
  for (final op in opsResolucion) {
    if (op['tipo'] != kTipoOpResolverSolicitudAdelanto) continue;
    final estadoOp = '${op['estado'] ?? ''}';
    final estadoOverlay = switch (estadoOp) {
      'pendiente' || 'enviada' => 'encolada',
      'error' => 'error',
      'rechazada' => 'rechazada',
      _ => null,
    };
    if (estadoOverlay == null) continue;
    try {
      final p =
          jsonDecode(op['payload'] as String) as Map<String, dynamic>;
      final solicitudId = '${p['solicitud_id'] ?? ''}';
      final base = porId[solicitudId];
      if (base == null) continue;
      overlayPorId[solicitudId] = base.conOverlayResolucion(
        estadoOp: estadoOverlay,
        decisionOp: _textoTolB3(p['decision']),
        motivoOp: estadoOverlay == 'encolada'
            ? null
            : LocalDb.motivoServidorDeOp(op),
        // P-GES-87: la decisión encolada enseña su método y
        // su destino (viven en el payload de la op).
        metodoOp: _textoTolB3(p['metodo']),
        destinoOp: _textoTolB3(p['destino']),
      );
    } catch (_) {}
  }
  if (overlayPorId.isEmpty) return espejo;
  return [
    for (final s in espejo) overlayPorId[s.id] ?? s,
  ];
}

/// PURO (testeable sin BD): destino efectivo de una solicitud
/// F3 aprobada (B1, Fase A 2026-10-25). Una transferencia NO
/// puede salir de la gaveta del entrenador (el pendiente a
/// entregar es efectivo en mano): transferencia + destino
/// 'pendiente' se fuerza a 'nomina'. El servidor aplica la
/// misma regla; la app la aplica antes de enviar para no
/// mostrar un destino que no se va a cumplir.
String destinoEfectivoF3(
    {required String metodo, required String destino}) {
  if (metodo == 'transferencia' && destino == 'pendiente') {
    return 'nomina';
  }
  return destino;
}

/// 20×20 T5 · M01-09: ¿el destino que viajará es FORZADO
/// (distinto del elegido)? PURO. El forzado nunca es
/// silencioso: quien aprueba lo ve nombrado antes de
/// encolar y en el acuse posterior.
bool destinoFueForzadoF3(
        {required String metodo, required String destino}) =>
    destinoEfectivoF3(metodo: metodo, destino: destino) != destino;

/// 20×20 T5 · M01-08: desenlace TIPADO de pedir un
/// adelanto. Antes `pedir` descartaba la segunda solicitud
/// idéntica con un `return` mudo y la UI anunciaba
/// «Solicitud guardada» sobre un descarte: ahora el
/// llamador sabe si se encoló o si ya vivía una igual.
enum ResultadoPedirAdelanto { encolada, duplicada }

class SolicitudesAdelantoService {
  SolicitudesAdelantoService._();
  static final SolicitudesAdelantoService instance =
      SolicitudesAdelantoService._();

  /// 1.50 (A2-23·C): la última llamada a [mias] no pudo
  /// leer las ops locales vivas: la lista devuelta es solo
  /// el espejo y NO afirma que no haya pendientes locales.
  /// La pantalla lo avisa con reintento (sin error total).
  bool pendientesLocalesNoLeidos = false;

  /// 20×20 T5 · M01-10: la última llamada a
  /// [todasParaDueno] no pudo leer las ops de resolución:
  /// la lista devuelta es el espejo SIN overlay (una
  /// decisión ya encolada puede no verse y una rechazada
  /// por el servidor puede no reaparecer). La pantalla lo
  /// avisa; antes el catch mudo devolvía el espejo pelado
  /// como si fuera la foto completa.
  bool resolucionesNoLeidas = false;

  /// Pedir un adelanto (entrenador). NUNCA escribe en `adelantos`:
  /// la solicitud vive en su espejo hasta que el dueño la resuelva.
  /// Payload del contrato (59f2ffd): {monto: int > 0, motivo} —
  /// la identidad la pone el servidor desde la sesión; cualquier
  /// campo de entrenador en el payload sería solo una etiqueta.
  Future<ResultadoPedirAdelanto> pedir(
      {required double monto, required String motivo}) async {
    if (monto <= 0) throw Exception('El monto debe ser mayor que 0');
    if (monto.truncateToDouble() != monto) {
      throw Exception('El monto debe ser en pesos enteros');
    }
    if (motivo.trim().isEmpty) throw Exception('Escribe el motivo');
    // 1.36 H-C3 (136-1079, GF-119): idempotencia EN EL
    // SERVICIO al pedir: si ya hay una op idéntica viva en
    // la cola (doble toque), no se encola otra — la
    // deduplicación previa de la UI no era atómica.
    // 1.39 (Argón M6-02): la deduplicación solo mira ops
    // VIVAS ('pendiente'/'enviada') y DE LA SESIÓN ACTUAL.
    // Antes incluía las ops en 'error' — que el motor
    // puede no reintentar jamás si el fallo es permanente
    // — y el pedido nuevo se tragaba en silencio sin
    // encolar nada; y no filtraba por telegram_id, así
    // que en un teléfono compartido el pedido idéntico de
    // OTRO entrenador bloqueaba el propio.
    int? tidSesion;
    try {
      tidSesion = AuthService().telegramId;
    } catch (_) {}
    // F1D-16: sin telegram de sesion, fail-closed (no suprimir
    // ni encolar a ciegas en telefono compartido).
    if (tidSesion == null) {
      throw Exception(
          'No se identifico tu sesion: vuelve a entrar e intentalo de nuevo.');
    }
    // 1.50 (A2-16·C): comprobar-y-encolar ATÓMICO en una
    // transacción — entre la comprobación y el encolado ya
    // no caben dos toques que creen dos adelantos. Si la
    // LECTURA falla, se sigue encolando (no cambia qué pasa
    // si la lectura falla): el uuid se genera una vez y el
    // encolado de respaldo es idempotente por él.
    final uuidPeticion = const Uuid().v4();
    var duplicada = false;
    try {
      final dbOps = LocalDb.instance;
      final d = await dbOps.db;
      await d.transaction((txn) async {
        for (final op in await dbOps.pendingOpsLectura(txn: txn)) {
          if ('${op['tipo']}' != kTipoOpSolicitarAdelanto) continue;
          final estadoOp = '${op['estado'] ?? ''}';
          if (estadoOp != 'pendiente' && estadoOp != 'enviada') {
            continue;
          }
          if (tidSesion != null &&
              LocalDb.normalizarTelegramId(op['telegram_id']) !=
                  tidSesion) {
            continue;
          }
          // A2-11·C: payload tolerante compartido (String o Map).
          final pl = LocalDb.payloadMapaDeOp(op);
          if (pl != null &&
              (pl['monto'] as num?)?.toInt() == monto.toInt() &&
              normalizarMotivoAdelanto('${pl['motivo'] ?? ''}') ==
                  normalizarMotivoAdelanto(motivo)) {
            duplicada = true;
            return;
          }
        }
        await dbOps.queueOp(
          opUuid: uuidPeticion,
          tipo: kTipoOpSolicitarAdelanto,
          payload: {
            'monto': monto.toInt(),
            'motivo': motivo.trim(),
          },
          txn: txn,
        );
      });
    } catch (_) {
      if (!duplicada) {
        await LocalDb.instance.queueOp(
          opUuid: uuidPeticion,
          tipo: kTipoOpSolicitarAdelanto,
          payload: {
            'monto': monto.toInt(),
            'motivo': motivo.trim(),
          },
        );
      }
    }
    // M01-08: el descarte por duplicada se DEVUELVE, no
    // se traga — la UI avisa «ya pediste este mismo
    // adelanto» en vez de anunciar un guardado falso.
    if (duplicada) return ResultadoPedirAdelanto.duplicada;
    // 1.30 (Oleada 2): el pedido sale ya (patrón H-03 de
    // rellenos): sin empujón esperaba al próximo ciclo del
    // motor y la ventana invitaba a repetirlo. Un fallo del
    // empujón no tumba el pedido (la op queda en cola y el
    // motor la reintenta en su ciclo).
    unawaited(SyncEngine.instance.push().then((_) {},
        onError: (_) {}));
    return ResultadoPedirAdelanto.encolada;
  }

  Future<List<SolicitudAdelanto>> _todas() async {
    final filas = await LocalDb.instance.allMirror('solicitudes_adelanto');
    final out = [for (final f in filas) SolicitudAdelanto.fromMirror(f)];
    out.sort((a, b) => (b.creadoEn ?? '').compareTo(a.creadoEn ?? ''));
    return out;
  }

  /// Solicitudes del entrenador actual (pendientes y resueltas).
  /// Sin telegram_id no se puede atribuir ninguna: lista vacía en
  /// vez de mostrar solicitudes ajenas.
  /// 19/25: fusiona además las ops `solicitar_adelanto` aún
  /// vivas en la cola de este teléfono: el entrenador ve su
  /// pedido desde que lo toca, no solo cuando sube y baja.
  /// 1.30 (Oleada 2): la fusión lee los TRES estados y deduplica
  /// por op_uuid contra el espejo (con el fallback MEDIA-02 si
  /// la llave llega nula): ver [solicitudesConPendientes].
  /// A2-08·C: el espejo SOLO del entrenador (lectura filtrada
  /// por entrenador_telegram_id en vez del espejo completo).
  Future<List<SolicitudAdelanto>> _espejoDe(int tid) async {
    final filas = await LocalDb.instance.mirrorPorCampoIdNormalizado(
        'solicitudes_adelanto', 'entrenador_telegram_id', tid);
    final out = [for (final f in filas) SolicitudAdelanto.fromMirror(f)];
    out.sort((a, b) => (b.creadoEn ?? '').compareTo(a.creadoEn ?? ''));
    return out;
  }

  Future<List<SolicitudAdelanto>> mias() async {
    pendientesLocalesNoLeidos = false;
    final tid = AuthService().telegramId;
    if (tid == null) return [];
    final miasEspejo = await _espejoDe(tid);
    List<Map<String, dynamic>> ops = [];
    try {
      // 1.30 (Oleada 2): lectura AMPLIA (incluye 'enviada'):
      // con pendingOps() la petición en vuelo ni llegaba al
      // filtro y desaparecía de «mías» (el defecto gemelo que
      // H-03 corrigió en rellenos en la 1.29).
      // A2-08·C: filtradas por autor en SQL (el filtro Dart de
      // abajo se conserva como red).
      ops = await LocalDb.instance.pendingOpsLectura(telegramId: tid);
    } catch (e) {
      // A2-23·C: antes catch mudo y la lista salía como si
      // no hubiera ops vivas (ausencia falsa). Ahora se
      // marca la bandera que la pantalla avisa y queda
      // señal persistente; el espejo se sigue mostrando.
      pendientesLocalesNoLeidos = true;
      debugPrint('[adelantos] pendientes locales no leídos: $e');
      unawaited(LocalDb.instance
          .setMeta('diag_pendientes_no_leidos_adelanto',
              isoHabana(ahoraHabana()))
          .catchError((_) {}));
    }
    // 1.39 (Argón M6-02): también las ops que el servidor
    // RECHAZÓ — atribuidas a la sesión, como las vivas —:
    // un pedido rechazado no puede desaparecer en silencio.
    List<Map<String, dynamic>> opsRechazadas = [];
    try {
      opsRechazadas = await LocalDb.instance.opsDeTipo(
          kTipoOpSolicitarAdelanto,
          estados: const ['rechazada'], telegramId: tid);
    } catch (_) {}
    return solicitudesConPendientes(
      espejo: miasEspejo,
      registrarDiagnostico: (mensaje) {
        // Señal PERSISTENTE (patrón mirror_corruptas de
        // allMirror): el debugPrint nadie lo ve en producción;
        // la meta queda para el diagnóstico.
        debugPrint('[adelantos] $mensaje');
        unawaited(LocalDb.instance
            .setMeta('diag_opuuid_adelanto', mensaje)
            .catchError((_) {}));
      },
      opsPendientes: [
        // Panel Terra A7: solo ops atribuidas a la sesión actual.
        // Antes se colaban también las ops sin telegram_id y un
        // entrenador podía ver como propia una solicitud ajena.
        for (final op in ops)
          if (LocalDb.normalizarTelegramId(op['telegram_id']) == tid)
            op,
      ],
      opsRechazadas: [
        for (final op in opsRechazadas)
          if (LocalDb.normalizarTelegramId(op['telegram_id']) == tid)
            op,
      ],
      ahora: ahoraHabana(),
    );
  }

  /// 1.30 (Oleada 2): ¿vive una solicitud idéntica a esta
  /// (mismo monto y mismo motivo, comparado NORMALIZADO) del
  /// propio entrenador? «Viva» = pendiente en el espejo o aún
  /// en cola ('por_enviar' en la fusión de [mias]). La puerta
  /// del diálogo la consulta antes de encolar: avisa, no
  /// bloquea — dos adelantos idénticos legítimos existen; lo
  /// que se caza es el doble toque y la repetición por
  /// impaciencia, que es el duplicado real.
  Future<bool> tieneVivaIgual({
    required double monto,
    required String motivo,
  }) async {
    final motivoNorm = normalizarMotivoAdelanto(motivo);
    if (motivoNorm.isEmpty) return false;
    final lista = await mias();
    return lista.any((s) =>
        (s.estado == 'pendiente' || s.estado == 'por_enviar') &&
        s.monto == monto &&
        normalizarMotivoAdelanto(s.motivo) == motivoNorm);
  }

  /// Todas (dueño, para resolver).
  /// 1.39 (Argón M6-02): con el overlay de las ops de
  /// resolución de ESTE teléfono ([solicitudesConResoluciones]):
  /// el espejo manda y la cola solo ANOTA — una decisión
  /// encolada se ve como encolada, no como hecho.
  Future<List<SolicitudAdelanto>> todasParaDueno() async {
    resolucionesNoLeidas = false;
    final espejo = await _todas();
    List<Map<String, dynamic>> ops = [];
    try {
      ops = await LocalDb.instance.opsDeTipo(
          kTipoOpResolverSolicitudAdelanto,
          estados: const ['pendiente', 'enviada', 'error', 'rechazada']);
    } catch (e) {
      // M01-10: el fallo NO se traga — la lista sale sin
      // overlay, pero la bandera y la señal persistente lo
      // dicen (como mias() con sus pendientes locales).
      resolucionesNoLeidas = true;
      debugPrint('[adelantos] resoluciones no leídas: $e');
      unawaited(LocalDb.instance
          .setMeta('diag_resoluciones_no_leidas_adelanto',
              isoHabana(ahoraHabana()))
          .catchError((_) {}));
    }
    if (ops.isEmpty) return espejo;
    return solicitudesConResoluciones(
        espejo: espejo, opsResolucion: ops);
  }

  /// Resolver (SOLO dueño). Al aprobar, el adelanto nace en el
  /// servidor dentro de la misma transacción (solicitud_id como
  /// llave de idempotencia); al rechazar, queda el motivo.
  /// Payload del contrato (59f2ffd + destino a7556fd):
  /// {solicitud_id, decision: 'aprobado' | 'rechazado', motivo?,
  /// destino: 'nomina' | 'pendiente'} — destino solo aplica al
  /// aprobar ('nomina' por defecto si no viene). Semántica:
  /// Resolver (SOLO dueño). Al aprobar, el adelanto nace en el
  /// servidor dentro de la misma transacción (solicitud_id como
  /// llave de idempotencia); al rechazar, queda el motivo.
  /// Payload del contrato (59f2ffd + destino a7556fd):
  /// {solicitud_id, decision: 'aprobado' | 'rechazado', motivo?,
  /// destino: 'nomina' | 'pendiente', metodo} — destino solo
  /// aplica al aprobar ('nomina' por defecto si no viene).
  /// Semántica: 'nomina' → origen fondo_dueno, solo descuenta
  /// de la nómina; 'pendiente' → origen caja_turno, descuenta
  /// del pendiente a entregar y ADEMÁS aparece en el libro de
  /// nómina. [metodo] es cómo se paga el adelanto ('efectivo'
  /// por defecto): con transferencia, 'pendiente' se fuerza a
  /// 'nomina' (B1).
  Future<void> resolver({
    required SolicitudAdelanto solicitud,
    required bool aprobar,
    String? motivo,
    String destino = 'nomina',
    String metodo = 'efectivo',
  }) async {
    if (!AuthService().isOwner) {
      throw Exception('Solo el dueño puede resolver solicitudes');
    }
    if (!aprobar && (motivo == null || motivo.trim().isEmpty)) {
      throw Exception('Para rechazar, escribe el motivo');
    }
    if (aprobar && destino != 'nomina' && destino != 'pendiente') {
      throw Exception('Destino no válido');
    }
    if (aprobar && metodo != 'efectivo' && metodo != 'transferencia') {
      throw Exception('Método no válido');
    }
    // 1.39 (Argón M6-02, BLOQUEANTE): guardas de estado
    // ANTES de encolar. Solo se resuelve lo que el espejo
    // dice 'pendiente' — resolver sobre una fila ya
    // resuelta (o fantasma) encolaba una decisión contra
    // un estado que no existe — y no puede vivir ya otra
    // op de resolución para la misma solicitud (la UI
    // tiene su guarda `_actuando`, pero el servicio es la
    // raíz: dos decisiones vivas para una solicitud se
    // pisarían en el servidor).
    if (!solicitud.pendiente) {
      throw Exception('Esa solicitud ya no está pendiente');
    }
    // B1: el destino efectivo (forzado) es el que viaja en
    // la op, no el elegido en crudo.
    final destinoEfectivo = aprobar
        ? destinoEfectivoF3(metodo: metodo, destino: destino)
        : destino;
    // 1.50 (A2-17·C): chequeo de resolución viva + encolado en
    // UNA transacción (antes, dos operaciones separadas: dos
    // resoluciones concurrentes de la misma solicitud podían
    // pasar el chequeo y encolarse las dos, contradictorias).
    final payloadResolucion = <String, dynamic>{
      'solicitud_id': solicitud.id,
      'decision': aprobar ? 'aprobado' : 'rechazado',
      if (!aprobar) 'motivo': motivo!.trim(),
      if (aprobar) 'destino': destinoEfectivo,
      if (aprobar) 'metodo': metodo,
    };
    var yaViva = false;
    var encolando = false;
    final d = await LocalDb.instance.db;
    try {
      await d.transaction((txn) async {
        final vivas = await txn.query('ops_queue',
            where: 'tipo = ? AND estado IN (?, ?, ?)',
            whereArgs: [
              kTipoOpResolverSolicitudAdelanto,
              'pendiente',
              'enviada',
              'error',
            ],
            orderBy: 'creada_ts ASC');
        for (final op in vivas) {
          Map<String, dynamic>? pl;
          try {
            final dec = jsonDecode(op['payload'] as String);
            if (dec is Map<String, dynamic>) pl = dec;
          } catch (_) {}
          if (pl != null && '${pl['solicitud_id'] ?? ''}' == solicitud.id) {
            yaViva = true;
            break;
          }
        }
        if (yaViva) return;
        encolando = true;
        await LocalDb.instance.queueOpEn(txn,
            opUuid: const Uuid().v4(),
            tipo: kTipoOpResolverSolicitudAdelanto,
            payload: payloadResolucion);
      });
    } catch (e) {
      if (encolando) rethrow; // el fallo fue al encolar, no al comprobar
      // F1D-16: lectura anti-doble-resolucion fallida = fail-closed.
      throw Exception(
          'No se pudo comprobar si ya hay una decision en curso: $e');
    }
    if (yaViva) {
      throw Exception(
          'Ya hay una decisión de esta solicitud esperando '
          'sincronización');
    }
    // 1.39 (Argón M6-02): NADA de escritura optimista al
    // espejo. Antes se sobrescribía la fila con el estado
    // final conservando el sync_seq viejo: si el servidor
    // rechazaba la op, el pull nunca la corregía (solo
    // pisa filas con seq MAYOR) y el dueño veía para
    // siempre una decisión que nunca se aplicó. Ahora la
    // decisión vive SOLO en la cola y la bandeja la pinta
    // como overlay ([solicitudesConResoluciones]): si el
    // servidor la rechaza, la fila vuelve sola a su estado
    // real, accionable, con el motivo a la vista.
    // 1.36 H-C3 (136-1080, GF-120): push inmediato tras
    // encolar la resolución.
    unawaited(SyncEngine.instance.push().then((_) {},
        onError: (_) {}));
  }
}

// ---------------------------------------------------------------------------
// 1.29 (Oleada 4, FB-09): solicitudes de relleno de pomo
// (tabla PROPIA solicitudes_relleno; pedir no mueve dosis)
// ---------------------------------------------------------------------------

/// Solicitud de relleno tal como baja por el espejo
/// `solicitudes_relleno` (columnas exactas del espejo de
/// Supabase, contrato de la oleada). Estados: 'pendiente' |
/// 'atendida' | 'cerrada'; el cierre lo hace el servidor
/// (relleno real, relleno previo o suplemento eliminado) —
/// la app nunca resuelve una solicitud de relleno.
class SolicitudRelleno {
  final String id;
  final int? entrenadorTelegramId;
  final String? entrenadorNombre;
  final int? suplementoId;
  final String? suplementoNombre;
  final String estado; // pendiente | atendida | cerrada
  final String? motivoCierre;
  final String? creadoEn;
  final String? resueltoEn;
  final int? dosisAlPedir;

  const SolicitudRelleno({
    required this.id,
    required this.estado,
    this.entrenadorTelegramId,
    this.entrenadorNombre,
    this.suplementoId,
    this.suplementoNombre,
    this.motivoCierre,
    this.creadoEn,
    this.resueltoEn,
    this.dosisAlPedir,
  });

  factory SolicitudRelleno.fromMirror(Map<String, dynamic> m) {
    return SolicitudRelleno(
      id: '${m['id'] ?? ''}',
      entrenadorTelegramId: LocalDb.normalizarTelegramId(
          m['entrenador_telegram_id'] ?? m['telegram_id']),
      entrenadorNombre: _textoTolB3(m['entrenador_nombre']),
      suplementoId: _enteroTolB3(m['suplemento_id']),
      suplementoNombre: _textoTolB3(m['suplemento_nombre']),
      estado: '${m['estado'] ?? 'pendiente'}',
      motivoCierre: _textoTolB3(m['motivo_cierre']),
      creadoEn: _textoTolB3(m['creado_en']),
      resueltoEn: _textoTolB3(m['resuelto_en']),
      dosisAlPedir: _enteroTolB3(m['dosis_al_pedir']),
    );
  }

  bool get pendiente => estado == 'pendiente';

  Map<String, dynamic> toJson() => {
        'id': id,
        if (entrenadorTelegramId != null)
          'entrenador_telegram_id': entrenadorTelegramId,
        if (entrenadorNombre != null)
          'entrenador_nombre': entrenadorNombre,
        if (suplementoId != null) 'suplemento_id': suplementoId,
        if (suplementoNombre != null)
          'suplemento_nombre': suplementoNombre,
        'estado': estado,
        if (motivoCierre != null) 'motivo_cierre': motivoCierre,
        if (creadoEn != null) 'creado_en': creadoEn,
        if (resueltoEn != null) 'resuelto_en': resueltoEn,
        if (dosisAlPedir != null) 'dosis_al_pedir': dosisAlPedir,
      };
}

/// PURO (testeable sin BD): espejo + ops `solicitar_relleno`
/// aún vivas en la cola de este teléfono, como filas con
/// estado 'por_enviar'. Mismo contrato que
/// solicitudesConPendientes: payload malformado o sin
/// suplemento_id se ignora.
/// 1.29 (ajuste de Argón al código, H-03): «viva» son los
/// TRES estados de la cola — 'pendiente', 'enviada' y
/// 'error'. Antes solo entraba 'pendiente': con la op en
/// vuelo ('enviada') o en 'error', la petición desaparecía
/// de «mías», `tengoPendientePara` devolvía false y la banda
/// de pomo bajo volvía a ofrecer «Pedir relleno» (peticiones
/// duplicadas). Y si el espejo ya trae una 'pendiente' de
/// ese suplemento, la op ES esa misma petición ya
/// aterrizada: no se añade otra vez como 'por_enviar'.
List<SolicitudRelleno> solicitudesRellenoConPendientes({
  required List<SolicitudRelleno> espejo,
  required List<Map<String, dynamic>> opsPendientes,
}) {
  final out = [...espejo];
  final conPendienteEspejo = <int>{
    for (final s in espejo)
      if (s.estado == 'pendiente' && s.suplementoId != null)
        s.suplementoId!,
  };
  for (final op in opsPendientes) {
    if (op['tipo'] != kTipoOpSolicitarRelleno) continue;
    final estadoOp = '${op['estado'] ?? ''}';
    if (estadoOp != 'pendiente' &&
        estadoOp != 'enviada' &&
        estadoOp != 'error') {
      continue;
    }
    try {
      final p =
          jsonDecode(op['payload'] as String) as Map<String, dynamic>;
      final supId = (p['suplemento_id'] as num?)?.toInt();
      if (supId == null) continue;
      if (conPendienteEspejo.contains(supId)) continue;
      out.add(SolicitudRelleno(
        id: 'op:${op['op_uuid'] ?? ''}',
        estado: 'por_enviar',
        suplementoId: supId,
        dosisAlPedir: (p['dosis_al_pedir'] as num?)?.toInt(),
        creadoEn: '${op['creada_ts'] ?? ''}',
      ));
    } catch (_) {}
  }
  out.sort((a, b) => (b.creadoEn ?? '').compareTo(a.creadoEn ?? ''));
  return out;
}

/// 1.39 (Argón M3A-10a): ids de solicitudes de relleno que YA
/// están atendidas por una op `reponer_pomo` viva en la cola
/// (pendiente/enviada/error): el ocultado al reponer corría
/// solo en la sesión en que se reponía — tras un reinicio,
/// una solicitud repuesta y aún pendiente en el espejo
/// resucitaba en la bandeja del dueño. El payload de
/// reponer_pomo no lleva el id de la solicitud: el cruce es
/// por pomo destino (titular normalizado) + suplemento, con
/// guarda temporal: la op no puede ser anterior a la
/// solicitud (10 min de tolerancia por relojes). Si alguna
/// fecha no se puede leer, el cruce destino+suplemento basta
/// (más vale ocultar una atendida que resucitarla). PURO.
Set<String> solicitudesRellenoAtendidasEnCola({
  required List<SolicitudRelleno> solicitudes,
  required List<Map<String, dynamic>> ops,
  required List<Map<String, dynamic>> pomos,
}) {
  final titularPorPomo = <int, int>{};
  for (final p in pomos) {
    final id = (p['id'] as num?)?.toInt();
    final titular = LocalDb.normalizarTelegramId(p['titular_telegram_id']);
    if (id != null && titular != null) titularPorPomo[id] = titular;
  }
  final repos = <({int? titular, int? suplemento, DateTime? fecha})>[];
  for (final op in ops) {
    if ('${op['tipo']}' != 'reponer_pomo') continue;
    final crudo = op['payload'];
    Map<String, dynamic> payload = const {};
    if (crudo is Map) {
      payload = Map<String, dynamic>.from(crudo);
    } else if (crudo is String && crudo.isNotEmpty) {
      try {
        final dec = jsonDecode(crudo);
        if (dec is Map) payload = Map<String, dynamic>.from(dec);
      } catch (_) {}
    }
    final destino = (payload['pomo_destino_id'] as num?)?.toInt();
    repos.add((
      titular: destino == null ? null : titularPorPomo[destino],
      suplemento: (payload['suplemento_id'] as num?)?.toInt(),
      // La hora de la op: la del payload si la trae; si no,
      // la de encolado de la propia fila (creada_ts).
      fecha: DateTime.tryParse(
          '${payload['fecha'] ?? op['creada_ts'] ?? ''}'),
    ));
  }
  final out = <String>{};
  for (final s in solicitudes) {
    final creada = DateTime.tryParse(s.creadoEn ?? '');
    for (final r in repos) {
      if (r.titular != s.entrenadorTelegramId) continue;
      if (r.suplemento != s.suplementoId) continue;
      if (r.fecha != null && creada != null) {
        if (r.fecha!.isBefore(creada.subtract(
            const Duration(minutes: 10)))) {
          continue;
        }
      }
      out.add(s.id);
      break;
    }
  }
  return out;
}

class SolicitudesRellenoService {
  SolicitudesRellenoService._();
  static final SolicitudesRellenoService instance =
      SolicitudesRellenoService._();

  /// 1.50 (A2-23·C): como en adelantos — la última [mias]
  /// no pudo leer las ops locales vivas.
  bool pendientesLocalesNoLeidos = false;

  /// Pedir relleno del pomo propio (entrenador). NUNCA mueve
  /// dosis: solo encola la solicitud. Payload del contrato:
  /// {suplemento_id} — desde la 1.39 (G-D-01) la app ya NO
  /// conoce ni envía saldo alguno: la vista del servidor
  /// recorta los contadores del pomo para el no-dueño, así
  /// que ningún saldo es derivable en este teléfono. El
  /// servidor calcula y guarda el saldo real al aplicar la
  /// op (con sus libros completos) y con él resuelve la
  /// petición tardía (H-01, ya en el servidor). La
  /// identidad la pone el servidor desde la sesión.
  Future<void> pedir({
    required int suplementoId,
  }) async {
    if (suplementoId <= 0) {
      throw Exception('Suplemento no válido');
    }
    // 1.36 H-C3 (136-1079, GF-119): idempotencia en el
    // servicio: una petición viva del mismo suplemento en
    // la cola basta (doble toque = una sola op).
    // 1.39 (Argón M3A-09b): la deduplicación solo caza los
    // pedidos VIVOS de ESTA sesión: una op en 'error'
    // (jamás saldrá) no puede vetar un pedido nuevo, y el
    // pedido vivo de OTRO entrenador en el mismo
    // dispositivo tampoco (la cola es compartida: sin el
    // filtro, un entrenador silenciaba al otro).
    // 1.50 (A2-16·C): comprobar-y-encolar ATÓMICO, como en
    // adelantos; si la lectura falla, se sigue encolando.
    int? tidSesion;
    try {
      tidSesion = AuthService().telegramId;
    } catch (_) {}
    final uuidPeticion = const Uuid().v4();
    var duplicada = false;
    try {
      final dbOps = LocalDb.instance;
      final d = await dbOps.db;
      await d.transaction((txn) async {
        for (final op in await dbOps.pendingOpsLectura(txn: txn)) {
          if ('${op['tipo']}' != kTipoOpSolicitarRelleno) continue;
          if ('${op['estado']}' == 'error') continue;
          if (tidSesion != null &&
              LocalDb.normalizarTelegramId(op['telegram_id']) !=
                  tidSesion) {
            continue;
          }
          // A2-11·C: payload tolerante compartido (String o Map).
          final pl = LocalDb.payloadMapaDeOp(op);
          if (pl != null &&
              (pl['suplemento_id'] as num?)?.toInt() == suplementoId) {
            duplicada = true;
            return;
          }
        }
        await dbOps.queueOp(
          opUuid: uuidPeticion,
          tipo: kTipoOpSolicitarRelleno,
          payload: {
            'suplemento_id': suplementoId,
          },
          txn: txn,
        );
      });
    } catch (_) {
      if (!duplicada) {
        await LocalDb.instance.queueOp(
          opUuid: uuidPeticion,
          tipo: kTipoOpSolicitarRelleno,
          payload: {
            'suplemento_id': suplementoId,
          },
        );
      }
    }
    if (duplicada) return;
    // 1.29 (ajuste de Argón al código, H-03): la petición
    // sale ya, sin esperar al próximo ciclo del motor — la
    // banda de pomo bajo se consulta en caliente y una
    // petición que tarda en salir invita a repetirla. El
    // patrón es el de servicios.dart; un fallo del empujón
    // no tumba el pedido (la op queda en cola y el motor la
    // reintenta en su ciclo).
    unawaited(SyncEngine.instance.push().then((_) {},
        onError: (_) {}));
  }

  Future<List<SolicitudRelleno>> _todas() async {
    final filas =
        await LocalDb.instance.allMirror('solicitudes_relleno');
    final out = [for (final f in filas) SolicitudRelleno.fromMirror(f)];
    out.sort((a, b) => (b.creadoEn ?? '').compareTo(a.creadoEn ?? ''));
    return out;
  }

  /// Solicitudes del entrenador actual (espejo + sus ops aún
  /// en cola como 'por_enviar'). Sin telegram_id, ninguna se
  /// atribuye: lista vacía en vez de mostrar ajenas.
  /// A2-08·C: el espejo SOLO del entrenador (lectura filtrada).
  Future<List<SolicitudRelleno>> _espejoDe(int tid) async {
    final filas = await LocalDb.instance.mirrorPorCampoIdNormalizado(
        'solicitudes_relleno', 'entrenador_telegram_id', tid);
    final out = [for (final f in filas) SolicitudRelleno.fromMirror(f)];
    out.sort((a, b) => (b.creadoEn ?? '').compareTo(a.creadoEn ?? ''));
    return out;
  }

  Future<List<SolicitudRelleno>> mias() async {
    pendientesLocalesNoLeidos = false;
    final tid = AuthService().telegramId;
    if (tid == null) return [];
    final miasEspejo = await _espejoDe(tid);
    List<Map<String, dynamic>> ops = [];
    try {
      // H-03: lectura AMPLIA (incluye 'enviada'): con
      // pendingOps() la petición en vuelo ni siquiera
      // llegaba al filtro y desaparecía de «mías».
      ops = await LocalDb.instance.pendingOpsLectura(telegramId: tid);
    } catch (e) {
      // A2-23·C: como en adelantos — bandera + señal
      // persistente, y el espejo se sigue mostrando.
      pendientesLocalesNoLeidos = true;
      debugPrint('[rellenos] pendientes locales no leídos: $e');
      unawaited(LocalDb.instance
          .setMeta('diag_pendientes_no_leidos_relleno',
              isoHabana(ahoraHabana()))
          .catchError((_) {}));
    }
    return solicitudesRellenoConPendientes(
      espejo: miasEspejo,
      opsPendientes: [
        for (final op in ops)
          if (LocalDb.normalizarTelegramId(op['telegram_id']) == tid)
            op,
      ],
    );
  }

  /// ¿Tiene el entrenador actual una petición viva (pendiente
  /// en el espejo o aún en cola) para este suplemento? Lo usa
  /// la banda de pomo bajo para no ofrecer dos veces el botón.
  Future<bool> tengoPendientePara(int suplementoId) async {
    final lista = await mias();
    return lista.any((s) =>
        s.suplementoId == suplementoId &&
        (s.estado == 'pendiente' || s.estado == 'por_enviar'));
  }

  /// Pendientes para el dueño (su superficie de Servicios):
  /// solo el espejo — las ops en cola de OTROS teléfonos no
  /// existen aquí, y las propias del dueño no son peticiones.
  Future<List<SolicitudRelleno>> pendientesParaDueno() async {
    final todas = await _todas();
    return [for (final s in todas) if (s.pendiente) s];
  }

  /// Todas (dueño, historial si hace falta).
  Future<List<SolicitudRelleno>> todasParaDueno() => _todas();
}
