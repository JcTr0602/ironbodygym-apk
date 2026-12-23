import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../auth.dart';
import '../cliente_protegido.dart';
import '../fotos.dart';
import '../localdb.dart';
import '../negocio.dart';
import '../permisos_entrenador.dart';
import '../permisos_visibilidad.dart';
import '../sis_admin.dart';
import '../tiempo.dart';
import '../tipos_pago.dart';
import 'app_bar.dart';
import 'auditoria.dart';
import 'arqueo.dart';
import 'componentes.dart';
import 'skeleton.dart';
import 'diseno.dart';
import 'ficha.dart';
import 'historial_ventas.dart';
import 'servicios.dart';
import 'tarjetas_wa.dart';
import '../app_log.dart';
import '../avisos_actividad.dart';
import '../entrenador_identidad.dart';
import '../errores_sync.dart';
import '../sync.dart';

/// Feed de actividad reciente (v1.0.15).
///
/// Muestra inscripciones, pagos y otras acciones de todos los entrenadores,
/// agrupadas por día, con marcador de no leídas.
class ActividadScreen extends StatefulWidget {
  // 1.25 T112: embebida = pestaña del Centro de control
  // (sin su propia barra; el patrón de GympediaScreen).
  final bool embebida;

  // 1.45 (Avisos entre apps, P-5): filtro inicial con el que
  // se llega desde la notificación de actividad — autor
  // (telegram id, o el cubo «sistema») y la marca «visto» de
  // ese autor como corte. Se aplica como filtro de RUTA,
  // visible y quitable; no toca los filtros del usuario.
  final int? autorTidFiltro;
  final bool autorSistemaFiltro;
  final String? desdeIsoFiltro;
  const ActividadScreen({
    super.key,
    this.embebida = false,
    this.autorTidFiltro,
    this.autorSistemaFiltro = false,
    this.desdeIsoFiltro,
  });

  bool get conFiltroRuta => autorTidFiltro != null || autorSistemaFiltro;

  @override
  State<ActividadScreen> createState() => _ActividadScreenState();
}

/// v1.3.7 (Fase 2, B4): quita tildes para búsqueda insensible
/// a acentos. Mapeo 1:1 para no desplazar índices. Top-level para tests.
String sinTildes(String s) {
  const con = 'áéíóúüñÁÉÍÓÚÜÑ';
  const sin = 'aeiouunAEIOUUN';
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    final c = s[i];
    final idx = con.indexOf(c);
    buf.write(idx >= 0 ? sin[idx] : c);
  }
  return buf.toString();
}

/// 1.54 (banco 1.53, H4): texto de la barra de pendientes del
/// entrenador. Función PURA de nivel superior para tests: cada
/// estado se nombra con su conteo y las partes se unen con
/// ' · ' en orden fijo (esperando · error · a revisar ·
/// rechazadas). Antes la partición no contaba 'rechazada' y
/// esa op terminal caía en «esperando conexión», que nunca
/// subirá.
String textoBarraPendientesEntrenador({
  required int esperando,
  required int error,
  required int revision,
  required int rechazadas,
}) {
  final partes = <String>[
    if (esperando > 0)
      esperando == 1
          ? '1 esperando conexión'
          : '$esperando esperando conexión',
    if (error > 0) error == 1 ? '1 en error' : '$error en error',
    if (revision > 0)
      revision == 1 ? '1 a revisar' : '$revision a revisar',
    if (rechazadas > 0)
      rechazadas == 1 ? '1 rechazada' : '$rechazadas rechazadas',
  ];
  return partes.join(' · ');
}

/// 1.54 (banco 1.53, H2): el motivo que la hoja de detalle de
/// un movimiento EN COLA debe pintar. Función PURA de nivel
/// superior para tests: devuelve la explicación de
/// [explicacionOp] sobre los campos que el ítem estampa al
/// construirse ('_error_op', '_codigo_error_op',
/// '_resultado_op'), o null cuando no aplica (el ítem no está
/// en cola o su estado no es error / necesita_revision /
/// rechazada). Sin esto, «Ver motivo» abría una hoja sin
/// ningún motivo aunque la op lo guarda en ops_queue.
({String motivo, String accion})? motivoDetalleOpCola(Map a) {
  if (a['_en_cola'] != true) return null;
  final estado = '${a['_estado_op'] ?? ''}';
  if (estado != 'error' &&
      estado != 'necesita_revision' &&
      estado != 'rechazada') {
    return null;
  }
  final resultado = '${a['_resultado_op'] ?? ''}';
  // Sin sesión viva (tests, arranque) el rol queda null:
  // explicacionOp usa entonces su texto neutro.
  bool? esDueno;
  try {
    esDueno = AuthService().isOwner;
  } catch (_) {
    esDueno = null;
  }
  return explicacionOp(
    estado: estado,
    error: '${a['_error_op'] ?? ''}',
    codigoError: '${a['_codigo_error_op'] ?? ''}',
    esDueno: esDueno,
    sinVeredictoServidor:
        estado == 'necesita_revision' && resultado.trim().isEmpty,
  );
}

/// Terra 1.18: teléfono preferido para WhatsApp. `??` solo cae
/// cuando movil es null, no cuando es '' o espacios; aquí se elige
/// el primer valor no vacío (movil, si no telefono). Top-level
/// para tests, igual que sinTildes.
///
/// 1.32 (S-2, familia teléfono efectivo): la preferencia ahora
/// es la regla ÚNICA de la app — delega en telefonoEfectivoWa,
/// que VALIDA cada campo: un `movil` con basura no vacía ya no
/// tapa un `telefono` válido (antes el botón del recibo
/// desaparecía aunque hubiera número bueno). Devuelve la
/// forma wa.me ('53' + 8) o '' si ninguno normaliza; los
/// consumidores ya normalizan al enviar, y normalizar la
/// forma wa.me es idempotente.
String telefonoPreferido(Map<String, dynamic> c) => telefonoEfectivoWa(c);

/// 1.18 (Jc 2026-10-29, fix Actividad B): el nombre del inscrito
/// desde el texto del detalle del servidor
/// («Nombre Apellido — 2000 CUP ...»). Top-level para tests.
/// Null si el primer segmento no parece un nombre (1 palabra,
/// dígitos, texto genérico). El nombre NO se inventa: es el texto
/// que el servidor ya escribió en el detalle.
String? nombreDeDetalleActividad(String det) {
  // El formato con nombre siempre trae ' — ' (nombre — resto).
  // Sin ese separador, el detalle no lleva nombre.
  if (!det.contains(' — ')) return null;
  final seg = det.split(' — ').first.trim();
  if (seg.isEmpty || seg.length > 60) return null;
  if (seg.toLowerCase().startsWith('cliente ')) return null;
  final partes = seg.split(RegExp(r'\s+'));
  if (partes.length < 2) return null;
  if (!RegExp(r"^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ'.\- ]+$").hasMatch(seg)) {
    return null;
  }
  return seg;
}

/// 1.39 (Hydrogen H1-06): el actor VISIBLE de una op de la
/// cola al fusionarla en Actividad. Orden: la firma de
/// texto manda; después el directorio de cuentas; después,
/// si el telegram_id estampado es EL DE LA SESIÓN ABIERTA,
/// el nombre de la sesión — una op PROPIA sin firma de
/// texto cuyo id aún no está en el directorio (la meta
/// usuarios_apk se puebla con el uso) NO es «Otra cuenta»;
/// solo un id ajeno y desconocido cae en «Otra cuenta», y
/// sin id no hay actor. La coincidencia es por el ID
/// numérico estampado en la op, nunca por el nombre: no
/// toca la guarda de G11-01 (un tocayo no hereda la
/// identidad de otro).
String actorVisibleDeOpEnCola({
  required String? firmaTexto,
  required int? tidOp,
  required Map<int, String> nombresPorTid,
  required int? miTelegramId,
  required String miNombre,
}) {
  if (firmaTexto != null && firmaTexto.isNotEmpty) {
    return firmaTexto;
  }
  if (tidOp == null) return '';
  final delDirectorio = nombresPorTid[tidOp];
  if (delDirectorio != null && delDirectorio.isNotEmpty) {
    return delDirectorio;
  }
  if (miTelegramId != null && tidOp == miTelegramId && miNombre.isNotEmpty) {
    return miNombre;
  }
  return 'Otra cuenta';
}

/// Categoría de la actividad según la acción (top-level testeable;
/// [_ActividadScreenState._categoriaDe] delega aquí).
String categoriaActividad(String accion) {
  final a = accion.toLowerCase();
  if (a.contains('inscri')) return 'inscripciones';
  if (a.contains('pago_diario') || a == 'diario') return 'diarios';
  if (a.contains('suplemento') || a.contains('categoria')) {
    return 'suplementos';
  }
  if (a.contains('venta_servicio')) return 'servicios';
  if (a.contains('confirmar_entrega') || a.contains('entrega')) {
    return 'entregas';
  }
  if (a.contains('regalo_cumpleanos') || a.contains('regalar_mes')) {
    return 'mensualidades';
  }
  if (a.contains('pago') && !a.contains('diario')) {
    return 'mensualidades';
  }
  if (a == 'mensual') return 'mensualidades';
  return 'otra';
}

/// ¿La acción del servidor representa un cobro real? (top-level
/// testeable; [_ActividadScreenState._esCobroServidor] delega aquí).
/// Solo cobros suman al KPI (no anulaciones, ediciones, gastos,
/// entregas ni ajustes de precios). Las ventas de servicio SÍ son
/// cobro; su reverso, no.
bool esCobroServidor(String accion) {
  final a = accion.toLowerCase();
  if (a.contains('anular_')) return false;
  if (a.contains('editar_')) return false;
  if (a.contains('revertir')) return false;
  if (a.contains('gasto')) return false;
  if (a.contains('entrega')) return false;
  if (a.contains('ajuste')) return false;
  if (a.contains('regalo_cumpleanos')) return false;
  return a.contains('pago') ||
      a.contains('inscri') ||
      a.contains('venta_suplemento') ||
      a.contains('venta_servicio');
}

/// Línea de detalle legible para la tarjeta y la ficha de actividad.
///
/// El servidor YA escribe el detalle ("Ronnie Coleman (RC) x1 — 30 USD
/// (tasa 1) · stock 19 · Cliente externo (vía APK)"), pero la UI nunca
/// lo mostraba: solo lo usaba para sacar el monto. Esta función lo
/// limpia para mostrarlo: quita "(vía APK)", ids internos, montos (que
/// ya van en el badge) y el nombre del cliente cuando ya es el título,
/// y traduce los tipos crudos de servicio. Si no queda nada, ''.
// 1.49 (A10-02·c): los patrones de lineaDetalleActividad se
// compilan UNA vez (antes: ~12 RegExp nuevos por llamada y
// la función corre por tarjeta). Mismos patrones, mismo orden
// de aplicación: el resultado es idéntico.
final _reComaParen = RegExp(r',\s*\)');
// ACT-153 R-04: el divisor de tokens de búsqueda, compilado
// una vez (lo comparten el filtro y el resaltado; antes se
// construía en cada llamada/ítem).
final _reEspaciosActividad = RegExp(r'\s+');
final _reParenComa = RegExp(r'\(\s*,');
final _reVentaNum = RegExp(r'\(venta #\d+\)');
final _reTasa = RegExp(r'\(tasa\s*\d+(?:[.,]\d+)?\)');
final _rePrecioUnitario = RegExp(r'\(\d+(?:\.\d+)?\s*c/u\)');
final _reFueraDeCierre = RegExp(r'fuera_de_cierre=\S+');
final _rePrefijoCliente = RegExp(r'^cliente\s+\d+\s+—\s+');
final _reMontoMoneda = RegExp(r'\d+(?:\.\d+)?\s*(CUP|USD)');
final _reEspacios = RegExp(r'\s+');

String lineaDetalleActividad(String det, String titulo) {
  var s = det;
  // Tipos crudos de servicio → etiquetas de la app.
  s = s.replaceAll('dosis_sin_agua', 'Dosis');
  s = s.replaceAll('dosis_con_agua', 'Dosis con agua');
  s = s.replaceAll('agua_suelta', 'Agua');
  // "(vía APK)" puede venir solo o dentro de un paréntesis con más
  // texto ("(mensual, vía APK)"): quitarlo en ambas formas antes de
  // limpiar los paréntesis que deja vacíos o a medias.
  s = s.replaceAll('(vía APK)', '');
  s = s.replaceAll('vía APK', '');
  s = s.replaceAll(_reComaParen, ')');
  s = s.replaceAll(_reParenComa, '(');
  s = s.replaceAll(_reVentaNum, '');
  // ACT-IMPL-17 (H9.3): la tasa se retira sea cual sea su
  // valor — antes solo se quitaba el literal «(tasa 1)» y un
  // «(tasa 880)» quedaba como resto técnico en la fila.
  s = s.replaceAll(_reTasa, '');
  // ACT-IMPL-17: el paréntesis del precio unitario
  // «(100 c/u)» se retira ENTERO aquí, para poder dejar de
  // borrar los paréntesis numéricos a ciegas (abajo): un
  // «(500 g)» o un «(500)» del nombre de un producto es
  // parte del nombre, no un resto.
  s = s.replaceAll(_rePrecioUnitario, '');
  s = s.replaceAll(_reFueraDeCierre, '');
  // Prefijo "cliente 123 — " o "{título} — "/" {título} ".
  s = s.replaceAll(_rePrefijoCliente, '');
  final t = titulo.trim();
  if (t.isNotEmpty) {
    if (s.startsWith('$t — ')) s = s.substring(t.length + 3);
    if (s.startsWith('$t ')) s = s.substring(t.length + 1);
  }
  // Montos (ya van en el badge) y "c/u" huérfano.
  s = s.replaceAll(_reMontoMoneda, '');
  s = s.replaceAll(' c/u', '');
  // ACT-IMPL-17 (H9.3): ya NO se borran los paréntesis
  // numéricos: «Whey (500 g)» conserva su nombre entero. El
  // único paréntesis numérico que era resto — el del precio
  // «(N c/u)» — se retira completo más arriba.
  // Limpieza de puntuación sobrante.
  s = s.replaceAll(_reComaParen, ')');
  s = s.replaceAll(_reParenComa, '(');
  s = s.replaceAll('()', '');
  s = s.replaceAll(_reEspacios, ' ').trim();
  s = s.replaceAll('— ·', '·').replaceAll('· —', '·');
  // ACT-IMPL-17: al retirar «(N c/u)» entero, el «= » del
  // formato «(precio c/u) = total» queda huérfano ante el
  // separador: se colapsa igual que el de la raya.
  s = s.replaceAll('= ·', '·');
  while (s.endsWith('—') ||
      s.endsWith('=') ||
      s.endsWith(',') ||
      s.endsWith('·')) {
    s = s.substring(0, s.length - 1).trim();
  }
  if (s.startsWith('(') && s.endsWith(')') && !s.contains(') (')) {
    s = s.substring(1, s.length - 1).trim();
  }
  return s;
}

/// 1.50 (B4d-11): helper ÚNICO de la inicial del avatar de
/// Actividad — la misma letra en la fila sin foto y en los
/// estados de espera/error de la foto (antes la espera era
/// un círculo vacío y el error, el icono de categoría).
String inicialAvatarActividad(String nombre) {
  final n = nombre.trim();
  return n.isEmpty ? '' : n[0].toUpperCase();
}

Widget avatarInicialActividad(String nombre, Color color) {
  return Container(
    width: 40,
    height: 40,
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.14),
      shape: BoxShape.circle,
    ),
    child: Center(
      child: Text(
        inicialAvatarActividad(nombre),
        style: AppTexto.etiqueta
            .copyWith(color: color, fontWeight: FontWeight.bold),
      ),
    ),
  );
}

/// Comprador de una venta de suplemento, sacado del detalle del
/// servidor ("... · stock 19 · Cliente externo (vía APK)"): el
/// segmento tras el stock. Null si el detalle no trae comprador
/// (venta a cliente: el nombre viene por cliente_id).
String? compradorDetalleActividad(String det) {
  final partes = det.split(' · ');
  for (var i = 0; i < partes.length; i++) {
    if (partes[i].trim().startsWith('stock ') && i + 1 < partes.length) {
      var seg = partes[i + 1].replaceAll('(vía APK)', '').trim();
      if (seg.isEmpty) return null;
      if (seg.startsWith('(promo:')) return null;
      return seg;
    }
  }
  return null;
}

/// P2#2 (Argón, 2026-10-29): ¿esta actividad del feed es propia
/// del entrenador que mira? Mismo criterio que AuditoriaScreen
/// ([esOpMia]): la firma de texto del actor contra el nombre de
/// la sesión. Adaptación necesaria porque el feed NO es una op de
/// la cola: su forma es {actor, cliente_id, ...} sin payload.
/// - Op local en cola (_en_cola): nació en este teléfono, es propia
///   (la cola local solo contiene ops de este dispositivo).
/// - Actor con nombre: se acredita con [esOpMia] sobre una op
///   sintética con ese nombre como firma.
/// - Actor vacío en un item del servidor: NO se acredita como
///   propia (fail-closed). Aquí, a diferencia de la cola, un item
///   sin firma puede ser de cualquier entrenador, así que el
///   default «sin firma = mía» de [esOpMia] no aplica.
/// Top-level para tests.
bool esActividadPropia(Map<String, dynamic> a,
    {String? miActor, int? miTelegramId}) {
  if (a['_en_cola'] == true) {
    // 1.39 (G11-01): si el ítem trae la identidad persistida
    // de su op (`_actor_firma`/`_actor_tid`, que estampa la
    // fusión de _cargarDatos desde el payload/columna de la
    // op), manda ELLA con la variante fail-closed: una op en
    // cola sin firma o de otro NO es propia aunque haya
    // nacido en este teléfono. Los ítems construidos sin esas
    // claves (legados/tests) conservan la regla anterior.
    if (a.containsKey('_actor_firma') || a.containsKey('_actor_tid')) {
      return esOpMiaAuditoria(
        {
          'payload': {
            'registrado_por': a['_actor_tid'],
            'registrado_por_nombre': a['_actor_firma'],
          },
          'telegram_id': a['_actor_tid'],
        },
        miActor: miActor,
        miTelegramId: miTelegramId,
      );
    }
    return true;
  }
  final actor = '${a['actor'] ?? ''}'.trim();
  if (actor.isEmpty) return false;
  return esOpMia(
    {
      'payload': {'registrado_por_nombre': actor},
    },
    miActor: miActor,
    miTelegramId: miTelegramId,
  );
}

/// 1.24 Bloque 6 (ítem 8 del Panel + regla de atribución de
/// Argón): qué ve un entrenador SIN el permiso de ver todo en
/// su actividad reciente:
/// - Mensualidades e inscripciones: lo que YO registré Y lo de
///   MIS clientes lo haya cobrado quien lo haya cobrado (así
///   se entera de que un cliente suyo pagó aunque cobrara el
///   dueño; es el sustituto del viejo sistema de avisos).
/// - Pagos diarios y el resto: SOLO lo que yo registré (el
///   reporte de pagos diarios de otros entrenadores no se ve).
/// «Mi cliente» = el que YO inscribí: en este gym no hay un
/// entrenador asignado aparte; el cliente es de quien lo
/// inscribió (clientes.registrado_por / _nombre, la misma
/// firma que acredita las ops). Un cliente SIN firma no se
/// acredita a nadie: la rama «sin firma = mía» de esOpMia es
/// de la cola local y aquí no aplica (fail-closed).
/// Top-level para tests.
bool actividadVisibleParaEntrenador(
  Map<String, dynamic> a, {
  required Map<String, dynamic>? cliente,
  String? miActor,
  int? miTelegramId,
}) {
  if (esActividadPropia(a, miActor: miActor, miTelegramId: miTelegramId)) {
    return true;
  }
  final cat = categoriaActividad('${a['accion'] ?? ''}');
  if (cat != 'mensualidades' && cat != 'inscripciones') return false;
  if (cliente == null) return false;
  // 1.24.1 (Argón G-04a): el registrado_por puede llegar como
  // String numérico desde el servidor; se normaliza AQUÍ (la op
  // sintética recibe el entero) porque actorIdNumericoDeOp trata
  // un String como nombre por diseño y no lo parsea.
  final idNorm = LocalDb.normalizarTelegramId(cliente['registrado_por']);
  final firmaTxt = '${cliente['registrado_por_nombre'] ?? ''}'.trim();
  if (idNorm == null && firmaTxt.isEmpty) return false;
  return esOpMia(
    {
      'payload': {
        'registrado_por': idNorm ?? cliente['registrado_por'],
        'registrado_por_nombre': cliente['registrado_por_nombre'],
      },
    },
    miActor: miActor,
    miTelegramId: miTelegramId,
  );
}

/// ARG136-05: ¿el [detalle] crudo de una actividad nombra
/// a algún cliente protegido? [nombres] viene ya
/// normalizado (minúsculas, sin espacios extremos) desde
/// TODO el espejo de clientes — la pauta de
/// AuditoriaScreen. La comparación es por CONTENCIÓN: el
/// detalle es texto libre del servidor («<Nombre> — 2000
/// CUP (mensual, …)») y el nombre viaja dentro, no como
/// campo. Cubre las entradas SIN cliente_id rescatable,
/// que el filtro por id de _cargarDatos no alcanza. Un
/// nombre compartido por un protegido y un no protegido
/// retira ambas entradas: ante la duda, la privacidad
/// manda (el mismo criterio de esNombreProtegido).
bool detalleNombraProtegido(String detalle, Set<String> nombres) {
  if (detalle.isEmpty || nombres.isEmpty) return false;
  final d = detalle.toLowerCase();
  for (final n in nombres) {
    if (n.isNotEmpty && d.contains(n)) return true;
  }
  return false;
}

/// (1.36 H-B4 136-995) el monto de una actividad: con las
/// DOS monedas presentes se muestran las dos (antes el USD
/// tapaba el CUP y el cobro parecía solo en dólares).
String montoTxtActividad(double cup, double usd) {
  if (cup > 0 && usd > 0) {
    return '${fmtMonto(cup)} CUP + ${fmtMonto(usd)} USD';
  }
  if (usd > 0) return '${fmtMonto(usd)} USD';
  if (cup > 0) return '${fmtMonto(cup)} CUP';
  return '';
}

/// v1.3.7 (Fase 2, D2): calcula (texto, esPositiva) de la comparativa.
/// Top-level para tests. Si previo <= 0 devuelve "—".
/// (1.36 H-B4 136-998) sin base previa la comparativa es
/// NEUTRA: esPositiva viene null y la cinta la pinta en
/// texto secundario, no en verde de éxito.
(String, bool?) textoComparativa(
    double actual, double previo, String etiqueta) {
  // F2F-06 (102-12): sin base (previo ≤ 0) NO hay comparativa
  // que pintar: cadena vacía y el llamador la omite (antes se
  // pintaba «— vs ayer» como si comparara algo). Y 0 % no es
  // una subida: flecha neutra y sin color de éxito.
  if (previo <= 0) return ('', null);
  final pct = (actual - previo) / previo * 100;
  if (pct == 0) return ('→ 0% vs $etiqueta', null);
  final flecha = pct > 0 ? '↑' : '↓';
  final signo = pct > 0 ? '+' : '';
  return ('$flecha $signo${pct.toStringAsFixed(0)}% vs $etiqueta', pct > 0);
}

/// ARG136-07 (extracción): el rango del período anterior
/// según el filtro de fecha activo, como función pura —
/// el State le pasa su filtro, su «ahora» Habana y su
/// rango elegido. Devuelve (ini, fin, etiqueta) o null si
/// no aplica.
(DateTime, DateTime, String)? rangoAnteriorActividad(
    String filtroFecha, DateTime ahora,
    {DateTime? rangoIni, DateTime? rangoFin}) {
  final hoyIni = DateTime(ahora.year, ahora.month, ahora.day);
  switch (filtroFecha) {
    case 'hoy':
      // Corte por hora: ayer hasta la misma hora actual.
      final ayerIni = hoyIni.subtract(const Duration(days: 1));
      return (
        ayerIni,
        ayerIni.add(Duration(
            hours: ahora.hour, minutes: ahora.minute, seconds: ahora.second)),
        'ayer hasta ahora'
      );
    case 'ayer':
      final anteayer = hoyIni.subtract(const Duration(days: 2));
      return (
        anteayer,
        anteayer.add(const Duration(hours: 23, minutes: 59, seconds: 59)),
        'anteayer'
      );
    case '7dias':
      // ARG136-07: la ventana actual son 7 días naturales
      // INCLUYENDO hoy (hoy−6…hoy, ver _filtrados): la
      // anterior son los 7 previos exactos (hoy−13…hoy−7).
      // Antes el filtro conservaba 8 días y el anterior
      // cubría 7 desalineados: la etiqueta mentía en los
      // dos lados.
      final fin = hoyIni.subtract(const Duration(days: 7));
      final ini = hoyIni.subtract(const Duration(days: 13));
      return (
        ini,
        fin.add(const Duration(hours: 23, minutes: 59, seconds: 59)),
        '7 días previos'
      );
    case 'mes':
      final iniMes = DateTime(ahora.year, ahora.month - 1, 1);
      final finMes = DateTime(ahora.year, ahora.month, 1)
          .subtract(const Duration(seconds: 1));
      return (iniMes, finMes, 'mes anterior');
    case 'rango':
      if (rangoIni == null || rangoFin == null) return null;
      final dias = rangoFin.difference(rangoIni).inDays + 1;
      // ACT-IMPL-11 (H5.2): cálculo por CALENDARIO — el
      // periodo anterior son los `dias` días naturales que
      // terminan en la víspera del inicio. Antes el inicio
      // salía de restar Duration(days:) a las 23:59:59 de la
      // víspera: la ventana abarcaba un día de más y un
      // movimiento a las 23:59:59 exactas del día previo al
      // periodo anterior entraba como fantasma (y Duration
      // deriva con el DST; la construcción por campos no).
      final ini = DateTime(rangoIni.year, rangoIni.month, rangoIni.day - dias);
      final fin =
          DateTime(rangoIni.year, rangoIni.month, rangoIni.day - 1, 23, 59, 59);
      // F2F-06 (102-12): singular («1 días previos» salía tal cual).
      return (ini, fin, dias == 1 ? '1 día previo' : '$dias días previos');
    default:
      return null;
  }
}

/// ACT-IMPL-13: parseo de un importe escrito a mano en la
/// hoja de filtros: acepta la coma decimal («1500,50» →
/// 1500.50) además del punto, e ignora espacios. Vacío o
/// ilegible → null (sin filtro por ese extremo).
/// P-GES-81: el parser es el ÚNICO de Actividad
/// (parsearImporteActividad en sis_admin): también entiende
/// los miles con punto («1.500» → 1500).
double? parseMontoFiltro(String texto) =>
    parsearImporteActividad(texto);

/// ARG136-07 (extracción): ¿el instante [ts] cae dentro
/// de [ini, fin]? ini/fin son horas de PARED Habana (se
/// construyen desde ahoraHabana); el instante se convierte
/// al mismo marco antes de comparar.
bool tsEnRangoHabana(String ts, DateTime ini, DateTime fin) {
  if (ts.length < 10) return false;
  DateTime dt;
  try {
    dt = DateTime.parse(ts);
  } catch (_) {
    return false;
  }
  // ARG136-07: el instante se juzga en pared Habana
  // (aHabana), no en crudo contra campos de pared
  // interpretados en la zona del dispositivo — con el
  // dispositivo fuera de La Habana, un ts UTC de
  // madrugada caía en el rango equivocado.
  // ACT-IMPL-11 (H5.1): un ts SIN zona es hora de pared
  // habanera SIEMPRE — así lo escribe el servidor — esté el
  // teléfono en la zona que esté: sus campos se juzgan tal
  // cual, sin convertir (aHabana lo reinterpretaría como un
  // instante en la zona del dispositivo y correría la
  // ventana). Solo un ts CON zona (Z u offset) es un
  // instante de verdad y se convierte a pared Habana.
  final conZona = RegExp(r'(Z|[+-]\d{2}:?\d{2})$').hasMatch(ts.trim());
  final h = conZona ? aHabana(dt) : dt;
  if (h.isBefore(ini) || h.isAfter(fin)) return false;
  return true;
}

/// v1.3.7 (Fase 2, B2): ¿el monto total en CUP pasa el filtro?
/// Top-level para tests. filtro: 'todo'|'m500'|'m1000'|'m5000'|'rango'.
bool pasaFiltroMonto(double totalCup, String filtro, double? min, double? max) {
  switch (filtro) {
    case 'm500':
      return totalCup > 500;
    case 'm1000':
      return totalCup > 1000;
    case 'm5000':
      return totalCup > 5000;
    case 'rango':
      if (min != null && totalCup < min) return false;
      if (max != null && totalCup > max) return false;
      return true;
    default:
      return true;
  }
}

/// 1.32 (Dos horas en Actividad; diseño de Jc
/// 2026-11-10, servido por el Escalón 0): el subtítulo de
/// una fila del servidor enseña las DOS horas —
/// «Hecho HH:MM · Subido HH:MM» — cuando la fila trae la
/// captura del dispositivo (`captura_ts`, la llave
/// aditiva del feed): Hecho = cuándo se hizo el cobro en
/// el teléfono; Subido = cuándo llegó al servidor (el
/// `ts` propio de la fila). Así un cobro hecho a las
/// 09:12 y subido a las 21:40 al recuperar la conexión ya
/// no se lee como si se hubiera cobrado a las 21:40.
///
/// Reglas: si `captura_ts` viene NULL (filas nacidas en
/// el servidor: bot/CLI, incidencias aprobadas) se
/// enseña SOLO la de subida, sin inventar la otra; las
/// filas locales en cola (`_en_cola`) enseñan su única
/// hora (su `ts` ES el hecho; aún no hay subida). El
/// Hecho lleva prefijo dd/MM si no es de hoy; el Subido
/// lleva dd/MM solo si su día difiere del día del Hecho.
/// Función pura (top-level para tests).
String horasSubtituloActividad(Map<String, dynamic> a, DateTime ahora) {
  DateTime? instante(Object? v) {
    final s = '${v ?? ''}'.trim();
    if (s.isEmpty) return null;
    final p = DateTime.tryParse(s);
    if (p == null) return null;
    return p.isUtc ? aHabana(p) : p;
  }

  String hhmm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:'
      '${d.minute.toString().padLeft(2, '0')}';
  String conDia(DateTime d) => '${d.day.toString().padLeft(2, '0')}/'
      '${d.month.toString().padLeft(2, '0')} ${hhmm(d)}';
  bool mismoDia(DateTime x, DateTime y) =>
      x.year == y.year && x.month == y.month && x.day == y.day;

  /// La hora única de siempre: hoy y <60 min, «ahora
  /// mismo»/«hace X min»; hoy, HH:mm; otro día, dd/MM
  /// HH:mm.
  String unica(DateTime dt) {
    if (mismoDia(dt, ahora)) {
      final diff = ahora.difference(dt);
      if (!diff.isNegative && diff.inMinutes < 60) {
        final m = diff.inMinutes;
        return m < 1 ? 'ahora mismo' : 'hace $m min';
      }
      return hhmm(dt);
    }
    return conDia(dt);
  }

  final subida = instante(a['ts']);
  if (subida == null) return '';
  if (a['_en_cola'] == true) return unica(subida);
  final captura = instante(a['captura_ts']);
  if (captura == null) return unica(subida);
  // F2F-01 (ADJ_F2_A6 102-02/102-03): una sola forma. Si hecho
  // y subida caen en el mismo minuto, una sola hora basta; en
  // cuanto difieren, salen SIEMPRE las dos etiquetadas con el
  // mismo formato (antes la rama de ≤5 min salía sin etiqueta
  // y con el formato relativo de unica(): tres formas para lo
  // mismo y el lector no sabía qué hora estaba leyendo).
  if (subida.difference(captura).abs() < const Duration(minutes: 1)) {
    return unica(captura);
  }
  final hechoTxt = mismoDia(captura, ahora) ? hhmm(captura) : conDia(captura);
  final subidoTxt = mismoDia(subida, captura) ? hhmm(subida) : conDia(subida);
  return 'Hecho $hechoTxt · Subido $subidoTxt';
}

/// 1.32 (Oleada 2 Fase 2): agrupación por día de Actividad
/// como función PURA (antes era método del State cortando el
/// ts crudo). La clave de cada ítem es su día de NEGOCIO
/// habanero del HECHO ([diaHechoActividad]: captura_ts y,
/// en su ausencia, el ts): el ts sin
/// zona ya es pared habanera y manda su fecha escrita — el
/// mismo resultado que el substring de siempre —, pero un
/// instante CON zona (la cola local guarda isoHabana con
/// offset) se convierte a La Habana antes de cortar el día:
/// un ts UTC de madrugada ya no cae en el día siguiente.
/// «Ayer» sale de [sumarDiasCalendario] (aritmética de
/// calendario, no 24 h crudas contra el cambio de hora).
/// El orden dentro del grupo NO se toca: llega por ts
/// descendente, que es el orden real de aplicación, y las
/// dos horas de la fila (horasSubtituloActividad) tampoco.
/// [ahora] se inyecta para el test.
/// Formato de día ISO (A10-08·c): una sola implementación
/// para agrupar, filtrar por rango y la hoja de periodo.
String isoDiaActividad(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

List<MapEntry<String, List<Map<String, dynamic>>>> agruparActividadPorDia(
    List<Map<String, dynamic>> items, DateTime ahora) {
  final grupos = <String, List<Map<String, dynamic>>>{};
  final hoyStr = isoDiaActividad(ahora);
  final ayerStr = isoDiaActividad(sumarDiasCalendario(ahora, -1));
  for (final a in items) {
    // F2F-01 (102-02): agrupa el día del HECHO (diaHechoActividad,
    // captura_ts), no el de subida: una op offline de ayer subida
    // hoy pertenece a ayer, como ya manda su subtítulo.
    var dia = diaHechoActividad(a);
    if (dia.isEmpty) {
      final ts = '${a['ts'] ?? ''}';
      dia = ts.length >= 10 ? ts.substring(0, 10) : '?';
    }
    grupos.putIfAbsent(dia, () => []).add(a);
  }
  // AUD-ACT-152 A-05: los GRUPOS se ordenan por día ISO
  // descendente TRAS agrupar (y se agrupa por día ISO, no
  // por título). La lista llega ordenada por instante de
  // SUBIDA y el orden de primera aparición creaba el grupo
  // «Ayer» antes que «Hoy» cuando un cobro offline de ayer
  // subía más tarde que uno de hoy. El orden DENTRO del
  // grupo no se toca (orden real de aplicación). El día
  // ilegible ('?') cierra la lista.
  final dias = grupos.keys.toList()
    ..sort((a, b) {
      if (a == b) return 0;
      if (a == '?') return 1;
      if (b == '?') return -1;
      return b.compareTo(a);
    });
  return [
    for (final dia in dias)
      MapEntry(
          dia == hoyStr
              ? 'Hoy'
              : dia == ayerStr
                  ? 'Ayer'
                  : fmtFecha(dia),
          grupos[dia]!),
  ];
}

/// AUD-ACT-152 R-02: el patrón de zona de un ts se compila
/// UNA vez (antes: un RegExp nuevo por invocación, y esta
/// función es el comparador del sort de la fusión).
final _reZonaTs = RegExp(r'(Z|[+-]\d{2}:?\d{2})$');

/// ACT-IMPL-10 (H1.2/H1.6): instante comparable de un ts de
/// la fusión, como DateTime UTC cuyos campos son la hora de
/// PARED habanera del ts. Un ts sin zona ya es pared habanera
/// (así escribe el servidor): mandan sus campos escritos. Un
/// ts con zona (la cola local guarda isoHabana con offset) es
/// un instante: se convierte a pared con aHabana. Comparar
/// estos valores compara relojes reales; comparar los textos
/// crudos desordenaba el día mezclado (una op local de las
/// 08:00 salía sobre una del servidor de las 21:00 porque
/// «2026-…T08» > «2026-… 21» como texto). Ts ilegible ⇒
/// época (cae al final del orden descendente). Pura.
DateTime instanteComparableActividad(String ts) {
  final s = ts.trim();
  final p = DateTime.tryParse(s);
  if (p == null) return DateTime.utc(1970);
  final conZona = _reZonaTs.hasMatch(s);
  final h = conZona ? aHabana(p) : p;
  return DateTime.utc(h.year, h.month, h.day, h.hour, h.minute, h.second,
      h.millisecond, h.microsecond);
}

/// F2F-06 (102-06): nombre REAL de un cliente o null: el
/// centinela «Cliente N» que _cargar guarda cuando el espejo
/// no trae nombre NO es un nombre (salía como título, como
/// comprador y como «sin nombre» a la vez). Pura.
String? nombreRealActividad(String? nombre) {
  final n = (nombre ?? '').trim();
  if (n.isEmpty || n.startsWith('Cliente ')) return null;
  return n;
}

/// AUD-ACT-152 R-02: la palabra «fiado» con límite se
/// compila UNA vez (antes: un RegExp nuevo por invocación,
/// y esta función corre por fila y por total).
final _reFiadoPalabra = RegExp(r'\bfiado\b', caseSensitive: false);

/// ACT-IMPL-2: ¿el ítem es una venta en estado «fiado»?
/// El campo estructurado del feed (es_fiado) MANDA en los
/// dos sentidos cuando viene: 1 = fiado; 0 = NO fiado
/// aunque el texto diga «fiado» — el saldo («fiado saldado:
/// …») es dinero cobrado y el respaldo por texto lo
/// clasificaba fiado y lo excluía del total (N2). Sin campo
/// (puente viejo), el respaldo por texto: la palabra
/// «fiado» con límite de palabra y sin «pagado».
/// AUD-ACT-152 A-02: el respaldo excluye también el verbo
/// de saldar («saldar»/«saldado») — el detalle local de
/// saldar_fiado_suplemento cae al default («saldar fiado
/// suplemento») y el del servidor dice «fiado saldado: …»:
/// en ambos el saldo en cola se pintaba y contaba como
/// fiado hasta que subía. («saldo» a secas no excluye: un
/// fiado vivo puede nombrarlo.) Pura.
bool esFiadoActividad(Map<String, dynamic> a) {
  final estructurado = a['es_fiado'];
  if (estructurado != null) {
    return estructurado == 1 || estructurado == true;
  }
  final det = '${a['detalle'] ?? ''}';
  final bajo = det.toLowerCase();
  return _reFiadoPalabra.hasMatch(det) &&
      !bajo.contains('pagado') &&
      !bajo.contains('saldar') &&
      !bajo.contains('saldado');
}

/// ACT-153 P-02: el vestido de un importe en la fila — el
/// principio de lectura monetaria del diseño (§2.1). La
/// jerarquía no miente: el verde con «+» es SOLO dinero
/// publicado y cobrado; la cola se pinta en texto principal
/// sin «+» (aún no ha subido); el fiado, en secundario; el
/// gasto, con «−»; la anulada, tachada; y lo sin cobro con
/// importe en el dato (la anulación, el reverso), en
/// secundario sin «+». Lo que no mueve dinero no pinta
/// importe: ni un «0» ni un «—». Pura.
enum VestidoImporte { cobrado, enCola, fiado, gasto, anulada, sinCobro }

VestidoImporte vestidoImporteActividad(Map<String, dynamic> a) {
  if (a['_anulada'] == true) return VestidoImporte.anulada;
  if (esFiadoActividad(a)) return VestidoImporte.fiado;
  final accion = '${a['accion'] ?? ''}'.toLowerCase();
  if (accion.contains('gasto')) return VestidoImporte.gasto;
  if (a['_en_cola'] == true) return VestidoImporte.enCola;
  if (esCobroServidor(accion)) return VestidoImporte.cobrado;
  return VestidoImporte.sinCobro;
}

/// ACT-153 P-05: el núcleo de un detalle del feed — sin
/// la coletilla « (vía APK)» que el servidor añade a las
/// operaciones hechas desde la app y sin espacios
/// extremos. La fila de anulación publicada trae en su
/// detalle el MISMO núcleo que la operación original
/// («Pago anulado: NOMBRE — 4000 CUP (mensual, efectivo)
/// (vía APK)» frente a «NOMBRE — 4000 CUP (mensual,
/// efectivo)»): es el puente del cruce cuando la
/// identidad estructural no llega. Pura.
String nucleoDetalleActividad(String detalle) {
  var d = detalle.trim();
  const coletilla = ' (vía APK)';
  if (d.endsWith(coletilla)) {
    d = d.substring(0, d.length - coletilla.length).trim();
  }
  return d;
}

/// ACT-153 P-05: si el detalle es de una fila de
/// ANULACIÓN publicada, el núcleo de la operación que
/// deshace (lo que sigue a «Pago anulado: » o «Venta
/// anulada: »); si no lo es, ''. Pura.
String nucleoDeAnulacionActividad(String detalle) {
  final d = detalle.trim();
  for (final prefijo in const ['Pago anulado: ', 'Venta anulada: ']) {
    if (d.startsWith(prefijo)) {
      return nucleoDetalleActividad(d.substring(prefijo.length));
    }
  }
  return '';
}

/// ACT-153 P-05: ¿la fila es una anulación (la que
/// deshace), no la original? Por su código de acción
/// (`anular_*`, en el feed con el sufijo `_sync`). Pura.
bool esFilaAnulacionActividad(Map<String, dynamic> a) =>
    '${a['accion'] ?? ''}'.toLowerCase().contains('anular_');

/// ACT-153 P-04: ¿esta fila puede derivar su «pagado
/// hasta»? Solo cobros PUBLICADOS con vencimiento propio:
/// nunca en cola (su pago aún no está en el espejo:
/// derivarlo daría el vencimiento del pago ANTERIOR, que
/// sería mentira), ni fiados, ni anuladas, ni la fila de
/// anulación, ni diarios (no dejan periodo pagado), ni
/// ventas sueltas, ni saldar fiado, ni el mes gratis de
/// promo. La lista NO decide por tipo a mano qué cobros
/// derivan: dentro de los cobros, manda la derivación
/// (pagadoHastaDeAquelCobro) — si devuelve fecha, se
/// pinta; si no, no. Pura.
bool derivaPagadoHastaActividad(Map<String, dynamic> a) {
  if (a['_en_cola'] == true || a['_anulada'] == true) return false;
  if (esFiadoActividad(a)) return false;
  final acc = '${a['accion'] ?? ''}'.toLowerCase();
  if (!esCobroServidor(acc)) return false;
  if (acc.contains('diario') ||
      acc.contains('saldar') ||
      acc.contains('anular')) {
    return false;
  }
  if (acc.startsWith('venta_')) return false;
  if ('${a['detalle'] ?? ''}'.toLowerCase().contains('mes gratis')) {
    return false;
  }
  return true;
}

/// ACT-153 P-04: el segmento de L3 con el «pagado hasta»
/// resuelto en la carga: «Pagado hasta 12 ene», con el año
/// solo si difiere del año en curso. '' si la fecha no se
/// puede leer (la fila no pinta nada: sin placeholder).
/// Pura.
String segmentoPagadoHastaActividad(String iso, int anioEnCurso) {
  final f = DateTime.tryParse(iso);
  if (f == null) return '';
  const meses = [
    'ene', 'feb', 'mar', 'abr', 'may', 'jun',
    'jul', 'ago', 'sep', 'oct', 'nov', 'dic',
  ];
  final base = 'Pagado hasta ${f.day} ${meses[f.month - 1]}';
  return f.year != anioEnCurso ? '$base ${f.year}' : base;
}

/// ACT-153 P-01: el método de un ítem para la fila y los
/// desgloses: el estampado de la fusión si la op lo afirmó
/// en su payload (`_metodo_op`); si no, el parseado del
/// detalle. '' cuando el dato no nombra ninguno — en un
/// cobro, quien pinta decide el defecto VISIBLE: Efectivo.
/// Pura (la comparte el desglose por método de P-07).
String metodoItemActividad(Map<String, dynamic> a) {
  final estampado = '${a['_metodo_op'] ?? ''}';
  if (estampado.isNotEmpty) return estampado;
  return metodoDeActividad('${a['detalle'] ?? ''}');
}

/// ACT-153 P-10: ¿la fila cuenta para el chip rápido
/// «Fiados»? es_fiado SIN la fila original anulada (la
/// anulada ya no es un fiado vivo). Pura.
bool esFiadoChipActividad(Map<String, dynamic> a) =>
    esFiadoActividad(a) && a['_anulada'] != true;

/// ACT-153 P-10: ¿la fila cuenta para el chip rápido
/// «Transferencias»? Método parseado transferencia (el
/// estampado de P-03 o el detalle), sin anuladas. Ojo:
/// «Tarjeta» NO entra — el chip nombra el método exacto;
/// el plegado de Tarjeta en Transferencia es solo del
/// desglose de dinero (P-07). Pura.
bool esTransferenciaChipActividad(Map<String, dynamic> a) =>
    a['_anulada'] != true && metodoItemActividad(a) == 'Transferencia';

/// ACT-153 P-10: el predicado del chip rápido activo
/// sobre un ítem. Sin chip (null u otro valor), todo pasa.
/// «problema» es la noción de P-09 (error / a revisar /
/// rechazada en cola). Pura.
bool pasaChipRapidoActividad(Map<String, dynamic> a, String? chip) {
  switch (chip) {
    case 'fiados':
      return esFiadoChipActividad(a);
    case 'transferencias':
      return esTransferenciaChipActividad(a);
    case 'problema':
      return conProblemaDeSubidaActividad(a);
    default:
      return true;
  }
}

/// ACT-153 P-07: el desglose por método de un conjunto de
/// ítems — UNA sola función alimenta la cabecera de grupo
/// y el Resumen (P-08). Buckets Efectivo / Transferencia /
/// Fiado, cada uno en CUP y USD sin convertir. Reglas:
/// - la op con problema no suma (P-09) y la anulada
///   tampoco (P-05): sus guardas viven aquí desde el
///   nacimiento del cálculo;
/// - el FIADO suma en su bucket por su importe
///   informativo (en cola, `_monto_fiado_*`; en el feed,
///   su monto) — no es cobrado, es dinero que salió fiado;
/// - el resto suma solo si es cobro (servidor) o cola
///   valorada: es el MISMO universo que el subtotal del
///   grupo, para que el desglose concilie con él. La op
///   de saldo de fiado en cola suma en su método (defecto
///   Efectivo: es cobro real); la fila publicada de saldo
///   no es «cobro» para esCobroServidor y queda fuera de
///   ambos, como hoy;
/// - «Tarjeta» se pliega en Transferencia a efectos del
///   desglose: la conciliación es efectivo-en-mano contra
///   no-efectivo, y el dinero tiene que cuadrar con el
///   subtotal — la fila sí nombra «Tarjeta» (P-01).
/// Pura.
({
  (double, double) efectivo,
  (double, double) transferencia,
  (double, double) fiado
}) desgloseMetodoActividad(List<Map<String, dynamic>> items) {
  var ef = (0.0, 0.0), tr = (0.0, 0.0), fi = (0.0, 0.0);
  (double, double) suma((double, double) a, (double, double) b) =>
      (a.$1 + b.$1, a.$2 + b.$2);
  (double, double) montos(Map<String, dynamic> a) {
    final cup = (a['_monto_cup'] as num?)?.toDouble();
    if (cup != null) {
      return (cup, (a['_monto_usd'] as num?)?.toDouble() ?? 0);
    }
    return montosRespaldoActividad('${a['detalle'] ?? ''}');
  }

  for (final a in items) {
    if (conProblemaDeSubidaActividad(a)) continue;
    if (a['_anulada'] == true) continue;
    if (esFiadoActividad(a)) {
      // En cola, el importe informativo del fiado viaja
      // aparte (`_monto_fiado_*`, A-08): la valoración lo
      // deja a 0 a propósito. En el feed, su monto es el
      // del dato.
      final fiCup = (a['_monto_fiado_cup'] as num?)?.toDouble() ?? 0;
      final fiUsd = (a['_monto_fiado_usd'] as num?)?.toDouble() ?? 0;
      final m = (a['_en_cola'] == true && (fiCup > 0 || fiUsd > 0))
          ? (fiCup, fiUsd)
          : montos(a);
      fi = suma(fi, m);
      continue;
    }
    final enCola = a['_en_cola'] == true;
    if (!enCola && !esCobroServidor('${a['accion'] ?? ''}')) continue;
    final m = montos(a);
    if (m.$1 <= 0 && m.$2 <= 0) continue;
    final metodo = metodoItemActividad(a);
    if (metodo == 'Transferencia' || metodo == 'Tarjeta') {
      tr = suma(tr, m);
    } else {
      ef = suma(ef, m);
    }
  }
  return (efectivo: ef, transferencia: tr, fiado: fi);
}

/// ACT-153 P-07: los segmentos de texto del desglose, en
/// el orden fijo Efectivo · Transferencia · Fiado y una
/// entrada por moneda con valor (regla de cero estricta:
/// el segmento en cero no aparece; sin dinero, la lista
/// va vacía y la línea 2 no existe). Efectivo y
/// Transferencia llevan «+»; Fiado no (no es cobrado).
/// Puros, listos para la cabecera (Wrap) y el Resumen.
List<String> segmentosDesgloseActividad(
    List<Map<String, dynamic>> items) {
  final d = desgloseMetodoActividad(items);
  final segs = <String>[];
  void agregar(String nombre, (double, double) v, bool conMas) {
    final signo = conMas ? '+' : '';
    if (v.$1 > 0) segs.add('$nombre $signo${fmtMonto(v.$1)} CUP');
    if (v.$2 > 0) segs.add('$nombre $signo${fmtMonto(v.$2)} USD');
  }

  agregar('Efectivo', d.efectivo, true);
  agregar('Transferencia', d.transferencia, true);
  agregar('Fiado', d.fiado, false);
  return segs;
}

/// ACT-153 P-08: el texto de cobertura del Resumen:
/// «12 dic» (con el año solo si difiere del en curso)
/// para «Datos locales desde …». '' si el día no se
/// puede leer. Pura.
String segmentoDesdeActividad(String diaIso, int anioEnCurso) {
  final f = DateTime.tryParse(diaIso);
  if (f == null) return '';
  const meses = [
    'ene', 'feb', 'mar', 'abr', 'may', 'jun',
    'jul', 'ago', 'sep', 'oct', 'nov', 'dic',
  ];
  final base = '${f.day} ${meses[f.month - 1]}';
  return f.year != anioEnCurso ? '$base ${f.year}' : base;
}

/// ACT-153 P-09: ¿la fila es una op en cola CON PROBLEMA
/// (error al subir / a revisar / rechazada)? Esas ops NO
/// suman en ningún total: hasta la 1.52 la valoración de la
/// cola no miraba el estado y un cobro en error movía el
/// «Total cobrado», el subtotal del día y la comparativa
/// como si el dinero estuviera confirmado. La cola SANA
/// (pendiente/enviada) sí suma, como siempre: es dinero
/// cobrado en el mostrador. Pura.
bool conProblemaDeSubidaActividad(Map<String, dynamic> a) {
  if (a['_en_cola'] != true) return false;
  final e = '${a['_estado_op'] ?? ''}';
  return e == 'error' || e == 'necesita_revision' || e == 'rechazada';
}

/// ACT-153 P-11: la acción del panel de deslizamiento de
/// una fila, en su orden de prioridad (diseño §8):
/// 1) op en cola con error → reintentar;
/// 2) a revisar o rechazada → ver motivo (el detalle);
/// 3) cobro publicado con recibo viable → WhatsApp;
/// 4) el resto → ninguna (sin affordance falsa).
/// [reciboViable] lo resuelve la fila con las MISMAS
/// condiciones del botón del detalle (cliente no
/// protegido, teléfono presente, no pendiente y cobro del
/// servidor). Pura.
enum AccionPanelActividad { ninguna, reintentar, verMotivo, whatsapp }

AccionPanelActividad accionPanelActividad(Map<String, dynamic> a,
    {required bool reciboViable}) {
  if (a['_en_cola'] == true) {
    final e = '${a['_estado_op'] ?? ''}';
    if (e == 'error') return AccionPanelActividad.reintentar;
    if (e == 'necesita_revision' || e == 'rechazada') {
      return AccionPanelActividad.verMotivo;
    }
  }
  if (reciboViable) return AccionPanelActividad.whatsapp;
  return AccionPanelActividad.ninguna;
}

/// AUD-ACT-152 A-09 (1.53): el parser de RESPALDO de los
/// montos del feed (filas de puente viejo sin monto_cup /
/// monto_usd estructurados). Suma los importes con moneda
/// del detalle — la suma compuesta (inscripción + venta) es
/// por diseño — pero ANTES retira las anotaciones entre
/// paréntesis: un importe citado dentro de una anotación
/// («(antes 500 CUP)», «(tasa 320 CUP)») no es un cobro y la
/// versión anterior lo sumaba igual. En los formatos de la
/// casa el dinero real va FUERA del paréntesis («2000 CUP
/// (mensual, efectivo)») y las anotaciones de siempre
/// (precio unitario «c/u», tasa) ni siquiera traen moneda:
/// es un endurecimiento del camino que envejece fuera de la
/// ventana de 500, no un cambio de semántica. Pura.
final _reImporteRespaldo = RegExp(r'(\d+(?:\.\d+)?)\s*(CUP|USD)');

(double, double) montosRespaldoActividad(String detalle) {
  final limpio = detalle.replaceAll(_reParentesis, ' ');
  var cup = 0.0;
  var usd = 0.0;
  for (final m in _reImporteRespaldo.allMatches(limpio)) {
    // P-GES-81: parser único — «1.500 CUP» son 1500, no 1.5.
    final v = parsearImporteActividad(m.group(1)) ?? 0;
    if (m.group(2) == 'USD') {
      usd += v;
    } else {
      cup += v;
    }
  }
  return (cup, usd);
}

/// ACT-IMPL-2: montos (cup, usd) de un ítem del feed
/// prefiriendo el dinero estructurado (monto_cup/monto_usd
/// que el servidor estampa) y cayendo al parseo del detalle
/// ([respaldo]) solo cuando el feed no trae ninguno de los
/// dos campos. Pura.
(double, double) montosFeedActividad(
    Map<String, dynamic> a, (double, double) respaldo) {
  final mc = a['monto_cup'];
  final mu = a['monto_usd'];
  if (mc is num || mu is num) {
    return ((mc as num?)?.toDouble() ?? 0, (mu as num?)?.toDouble() ?? 0);
  }
  return respaldo;
}

/// AUD-ACT-152 A-07: método de pago nombrado en un detalle
/// del servidor («… (mensual, transferencia)»). Recorre
/// TODOS los grupos entre paréntesis y se queda con el que
/// nombra un método: la versión de un solo firstMatch se
/// quedaba en el primer grupo —un alias «(RC)» o un
/// «(tasa 1)» previos— y el método salía '': la fila parecía
/// de efectivo y la validación de la tarjeta de recibo
/// recibía metodo: '' y podía dejar de ofrecerla. «USD» es
/// una MONEDA, no un método (1.36 H-B4): sin grupo con
/// método, ''. Pura.
final _reParentesis = RegExp(r'\(([^)]*)\)');

String metodoDeActividad(String detalle) {
  final det = detalle.toLowerCase();
  for (final m in _reParentesis.allMatches(det)) {
    final dentro = m.group(1)!;
    if (dentro.contains('efectivo')) return 'Efectivo';
    if (dentro.contains('transferencia')) return 'Transferencia';
  }
  return '';
}

/// ACT-IMPL-3: día del HECHO de un ítem del feed: el de su
/// `captura_ts` (cuándo se hizo en el teléfono) y solo si no
/// hay captura, el de su `ts` (las acciones nacidas en el
/// servidor se hicieron al llegar). Es el mismo día que el
/// `creada_ts` de la op que lo creó: la llave aproximada
/// empareja por él (antes cortaba el día de SUBIDA y una op
/// offline de ayer subida hoy no casaba con su fila: H3.2).
/// Pura.
String diaHechoActividad(Map<String, dynamic> a) {
  final cap = '${a['captura_ts'] ?? ''}'.trim();
  return fechaNegocioHabana(cap.isNotEmpty ? cap : '${a['ts'] ?? ''}');
}

/// ACT-IMPL-3: ¿la copia en cola de una op se descarta
/// porque el feed YA la publicó? Dos vías: la exacta — su
/// op_uuid aparece entre los publicados — y la aproximada,
/// solo para ops 'enviada' sin uuid en el feed (puente
/// viejo): su llave aproximada consume una fila del feed.
/// Nunca se descartan filas DEL FEED (una op puede dejar
/// más de una fila legítima): solo copias en cola.
/// AUD-ACT-152 A-01: la vía aproximada CONSUME uno a uno
/// del contador [restantesClaves] (lo muta), como la fina
/// de P-GES-15: con el CONJUNTO de antes, una sola fila
/// publicada descartaba TODAS las copias con su llave y
/// un segundo cobro idéntico del mismo día desaparecía
/// hasta el siguiente pull. Pura salvo el consumo.
bool opEnColaDescartadaPorFeed({
  required String estado,
  required String opUuid,
  required String clave,
  required Set<String> uuidsEnFeed,
  required Map<String, int> restantesClaves,
}) {
  if (opUuid.isNotEmpty && uuidsEnFeed.contains(opUuid)) {
    return true;
  }
  if (estado == 'enviada') {
    return consumirClaveFeed(restantesClaves, clave);
  }
  return false;
}

/// ACT-IMPL-3: llave aproximada de emparejamiento feed↔cola
/// mientras un puente viejo no traiga `op_uuid`: categoría,
/// cliente y día del hecho. Sin cliente_id la llave exige
/// además el monto (mitigación de H3.1: dos ventas externas
/// del mismo día ya no se pisan). La usan los DOS lados con
/// los mismos campos para que las llaves sean comparables.
/// Pura.
String claveEmparejarActividad({
  required String categoria,
  required int? clienteId,
  required String diaHecho,
  required double montoCup,
  required double montoUsd,
  // P-GES-15 (1.48, B02-P6): el SUBTIPO (el tipo de op /
  // acción concreta dentro de la categoría) entra en la
  // llave: dos ops de la misma categoría, cliente y día
  // pero de subtipo distinto (una venta y su reverso, un
  // cobro y un diario) ya no se pisan. Con subtipo, el
  // monto también entra SIEMPRE: la llave fina es
  // categoría|subtipo|cliente|día|monto.
  String subtipo = '',
}) {
  if (subtipo.isNotEmpty) {
    return '$categoria|$subtipo|${clienteId ?? ''}|$diaHecho'
        '|${montoCup.toStringAsFixed(2)}'
        '|${montoUsd.toStringAsFixed(2)}';
  }
  final base = '$categoria|${clienteId ?? ''}|$diaHecho';
  if (clienteId != null) return base;
  return '$base|${montoCup.toStringAsFixed(2)}'
      '|${montoUsd.toStringAsFixed(2)}';
}

/// P-GES-15 (1.48, B02-P6): consumo UNO A UNO de llaves
/// del feed — cada fila del feed descarta COMO MUCHO una
/// copia en cola con su llave: antes el conjunto de
/// llaves descartaba TODAS las copias que casaran, y dos
/// cobros legítimos iguales del mismo día perdían uno en
/// la fusión. Devuelve true si quedaba una fila del feed
/// por consumir con esa llave (y la consume). PURA sobre
/// el mapa de restantes.
bool consumirClaveFeed(Map<String, int> restantes, String clave) {
  final n = restantes[clave] ?? 0;
  if (n <= 0) return false;
  restantes[clave] = n - 1;
  return true;
}

/// AUD-ACT-152 A-01: registro del PRE-PASE de la fusión de
/// _cargarDatos: la op ya decodificada y VALORADA, con sus
/// dos llaves (gruesa y fina) construidas con los montos
/// reales, y su veredicto de descarte, que fijan las dos
/// pasadas de consumo (fina y gruesa, ambas 1-a-1) antes
/// de construir filas. Sin el prepase, la llave fina de
/// las ops CON cliente se construía con los montos a 0
/// (la valoración llegaba después, ya descartadas las
/// copias) y nunca consumía.
class _OpFusion152 {
  _OpFusion152({
    required this.op,
    required this.tipo,
    required this.estado,
    required this.payload,
    required this.uuidOp,
    required this.creadaTs,
    required this.cidOp,
    required this.cup,
    required this.usd,
    required this.clave,
    required this.claveFina,
  });

  final Map<String, dynamic> op;
  final String tipo;
  final String estado;
  final Map<String, dynamic> payload;
  final String uuidOp;
  final String creadaTs;
  final int? cidOp;
  final double cup;
  final double usd;
  final String clave;
  final String claveFina;
  bool descartada = false;
}

class _ActividadScreenState extends State<ActividadScreen>
    with AutomaticKeepAliveClientMixin {
  List<Map<String, dynamic>> _items = [];
  bool _cargando = true;

  /// ACT-IMPL-5: la sesión NO recibe el feed del servidor
  /// (la misma señal que usa el motor para limpiarlo de las
  /// metas: AuthService.isAdmin, fail-closed sin sesión).
  /// La pantalla se bifurca por ESTO, no por el rol a secas:
  /// sin feed, vista honesta «Mis pendientes de subir».
  bool _sinFeed = false;

  /// 1.36 H-C3 (136-993, GF-025): la caché local de
  /// actividad no se pudo leer en la última carga.
  bool _cacheIlegible = false;
  // SL-8 (G08-2): error de carga VISIBLE. El catch de
  // _cargar solo dejaba bitácora y la pantalla caía en
  // «Sin actividad reciente»: un «no se pudo leer» se
  // pintaba como «no hay». Con _errorCarga la pantalla
  // distingue error de vacío (EstadoError + Reintentar).
  String? _errorCarga;
  // 20×20 T3 · S01-140: el doble fallo de espejo en un
  // no-dueño oculta el feed entero (fail-closed A10-15):
  // ese vacío NO es «sin actividad» y se anuncia como
  // tal, con bitácora — antes el clear no dejaba ni
  // estado ni registro.
  bool _feedOcultoSinVerificar = false;
  // A10-14·c: la última carga leyó la cola de ops solo en
  // parte (alguna op falló al fusionarse o el bloque
  // entero falló): el feed se muestra, pero se avisa de
  // que pueden faltar cobros pendientes.
  // ACT-153 A-10: la marca se ACUMULA en una local de la
  // carga (colaParcialCarga) y solo se vuelca aquí dentro
  // de la guarda de generación — antes se mutaba fuera de
  // ella y una carga vieja podía dejar la marca puesta
  // sobre una carga vigente sana.
  bool _colaParcial = false;
  // Mejora Actividad 6: true si el feed del servidor llegó al tope.
  bool _feedRecortado = false;

  /// ACT-153 A-06: el día del hecho MÁS VIEJO del feed del
  /// servidor en la carga vigente ('YYYY-MM-DD'; '' si no
  /// hay feed). Es la frontera real del historial rápido:
  /// la comparativa del Resumen la usa para no comparar
  /// contra un periodo anterior solo PARCIALMENTE cubierto.
  String _diaMasViejoFeed = '';
  // v1.3.3: 6 filtros de categoría (diseño Argón).
  String _filtro = 'todo'; // todo | mensualidades | inscripciones | diarios |
  // suplementos | servicios | entregas
  String _filtroActor = 'todos'; // todos | nombre del actor

  // 1.45 (Avisos P-5): filtro de ruta activo y el nombre del
  // autor resuelto desde el directorio (el feed identifica al
  // actor por nombre; las filas de la cola, por _actor_tid).
  bool _rutaFiltroActivo = false;
  String? _rutaAutorNombre;
  // v1.2.1: mejoras de actividad
  String _filtroFecha = 'todo'; // todo | hoy | ayer | 7dias | mes | rango
  DateTime? _rangoIni;
  DateTime? _rangoFin;
  String _busqueda = '';
  String _agruparPor = 'dia'; // dia | entrenador
  // v1.3.7 (Fase 2, B2): filtro por monto en CUP.
  // 'todo' | 'm500' (>500) | 'm1000' (>1000) | 'm5000' (>5000) | 'rango'
  String _filtroMonto = 'todo';
  double? _montoMin;
  double? _montoMax;
  // ACT-153 P-10: chip rápido activo (selección única):
  // null | 'fiados' | 'transferencias' | 'problema'. Vive
  // sobre _filtradosBase: su conteo se calcula ANTES de
  // aplicarlo y el botón Filtros lo suma como +1.
  String? _chipRapido;
  final _scrollChipsRapidos = ScrollController();
  final _keysChipsRapidos = <String, GlobalKey>{};
  // ACT-153 P-11: la fila con el panel de deslizamiento
  // abierto (su id); solo una a la vez y el scroll
  // vertical lo cierra.
  String? _filaAbiertaId;
  final _scrollLista = ScrollController();
  // v1.3.7 (Fase 2, B2): tasa USD→CUP del día (ajustes) para comparar
  // montos en una sola moneda. Se carga en _cargar().
  double _tasaUsd = 0;
  final _busquedaCtrl = TextEditingController();
  // 1.23 (Delta Argón 3ª-O2): debounce del buscador — cada
  // tecla re-filtraba y re-agrupaba los ~500 ítems al instante.
  Timer? _busquedaDebounce;
  // v1.4.1 (Pieza 7, D3): serie diaria agregada de 30 días (puente).
  List<Map<String, dynamic>> _serie = [];

  // v1.4.1 (Pieza 7, B3): filtros guardados (ámbito: este
  // dispositivo; se validan al restaurar).
  List<Map<String, dynamic>> _guardados = [];
  // Caché: cliente_id -> nombre y foto_storage.
  // A10-16·c: ya no son final — cada carga de _cargarDatos
  // arma sus mapas en local y los vuelca de una vez.
  Map<int, String> _nombres = {};
  Map<int, String?> _fotos = {};
  // P2#2 (Argón): ids de clientes protegidos vistos en esta carga
  // (solo tiene contenido para un no-dueño; para el dueño
  // esVistaProtegida es false y queda vacío). Se usa en el detalle
  // para no ofrecer ficha ni recibo de un protegido.
  Set<int> _protegidosIds = {};
  // v1.3.5 (Fase 1, C4): teléfonos para el recibo por WhatsApp.
  Map<int, String> _telefonos = {};
  // v1.3.5 (Fase 1, C4): claves de ops no confirmadas para el indicador
  // de sync O(1) en el itemBuilder. Se construye UNA vez por carga.
  Set<String> _pendientesSync = {};
  // A10-16·c: generación de cargas de datos (la última
  // en arrancar es la única que vuelca su foto).
  int _genCargaDatos = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    // ACT-IMPL-5: ¿esta sesión recibe el feed? La señal es
    // la del motor (sync.dart, _esAdminSeguro): sin admin
    // confirmado, el feed no baja a este teléfono.
    try {
      _sinFeed = !AuthService().isAdmin;
    } catch (_) {
      _sinFeed = true;
    }
    // 1.45 (Avisos P-5): si se llega desde la notificación,
    // el filtro de ruta nace activo y el nombre del autor se
    // resuelve contra el directorio (sin bloquear la carga).
    if (widget.conFiltroRuta) {
      _rutaFiltroActivo = true;
      if (widget.autorTidFiltro != null) {
        unawaited(_resolverRutaAutor());
      }
    }
    // ACT-153 P-11: cualquier desplazamiento de la lista
    // cierra el panel de deslizamiento abierto.
    _scrollLista.addListener(() {
      if (_filaAbiertaId != null && _scrollLista.hasClients &&
          _scrollLista.position.isScrollingNotifier.value) {
        setState(() => _filaAbiertaId = null);
      }
    });
    _cargar();
  }

  // 1.50 (A10-22·c): resolución del autor de la ruta con
  // resultado EXPLÍCITO — antes iba en un unawaited con
  // catch vacío y la notificación podía abrir Actividad
  // vacía sin explicación. Si no se resuelve, la pantalla
  // lo avisa y el usuario elige ver todo.
  bool _rutaSinResolver = false;

  Future<void> _resolverRutaAutor() async {
    final tid = widget.autorTidFiltro;
    if (tid == null) return;
    try {
      final canon = await nombresCanonEntrenadores();
      if (!mounted) return;
      setState(() {
        _rutaAutorNombre = canon[tid];
        _rutaSinResolver = canon[tid] == null;
      });
    } catch (e) {
      AppLog.error('actividad', 'ruta_autor_fallo', d: '$e');
      if (mounted) setState(() => _rutaSinResolver = true);
    }
  }

  Future<void> _cargar() async {
    // (Yunque R2-X1) red de seguridad: la bandera baja
    // SIEMPRE (y el fallo queda en bitácora), también si una lectura local lanza a mitad
    // (spinner eterno: la clase de la ficha 2026-11-02).
    // 1.39 (G11-08): el error se asigna/limpia DENTRO del
    // setState final que repinta — antes se limpiaba fuera de
    // setState DESPUÉS de que _cargarDatos ya había bajado
    // _cargando, y el finally no repintaba (`if (_cargando)`
    // ya era false): tras un Reintentar exitoso la pantalla
    // seguía mostrando el error viejo.
    var exito = false;
    Object? fallo;
    try {
      await _cargarDatos();
      exito = true;
    } catch (e) {
      // El error NO se traga: queda en bitácora
      // (la clase nació de fallos mudos).
      AppLog.error('ui', 'carga_fallo', d: '$e');
      fallo = e;
    } finally {
      if (mounted) {
        setState(() {
          _cargando = false;
          // G08-2: el error se VE — error ≠ vacío.
          _errorCarga = exito ? null : mensajeErrorAmable(fallo!);
        });
        // A10-14·c: la lectura parcial de la cola se AVISA
        // sin abortar el feed (antes los cobros pendientes
        // que no se pudieron fusionar eran invisibles).
        if (exito && _colaParcial) {
          mostrarSnack(
              context,
              'Algunos cobros pendientes no se pudieron leer '
              'en este teléfono; la lista puede estar incompleta.',
              significado: SignificadoChip.alerta);
        }
      }
    }
  }

  /// 1.39 (G11-12): sincronización real para el botón
  /// «Sincronizar» del vacío: corre el motor y DESPUÉS relee.
  // 1.44 (GES-13): la subida de la barra de pendientes
  // tiene su propia señal — antes el botón «Subir ahora»
  // solo se apagaba cuando _cargar ponía _cargando AL
  // FINAL, así que durante la subida el toque parecía
  // muerto y se podía tocar otra vez.
  bool _subiendoAhora = false;

  // A10-18·c: marca de apertura del detalle — se pone al
  // primer toque, antes de los awaits previos a la hoja, y
  // se suelta al cerrarla; y candado de compartición.
  bool _abriendoDetalle = false;
  bool _compartiendo = false;

  Future<void> _sincronizar() async {
    if (_subiendoAhora) return;
    setState(() => _subiendoAhora = true);
    // A10-17·c (SOL): la bandera se suelta en finally —
    // sin él, un fallo de _cargar() (fuera del catch de la
    // subida) dejaba _subiendoAhora puesto para siempre y
    // el botón de sincronizar muerto hasta reentrar.
    try {
      try {
        await SyncEngine.instance.run();
      } catch (e) {
        AppLog.error('actividad', 'sincronizar_fallo', d: '$e');
        if (mounted) {
          mostrarSnack(
              context, 'No se pudo sincronizar: ${mensajeErrorAmable(e)}',
              significado: SignificadoChip.error);
        }
      }
      await _cargar();
    } finally {
      if (mounted) {
        setState(() => _subiendoAhora = false);
      } else {
        _subiendoAhora = false;
      }
    }
  }

  Future<void> _cargarDatos() async {
    // A10-16·c (SOL): generación + mapas LOCALES de carga.
    // Dos cargas solapadas mutaban los mismos mapas de
    // instancia entre awaits (_pendientesSync,
    // _protegidosIds, _nombres, _fotos, _telefonos,
    // _tasaUsd) y la foto vieja podía dejar totales y
    // protegidos corruptos. Ahora cada carga arma sus
    // mapas en local y solo la ÚLTIMA en arrancar los
    // vuelca al estado, de una vez, al final.
    final gen = ++_genCargaDatos;
    final pendientesCarga = <String>{};
    final protegidosCarga = <int>{};
    final nombresCarga = <int, String>{};
    final fotosCarga = <int, String?>{};
    final telefonosCarga = <int, String>{};
    var serieCarga = _serie;
    var tasaCarga = _tasaUsd;
    setState(() => _cargando = true);
    // 1.24.1 (Argón G-04b): asegurar los permisos ANTES de
    // filtrar — Home los carga en asíncrono y entrar rápido a
    // Actividad aplicaba el recorte fail-closed a entrenadores
    // con can_ver_todos_pagos hasta la siguiente carga.
    if (!PermisosEntrenador().cargado) {
      await PermisosEntrenador().cargar();
    }
    final raw = await LocalDb.instance.getMeta('sync_estado_actividad');
    final lista = <Map<String, dynamic>>[];
    var cacheIlegible = false;
    if (raw != null && raw.isNotEmpty) {
      try {
        for (final a in jsonDecode(raw) as List) {
          lista.add(Map<String, dynamic>.from(a as Map));
        }
      } catch (e) {
        // 1.36 H-C3 (136-993, GF-025): caché ilegible se
        // BITACORA y se avisa (bandera del vacío), no se
        // disfraza de «sin actividad».
        cacheIlegible = true;
        AppLog.error('actividad', 'cache_actividad_ilegible', d: '$e');
      }
    }
    // Mejora Actividad 6: el servidor ya manda hasta 500 (antes 50).
    // Si vienen 500, el feed puede estar cortado: se avisa en la UI.
    final nMeta = lista.length;
    // 1.23 (Delta Argón 3ª-O2) + ACT-IMPL-2: PRECÓMPUTO de
    // montos del feed, UNA vez por ítem al cargar (el parseo
    // por regex se hacía por tarjeta y por KPI en cada
    // rebuild). ACT-IMPL-2: si el feed trae el dinero
    // estructurado (monto_cup/monto_usd que estampa el
    // servidor), MANDA él; el parseo del detalle queda de
    // respaldo para filas de puentes viejos.
    for (final a in lista) {
      // AUD-ACT-152 R-02: el respaldo (el regex de importes
      // sobre el detalle) SOLO corre cuando el feed NO trae
      // el dinero estructurado. Antes corría SIEMPRE —Dart
      // evalúa el argumento antes de la llamada— y su
      // resultado se descartaba cuando el estructurado
      // mandaba: ≤500 parseos tirados por carga.
      final m = (a['monto_cup'] is num || a['monto_usd'] is num)
          ? montosFeedActividad(a, (0.0, 0.0))
          : montosFeedActividad(
              a, _montoServidor('${a['detalle'] ?? ''}'));
      a['_monto_cup'] = m.$1;
      a['_monto_usd'] = m.$2;
    }
    // ACT-IMPL-3: identidad del feed para reconocer la copia
    // en cola de la MISMA op: los op_uuid publicados (cura
    // exacta) y las llaves aproximadas de sus ítems (contención
    // mientras un puente viejo no traiga el uuid).
    final uuidsEnFeed = <String>{
      for (final a in lista)
        if ('${a['op_uuid'] ?? ''}'.isNotEmpty) '${a['op_uuid']}',
    };
    // ACT-153 A-06: el día más viejo DEL FEED (solo
    // servidor: la cola no alarga el historial) — la
    // frontera con la que la comparativa juzga su
    // cobertura. Se calcula aquí, cuando `lista` aún es
    // solo el feed.
    var diaViejoFeedCarga = '';
    for (final a in lista) {
      final d = diaHechoActividad(a);
      if (d.isEmpty) continue;
      if (diaViejoFeedCarga.isEmpty || d.compareTo(diaViejoFeedCarga) < 0) {
        diaViejoFeedCarga = d;
      }
    }
    // AUD-ACT-152 A-01: las llaves GRUESAS del feed se
    // CUENTAN (restantesGruesa), no se guardan en un
    // conjunto: el respaldo sin uuid consume UNO A UNO
    // también por esta vía (ver opEnColaDescartadaPorFeed).
    final restantesGruesa = <String, int>{};
    for (final a in lista) {
      final k = claveEmparejarActividad(
        categoria: _categoriaDe('${a['accion'] ?? ''}'),
        clienteId: _clienteIdDe(a),
        diaHecho: diaHechoActividad(a),
        montoCup: (a['_monto_cup'] as num?)?.toDouble() ?? 0,
        montoUsd: (a['_monto_usd'] as num?)?.toDouble() ?? 0,
      );
      restantesGruesa[k] = (restantesGruesa[k] ?? 0) + 1;
    }
    // P-GES-15: las llaves FINAS (con subtipo) se consumen
    // uno a uno: restantesPorClave cuenta cuántas filas
    // del feed quedan por emparejar con cada llave.
    final restantesPorClave = <String, int>{};
    for (final a in lista) {
      final k = claveEmparejarActividad(
        categoria: _categoriaDe('${a['accion'] ?? ''}'),
        clienteId: _clienteIdDe(a),
        diaHecho: diaHechoActividad(a),
        montoCup: (a['_monto_cup'] as num?)?.toDouble() ?? 0,
        montoUsd: (a['_monto_usd'] as num?)?.toDouble() ?? 0,
        subtipo: '${a['accion'] ?? ''}',
      );
      restantesPorClave[k] = (restantesPorClave[k] ?? 0) + 1;
    }
    // v1.3.3: fusión híbrida — ops locales aún no aplicadas.
    // ACT-IMPL-3: la consulta trae también 'enviada' (fila
    // visible mientras el feed la publica: E7); la
    // deduplicación contra el feed va por op_uuid y, sin él,
    // por la llave aproximada — nunca se descartan filas DEL
    // FEED, solo copias en cola. ACT-153 P-06: la rechazada
    // gana fila propia. ACT-153 R-03: la ventana de
    // terminales — las rechazadas se acotan a las 100 más
    // recientes: son un estado terminal que solo puede
    // crecer (cada rechazo histórico quedaba en la lista
    // para siempre y cada carga pagaba su fila); su
    // superficie canónica es el panel de sincronización,
    // que lee la cola directamente y las enseña todas. Los
    // estados vivos (pendiente/error/necesita_revision/
    // enviada) NUNCA se acotan: son trabajo por hacer.
    // ACT-153 P-05: los blancos de las anulaciones que
    // viajan en ESTA cola (pago_id / venta_id de sus
    // payloads): el cruce con la original se resuelve tras
    // la fusión, contra el espejo.
    final pagosAnuladosCola153 = <int>{};
    final ventasAnuladasCola153 = <int>{};
    // ACT-153 A-10: local de ESTA carga (ver _colaParcial).
    var colaParcialCarga = false;
    try {
      final db = await LocalDb.instance.db;
      // (La lista de sqflite no admite addAll: se compone
      // una nueva con las dos consultas.)
      final opsPend = <Map<String, Object?>>[
        ...await db.query('ops_queue',
            where: "estado IN ('pendiente', 'error',"
                " 'necesita_revision', 'enviada')",
            orderBy: 'creada_ts DESC'),
        ...await db.query('ops_queue',
            where: "estado = 'rechazada'",
            orderBy: 'creada_ts DESC',
            limit: 100),
      ];
      // 1.39 (G11-01, BLOQUEANTE): el actor de cada op en cola
      // sale de la identidad persistida de LA OP (firma de texto
      // del payload, o su columna telegram_id resuelta contra
      // el directorio de usuarios), NUNCA del nombre de la
      // sesión abierta: en un teléfono compartido, un cobro de
      // Gabriel salía como de Duany o de Jc — también en el
      // recibo de WhatsApp, que imprime este actor.
      // ACT-153 R-03: el directorio de usuarios y los
      // precios solo alimentan la fusión de la cola: sin
      // ops, no se leen (antes se leían en cada carga,
      // también en la vista sin nada pendiente).
      final nombresPorTid = <int, String>{};
      if (opsPend.isNotEmpty) {
        try {
          final rawUsuarios = await LocalDb.instance.getMeta('usuarios_apk');
          if (rawUsuarios != null && rawUsuarios.isNotEmpty) {
            for (final u in jsonDecode(rawUsuarios) as List) {
              final m = Map<String, dynamic>.from(u as Map);
              final tid = (m['telegram_id'] as num?)?.toInt() ??
                  int.tryParse('${m['telegram_id'] ?? ''}');
              final nombre = '${m['nombre'] ?? m['username'] ?? ''}'.trim();
              if (tid != null && nombre.isNotEmpty) {
                nombresPorTid[tid] = nombre;
              }
            }
          }
        } catch (_) {}
      }
      // v1.3.5 (Fase 1, C4): set en memoria de ops no
      // confirmadas. PROHIBIDO consultar ops_queue por
      // tarjeta (N+1); se resuelve aquí una sola vez por
      // ciclo y el itemBuilder hace lookup O(1). ACT-IMPL-3:
      // las llaves salen de claveEmparejarActividad (día del
      // HECHO, monto si no hay cliente) y una op cuyo uuid ya
      // publicó el feed NO deja llave: su fila del feed ya no
      // se marca «pendiente» (E6). AUD-ACT-152 A-03: desde
      // la 1.52 las llaves que se añaden son las FINAS del
      // prepase y las rechazadas no añaden ninguna.
      // ACT-IMPL-18: los precios se leen UNA vez para toda
      // la cola (antes, montoCobradoCupOp los releía por op).
      // ACT-153 R-03: solo si hay cola que valorar.
      Map<String, double>? preciosCola;
      if (opsPend.isNotEmpty) {
        try {
          preciosCola = await preciosVigentes();
        } catch (_) {
          preciosCola = null;
        }
      }
      // ACT-153 R-03: la precarga de la valoración en lote —
      // los ids de cliente de toda la cola (el directo y el
      // de la rama compuesta) y las ventas de los saldos de
      // fiado se resuelven con DOS lecturas del espejo antes
      // del prepase; la valoración deja de leer el espejo
      // por op. Si una lectura falla, su precarga queda null
      // y la valoración cae a la lectura por op de siempre
      // (degradación sin cambio de resultados).
      Set<int>? casasCola;
      Map<int, Map<String, dynamic>>? ventasCola;
      if (opsPend.isNotEmpty) {
        final idsClientes = <int>{};
        final idsVentas = <int>{};
        for (final op in opsPend) {
          Map<String, dynamic> payloadP = {};
          try {
            payloadP =
                jsonDecode(op['payload'] as String) as Map<String, dynamic>;
          } catch (_) {}
          for (final crudo in [
            payloadP['cliente_id'],
            if (payloadP['cliente'] is Map)
              (payloadP['cliente'] as Map)['cliente_id'],
          ]) {
            final id = crudo is num
                ? crudo.toInt()
                : int.tryParse('${crudo ?? ''}');
            if (id != null && id > 0) idsClientes.add(id);
          }
          if ('${op['tipo'] ?? ''}' == 'saldar_fiado_suplemento') {
            final vid = (payloadP['venta_id'] as num?)?.toInt();
            if (vid != null) idsVentas.add(vid);
          }
        }
        if (idsClientes.isNotEmpty) {
          try {
            final filasC = await LocalDb.instance
                .mirrorPorIds('clientes', idsClientes.toList());
            casasCola = {
              for (final f in filasC)
                if (f['cuenta_casa'] == 1 || f['cuenta_casa'] == true)
                  (f['id'] as num).toInt(),
            };
          } catch (_) {
            casasCola = null;
          }
        } else {
          casasCola = <int>{};
        }
        if (idsVentas.isNotEmpty) {
          try {
            final filasV = await LocalDb.instance
                .mirrorPorIds('ventas_suplementos', idsVentas.toList());
            ventasCola = {
              for (final f in filasV) (f['id'] as num).toInt(): f,
            };
          } catch (_) {
            ventasCola = null;
          }
        } else {
          ventasCola = <int, Map<String, dynamic>>{};
        }
      }
      // AUD-ACT-152 A-01: PRE-PASE de la fusión — cada op
      // se decodifica y se VALORA (montos) ANTES de
      // construir sus llaves, y el descarte se decide en
      // DOS pasadas sobre todas las ops (primero la fina,
      // después la gruesa; ambas consumen UNO A UNO).
      // Antes la llave fina de las ops CON cliente se
      // construía con los montos a 0 (la valoración llegaba
      // después, ya descartadas las copias) y nunca
      // consumía; el descarte caía al conjunto grueso, que
      // descartaba TODAS las copias con la llave: un
      // segundo cobro del mismo cliente, día y categoría
      // desaparecía de la lista y del «Total cobrado»
      // hasta el siguiente pull.
      final prep = <_OpFusion152>[];
      var opsColaFallidas = 0;
      for (final op in opsPend) {
        // A10-14·c (SOL): cada op se prepara AISLADA — un
        // fallo en una no aborta el prepase ni pierde las
        // restantes (antes el catch exterior mudo
        // descartaba todas las posteriores).
        try {
          final tipo = '${op['tipo'] ?? ''}';
          final estado = '${op['estado'] ?? ''}';
          Map<String, dynamic> payload = {};
          try {
            payload =
                jsonDecode(op['payload'] as String) as Map<String, dynamic>;
          } catch (_) {}
          final cidOp = _clienteIdDePayload(payload);
          final cup = preciosCola != null
              ? await montoCobradoCupOpConPrecios(op, preciosCola,
                  casasPrecargadas: casasCola,
                  ventasPrecargadas: ventasCola)
              : await montoCobradoCupOp(op);
          final usd = montoCobradoUsdOp(op);
          final diaOp = fechaNegocioHabana('${op['creada_ts'] ?? ''}');
          prep.add(_OpFusion152(
            op: op,
            tipo: tipo,
            estado: estado,
            payload: payload,
            uuidOp: '${op['op_uuid'] ?? ''}',
            creadaTs: '${op['creada_ts'] ?? ''}',
            cidOp: cidOp,
            cup: cup,
            usd: usd,
            clave: claveEmparejarActividad(
              categoria: _categoriaDe(tipo),
              clienteId: cidOp,
              diaHecho: diaOp,
              montoCup: cup,
              montoUsd: usd,
            ),
            claveFina: claveEmparejarActividad(
              categoria: _categoriaDe(tipo),
              clienteId: cidOp,
              diaHecho: diaOp,
              montoCup: cup,
              montoUsd: usd,
              subtipo: tipo,
            ),
          ));
        } catch (e) {
          opsColaFallidas++;
          AppLog.error('actividad', 'op_cola_fallo',
              d: '${op['op_uuid'] ?? ''} ${op['tipo'] ?? ''}: $e');
        }
      }
      // Pasada 1: la exacta por uuid (cualquier estado) y
      // la fina 1-a-1 (solo 'enviada'). La fila consumida
      // en fino es la misma que la gruesa contaba: se
      // descuenta también de restantesGruesa, para que
      // ninguna otra copia la vuelva a consumir por la
      // vía gruesa.
      for (final p in prep) {
        if (p.uuidOp.isNotEmpty && uuidsEnFeed.contains(p.uuidOp)) {
          p.descartada = true;
          continue;
        }
        if (p.estado == 'enviada' &&
            consumirClaveFeed(restantesPorClave, p.claveFina)) {
          p.descartada = true;
          final g = restantesGruesa[p.clave] ?? 0;
          if (g > 0) restantesGruesa[p.clave] = g - 1;
        }
      }
      // Pasada 2: la gruesa 1-a-1 (solo 'enviada'), para
      // las copias cuya llave fina no casó (puente viejo
      // con el subtipo o los montos distintos a los de la
      // fila del feed).
      for (final p in prep) {
        if (p.descartada) continue;
        if (opEnColaDescartadaPorFeed(
            estado: p.estado,
            opUuid: p.uuidOp,
            clave: p.clave,
            uuidsEnFeed: uuidsEnFeed,
            restantesClaves: restantesGruesa)) {
          p.descartada = true;
        }
      }
      for (final p in prep) {
        // ACT-IMPL-3 (E5/E7): la copia en cola de una op
        // que el feed YA publicó (su respuesta se perdió)
        // se descarta entera — ni fila duplicada que sume
        // dos veces, ni llave de pendiente.
        if (p.descartada) continue;
        // AUD-ACT-152 A-03: la llave de pendiente es la
        // FINA (con montos y subtipo, valorados en el
        // prepase de A-01) y las RECHAZADAS no dejan
        // llave. Con la gruesa de antes, cualquier otro
        // movimiento del mismo cliente/día/categoría
        // —otro cobro, una edición, una anulación, una
        // rechazada— marcaba «Pendiente de subir» sobre
        // una fila ya publicada: un cobro confirmado se
        // presentaba como no subido.
        if (p.estado != 'rechazada') {
          pendientesCarga.add(p.claveFina);
        }
        // ACT-153 P-06: la rechazada YA NO se salta: gana
        // fila propia con su estado terminal pintado
        // («Rechazada», bloqueo en error). Sigue sin dejar
        // llave de pendiente (A-03, justo encima) y sin
        // sumar a ningún total (P-09 la excluye por su
        // estado). Antes desaparecía de la lista sin dejar
        // rastro en esta pantalla.
        // ACT-153 P-05: y se recogen los blancos de las
        // anulaciones vivas (una RECHAZADA no anula nada:
        // no se recoge) para el cruce tras la fusión.
        if (p.estado != 'rechazada') {
          if (p.tipo == 'anular_pago') {
            final pid = (p.payload['pago_id'] as num?)?.toInt() ??
                int.tryParse('${p.payload['pago_id'] ?? ''}');
            if (pid != null) pagosAnuladosCola153.add(pid);
          } else if (p.tipo == 'anular_venta_suplemento') {
            final vid = (p.payload['venta_id'] as num?)?.toInt() ??
                int.tryParse('${p.payload['venta_id'] ?? ''}');
            if (vid != null) ventasAnuladasCola153.add(vid);
          }
        }
        try {
          final op = p.op;
          final tipo = p.tipo;
          final estado = p.estado;
          final payload = p.payload;
          final creadaTs = p.creadaTs;
          final cidOp = p.cidOp;
          final cup = p.cup;
          final usd = p.usd;
          final firmaTexto = actorFirmaDeOp(op);
          final tidOp = actorIdColumnaDeOp(op) ?? actorIdNumericoDeOp(op);
          // 1.39 (Hydrogen H1-06): si el id es el de la
          // sesión abierta, el actor soy yo aunque el
          // directorio aún no tenga mi nombre.
          final actor = actorVisibleDeOpEnCola(
            firmaTexto: firmaTexto,
            tidOp: tidOp,
            nombresPorTid: nombresPorTid,
            miTelegramId: AuthService().telegramId,
            miNombre: AuthService().displayName,
          );
          // ACT-IMPL-16 (H3.4): la inscripción en cola titula
          // con el nombre que YA viaja en su payload, no con un
          // genérico «Inscripción» hasta que sincronice.
          String? nombreOp;
          if (tipo == 'inscribir') {
            final n = '${payload['nombre'] ?? ''}'.trim();
            if (n.isNotEmpty) nombreOp = n;
          } else if (tipo == 'inscripcion_venta_suplemento') {
            final c = payload['cliente'];
            if (c is Map) {
              final n = '${c['nombre'] ?? ''}'.trim();
              if (n.isNotEmpty) nombreOp = n;
            }
          }
          // AUD-ACT-152 A-02: la fila de cola estampa su
          // es_fiado ESTRUCTURADO, como el servidor hace en
          // el feed: 1 para la venta_suplemento fiada según
          // su payload (la misma bandera que lee la
          // valoración) y 0 para saldar_fiado_suplemento
          // (un saldo ES un cobro; sin estampado, su detalle
          // por defecto lo clasificaba fiado por texto y el
          // KPI/subtotales lo excluían hasta que subía).
          int? esFiadoCola;
          if (tipo == 'venta_suplemento') {
            esFiadoCola =
                (payload['es_fiado'] == 1 || payload['es_fiado'] == true)
                    ? 1
                    : 0;
          } else if (tipo == 'saldar_fiado_suplemento') {
            esFiadoCola = 0;
          }
          // AUD-ACT-152 A-08: el importe de la venta FIADA
          // en cola viaja como dato INFORMATIVO aparte
          // (_monto_fiado_*): la valoración lo deja a 0 a
          // propósito (no es cobro) y la fila salía muda
          // —sin insignia y sin marca— hasta que el servidor
          // la publicaba con su campo. Se calcula del
          // payload (precio × cantidad, en su moneda), con
          // la misma aritmética de la valoración.
          var fiadoCup = 0.0;
          var fiadoUsd = 0.0;
          if (tipo == 'venta_suplemento' && esFiadoCola == 1) {
            final cantF = (payload['cantidad'] as num?)?.toDouble() ?? 0;
            final precioF = (payload['precio'] as num?)?.toDouble() ?? 0;
            if (LocalDb.monedaDe(payload) == 'USD') {
              fiadoUsd = cantF * precioF;
            } else {
              fiadoCup = cantF * precioF;
            }
          }
          // ACT-153 P-01: el método de la op se estampa
          // desde su payload cuando este lo afirma
          // (metodo / metodo_pago): el detalle local no
          // siempre lo nombra —la inscripción lo trae en
          // metodo_pago y su detalle no lo incluye— y la
          // fila lo necesita en R2 sin inventarlo. Solo se
          // estampa lo afirmado; el resto cae al parseo del
          // detalle o al defecto visible de los cobros.
          String? metodoOp;
          for (final claveMetodo in const ['metodo', 'metodo_pago']) {
            final crudo =
                '${payload[claveMetodo] ?? ''}'.trim().toLowerCase();
            if (crudo.contains('transferencia')) {
              metodoOp = 'Transferencia';
              break;
            }
            if (crudo == 'tarjeta') {
              metodoOp = 'Tarjeta';
              break;
            }
          }
          lista.add({
            'ts': creadaTs,
            'actor': actor,
            'rol': '',
            'accion': tipo,
            'detalle': _detalleOpLocal(tipo, payload, cup, usd),
            'cliente_id': cidOp,
            '_en_cola': true,
            '_estado_op': estado,
            // 1.54 (H2): el motivo guardado de la op, para
            // que la hoja de detalle («Ver motivo») lo pinte
            // vía motivoDetalleOpCola sin volver a la BD.
            '_error_op': '${op['error'] ?? ''}',
            '_codigo_error_op': '${op['codigo_error'] ?? ''}',
            '_resultado_op': '${op['resultado_servidor'] ?? ''}',
            // ACT-153 P-11: la identidad de la op para el
            // panel de deslizamiento (Reintentar la llama
            // por su uuid, sin crear otra op).
            '_op_uuid': p.uuidOp,
            '_actor_firma': firmaTexto,
            '_actor_tid': tidOp,
            '_monto_cup': cup,
            '_monto_usd': usd,
            if (esFiadoCola != null) 'es_fiado': esFiadoCola,
            if (fiadoCup > 0) '_monto_fiado_cup': fiadoCup,
            if (fiadoUsd > 0) '_monto_fiado_usd': fiadoUsd,
            if (metodoOp != null) '_metodo_op': metodoOp,
            if (nombreOp != null) '_nombre_op': nombreOp,
          });
        } catch (e) {
          opsColaFallidas++;
          AppLog.error('actividad', 'op_cola_fallo',
              d: '${p.op['op_uuid'] ?? ''} ${p.tipo}: $e');
        }
      }
      // ACT-IMPL-10: la fusión se ordena por INSTANTE
      // comparable (pared habanera), no por texto.
      lista.sort((a, b) => instanteComparableActividad('${b['ts'] ?? ''}')
          .compareTo(instanteComparableActividad('${a['ts'] ?? ''}')));
      // A10-14·c: lectura parcial de la cola — se marca
      // para avisarla (el feed sigue con lo que sí leyó).
      if (opsColaFallidas > 0) colaParcialCarga = true;
    } catch (e) {
      // A10-14·c: el bloque de la cola ya no muere en
      // silencio: bitácora y marca de lectura parcial.
      AppLog.error('actividad', 'cola_ops_fallo', d: '$e');
      colaParcialCarga = true;
    }
    // P2#2 (Argón): recorte de visibilidad para no-dueños, ANTES
    // de resolver nombres. Fail-closed: sin dueño confirmado, se
    // recorta (igual que AuditoriaScreen). Solo acciones propias.
    var esDueno = false;
    String? miActor;
    int? miTelegramId;
    try {
      esDueno = AuthService().isOwner;
      miActor = AuthService().displayName;
      miTelegramId = AuthService().telegramId;
    } catch (_) {
      esDueno = false;
      miActor = null;
      miTelegramId = null;
    }
    // P2#19 (Argón): UNA sola consulta al espejo para todos los
    // clientes distintos del feed, en vez de un clientePorId
    // secuencial por cliente. 1.24 Bloque 6: la consulta sube
    // ANTES del recorte de visibilidad porque la atribución
    // por cliente (ítem 8) necesita la fila del cliente.
    final idsDistintos = <int>{};
    for (final a in lista) {
      final id = _clienteIdDe(a);
      if (id != null) idsDistintos.add(id);
    }
    Map<int, Map<String, dynamic>> porId = {};
    var espejoPorIdsFallo = false;
    try {
      final filas = await LocalDb.instance
          .mirrorPorIds('clientes', idsDistintos.toList());
      for (final f in filas) {
        final rid = f['id'];
        int? ridInt;
        if (rid is int) {
          ridInt = rid;
        } else if (rid is num) {
          ridInt = rid.toInt();
        } else if (rid is String) {
          ridInt = int.tryParse(rid);
        }
        if (ridInt != null) porId[ridInt] = f;
      }
    } catch (_) {
      // Espejo no disponible: se sigue con marcadores
      // 'Cliente $id', sin nombres ni teléfonos reales.
      porId = {};
      // A10-15·c: el fallo del espejo se ANOTA — abajo, el
      // cierre parcial seguro para no-dueños depende de
      // saber que la resolución de clientes falló.
      espejoPorIdsFallo = true;
    }
    // 1.24 Bloque 3 (H-7 de la auditoría de permisos):
    // can_ver_todos_pagos por fin manda en su superficie. Con
    // la clave (y la foto de permisos cargada), el entrenador
    // ve la actividad completa; sin ella manda la atribución
    // del ítem 8 (Bloque 6): lo propio + lo de sus clientes en
    // mensualidades/inscripciones; diarios solo lo propio.
    final verTodosPagos = pagosSinRestriccion(
        esDueno: esDueno,
        permisosCargados: PermisosEntrenador().cargado,
        canVerTodosPagos: PermisosEntrenador().canVerTodosPagos);
    if (!verTodosPagos) {
      lista.removeWhere((a) => !actividadVisibleParaEntrenador(a,
          cliente: porId[_clienteIdDe(a)],
          miActor: miActor,
          miTelegramId: miTelegramId));
    }
    // 1.50 (A10-15·c): CIERRE PARCIAL SEGURO para
    // no-dueños cuando mirrorPorIds falló: todo ítem
    // atribuible a un cliente NO RESUELTO se oculta (su
    // detalle puede nombrar a un protegido y sin espejo
    // no hay forma de comprobarlo). Quedan solo los
    // ítems sin cliente o con cliente resuelto, que aún
    // pasan por el filtro por nombre de abajo; si ese
    // filtro también falla, se oculta el feed entero.
    if (!esDueno && espejoPorIdsFallo) {
      lista.removeWhere((a) {
        final id = _clienteIdDe(a);
        return id != null && !porId.containsKey(id);
      });
    }
    var nombresProtegidosFallo = false;
    var feedOcultoCarga = false;
    // P2#2 (Argón): un protegido nunca entra en la lista de un
    // no-dueño, ni su nombre ni su foto ni su teléfono se precargan.
    // Para el dueño esVistaProtegida es false y no se quita nada.
    for (final f in porId.values) {
      if (esVistaProtegida(f, esDueno: esDueno)) {
        final rid = f['id'];
        int? ridInt;
        if (rid is int) {
          ridInt = rid;
        } else if (rid is num) {
          ridInt = rid.toInt();
        } else if (rid is String) {
          ridInt = int.tryParse(rid);
        }
        if (ridInt != null) protegidosCarga.add(ridInt);
      }
    }
    if (!esDueno) {
      lista.removeWhere((a) {
        final id = _clienteIdDe(a);
        return id != null && protegidosCarga.contains(id);
      });
      // ARG136-05: el filtro por id no alcanza a las
      // entradas SIN cliente_id rescatable (ni patrón
      // «cliente NNN» en el detalle): su detalle nombra
      // al protegido y la tarjeta enseñaba el nombre y el
      // monto. Se retiran también por NOMBRE protegido,
      // con el conjunto armado de TODO el espejo (no solo
      // de los clientes del feed), como AuditoriaScreen.
      try {
        // ACT-153 R-01: el conjunto sale del precorte SQL
        // de LocalDb (solo filas con la marca presente y
        // no-«no»), no del espejo entero decodificado; el
        // predicado exacto esVistaProtegida decide sobre
        // ese superconjunto, con el mismo resultado.
        final nombresProtegidos = <String>{
          for (final c
              in await LocalDb.instance.clientesConMarcaProtegido())
            if (esVistaProtegida(c, esDueno: esDueno))
              '${c['nombre'] ?? ''}'.trim().toLowerCase(),
        }..remove('');
        if (nombresProtegidos.isNotEmpty) {
          lista.removeWhere((a) => detalleNombraProtegido(
              '${a['detalle'] ?? ''}', nombresProtegidos));
        }
      } catch (_) {
        // Sin espejo legible no hay nombres que proteger
        // que el filtro por id no cubra ya: se sigue con
        // la lista filtrada por id (fail-closed en lo que
        // sí se conoce).
        nombresProtegidosFallo = true;
      }
      // A10-15·c: doble fallo de espejo (por ids Y por
      // nombre) en un no-dueño = no se puede garantizar
      // que ningún detalle nombre a un protegido: se
      // oculta el feed completo en esta carga.
      // 20×20 T3 · S01-140: el ocultamiento queda en
      // bitácora y en estado visible — el feed vacío
      // por no poder verificar no se confunde con
      // «sin actividad».
      if (espejoPorIdsFallo && nombresProtegidosFallo) {
        AppLog.error('actividad', 'feed_oculto_sin_verificar');
        feedOcultoCarga = true;
        lista.clear();
      }
    }
    // v1.2.1: resolver nombres y fotos de clientes para cada item.
    for (final a in lista) {
      final id = _clienteIdDe(a);
      if (id != null && !nombresCarga.containsKey(id)) {
        final c = porId[id];
        if (c != null) {
          nombresCarga[id] = '${c['nombre'] ?? 'Cliente $id'}';
          fotosCarga[id] = c['foto_storage'] as String?;
          // 5ta pasada (A1, mismo arreglo que el camino por
          // nombre): priorizar movil sobre telefono.
          final tel = telefonoPreferido(c);
          if (tel.isNotEmpty) telefonosCarga[id] = tel;
        } else {
          nombresCarga[id] = 'Cliente $id';
          fotosCarga[id] = null;
        }
      }
    }
    // ACT-153 P-05: el cruce anular_* → original. EXACTO
    // O NADA (A-11): tachar una operación vigente sería
    // el peor error de esta pantalla. Dos canales, ambos
    // exactos:
    // (a) estructural — las anulaciones en cola traen el
    //     id del pago/venta en su payload; el espejo lo
    //     resuelve al op_uuid de la operación original y
    //     la fila del feed con ese uuid queda marcada.
    // (b) el detalle — la anulación PUBLICADA trae en su
    //     detalle el núcleo del detalle original: si casa
    //     con UNA SOLA fila del mismo cliente, esa es;
    //     con cero o con dos, no se marca nada.
    try {
      final uuidsAnulados = <String>{};
      if (pagosAnuladosCola153.isNotEmpty) {
        final filasP = await LocalDb.instance
            .mirrorPorIds('pagos', pagosAnuladosCola153.toList());
        for (final f in filasP) {
          final u = '${f['op_uuid'] ?? ''}';
          if (u.isNotEmpty) uuidsAnulados.add(u);
        }
      }
      if (ventasAnuladasCola153.isNotEmpty) {
        final filasV = await LocalDb.instance.mirrorPorIds(
            'ventas_suplementos', ventasAnuladasCola153.toList());
        for (final f in filasV) {
          final u = '${f['op_uuid'] ?? ''}';
          if (u.isNotEmpty) uuidsAnulados.add(u);
        }
      }
      if (uuidsAnulados.isNotEmpty) {
        for (final a in lista) {
          if (a['_en_cola'] == true) continue;
          final u = '${a['op_uuid'] ?? ''}';
          if (u.isNotEmpty && uuidsAnulados.contains(u)) {
            a['_anulada'] = true;
          }
        }
      }
      final conteoNucleo = <String, int>{};
      final indiceNucleo = <String, int>{};
      for (var i = 0; i < lista.length; i++) {
        final a = lista[i];
        if (a['_en_cola'] == true || esFilaAnulacionActividad(a)) {
          continue;
        }
        final nucleo = nucleoDetalleActividad('${a['detalle'] ?? ''}');
        if (nucleo.isEmpty) continue;
        final clave = '${_clienteIdDe(a)}|$nucleo';
        conteoNucleo[clave] = (conteoNucleo[clave] ?? 0) + 1;
        indiceNucleo[clave] = i;
      }
      for (final a in lista) {
        if (a['_en_cola'] == true || !esFilaAnulacionActividad(a)) {
          continue;
        }
        final nucleo =
            nucleoDeAnulacionActividad('${a['detalle'] ?? ''}');
        if (nucleo.isEmpty) continue;
        final clave = '${_clienteIdDe(a)}|$nucleo';
        if (conteoNucleo[clave] == 1) {
          lista[indiceNucleo[clave]!]['_anulada'] = true;
        }
      }
    } catch (_) {
      // Sin cruce no se marca nada: el motivo sigue
      // visible en el detalle, como hasta hoy.
    }
    // ACT-153 P-04: el «pagado hasta» de la fila se resuelve
    // AQUÍ, en la carga — nunca al pintar. Para cada cobro
    // publicado derivable (derivaPagadoHastaActividad), la
    // consulta indexada por cliente_id que ya usa el
    // detalle, con la lista de pagos cacheada por cliente y
    // la derivación cacheada por (cliente, día, identidad
    // del cobro): dos cobros del mismo cliente y día
    // cuestan UNA consulta, y la identidad (A-04) sigue
    // mandando por fila. Si la derivación no devuelve
    // fecha, la fila no pinta nada (sin placeholder).
    try {
      final cachePagos = <int, List<Map<String, dynamic>>>{};
      final cacheHasta = <String, String?>{};
      for (final a in lista) {
        if (!derivaPagadoHastaActividad(a)) continue;
        final cid = _clienteIdDe(a);
        if (cid == null) continue;
        final tsCobro = '${a['ts'] ?? ''}';
        final dia =
            tsCobro.length >= 10 ? tsCobro.substring(0, 10) : tsCobro;
        final claveCache = '$cid|$dia|${a['op_uuid'] ?? ''}';
        if (!cacheHasta.containsKey(claveCache)) {
          final pagos = cachePagos[cid] ??= await LocalDb.instance
              .mirrorFiltrado('pagos', {'cliente_id': cid});
          cacheHasta[claveCache] = pagadoHastaDeAquelCobro(
            pagosCliente: pagos,
            fechaCobroIso: tsCobro,
            pagadoHastaActual: '${porId[cid]?['pagado_hasta'] ?? ''}',
            opUuidCobro: '${a['op_uuid'] ?? ''}',
          );
        }
        final hasta = cacheHasta[claveCache];
        if (hasta != null && hasta.isNotEmpty) {
          a['_pagado_hasta'] = hasta;
        }
      }
    } catch (_) {
      // Sin derivación no se pinta nada: la fila sigue
      // completa con el resto de sus líneas.
    }
    // (El precómputo de montos del feed vive arriba, antes
    // de la fusión: la deduplicación de ACT-IMPL-3 lo usa.)
    // v1.4.1 (Pieza 7): serie diaria para el mini gráfico.
    // A10-26·c (1.50): ausencia CONFIRMADA (meta vacía) o
    // corrupción CONFIRMADA (no decodifica) ⇒ la serie se
    // LIMPIA y la pantalla muestra su estado vacío/sin meta;
    // la serie anterior solo se conserva ante un fallo
    // TRANSITORIO de lectura (la lectura misma lanzó).
    String? rawSerie;
    var lecturaSerieOk = true;
    try {
      rawSerie =
          await LocalDb.instance.getMeta('sync_estado_actividad_serie');
    } catch (_) {
      lecturaSerieOk = false;
    }
    if (lecturaSerieOk) {
      if (rawSerie == null || rawSerie.isEmpty) {
        serieCarga = [];
      } else {
        try {
          serieCarga = [
            for (final e in jsonDecode(rawSerie) as List)
              Map<String, dynamic>.from(e as Map)
          ];
        } on FormatException catch (e) {
          AppLog.error('actividad', 'serie_corrupta_limpiada', d: '$e');
          serieCarga = [];
        } catch (_) {
          serieCarga = [];
        }
      }
      if (rawSerie != null && rawSerie.isNotEmpty && serieCarga.isNotEmpty) {
        // Frescura (panel T4): la serie del puente SIEMPRE
        // termina en hoy (Habana). Si la guardada termina antes
        // de ayer, está vencida: no se presenta como actual.
        final hoy = hoyHabanaIso();
        // ACT-IMPL-9 (H2.4, de paso): ayer por aritmética
        // de calendario (sumarDiasIso), no restando 24 h a
        // un instante: contra el cambio de hora, «ayer»
        // podía salir con la fecha equivocada.
        final ayer = sumarDiasIso(hoy, -1);
        final ultima = '${serieCarga.last['fecha'] ?? ''}';
        if (ultima != hoy && ultima != ayer) serieCarga = [];
      }
    }
    await _cargarGuardados();
    // F2F-04 (102-11): la tasa se resuelve ANTES de bajar
    // _cargando: la pantalla no se presenta «lista» con los
    // totales en USD aún sin convertir (la degradación sin
    // tasa la anuncia la hoja de filtros, no un total falso).
    try {
      final aj = await LocalDb.instance.getAjustes();
      // Yunque 3 (K6-3, clase completa): lector tolerante —
      // con la tasa en texto el cast duro dejaba _tasaUsd en
      // null en silencio y el filtro por monto quedaba ciego.
      final t = montoAjusteTolerante(aj['tasa_usd']) ?? 0;
      if (t > 0) tasaCarga = t;
    } catch (_) {}
    // A10-16·c: solo la carga vigente vuelca sus mapas y
    // su lista; una foto vieja se descarta entera (sus
    // efectos —marcar leídas, «visto» de avisos— tampoco
    // corren).
    if (!mounted || gen != _genCargaDatos) return;
    setState(() {
      _pendientesSync = pendientesCarga;
      _protegidosIds = protegidosCarga;
      _nombres = nombresCarga;
      _fotos = fotosCarga;
      _telefonos = telefonosCarga;
      _serie = serieCarga;
      _tasaUsd = tasaCarga;
      _cacheIlegible = cacheIlegible;
      _feedOcultoSinVerificar = feedOcultoCarga;
      _items = lista;
      _cargando = false;
      _feedRecortado = nMeta >= 500;
      _diaMasViejoFeed = diaViejoFeedCarga;
      _colaParcial = colaParcialCarga;
    });
    // Marcar como leídas al abrir.
    // ACT-IMPL-4 (H6.2): con la caché ilegible la marca NO
    // avanza: marcar sobre una lista que no se pudo leer
    // dejaría todo «leído» sin haberse visto cuando la
    // caché se reconstruya.
    if (!cacheIlegible) {
      _marcarLeidas();
      // 1.45 (Avisos E-7): el «visto» del sistema de avisos
      // entre apps — POR AUTOR si se entró con su filtro (y
      // se cancela solo su notificación); sin filtro, la
      // limpieza es total. Convive con la marca global de
      // arriba, que sigue alimentando los no-leídos de la
      // superficie clásica.
      unawaited(AvisosActividad.instance.marcarVisto(
        autorTid: widget.conFiltroRuta ? widget.autorTidFiltro : null,
        sistema: widget.conFiltroRuta && widget.autorSistemaFiltro,
      ));
    }
  }

  @override
  void dispose() {
    _busquedaDebounce?.cancel();
    _busquedaCtrl.dispose();
    _scrollChipsRapidos.dispose();
    _scrollLista.dispose();
    super.dispose();
  }

  /// v1.4.1 (Pieza 7, B3): lee los filtros guardados del
  /// dispositivo (SharedPreferences). Formato: lista de objetos
  /// con nombre + los campos del filtro.
  /// ACT-IMPL-13: la clave de los filtros guardados va
  /// segmentada por CUENTA (el username de la sesión): en un
  /// teléfono compartido, los guardados de una sesión no se
  /// ofrecen a otra. (Los guardados con la clave vieja, sin
  /// segmentar, dejan de leerse: privacidad primero.)
  String get _claveGuardados {
    var quien = 'anon';
    try {
      quien = AuthService().username;
    } catch (_) {}
    if (quien.isEmpty) quien = 'anon';
    return 'actividad_filtros_guardados_$quien';
  }

  Future<void> _cargarGuardados() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_claveGuardados);
      if (raw != null && raw.isNotEmpty) {
        _guardados = [
          for (final e in jsonDecode(raw) as List)
            Map<String, dynamic>.from(e as Map)
        ];
      }
    } catch (_) {}
  }

  /// A10-25·c (1.50): devuelve si la escritura CONFIRMÓ —
  /// setString devuelve false cuando no pudo escribir y antes
  /// ese false se ignoraba y el éxito se anunciaba igual.
  Future<bool> _persistirGuardados() async {
    try {
      final p = await SharedPreferences.getInstance();
      final ok =
          await p.setString(_claveGuardados, jsonEncode(_guardados));
      if (!ok) {
        AppLog.error('actividad', 'guardados_no_persistidos');
      }
      return ok;
    } catch (e) {
      AppLog.error('actividad', 'guardados_persistir_fallo', d: '$e');
      return false;
    }
  }

  /// ACT-IMPL-13: el snapshot se construye DESDE los filtros
  /// que pasan (los editados en la hoja), no desde el estado
  /// aplicado de la pantalla.
  Map<String, dynamic> _snapshotFiltros(String nombre, _FiltrosActividad f) => {
        'nombre': nombre,
        'filtro': f.tipo,
        'filtroActor': f.actor,
        'filtroFecha': f.fecha,
        'rangoIni': f.rangoIni?.toIso8601String(),
        'rangoFin': f.rangoFin?.toIso8601String(),
        'agruparPor': f.agrupar,
        'filtroMonto': f.monto,
        'montoMin': f.montoMin,
        'montoMax': f.montoMax,
      };

  /// v1.4.1 (Pieza 7, B3): aplica un guardado VALIDANDO cada campo
  /// contra los valores conocidos (diseño: al restaurar se valida
  /// que los campos sigan existiendo; un entrenador que ya no
  /// aparece degrada a "todos", un valor raro degrada a su default).
  void _aplicarGuardado(Map<String, dynamic> g) {
    const tipos = {
      'todo',
      'mensualidades',
      'inscripciones',
      'diarios',
      'suplementos',
      'servicios',
      'entregas',
      // F2F-03 (102-08): «otra» es categoría real de
      // categoriaActividad: un guardado con ella no degrada.
      'otra'
    };
    const fechas = {'todo', 'hoy', 'ayer', '7dias', 'mes', 'rango'};
    const montos = {'todo', 'm500', 'm1000', 'm5000', 'rango'};
    var actor = '${g['filtroActor'] ?? 'todos'}';
    if (actor != 'todos' && !_actores.contains(actor)) {
      actor = 'todos';
    }
    // Parseo seguro de montos (panel T4): un valor de otro tipo
    // NO lanza; degrada a null. Negativos/no finitos se descartan.
    // Un solo límite SÍ es válido (la hoja de filtros lo permite
    // crear); min > max con ambos presentes invalida ambos.
    double? montoSeguro(dynamic v) {
      if (v is! num) return null;
      final d = v.toDouble();
      return (d.isFinite && d >= 0) ? d : null;
    }

    // F2F-03 (102-14): si algo del guardado no se puede
    // aplicar tal cual, se AVISA al cerrar (antes degradaba
    // en silencio a «todos»/nulo y el dueño creía filtrar
    // por lo que guardó).
    var degradado = !tipos.contains(g['filtro']) ||
        !fechas.contains(g['filtroFecha']) ||
        !montos.contains(g['filtroMonto']) ||
        (actor != '${g['filtroActor'] ?? 'todos'}');
    var montoMinOk = montoSeguro(g['montoMin']);
    var montoMaxOk = montoSeguro(g['montoMax']);
    if (montoMinOk != null && montoMaxOk != null && montoMinOk > montoMaxOk) {
      degradado = true;
      montoMinOk = null;
      montoMaxOk = null;
    }
    setState(() {
      _filtro = tipos.contains(g['filtro']) ? '${g['filtro']}' : 'todo';
      _filtroActor = actor;
      _filtroFecha =
          fechas.contains(g['filtroFecha']) ? '${g['filtroFecha']}' : 'todo';
      _rangoIni = DateTime.tryParse('${g['rangoIni'] ?? ''}');
      _rangoFin = DateTime.tryParse('${g['rangoFin'] ?? ''}');
      // Rango incompleto o invertido = no válido (panel T4):
      // degrada a 'todo' en vez de aplicar un rango roto.
      if (_filtroFecha == 'rango' &&
          (_rangoIni == null ||
              _rangoFin == null ||
              _rangoIni!.isAfter(_rangoFin!))) {
        _filtroFecha = 'todo';
      }
      if (_filtroFecha != 'rango') {
        _rangoIni = null;
        _rangoFin = null;
      }
      _agruparPor = g['agruparPor'] == 'entrenador' ? 'entrenador' : 'dia';
      _filtroMonto =
          montos.contains(g['filtroMonto']) ? '${g['filtroMonto']}' : 'todo';
      _montoMin = montoMinOk;
      _montoMax = montoMaxOk;
      if (_filtroMonto == 'rango' && _montoMin == null && _montoMax == null) {
        _filtroMonto = 'todo';
      }
      if (_filtroMonto != 'rango') {
        _montoMin = null;
        _montoMax = null;
      }
    });
    if (degradado && mounted) {
      mostrarSnack(
          context,
          'Parte de ese filtro guardado ya no se puede aplicar '
          'y se ajustó; revisa los filtros activos.',
          significado: SignificadoChip.alerta);
    }
  }

  /// ACT-IMPL-13: guarda los filtros EDITADOS en la hoja
  /// ([f] viene de su estado local), aunque no se hayan
  /// aplicado a la pantalla.
  Future<String?> _guardarFiltroActual(_FiltrosActividad f) async {
    final nombre = await showDialog<String>(
      context: context,
      builder: (ctx) => const _DialogoGuardarFiltro(),
    );
    if (nombre == null || nombre.isEmpty || !mounted) return null;
    // 20×20 T3 · S01-137: un homónimo NO sobrescribe en
    // silencio — guardar con el mismo nombre pide
    // confirmación antes de sustituir los filtros
    // guardados del dueño.
    if (_guardados.any((g) => g['nombre'] == nombre)) {
      final ok = await DialogoApp.confirmar(context,
          titulo: 'Ya existe «$nombre»',
          mensaje: 'Ya tienes unos filtros guardados con '
              'ese nombre. Guardar los sustituye por los '
              'actuales.',
          aceptar: 'Sobrescribir',
          peligro: true);
      if (!ok || !mounted) return null;
    }
    setState(() {
      _guardados.removeWhere((g) => g['nombre'] == nombre);
      _guardados.add(_snapshotFiltros(nombre, f));
    });
    // A10-25·c: el éxito se anuncia SOLO tras escribir bien;
    // si no, error discreto no bloqueante (el guardado queda
    // en memoria y el próximo persistido lo reintenta).
    final persistido = await _persistirGuardados();
    if (mounted) {
      if (persistido) {
        mostrarSnack(context, 'Filtros «$nombre» guardados',
            significado: SignificadoChip.exito);
      } else {
        mostrarSnack(context,
            'Los filtros se aplicaron, pero no se pudieron '
            'guardar en este teléfono. Se reintentará al guardar '
            'otro filtro.',
            significado: SignificadoChip.alerta);
      }
    }
    return nombre;
  }

  Future<void> _marcarLeidas() async {
    // A10-25·c: la marca de «leídas» también es confirmación
    // honesta — si la escritura no confirma, queda en
    // bitácora y la marca no se da por hecha (la próxima
    // apertura lo reintenta, sin bloquear nada).
    try {
      final p = await SharedPreferences.getInstance();
      // P2#11 (Argón): hora Habana, no UTC crudo. isoHabana lleva el
      // offset explícito, así que actividadNoLeidas (que parsea y pasa
      // a UTC) sigue comparando el mismo instante.
      final ok = await p.setString(
          claveActividadVista(AuthService().username),
          isoHabana(ahoraHabana()));
      if (!ok) AppLog.error('actividad', 'marcar_leidas_no_persistio');
    } catch (e) {
      AppLog.error('actividad', 'marcar_leidas_fallo', d: '$e');
    }
  }

  /// La base de filtrado (ruta, tipo, actor, fecha,
  /// búsqueda y monto): lo que los chips rápidos cuentan
  /// ANTES de aplicarse (P-10) y lo que el vacío por chip
  /// distingue de «sin datos» (P-12). El conjunto que la
  /// lista pinta es esta base con el chip rápido aplicado
  /// (ver build).
  List<Map<String, dynamic>> get _filtradosBase {
    // (1.36 H-B4 136-991) la búsqueda normaliza con
    // sinTildes().toLowerCase() la consulta Y los campos,
    // como ya hacía el resaltado: «jose» encuentra «José».
    final q = sinTildes(_busqueda.trim()).toLowerCase();
    // 1.49 (A10-01·c): el marco de fechas del filtro se
    // calcula UNA vez por pasada (antes: ahoraHabana(),
    // hoy/ayer y el prefijo del mes se recomputaban por
    // ítem dentro del where). Mismos valores, mismo filtro.
    final conFecha = _filtroFecha != 'todo';
    final ahoraF = conFecha ? ahoraHabana() : null;
    final hoyStrF = ahoraF != null ? _isoDia(ahoraF) : '';
    final ayerStrF = conFecha ? sumarDiasIso(hoyStrF, -1) : '';
    final limite7F = conFecha ? sumarDiasIso(hoyStrF, -6) : '';
    final prefMesF = ahoraF != null
        ? '${ahoraF.year}-${ahoraF.month.toString().padLeft(2, '0')}'
        : '';
    // 1.49 (A10-01·c): el texto traducido de la búsqueda solo
    // depende de la acción (se repite mucho en el feed) y el
    // nombre normalizado solo del cliente: se memorizan por
    // pasada en vez de recalcular sinTildes por ítem.
    final tradCache = <String, String>{};
    final nombreCache = <int, String>{};
    // ACT-153 R-04: los TOKENS de la búsqueda se dividen
    // UNA vez por pasada (antes: q.split con su RegExp por
    // CADA ítem dentro del where — el residuo que la
    // auditoría nombró). Mismos tokens, mismo filtro.
    final tokens = q.isEmpty
        ? const <String>[]
        : q
            .split(_reEspaciosActividad)
            .where((t) => t.isNotEmpty)
            .toList();
    return _items.where((a) {
      // ACT-153 A-10: el filtro de ruta y la búsqueda
      // viven en el predicado COMPARTIDO con el conteo de
      // la hoja (_pasaRutaYBusqueda): antes el conteo no
      // los aplicaba y su cifra no casaba con el resultado
      // al aplicar. Son condiciones AND con el resto: el
      // orden de evaluación no cambia el resultado.
      if (!_pasaRutaYBusqueda(a, q, tokens, tradCache, nombreCache)) {
        return false;
      }
      // v1.3.3: filtro por categoría (diseño Argón).
      if (_filtro != 'todo') {
        if (_categoriaDe('${a['accion'] ?? ''}') != _filtro) {
          return false;
        }
      }
      // v1.0.15: filtro por entrenador/actor
      if (_filtroActor != 'todos') {
        // F2F-03 (102-13): comparar recortado en ambos lados
        // (un actor con espacios no quedaba invisible).
        if ('${a['actor'] ?? ''}'.trim() != _filtroActor.trim()) {
          return false;
        }
      }
      // v1.2.1: filtro por fecha
      if (_filtroFecha != 'todo') {
        // F2F-01: el filtro por fecha usa el mismo día que la
        // agrupación y el subtítulo: el del HECHO
        // (diaHechoActividad), no el de subida.
        final dia = diaHechoActividad(a);
        // P2#11 (Argón): hoy/ayer/7 días/mes en hora Habana.
        // 1.24 B2: ayer por aritmética de fecha pura (sumarDiasIso).
        // 1.49 (A10-01·c): hoyStr/ayerStr/limite7/prefMes son
        // los calculados una vez por pasada (arriba).
        final hoyStr = hoyStrF;
        final ayerStr = ayerStrF;
        switch (_filtroFecha) {
          case 'hoy':
            if (dia != hoyStr) return false;
            break;
          case 'ayer':
            if (dia != ayerStr) return false;
            break;
          case '7dias':
            // ARG136-07: «7 días» son 7 días naturales
            // incluyendo hoy (hoy−6…hoy); con −7 la
            // ventana conservaba 8 y no casaba con el
            // rango anterior de la comparativa.
            if (dia.compareTo(limite7F) < 0) return false;
            break;
          case 'mes':
            if (!dia.startsWith(prefMesF)) return false;
            break;
          case 'rango':
            // ACT-153 A-10: con un extremo abierto, una
            // fila SIN día (dia == '') colaba comparando
            // cadenas vacías; sin día no hay rango que la
            // admita.
            if (dia.isEmpty) return false;
            if (_rangoIni != null) {
              if (dia.compareTo(_isoDia(_rangoIni!)) < 0) {
                return false;
              }
            }
            if (_rangoFin != null) {
              if (dia.compareTo(_isoDia(_rangoFin!)) > 0) {
                return false;
              }
            }
            break;
        }
      }
      // v1.3.7 (Fase 2, B2): filtro por monto en CUP.
      if (!_pasaFiltroMonto(a)) return false;
      return true;
    }).toList();
  }

  /// ACT-153 A-10: el filtro de RUTA y la BÚSQUEDA de un
  /// ítem, compartidos por la lista (_filtradosBase) y por
  /// el conteo en vivo de la hoja de filtros
  /// (_contarConFiltros) — antes el conteo no los aplicaba
  /// y su cifra no casaba con el resultado al aplicar.
  /// [q] es la consulta normalizada, [tokens] sus palabras
  /// (R-04) y las cachés, las de la pasada que llama.
  bool _pasaRutaYBusqueda(
      Map<String, dynamic> a,
      String q,
      List<String> tokens,
      Map<String, String> tradCache,
      Map<int, String> nombreCache) {
    // 1.45 (Avisos P-5 + E-7): filtro de ruta — solo las
    // filas de ESE autor desde su marca «visto». Las
    // entregas se filtran SOLO por autor, sin corte de
    // fecha: una anticipada vieja consumida hoy no lleva
    // la fecha de hoy en el feed y quedaría fuera de su
    // propio aviso si se le aplicara el corte.
    if (_rutaFiltroActivo) {
      final tidRuta = widget.autorTidFiltro;
      if (tidRuta != null) {
        final tidItem = a['_actor_tid'];
        final porTid = tidItem != null &&
            LocalDb.normalizarTelegramId(tidItem) == tidRuta;
        final porNombre = _rutaAutorNombre != null &&
            '${a['actor'] ?? ''}' == _rutaAutorNombre;
        if (!porTid && !porNombre) return false;
      }
      final desdeIso = widget.desdeIsoFiltro;
      if (desdeIso != null &&
          desdeIso.isNotEmpty &&
          categoriaActividad('${a['accion'] ?? ''}') != 'entregas') {
        // ACT-153 A-10: la comparación va por el instante
        // comparable (pared habanera), no por DateTime
        // crudos: con el teléfono fuera de La Habana y un
        // corte con zona, el parseo crudo desplazaba el
        // corte. La guarda de parseo conserva la semántica
        // de «sin ts legible no se corta».
        if (DateTime.tryParse('${a['ts'] ?? ''}') != null &&
            instanteComparableActividad('${a['ts'] ?? ''}')
                .isBefore(instanteComparableActividad(desdeIso))) {
          return false;
        }
      }
    }
    // v1.2.1: buscador por nombre de cliente o texto del detalle
    if (q.isNotEmpty) {
      final id = _clienteIdDe(a);
      // 1.50 (B4d-01): el corpus de búsqueda es el texto
      // VISIBLE de la fila y solo ese — antes se buscaba
      // en el detalle crudo (con montos/tasa que
      // lineaDetalleActividad borra de la fila) y en el
      // nombre centinela «Cliente N» que la fila no
      // enseña: buscar «2000» o «Cliente 123» devolvía
      // filas sin coincidencia visible.
      final nombreReal = id != null ? nombreRealActividad(_nombres[id]) : null;
      final nombreNorm = nombreReal != null
          ? nombreCache.putIfAbsent(
              id!, () => sinTildes(nombreReal).toLowerCase())
          : '';
      final accionTxt = '${a['accion'] ?? ''}';
      final tituloVisible =
          nombreReal ?? (a['_nombre_op'] as String?) ?? _tituloAccion(accionTxt);
      final lineaVisible = sinTildes(
              lineaDetalleActividad('${a['detalle'] ?? ''}', tituloVisible))
          .toLowerCase();
      final subtituloVisible =
          sinTildes(_subtituloNuevo(a, tituloVisible)).toLowerCase();
      final actor = sinTildes('${a['actor'] ?? ''}').toLowerCase();
      // El monto SÍ es visible (badge de la derecha): se
      // busca en su forma pintada y en su cifra.
      double cupM = 0, usdM = 0;
      if (a['_en_cola'] == true) {
        cupM = (a['_monto_cup'] as num?)?.toDouble() ?? 0;
        usdM = (a['_monto_usd'] as num?)?.toDouble() ?? 0;
      } else if (_esCobroServidor(accionTxt)) {
        final m = _montosDe(a);
        cupM = m.$1;
        usdM = m.$2;
      }
      // ACT-153 A-10: cada moneda entra al corpus SOLO si
      // es > 0 — antes la cifra «0» de la moneda inactiva
      // hacía que buscar «0» casara con toda fila con
      // importe.
      final montoCorpus = [
        if (cupM > 0) '${fmtMonto(cupM)} ${cupM.toStringAsFixed(0)}',
        if (usdM > 0) '${fmtMonto(usdM)} ${usdM.toStringAsFixed(0)}',
      ].join(' ');
      // F2F-03 (102-05): también el texto TRADUCIDO que la
      // fila enseña (título de la acción y categoría), no
      // solo el detalle crudo: buscar «entregas» u «otra»
      // encuentra lo que la pantalla nombra así.
      final traducido = tradCache.putIfAbsent(
          accionTxt,
          () => sinTildes(
                  '${_tituloAccion(accionTxt)} '
                  '${_etiquetaFiltro(_categoriaDe(accionTxt))}')
              .toLowerCase());
      final corpus = [nombreNorm, lineaVisible, subtituloVisible, actor, traducido, montoCorpus]
          .join(' ');
      // 1.50 (B4d-02): búsqueda por TOKENS (fusión
      // F-TOK): cada palabra de la consulta debe estar en
      // el corpus, en cualquier orden y campo — antes la
      // frase completa tenía que caber en UN solo campo.
      // ACT-153 R-04: los tokens son los de la pasada
      // (calculados una vez arriba), no un split por ítem.
      if (!tokens.every((t) => corpus.contains(t))) {
        return false;
      }
    }
    return true;
  }

  String _isoDia(DateTime d) => isoDiaActividad(d);

  /// v1.0.15: actores únicos para el filtro por entrenador.
  List<String> get _actores {
    final s = <String>{};
    for (final a in _items) {
      final actor = '${a['actor'] ?? ''}'.trim();
      if (actor.isNotEmpty) s.add(actor);
    }
    final l = s.toList()..sort();
    return l;
  }

  /// v1.1: usa cliente_id del servidor; fallback a regex para
  /// entradas antiguas (v1.0.15).
  int? _clienteIdDe(Map<String, dynamic> a) => clienteIdDeActividad(a);

  /// 1.18 (fix Actividad B): busca el nombre en el espejo local.
  /// Devuelve la fila solo si resuelve a UN solo cliente; null
  /// si ninguno o varios (ambiguo: no se puede afirmar quién es).
  /// Solo se llama desde el detalle (al tocar), nunca al armar
  /// la lista, para no escanear el espejo por cada fila.
  Future<Map<String, dynamic>?> _clienteUnicoPorNombre(String nombre) async {
    // 5ta pasada (A2): plegar tildes en ambos lados: el texto
    // de actividad es inmutable y la ficha puede haberse
    // corregido después ("Maria Rodriguez" → "María Rodríguez").
    final norm =
        sinTildes(nombre).toLowerCase().trim().replaceAll(RegExp(r'\s+'), ' ');
    // ACT-153 R-01: los candidatos salen del índice FTS de
    // nombres (prefijo por token, tope 50) en vez del
    // barrido del espejo entero; el predicado exacto de
    // abajo decide, como antes. Si los candidatos llegan
    // al tope del índice, el cliente buscado podría estar
    // fuera de la ventana: se cae al barrido completo de
    // siempre.
    final idsFts = await LocalDb.instance.buscarClientesFtsIds(nombre);
    final candidatos = (idsFts.isNotEmpty && idsFts.length < 50)
        ? await LocalDb.instance.mirrorPorIds('clientes', idsFts)
        : await LocalDb.instance.allMirror('clientes');
    Map<String, dynamic>? unico;
    var n = 0;
    for (final c in candidatos) {
      final nom = sinTildes('${c['nombre'] ?? ''}')
          .toLowerCase()
          .trim()
          .replaceAll(RegExp(r'\s+'), ' ');
      if (nom.isNotEmpty && nom == norm) {
        n++;
        unico = c;
        if (n > 1) return null;
      }
    }
    return n == 1 ? unico : null;
  }

  /// v1.3.3: extrae cliente_id del payload de una op local.
  int? _clienteIdDePayload(Map<String, dynamic> payload) {
    for (final k in ['cliente_id', 'id']) {
      final n = idNumericoActividad(payload[k]);
      if (n != null) return n;
    }
    final c = payload['cliente'];
    if (c is Map<String, dynamic>) return idNumericoActividad(c['id']);
    return null;
  }

  /// v1.3.3: detalle legible para una op local en cola.
  String _detalleOpLocal(
      String tipo, Map<String, dynamic> payload, double cup, double usd) {
    final montoTxt = montoTxtActividad(cup, usd);
    switch (tipo) {
      case 'pago_mensual':
      case 'pago':
      case 'mensual':
        // F2F-04 (102-09): periodo y método pasan por
        // diccionario, no crudos del payload (un valor interno
        // tipo «oferta_50» no se le enseña al dueño como texto).
        const periodos = {
          'mensual': 'mensual',
          '15dias': '15 días',
          'quincena': '15 días',
          'semana': 'semanal',
          'semanal': 'semanal',
          'diario': 'diario',
        };
        const metodos = {
          'efectivo': 'efectivo',
          'transferencia': 'transferencia',
          'tarjeta': 'tarjeta',
        };
        // 20×20 T2 · S01-160: período/método ausentes no
        // se inventan («mensual»/«efectivo»): el título
        // dice «sin período» / «sin método».
        final perRaw = '${payload['periodo'] ?? ''}';
        final metRaw = '${payload['metodo'] ?? ''}';
        final per = perRaw.isEmpty
            ? 'sin período'
            : periodos[perRaw] ?? perRaw.replaceAll('_', ' ');
        final met = metRaw.isEmpty
            ? 'sin método'
            : metodos[metRaw] ?? metRaw.replaceAll('_', ' ');
        return 'Pago mensual ($per, $met)${montoTxt.isNotEmpty ? ' — $montoTxt' : ''}';
      case 'pago_diario':
      case 'diario':
        final cant = payload['cantidad'] ?? '';
        return 'Pago diario x$cant${montoTxt.isNotEmpty ? ' — $montoTxt' : ''}';
      case 'inscribir':
        return 'Inscripción${montoTxt.isNotEmpty ? ' — $montoTxt' : ''}';
      case 'inscripcion_venta_suplemento':
        return 'Inscripción + venta${montoTxt.isNotEmpty ? ' — $montoTxt' : ''}';
      case 'venta_suplemento':
        // v1.3.3 (Argón): montoTxt ya trae la moneda; no repetir $moneda.
        final nombre =
            '${payload['suplemento_nombre'] ?? payload['nombre'] ?? 'Suplemento'}';
        final cant = payload['cantidad'] ?? '';
        return '$nombre x$cant${montoTxt.isNotEmpty ? ' — $montoTxt' : ''}';
      case 'confirmar_entrega':
        return 'Confirmar entrega de cobros';
      case 'regalar_mes':
        return 'Mes gratis (cortesía)';
      case 'regalar_mes_cumpleanos':
      case 'regalo_cumpleanos':
        return 'Mes gratis (cumpleaños)';
      case 'foto':
        return 'Foto de cliente';
      case 'foto_suplemento':
        return 'Foto de suplemento';
      default:
        return tipo.replaceAll('_', ' ');
    }
  }

  /// v1.3.3: categoría de la actividad según la acción
  /// (diseño Argón, 6 filtros). Delega en [categoriaActividad].
  String _categoriaDe(String accion) => categoriaActividad(accion);

  /// v1.3.3: ¿la acción del servidor representa un cobro real?
  /// Solo cobros suman al KPI (no anulaciones, ediciones, gastos,
  /// entregas ni ajustes de precios). Delega en [esCobroServidor].
  bool _esCobroServidor(String accion) => esCobroServidor(accion);

  /// 1.23 (Delta Argón 3ª-O2): montos (cup, usd) de un ítem
  /// desde el PRECÓMPUTO de _cargar; el parseo del detalle
  /// queda solo como respaldo para ítems sin precargar.
  (double, double) _montosDe(Map<String, dynamic> a) {
    final cup = (a['_monto_cup'] as num?)?.toDouble();
    if (cup != null) {
      return (cup, (a['_monto_usd'] as num?)?.toDouble() ?? 0);
    }
    return _montoServidor('${a['detalle'] ?? ''}');
  }

  /// v1.3.7 (Fase 2, B2): monto total del item en CUP (para el filtro
  /// por monto). Convierte USD→CUP con la tasa del día; si no hay tasa,
  /// el USD no se convierte (solo suma el CUP).
  double _montoCupTotal(Map<String, dynamic> a) {
    final m = _montosDe(a);
    // ARG136-06: la tasa centinela 1.0 no convierte (es
    // «tasa no indicada», no una tasa real).
    return m.$1 + (_tasaUsd > 1.0 ? m.$2 * _tasaUsd : 0);
  }

  /// v1.3.7 (Fase 2, B2): ¿el item pasa el filtro por monto?
  /// Usa la función top-level [pasaFiltroMonto] (testeable).
  /// 1.50 (B4d-05): predicado de monto PARAMETRIZADO — la
  /// hoja de filtros cuenta en vivo con SUS valores, no con
  /// los ya aplicados de la pantalla.
  bool _pasaFiltroMontoCon(
      Map<String, dynamic> a, String monto, double? min, double? max) {
    if (monto == 'todo') return true;
    if (_esFiado(a)) return false;
    return pasaFiltroMonto(_montoCupTotal(a), monto, min, max);
  }

  /// 1.50 (B4d-05): cuántas acciones de la carga pasan unos
  /// filtros dados (categoría, actor, fecha y monto) — la
  /// previsualización en vivo de la hoja de filtros.
  int _contarConFiltros(_FiltrosActividad f) {
    final ahoraF = ahoraHabana();
    final hoyStr = _isoDia(ahoraF);
    final ayerStr = sumarDiasIso(hoyStr, -1);
    final limite7 = sumarDiasIso(hoyStr, -6);
    final prefMes =
        '${ahoraF.year}-${ahoraF.month.toString().padLeft(2, '0')}';
    // ACT-153 A-10: el conteo aplica TAMBIÉN la búsqueda y
    // el filtro de ruta vigentes (el predicado compartido
    // con la lista): antes contaba sin ellos y su cifra no
    // casaba con el resultado al aplicar.
    final q = sinTildes(_busqueda.trim()).toLowerCase();
    final tokens = q.isEmpty
        ? const <String>[]
        : q
            .split(_reEspaciosActividad)
            .where((t) => t.isNotEmpty)
            .toList();
    final tradCache = <String, String>{};
    final nombreCache = <int, String>{};
    var n = 0;
    for (final a in _items) {
      if (!_pasaRutaYBusqueda(a, q, tokens, tradCache, nombreCache)) {
        continue;
      }
      if (f.tipo != 'todo' && _categoriaDe('${a['accion'] ?? ''}') != f.tipo) {
        continue;
      }
      if (f.actor != 'todos' &&
          '${a['actor'] ?? ''}'.trim() != f.actor.trim()) {
        continue;
      }
      if (f.fecha != 'todo') {
        final dia = diaHechoActividad(a);
        final pasa = switch (f.fecha) {
          'hoy' => dia == hoyStr,
          'ayer' => dia == ayerStr,
          '7dias' => dia.compareTo(limite7) >= 0,
          'mes' => dia.startsWith(prefMes),
          'rango' => dia.isNotEmpty &&
              (f.rangoIni == null ||
                  dia.compareTo(_isoDia(f.rangoIni!)) >= 0) &&
              (f.rangoFin == null ||
                  dia.compareTo(_isoDia(f.rangoFin!)) <= 0),
          _ => true,
        };
        if (!pasa) continue;
      }
      if (!_pasaFiltroMontoCon(a, f.monto, f.montoMin, f.montoMax)) {
        continue;
      }
      n++;
    }
    return n;
  }

  bool _pasaFiltroMonto(Map<String, dynamic> a) {
    if (_filtroMonto == 'todo') return true;
    // ACT-IMPL-2 (H5.4 ii): el filtro de monto es de COBROS:
    // un fiado del servidor no pasa (su importe no es dinero
    // cobrado), como ya lo excluye el KPI.
    // F2F-04 (102-09): el fiado se trata igual venga local o
    // del servidor (antes el local pasaba el filtro de monto
    // y el del servidor no).
    if (_esFiado(a)) return false;
    return pasaFiltroMonto(
        _montoCupTotal(a), _filtroMonto, _montoMin, _montoMax);
  }

  /// v1.3.3: extrae (cup, usd) del detalle del servidor.
  /// Suma TODOS los montos encontrados: una inscripcion_venta_suplemento
  /// trae el de la inscripción en CUP y el de la venta (CUP o USD).
  /// v1.3.3 (Argón): allMatches en vez de firstMatch.
  /// AUD-ACT-152 A-09 (1.53): delega en la pura
  /// [montosRespaldoActividad], que retira las anotaciones
  /// entre paréntesis antes de sumar.
  (double, double) _montoServidor(String detalle) =>
      montosRespaldoActividad(detalle);

  /// Mejora Actividad 2: filas estructuradas de una venta de
  /// suplemento en la ficha: producto, cantidad, comprador, stock
  /// restante, tasa y promo. Lo que no trae el detalle, no se inventa:
  /// el comprador es el nombre resuelto o el del texto del servidor;
  /// sin ninguno, la fila de comprador no sale (F2F-06).
  List<Widget> _filasVentaSuplemento(
      Map<String, dynamic> a, String? nombreCli,
      {bool esProtegido = false}) {
    final det = '${a['detalle'] ?? ''}';
    final filas = <Widget>[];
    void fila(String etiqueta, String valor) {
      filas.add(const SizedBox(height: 4));
      filas.add(Text('$etiqueta: $valor', style: AppTexto.cuerpo));
    }

    var base = det.replaceAll('Venta anulada: ', '');
    // ACT-153 A-10: producto y cantidad salen del MISMO
    // match ANCLADO: antes la cantidad venía de un
    // RegExp(r'x(\d+)') sin ancla y un producto con
    // «x»+dígitos en el nombre («Max100 x2») enseñaba
    // «Cantidad: 100».
    final mProdCant = RegExp(r'^(.*?)\s+x(\d+)').firstMatch(base);
    if (mProdCant != null && mProdCant.group(1)!.trim().isNotEmpty) {
      fila('Producto', mProdCant.group(1)!.trim());
    }
    if (mProdCant != null) fila('Cantidad', mProdCant.group(2)!);
    // F2F-06 (102-07): comprador solo si hay nombre real o
    // el texto del servidor lo trae: «Cliente externo /
    // mostrador» era un comprador INVENTADO contra el propio
    // comentario de esta función («lo que no trae el detalle,
    // no se inventa»). Y la venta anulada enseña su estado:
    // antes se pelaba el prefijo y el estado desaparecía.
    // 20×20 T4 · S01-149: de un PROTEGIDO no sale la fila
    // de comprador — ni el nombre resuelto ni el que el
    // texto del servidor trae: era el único punto de esta
    // hoja sin la guarda que sí llevan el título y los
    // botones (ficha y recibo se niegan con esProtegido).
    final comprador = esProtegido
        ? null
        : nombreRealActividad(nombreCli) ?? compradorDetalleActividad(det);
    if (comprador != null) fila('Comprador', comprador);
    if (det.contains('Venta anulada')) fila('Estado', 'Anulada');
    final mStock = RegExp(r'stock (\d+)').firstMatch(det);
    if (mStock != null) fila('Stock restante', mStock.group(1)!);
    final mTasa = RegExp(r'\(tasa ([^)]+)\)').firstMatch(det);
    if (mTasa != null && mTasa.group(1)!.trim() != '1') {
      fila('Tasa USD', mTasa.group(1)!);
    }
    if (det.contains('(promo: mes gratis)')) {
      fila('Promo', 'mes gratis aplicado');
    }
    return filas;
  }

  /// Mejora Actividad 7: destino del salto al registro original
  /// según el tipo. Null si el tipo no tiene destino (los pagos ya
  /// tienen "Ver ficha" por cliente).
  (String, Widget)? _destinoSalto(String accion) {
    final a = accion.toLowerCase();
    if (a.contains('venta_suplemento')) {
      return ('Ver ventas', const HistorialVentasScreen());
    }
    if (a.contains('venta_servicio')) {
      return ('Ver servicios', const ServiciosScreen());
    }
    if (a.contains('confirmar_entrega') || a.contains('c1_entrega')) {
      return ('Ver arqueo', const ArqueoScreen());
    }
    return null;
  }

  /// v1.3.5 (Fase 1, E1+E2): modal de detalle al tocar la tarjeta.
  /// Aloja el botón "Recibo WhatsApp" (wa.me) y el acceso a la ficha.
  Future<void> _abrirDetalle(Map<String, dynamic> a) async {
    // A10-18·c: un segundo toque mientras la hoja se está
    // preparando (awaits previos) no abre otra hoja.
    if (_abriendoDetalle) return;
    _abriendoDetalle = true;
    final accion = '${a['accion'] ?? ''}';
    var cliId = _clienteIdDe(a);
    // 1.18 (Jc 2026-10-29, fix Actividad B): sin cliente_id, el
    // nombre SÍ viaja en el texto del detalle del servidor
    // («Nombre Apellido — 2000 CUP ...»). Si resuelve a un solo
    // cliente del espejo, se trata como cliente (título, ficha,
    // WhatsApp); si no resuelve a uno único, solo el dueño ve el
    // nombre del texto (resguardo protegido: un nombre ambiguo
    // nunca se muestra como hecho a un entrenador).
    String? nombreTexto;
    if (cliId == null) {
      nombreTexto = nombreDeDetalleActividad('${a['detalle'] ?? ''}');
      if (nombreTexto != null) {
        // Si el espejo falla, el detalle igual abre: sin cliente
        // resuelto, el dueño ve el nombre del texto y el entrenador
        // ve el título genérico. Nunca se cae el detalle por esto.
        try {
          final unico = await _clienteUnicoPorNombre(nombreTexto);
          // P2#2 (Argón, compone con el fix 1.18): si el nombre
          // resuelve a un cliente protegido, un no-dueño NO lo
          // resuelve: queda sin cliente (título genérico, sin ficha
          // ni recibo). esVistaProtegida falla cerrado si Auth no
          // se resuelve, así que el dueño en sesión normal sí pasa.
          if (unico != null && !esVistaProtegida(unico)) {
            cliId = (unico['id'] as num).toInt();
            _nombres[cliId] = '${unico['nombre'] ?? nombreTexto}';
            // 5ta pasada (A1): el móvil de WhatsApp vive en
            // movil; telefono guarda carnet o fijo. Priorizar
            // movil (el resto de la app hace lo mismo).
            final tel = telefonoPreferido(unico);
            if (tel.isNotEmpty) _telefonos[cliId] = tel;
          }
        } catch (_) {
          // Espejo no disponible: se sigue sin resolución (el dueño
          // ve el nombre del texto, el entrenador el título
          // genérico). Degradación segura, no un fallo del detalle.
        }
      }
    }
    final tieneCliente = cliId != null;
    // P2#2 (Argón): cliente protegido visto por un no-dueño. El
    // conjunto solo se llena en _cargar para no-dueños, así que
    // para el dueño siempre es false aquí.
    final esProtegido = cliId != null && _protegidosIds.contains(cliId);
    final nombreCli = cliId != null ? _nombres[cliId] : null;
    // Reparación de compilación (continuación F2F): el ternario
    // dejaba titulo como String? y rompía 9 llamadas; el nombre
    // real se captura en una local no nula.
    final nombreReal1 = nombreRealActividad(nombreCli);
    final titulo = nombreReal1 ??
        (cliId == null && nombreTexto != null && AuthService().isOwner
            ? nombreTexto
            // ACT-IMPL-16: nombre del payload de la op en cola.
            : (a['_nombre_op'] as String?) ?? _tituloAccion(accion));
    // Entrada resuelta por nombre: la ficha y el recibo re-derivan
    // el id desde la entrada, así que se les pasa la entrada con
    // el id ya resuelto.
    final aRes = cliId != null ? {...a, 'cliente_id': cliId} : a;
    final subtitulo = _subtituloNuevo(a, titulo);
    final pendiente = _pendienteSync(a);
    // ACT-IMPL-18: la línea de detalle se calcula UNA vez.
    final lineaDet = lineaDetalleActividad('${a['detalle'] ?? ''}', titulo);
    // Monto para el recibo.
    double cup = 0, usd = 0;
    if (a['_en_cola'] == true) {
      cup = (a['_monto_cup'] as num?)?.toDouble() ?? 0;
      usd = (a['_monto_usd'] as num?)?.toDouble() ?? 0;
    } else {
      // F2F-02 (102-04): el detalle recompone el importe para
      // TODO tipo (anulación, gasto, entrega, ajuste también
      // mueven dinero): antes solo los cobros lo enseñaban y
      // lineaDetalleActividad borraba el resto.
      final m = _montosDe(a);
      cup = m.$1;
      usd = m.$2;
    }
    final montoTxt = montoTxtActividad(cup, usd);
    // F2F-02 (103-12): «Enviar tarjeta» solo se OFRECE si su
    // manejador puede cumplir: se precarga aquí el pagado_hasta
    // que la tarjeta exige (antes el botón salía sin él y el
    // manejador rechazaba después de tocar).
    var tarjetaViable = false;
    if (cliId != null && _esCobroServidor(accion) && montoTxt.isNotEmpty) {
      try {
        final cliPrev = await clientePorId(cliId);
        // FLUIDEZ a1 (auditoría 1.52): antes se leía el espejo
        // ENTERO de pagos y se filtraba en Dart; ahora va por la
        // lectura indexada por cliente_id (columna v26).
        final pagosPrev = await LocalDb.instance
            .mirrorFiltrado('pagos', {'cliente_id': cliId});
        final hastaPrev = pagadoHastaDeAquelCobro(
          pagosCliente: pagosPrev,
          fechaCobroIso: '${a['ts'] ?? ''}',
          pagadoHastaActual: '${cliPrev?['pagado_hasta'] ?? ''}',
          // ACT-153 A-04: la identidad del cobro, para no
          // certificar el vencimiento de otro pago del día.
          opUuidCobro: '${a['op_uuid'] ?? ''}',
        );
        tarjetaViable = erroresDatosTarjetaRecibo(
          cliente: titulo,
          metodo: _metodoDe(aRes),
          total: cup > 0 ? cup : usd,
          fechaIso: '${a['ts'] ?? ''}',
          pagadoHastaIso: hastaPrev ?? '',
        ).isEmpty;
      } catch (_) {
        tarjetaViable = false;
      }
    }
    // F2F-02 (103-11): un fiado NO se pinta como cobrado
    // (verde éxito) en su propio detalle: la fila ya lo pinta
    // secundario a propósito; el detalle lo nombra fiado.
    final esFiadoDet = esFiadoActividad(a);
    final montoTxtDet = (montoTxt.isNotEmpty && esFiadoDet)
        ? '$montoTxt · fiado (sin cobrar)'
        : montoTxt;
    final telefono = cliId != null ? (_telefonos[cliId] ?? '') : '';
    final waNum = normalizarTelefonoWaMe(telefono);
    final fechaLarga = _fechaHoraLarga('${a['ts'] ?? ''}');
    // 1.54 (H2): el motivo de la op en cola (null si no aplica).
    final motivoCola = motivoDetalleOpCola(a);
    if (!mounted) {
      _abriendoDetalle = false;
      return;
    }
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadio.xl)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          // 1.36 H-C3 (136-994, GF-026): detalle con scroll
          // ACOTADO (un detalle largo desbordaba la hoja).
          child: ConstrainedBox(
            constraints:
                BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.85),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppColores.borde(context),
                        borderRadius: BorderRadius.circular(AppRadio.sm),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(titulo, style: AppTexto.titulo),
                      ),
                      _indicadorSync(pendiente),
                    ],
                  ),
                  if (subtitulo.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(subtitulo,
                        style: AppTexto.secundario.copyWith(
                            color: AppColores.textoSecundario(context))),
                  ],
                  // Mejora Actividad 1: el detalle del servidor visible
                  // (producto, período, etc.), no solo monto y fecha.
                  if (lineaDet.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(lineaDet, style: AppTexto.cuerpo),
                  ],
                  // Mejora Actividad 2: filas de la venta de suplemento.
                  if (accion.contains('venta_suplemento'))
                    ..._filasVentaSuplemento(a, nombreCli,
                        esProtegido: esProtegido),
                  if (montoTxt.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(montoTxtDet,
                        style: AppTexto.metrica.copyWith(
                            color: esFiadoDet
                                ? AppColores.textoSecundario(context)
                                : AppColores.exito)),
                  ],
                  const SizedBox(height: 8),
                  if (fechaLarga.isNotEmpty)
                    Text('Fecha: $fechaLarga', style: AppTexto.cuerpo),
                  // 1.54 (H2): el motivo REAL de la op en
                  // cola — «Ver motivo» ya no abre una hoja
                  // sin motivo.
                  if (motivoCola != null) ...[
                    const SizedBox(height: 8),
                    Text(motivoCola.motivo, style: AppTexto.cuerpo),
                    if (motivoCola.accion.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(motivoCola.accion,
                          style: AppTexto.secundario.copyWith(
                              color:
                                  AppColores.textoSecundario(context))),
                    ],
                  ],
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      // P2#2 (Argón): de un protegido, un no-dueño no
                      // recibe ni «Ver ficha» ni «Recibo WhatsApp».
                      if (tieneCliente && !esProtegido)
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.person_outline_rounded,
                                size: 18),
                            label: const Text('Ver ficha'),
                            onPressed: () {
                              Navigator.of(ctx).pop();
                              _abrirFicha(aRes);
                            },
                          ),
                        ),
                      if (tieneCliente && !esProtegido && waNum.isNotEmpty)
                        const SizedBox(width: 8),
                      // P-GES-64: recibos solo de cobros
                      // CONFIRMADOS — un cobro aún en cola no
                      // se certifica con un recibo.
                      if (!esProtegido && waNum.isNotEmpty && !pendiente)
                        Expanded(
                          child: ElevatedButton.icon(
                            icon: const Icon(Icons.share_rounded, size: 18),
                            label: const Text('Recibo WhatsApp'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColores.naranja,
                              foregroundColor: AppColores.sobreMarca,
                              shape: RoundedRectangleBorder(
                                borderRadius:
                                    BorderRadius.circular(AppRadio.md),
                              ),
                            ),
                            onPressed: () async {
                              // F2F-02 (103-13): la operación
                              // resuelve ANTES de cerrar la hoja:
                              // sus avisos conservan el contexto
                              // de esta pantalla.
                              await _compartirRecibo(
                                  aRes, titulo, montoTxt, waNum);
                              if (ctx.mounted) Navigator.of(ctx).pop();
                            },
                          ),
                        ),
                    ],
                  ),
                  // UI136-04: la tarjeta de marca del cobro, por
                  // la hoja de compartir del sistema (el mismo
                  // patrón de botón ancho que el salto de abajo).
                  // Solo cobros con cliente, método e importe: la
                  // tarjeta no inventa datos.
                  if (!esProtegido &&
                      tieneCliente &&
                      !pendiente &&
                      tarjetaViable) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.image_rounded, size: 18),
                        label: const Text('Enviar tarjeta'),
                        onPressed: () async {
                          // F2F-02 (103-13): resolver antes de
                          // cerrar, como el recibo de texto.
                          await _compartirTarjetaRecibo(
                              aRes, titulo, montoTxt, cup, usd);
                          if (ctx.mounted) Navigator.of(ctx).pop();
                        },
                      ),
                    ),
                  ],
                  // Mejora Actividad 7: salto al registro original.
                  if (_destinoSalto(accion) != null) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.open_in_new_rounded, size: 18),
                        label: Text(_destinoSalto(accion)!.$1),
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          Navigator.of(context).push(
                            RutaIron(builder: (_) => _destinoSalto(accion)!.$2),
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    _abriendoDetalle = false;
  }

  /// El texto del recibo de un cobro (1.23, Delta Argón
  /// 5ª#3): líneas limpias como textoReciboPago y el cierre
  /// fijo de Jc. Lo comparten el envío por wa.me y el pie de
  /// la tarjeta (UI136-04) — un solo texto para las dos vías.
  String _textoRecibo(Map<String, dynamic> a, String titulo, String montoTxt) {
    final metodo = _metodoDe(a);
    final fechaLarga = _fechaHoraLarga('${a['ts'] ?? ''}');
    final actor = '${a['actor'] ?? ''}'.trim();
    // ACT-IMPL-14: el texto del recibo nombra el CONCEPTO
    // (antes el cliente pagaba sin que el texto dijera por
    // qué concepto).
    final concepto = _tituloAccion('${a['accion'] ?? ''}');
    final buf = StringBuffer()
      ..writeln('*Iron Body Gym* — Recibo')
      ..writeln('Cliente: $titulo');
    if (concepto.isNotEmpty) buf.writeln('Concepto: $concepto');
    if (montoTxt.isNotEmpty) buf.writeln('Monto: $montoTxt');
    if (metodo.isNotEmpty) buf.writeln('Método: $metodo');
    if (fechaLarga.isNotEmpty) buf.writeln('Fecha: $fechaLarga');
    if (actor.isNotEmpty) buf.writeln('Cobrado por: $actor');
    buf.write(lineaMensajeAutomatico);
    return buf.toString().trim();
  }

  /// UI136-04: el reenvío del recibo también ofrece la
  /// TARJETA de marca (motor 136-291…293), como en el flujo
  /// de cobro.
  /// P-GES-64: el «pagado hasta» es el que dejó AQUEL cobro
  /// (pagadoHastaDeAquelCobro sobre los pagos del cliente),
  /// no el vigente del espejo — si el cliente pagó después,
  /// el vigente ya no es el de este recibo y estamparlo
  /// certifica mal; si no se puede saber, no hay tarjeta.
  /// Y los datos obligatorios se validan ANTES de estampar
  /// «PAGADO» (erroresDatosTarjetaRecibo).
  /// Titular nº 25 DECIDIDO: sin «También pagó» — el total
  /// es el de la moneda del cobro, una sola.
  Future<void> _compartirTarjetaRecibo(Map<String, dynamic> a, String titulo,
      String montoTxt, double cup, double usd) async {
    // A10-18·c: una compartición en curso no se duplica.
    if (_compartiendo) return;
    _compartiendo = true;
    try {
      await _compartirTarjetaReciboInterno(a, titulo, montoTxt, cup, usd);
    } catch (e) {
      // A10-24·c: el fallo al compartir la tarjeta no
      // quedaba invisible: bitácora y aviso.
      AppLog.error('ui', 'actividad_compartir_tarjeta_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo compartir el recibo: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    } finally {
      _compartiendo = false;
    }
  }

  Future<void> _compartirTarjetaReciboInterno(Map<String, dynamic> a,
      String titulo, String montoTxt, double cup, double usd) async {
    final idRecibo = _clienteIdDe(a);
    if (idRecibo == null) return;
    // P2#2: la misma defensa que el recibo de texto.
    if (_protegidosIds.contains(idRecibo)) return;
    final cli = await clientePorId(idRecibo);
    final metodo = _metodoDe(a);
    // FLUIDEZ a1 (auditoría 1.52): lectura indexada por
    // cliente_id en vez del espejo entero filtrado en Dart.
    final pagosCli = await LocalDb.instance
        .mirrorFiltrado('pagos', {'cliente_id': idRecibo});
    final hasta = pagadoHastaDeAquelCobro(
      pagosCliente: pagosCli,
      fechaCobroIso: '${a['ts'] ?? ''}',
      pagadoHastaActual: '${cli?['pagado_hasta'] ?? ''}',
      // ACT-153 A-04: la identidad del cobro.
      opUuidCobro: '${a['op_uuid'] ?? ''}',
    );
    final total = cup > 0 ? cup : usd;
    final errores = erroresDatosTarjetaRecibo(
      cliente: titulo,
      metodo: metodo,
      total: total,
      fechaIso: '${a['ts'] ?? ''}',
      pagadoHastaIso: hasta ?? '',
    );
    if (errores.isNotEmpty) {
      if (mounted) {
        mostrarSnack(
            context,
            'Este cobro no trae los datos de la tarjeta '
            '(${errores.join(', ')}); usa el recibo de texto.',
            significado: SignificadoChip.alerta);
      }
      return;
    }
    if (!mounted) return;
    await mostrarCompartirTarjetaWa(
      context,
      tarjeta: TarjetaWaRecibo(
        cliente: titulo,
        concepto: _tituloAccion('${a['accion'] ?? ''}'),
        metodo: metodo,
        fechaIso: '${a['ts'] ?? ''}',
        total: total,
        moneda: cup > 0 ? 'CUP' : 'USD',
        pagadoHastaIso: hasta!,
      ),
      texto: _textoRecibo(a, titulo, montoTxt),
      nombreArchivo: 'tarjeta_recibo',
    );
  }

  /// v1.3.5 (Fase 1, E2): comparte el recibo por wa.me con el formato
  /// existente del proyecto (normalizarTelefonoWaMe + launchUrl).
  Future<void> _compartirRecibo(Map<String, dynamic> a, String titulo,
      String montoTxt, String waNum) async {
    // A10-18·c: una compartición en curso no se duplica.
    if (_compartiendo) return;
    _compartiendo = true;
    try {
      await _compartirReciboInterno(a, titulo, montoTxt, waNum);
    } finally {
      _compartiendo = false;
    }
  }

  Future<void> _compartirReciboInterno(Map<String, dynamic> a, String titulo,
      String montoTxt, String waNum) async {
    // P2#2 (Argón, defensa en profundidad): aunque el botón ya no
    // se ofrece para un protegido, el recibo tampoco se comparte
    // si se invocara por otra vía.
    final idRecibo = _clienteIdDe(a);
    if (idRecibo != null && _protegidosIds.contains(idRecibo)) {
      return;
    }
    final url = Uri.parse(
        'https://wa.me/$waNum?text=${Uri.encodeComponent(_textoRecibo(a, titulo, montoTxt))}');
    // 1.36 H-B1 (136-320): el false de launchUrl también
    // se avisa.
    bool ok;
    try {
      ok = await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {
      ok = false;
    }
    if (!ok && mounted) {
      mostrarSnack(context, 'No se pudo abrir WhatsApp',
          significado: SignificadoChip.error);
    }
  }

  /// v1.3.5: "dd/MM/yyyy HH:mm" para el detalle.
  String _fechaHoraLarga(String ts) {
    if (ts.isEmpty) return '';
    try {
      // D-01 (1.21): conversión canónica a Habana, no .toLocal().
      final p0 = DateTime.parse(ts);
      final dt = p0.isUtc ? aHabana(p0) : p0;
      return '${dt.day.toString().padLeft(2, '0')}/'
          '${dt.month.toString().padLeft(2, '0')}/${dt.year} '
          '${dt.hour.toString().padLeft(2, '0')}:'
          '${dt.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return '';
    }
  }

  Future<void> _abrirFicha(Map<String, dynamic> a) async {
    final id = _clienteIdDe(a);
    if (id == null) return;
    try {
      return await _abrirFichaInterno(a, id);
    } catch (e) {
      // A10-24·c: abrir la ficha tampoco falla en silencio.
      AppLog.error('ui', 'actividad_abrir_ficha_fallo', d: '$e');
      if (mounted) {
        mostrarSnack(context,
            'No se pudo abrir la ficha: ${mensajeErrorAmable(e)}',
            significado: SignificadoChip.error);
      }
    }
  }

  Future<void> _abrirFichaInterno(Map<String, dynamic> a, int id) async {
    // Verificar que el cliente existe localmente
    final c = await clientePorId(id);
    if (c == null) {
      if (mounted) {
        mostrarSnack(context, 'Cliente no disponible offline',
            significado: SignificadoChip.alerta);
      }
      return;
    }
    // P2#2 (Argón, defensa en profundidad): un protegido no abre
    // su ficha para un no-dueño aunque llegara aquí por otra vía.
    // esVistaProtegida es owner-safe: al dueño no lo bloquea.
    if (esVistaProtegida(c)) {
      if (mounted) {
        mostrarSnack(context, mensajeClienteProtegido,
            significado: SignificadoChip.alerta);
      }
      return;
    }
    if (mounted) {
      await Navigator.of(context).push(
        RutaIron(builder: (_) => FichaScreen(clienteId: id)),
      );
    }
  }

  /// Icono Material por tipo de acción (v1.1: sin emojis).
  IconData _iconoAccion(String accion) {
    if (accion.contains('inscri')) return Icons.person_add_rounded;
    if (accion.contains('pago_diario')) return Icons.receipt_long_rounded;
    if (accion.contains('pago')) return Icons.payments_rounded;
    // v1.3.3: iconos por categoría (diseño Argón).
    if (accion.contains('regalo_cumpleanos') ||
        accion.contains('regalar_mes')) {
      return Icons.card_giftcard_rounded;
    }
    if (accion.contains('suplemento') || accion.contains('categoria')) {
      return Icons.medication_rounded;
    }
    // 1.36 H-C3 (136-1003, GF-037): «servicios» con icono
    // propio (antes caía al genérico de asignación).
    if (accion.contains('servicio')) {
      return Icons.room_service_rounded;
    }
    if (accion.contains('entrega')) return Icons.delivery_dining_rounded;
    if (accion.contains('incidencia')) return Icons.report_problem_rounded;
    if (accion.contains('foto')) return Icons.photo_camera_rounded;
    if (accion.contains('editar')) return Icons.edit_rounded;
    if (accion.contains('eliminar')) return Icons.delete_outline_rounded;
    if (accion.contains('restaur')) return Icons.restore_from_trash_rounded;
    if (accion.contains('congel')) return Icons.ac_unit_rounded;
    if (accion.contains('verific')) return Icons.verified_user_rounded;
    return Icons.assignment_rounded;
  }

  /// Color semántico por tipo de acción.
  Color _colorAccion(BuildContext context, String accion) {
    // 1.50 (B4d-11): superficie NEUTRA para las categorías
    // de dinero/movimiento (pago, suplemento, servicio,
    // inscripción, entrega): el avatar ya no tiñe cada tipo
    // de un color distinto (naranja/info/verde) — el color
    // queda para lo que significa algo (error, regalo).
    if (accion.contains('inscri') ||
        accion.contains('pago') ||
        accion.contains('suplemento') ||
        accion.contains('categoria') ||
        accion.contains('servicio') ||
        accion.contains('entrega')) {
      return AppColores.textoSecundario(context);
    }
    if (accion.contains('regalo_cumpleanos') ||
        accion.contains('regalar_mes')) {
      return AppColores.alerta;
    }
    if (accion.contains('eliminar')) return AppColores.error;
    if (accion.contains('editar')) return AppColores.info;
    return AppColores.textoSecundario(context);
  }

  /// v1.3.5 (Fase 1, C4): clave de un item del servidor para buscar
  /// en _pendientesSync. ACT-IMPL-3: sale de la MISMA función
  /// que arma las llaves de la cola (claveEmparejarActividad),
  /// con el día del HECHO (captura_ts) en vez del de subida.
  /// AUD-ACT-152 A-03: es la llave FINA (con montos y con el
  /// subtipo = la acción del feed), la misma que las ops
  /// dejan en _pendientesSync desde la cura: la gruesa
  /// marcaba filas publicadas por cualquier movimiento
  /// homónimo del día.
  String _claveSyncItem(Map<String, dynamic> a) {
    final m = _montosDe(a);
    return claveEmparejarActividad(
      categoria: _categoriaDe('${a['accion'] ?? ''}'),
      clienteId: _clienteIdDe(a),
      diaHecho: diaHechoActividad(a),
      montoCup: m.$1,
      montoUsd: m.$2,
      subtipo: '${a['accion'] ?? ''}',
    );
  }

  /// v1.3.5 (Fase 1, C4): ¿el item tiene una op pendiente relacionada?
  /// Lookup O(1) en memoria — prohibido query aquí.
  bool _pendienteSync(Map<String, dynamic> a) {
    if (a['_en_cola'] == true) return true;
    return _pendientesSync.contains(_claveSyncItem(a));
  }

  /// v1.3.5 (Fase 1, C2): extrae el método de pago del detalle
  /// ("... (mensual, efectivo, vía APK)"). Best-effort: si no se
  /// encuentra, se omite del subtítulo. Delega en la función
  /// pura [metodoDeActividad] (AUD-ACT-152 A-07: allMatches,
  /// no solo el primer paréntesis).
  String _metodoDe(Map<String, dynamic> a) =>
      metodoDeActividad('${a['detalle'] ?? ''}');

  /// ACT-153 P-01: el método de un ítem para la fila y los
  /// desgloses. Delega en la pura [metodoItemActividad].
  String _metodoItem(Map<String, dynamic> a) => metodoItemActividad(a);

  /// v1.3.5 (Fase 1, C3): hora para el subtítulo. 1.32:
  /// la composición vive en la función pura
  /// [horasSubtituloActividad] (dos horas cuando la fila
  /// trae `captura_ts`; la única de siempre en el resto).
  String _horaSubtitulo(Map<String, dynamic> a) =>
      horasSubtituloActividad(a, ahoraHabana());

  /// v1.3.5 (Fase 1, C1+C2+C3): subtítulo compacto de 1 línea:
  /// "Tipo · Hora · Entrenador". Sin duplicar el título ni
  /// el monto (el monto va solo a la derecha, en verde).
  /// ACT-153 P-03: el MÉTODO sale de esta línea — vive en
  /// R2, bajo el importe (P-01) — y la línea del hecho queda
  /// Tipo · Hora del hecho · Actor, en ese orden fijo: el
  /// actor va el último a propósito, es el primer segmento
  /// que la elipsis sacrifica cuando no cabe (la hora del
  /// hecho y el tipo no se recortan por esta causa). Esto
  /// refuta la regla de ACT-IMPL-6 de esconder el efectivo:
  /// el método se nombra siempre, pero en su sitio (la
  /// derecha), no mezclado con el cuándo.
  String _subtituloNuevo(Map<String, dynamic> a, String titulo) {
    final partes = <String>[];
    final tipo = _tituloAccion('${a['accion'] ?? ''}');
    if (tipo != titulo && tipo.isNotEmpty) partes.add(tipo);
    final hora = _horaSubtitulo(a);
    if (hora.isNotEmpty) partes.add(hora);
    final actor = '${a['actor'] ?? ''}'.trim();
    if (actor.isNotEmpty) partes.add(actor);
    return partes.join(' · ');
  }

  /// v1.3.5 (Fase 1, A3): avatar 40×40 unificado. Foto del cliente
  /// (cacheWidth 120, fallback limpio) o círculo semántico por tipo.
  Widget _avatarActividad(
      String? fotoPath, Color color, String accion, String categoria,
      {String? nombreCliente}) {
    IconData icono;
    switch (categoria) {
      case 'mensualidades':
        icono = Icons.payments_rounded;
        break;
      case 'diarios':
        icono = Icons.receipt_long_rounded;
        break;
      case 'suplementos':
        icono = Icons.shopping_bag_rounded;
        break;
      // F2F-07 (103-08): un icono por concepto: la entrega
      // no es una compra (antes compartía la bolsa).
      case 'entregas':
        icono = Icons.local_shipping_rounded;
        break;
      default:
        icono = _iconoAccion(accion);
    }
    if (fotoPath != null && fotoPath.isNotEmpty) {
      // 1.34 Campo 2 (P-4): el futuro de la foto vive en el
      // State de un widget dedicado, no creado en el build
      // de cada fila (antes cada rebuild reiniciaba el
      // FutureBuilder: parpadeo y re-trabajo por fila).
      return _AvatarActividadFoto(
          fotoPath: fotoPath,
          color: color,
          icono: icono,
          nombre: nombreCliente);
    }
    // UI136-10: sin foto pero con cliente, el respaldo es
    // SU inicial (la regla del dueño: foto, y la letra solo
    // de respaldo); sin cliente queda el icono de categoría.
    // 1.50 (B4d-11): por el helper único de inicial.
    final nombre = (nombreCliente ?? '').trim();
    if (nombre.isNotEmpty) {
      return avatarInicialActividad(nombre, color);
    }
    return _iconoAvatar(color, icono);
  }

  Widget _iconoAvatar(Color color, IconData icono) =>
      _iconoAvatarActividad(color, icono);

  /// ACT-IMPL-5: estado de una op en cola en la vista
  /// honesta del entrenador, con su nombre: lo que la fila
  /// le pide a ÉL (subir, revisar, corregir).
  /// ACT-153 P-06: la jerarquía de alarma se corrige —
  /// «Enviada» ya subió: es rutina y va en secundario, no
  /// en el ámbar de lo que espera acción; y entra el estado
  /// terminal «Rechazada» (bloqueo + error): la op rechazada
  /// tiene fila propia en la fusión desde esta pieza, ya no
  /// se salta en silencio.
  Widget _indicadorEstadoCola(Map<String, dynamic> a) {
    final estado = '${a['_estado_op'] ?? 'pendiente'}';
    final (icono, color, texto) = switch (estado) {
      'error' => (
          Icons.error_outline_rounded,
          AppColores.error,
          'Error al subir'
        ),
      'rechazada' => (
          Icons.block_rounded,
          AppColores.error,
          'Rechazada'
        ),
      'necesita_revision' => (
          Icons.warning_amber_rounded,
          AppColores.alerta,
          'A revisar'
        ),
      'enviada' => (
          Icons.schedule_rounded,
          AppColores.textoSecundario(context),
          'Enviada'
        ),
      _ => (Icons.schedule_rounded, AppColores.alerta, 'Pendiente de subir'),
    };
    return Semantics(
      label: texto,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icono, size: 14, color: color),
          const SizedBox(width: 4),
          Text(texto, style: AppTexto.metadato.copyWith(color: color)),
        ],
      ),
    );
  }

  /// v1.3.5 (Fase 1, C4): micro-indicador de sync, 14px.
  Widget _indicadorSync(bool pendiente) {
    // 1.36 H-C3 (136-1003, GF-037): el icono de sync lleva
    // su Semantics («pendiente de subir» suena a rutina,
    // nunca a error).
    return Semantics(
      label: pendiente ? 'Pendiente de subir' : 'Sincronizado',
      child: Icon(
        pendiente ? Icons.schedule_rounded : Icons.check_rounded,
        size: 14,
        color: pendiente
            ? AppColores.alerta
            : AppColores.exito.withValues(alpha: 0.55),
      ),
    );
  }

  /// v1.3.5 (Fase 1, F1): resetea todos los filtros.
  /// 1.50 (B4d-06): borrar SOLO la búsqueda (la acción
  /// contextual del vacío cuando la causa es la búsqueda).
  void _borrarBusqueda() {
    _busquedaDebounce?.cancel();
    _busquedaCtrl.clear();
    setState(() => _busqueda = '');
  }

  void _limpiarFiltros() {
    // 1.36 H-C3 (136-992, GF-024): cancelar la búsqueda en
    // vuelo ANTES de limpiar (reaplicaba el texto viejo).
    _busquedaDebounce?.cancel();
    _busquedaCtrl.clear();
    setState(() {
      _filtro = 'todo';
      _filtroActor = 'todos';
      _filtroFecha = 'todo';
      _rangoIni = null;
      _rangoFin = null;
      _busqueda = '';
      // F2F-03 (103-19): limpiar suelta TAMBIÉN el filtro de
      // ruta (antes quedaba activo e invisible tras limpiar).
      _rutaFiltroActivo = false;
      // 1.50 (B4d-06): limpiar NO toca _agruparPor — la
      // agrupación es una preferencia de vista, no un filtro.
      // v1.3.7 (Fase 2, B2).
      _filtroMonto = 'todo';
      _montoMin = null;
      _montoMax = null;
    });
  }

  /// v1.3.5 (Fase 1, A1+B1): cantidad de filtros secundarios activos
  /// (para el botón "Filtros · N").
  int get _filtrosSecundariosActivos {
    var n = 0;
    if (_filtro != 'todo') n++;
    if (_filtroActor != 'todos') n++;
    if (_agruparPor != 'dia') n++;
    // F2F-03 (103-05): cualquier fecha distinta de «todo»
    // cuenta como filtro activo (antes solo «rango»: un
    // «Hoy» aplicado no se contaba y el rango salía duplicado
    // en botón y chip).
    if (_filtroFecha != 'todo') n++;
    // v1.3.7 (Fase 2, B2): el filtro por monto cuenta como activo.
    if (_filtroMonto != 'todo') n++;
    // ACT-153 P-10: el chip rápido activo suma 1 al
    // contador del botón Filtros.
    if (_chipRapido != null) n++;
    return n;
  }

  String _etiquetaFiltro(String f) {
    switch (f) {
      case 'mensualidades':
        return 'Mensualidades';
      case 'inscripciones':
        return 'Inscripciones';
      case 'diarios':
        return 'Diarios';
      case 'suplementos':
        return 'Suplementos';
      case 'servicios':
        return 'Servicios';
      case 'entregas':
        return 'Entregas';
      case 'otra':
        return 'Otras';
      default:
        return 'Todos';
    }
  }

  /// v1.2.1: agrupa por entrenador/actor en vez de por día.
  List<MapEntry<String, List<Map<String, dynamic>>>> _agruparPorEntrenador(
      List<Map<String, dynamic>> items) {
    final grupos = <String, List<Map<String, dynamic>>>{};
    final orden = <String>[];
    for (final a in items) {
      final actor = '${a['actor'] ?? '—'}'.trim();
      final key = actor.isEmpty ? '—' : actor;
      if (!grupos.containsKey(key)) {
        grupos[key] = [];
        orden.add(key);
      }
      grupos[key]!.add(a);
    }
    orden.sort();
    return orden.map((t) => MapEntry(t, grupos[t]!)).toList();
  }

  /// Agrupa por día: devuelve lista de (tituloDia, items).
  /// La lógica vive en [agruparActividadPorDia] (pura,
  /// testeable); aquí solo se inyecta el ahora habanero.
  List<MapEntry<String, List<Map<String, dynamic>>>> _agruparPorDia(
          List<Map<String, dynamic>> items) =>
      agruparActividadPorDia(items, ahoraHabana());

  /// v1.3.5: chips resumen de secundarios activos, con × para quitar.
  List<Widget> _chipsSecundariosActivos() {
    final chips = <Widget>[];
    if (_filtro != 'todo') {
      chips.add(_chipResumen(
          _etiquetaFiltro(_filtro), () => setState(() => _filtro = 'todo')));
    }
    if (_filtroFecha == 'rango') {
      var etiqueta = 'Rango';
      if (_rangoIni != null && _rangoFin != null) {
        etiqueta =
            '${fmtFecha(_isoDia(_rangoIni!))}–${fmtFecha(_isoDia(_rangoFin!))}';
      }
      chips.add(_chipResumen(
          etiqueta,
          () => setState(() {
                _filtroFecha = 'todo';
                _rangoIni = null;
                _rangoFin = null;
              })));
    }
    if (_filtroActor != 'todos') {
      chips.add(_chipResumen(
          _filtroActor, () => setState(() => _filtroActor = 'todos')));
    }
    if (_agruparPor != 'dia') {
      chips.add(_chipResumen(
          'Por entrenador', () => setState(() => _agruparPor = 'dia')));
    }
    // v1.3.7 (Fase 2, B2): chip resumen del filtro por monto.
    if (_filtroMonto != 'todo') {
      chips.add(_chipResumen(
          _etiquetaMonto(),
          () => setState(() {
                _filtroMonto = 'todo';
                _montoMin = null;
                _montoMax = null;
              })));
    }
    return chips;
  }

  /// v1.3.7 (Fase 2, B2): etiqueta legible del filtro por monto.
  String _etiquetaMonto() {
    switch (_filtroMonto) {
      case 'm500':
        return '>500 CUP';
      case 'm1000':
        return '>1000 CUP';
      case 'm5000':
        return '>5000 CUP';
      case 'rango':
        final min = _montoMin != null ? fmtMonto(_montoMin!) : '0';
        final max = _montoMax != null ? fmtMonto(_montoMax!) : '∞';
        return '$min–$max CUP';
      default:
        return '';
    }
  }

  Widget _chipResumen(String etiqueta, VoidCallback onQuitar) {
    return InputChip(
      label: Text(etiqueta, style: AppTexto.metadato),
      deleteIcon: const Icon(Icons.close_rounded, size: 16),
      onDeleted: onQuitar,
    );
  }

  /// ACT-153 P-12: el vacío es POR EL CHIP RÁPIDO cuando
  /// la base (periodo + búsqueda + hoja) SÍ tiene filas y
  /// el chip las deja en cero: el vacío nombra al chip y
  /// su acción lo retira.
  bool _vacioPorChip(List<Map<String, dynamic>> base) =>
      _chipRapido != null && base.isNotEmpty;

  String get _textoVacioChip => switch (_chipRapido) {
        'fiados' => 'No hay fiados en este periodo.',
        'transferencias' =>
          'No hay transferencias con estos filtros.',
        'problema' =>
          'No quedan operaciones con problema de subida.',
        _ => '',
      };

  /// ACT-153 P-12: la acción del vacío por chip — retira
  /// el chip y los criterios de la hoja, CONSERVANDO
  /// periodo y búsqueda (diseño §9).
  void _retirarChipYLimpiar() {
    setState(() {
      _chipRapido = null;
      _filtro = 'todo';
      _filtroActor = 'todos';
      _filtroMonto = 'todo';
      _montoMin = null;
      _montoMax = null;
    });
  }

  /// ACT-153 P-10: tocar un chip rápido lo activa, tocar
  /// otro lo sustituye y tocar el activo lo retira
  /// (selección única). Al activarse, la fila se desplaza
  /// hasta hacerlo visible.
  void _tocarChipRapido(String clave) {
    setState(() => _chipRapido = _chipRapido == clave ? null : clave);
    if (_chipRapido == clave) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _keysChipsRapidos[clave]?.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(ctx,
              alignment: 0.5, duration: AppMovimiento.desplazamientoChip);
        }
      });
    }
  }

  /// ACT-153 P-10: un chip rápido — etiqueta 13 y contador
  /// en metadato dentro del mismo chip; sin seleccionar,
  /// superficie de tarjeta y texto secundario; seleccionado,
  /// fondo/contorno de marca (naranja) y texto semibold en
  /// color principal.
  Widget _widgetChipRapido(String clave, String etiqueta, int n) {
    final sel = _chipRapido == clave;
    final key = _keysChipsRapidos.putIfAbsent(clave, () => GlobalKey());
    return SizedBox(
      key: key,
      height: 32,
      child: Material(
        color: sel
            ? AppColores.naranja.withValues(alpha: 0.14)
            : AppColores.superficie(context),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadio.sm),
          side: BorderSide(
              color: sel ? AppColores.naranja : AppColores.borde(context)),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadio.sm),
          onTap: () => _tocarChipRapido(clave),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(etiqueta,
                    style: AppTexto.secundario.copyWith(
                        color: sel
                            ? AppColores.texto(context)
                            : AppColores.textoSecundario(context),
                        fontWeight:
                            sel ? FontWeight.w600 : FontWeight.w400)),
                const SizedBox(width: 6),
                Text('$n',
                    style: AppTexto.metadato.copyWith(
                        color: AppColores.textoSecundario(context))),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// ACT-153 P-10: la fila de chips — rápidos primero (con
  /// su contador sobre [base], el conjunto ANTES del chip)
  /// y a continuación los InputChip removibles de la hoja.
  /// Alto 36 dp; si no vive ningún rápido ni ningún
  /// criterio de hoja, la fila NO existe (no se reserva
  /// franja vacía).
  Widget _filaChips(List<Map<String, dynamic>> base) {
    final rapidos = <Widget>[];
    void rapido(String clave, String etiqueta,
        bool Function(Map<String, dynamic>) cuenta) {
      final n = base.where(cuenta).length;
      // Un rápido en cero y no seleccionado no aparece;
      // el seleccionado se queda aunque caiga a cero.
      if (n == 0 && _chipRapido != clave) return;
      rapidos.add(_widgetChipRapido(clave, etiqueta, n));
    }

    rapido('fiados', 'Fiados', esFiadoChipActividad);
    rapido('transferencias', 'Transferencias',
        esTransferenciaChipActividad);
    rapido('problema', 'Con problema al subir',
        conProblemaDeSubidaActividad);
    final secundarios = _chipsSecundariosActivos();
    if (rapidos.isEmpty && secundarios.isEmpty) {
      return const SizedBox.shrink();
    }
    return SizedBox(
      height: 36,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: SingleChildScrollView(
          controller: _scrollChipsRapidos,
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final c in rapidos) ...[
                c,
                const SizedBox(width: 8),
              ],
              for (final c in secundarios) ...[
                c,
                const SizedBox(width: 8),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// v1.3.5 (Fase 1, B1): bottom sheet con los filtros secundarios:
  /// tipo de operación, fecha completa, entrenador y agrupamiento.
  /// v1.3.5 (Fase 1, B1): abre la hoja de filtros
  /// secundarios. 1.30 (Oleada 7, clase B): la hoja es un
  /// StatefulWidget dueño de sus controladores de monto
  /// (_HojaFiltrosActividad); aquí solo se le pasan los
  /// valores vigentes y los contactos con la pantalla
  /// (guardados) y se aplica el resultado al volver.
  Future<void> _abrirPanelFiltros() async {
    final r = await showModalBottomSheet<_FiltrosActividad>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadio.xl)),
      ),
      builder: (ctx) => _HojaFiltrosActividad(
        tipo: _filtro,
        fecha: _filtroFecha,
        actor: _filtroActor,
        agrupar: _agruparPor,
        monto: _filtroMonto,
        montoMin: _montoMin,
        montoMax: _montoMax,
        rangoIni: _rangoIni,
        rangoFin: _rangoFin,
        actores: _actores,
        guardados: _guardados,
        alAplicarGuardado: _aplicarGuardado,
        alBorrarGuardado: (g) async {
          // 20×20 T3 · S01-166: la baja sale de la UI al
          // instante, pero si persistir FALLA el guardado
          // se RESTAURA y se avisa — antes desaparecía de
          // pantalla sin estar borrado (sin rollback).
          final idx = _guardados
              .indexWhere((x) => x['nombre'] == g['nombre']);
          final quitado = idx >= 0 ? _guardados[idx] : null;
          setState(() =>
              _guardados.removeWhere((x) => x['nombre'] == g['nombre']));
          try {
            await _persistirGuardados();
          } catch (e) {
            AppLog.error('ui', 'actividad_borrar_guardado_fallo',
                d: '$e');
            if (!mounted) return;
            setState(() {
              if (quitado != null &&
                  !_guardados
                      .any((x) => x['nombre'] == g['nombre'])) {
                _guardados.insert(
                    idx.clamp(0, _guardados.length), quitado);
              }
            });
            mostrarSnack(context,
                'No se pudo borrar el filtro guardado: se restauró.',
                significado: SignificadoChip.error);
          }
        },
        alGuardarActuales: _guardarFiltroActual,
        tasaDisponible: _tasaUsd > 1.0,
        // 1.50 (B4d-05): conteo en vivo de la hoja.
        contarCon: _contarConFiltros,
      ),
    );
    if (r == null || !mounted) return;
    setState(() {
      _filtro = r.tipo;
      _filtroFecha = r.fecha;
      _filtroActor = r.actor;
      _agruparPor = r.agrupar;
      _rangoIni = r.rangoIni;
      _rangoFin = r.rangoFin;
      _filtroMonto = r.monto;
      _montoMin = r.montoMin;
      _montoMax = r.montoMax;
    });
  }

  /// ACT-IMPL-1: nombre de la ventana activa (la que gobierna
  /// lista y totales, con su nombre puesto).
  String get _etiquetaVentana {
    switch (_filtroFecha) {
      case 'hoy':
        return 'Hoy';
      case 'ayer':
        return 'Ayer';
      case '7dias':
        return '7 días';
      case 'mes':
        return 'Este mes';
      case 'rango':
        if (_rangoIni != null && _rangoFin != null) {
          return '${fmtFecha(_isoDia(_rangoIni!))}–'
              '${fmtFecha(_isoDia(_rangoFin!))}';
        }
        return 'Rango';
      default:
        return 'Últimas 500';
    }
  }

  /// ACT-IMPL-15: nombre corto de la ventana para la fila
  /// única de la variante embebida.
  String get _etiquetaVentanaCorta {
    switch (_filtroFecha) {
      case 'hoy':
        return 'Hoy';
      case 'ayer':
        return 'Ayer';
      case '7dias':
        return '7 días';
      case 'mes':
        return 'Mes';
      case 'rango':
        return 'Rango';
      default:
        // 1.50 (B4d-04): en la fila embebida de 60 dp el
        // periodo corto va a secas («500»): el ámbito lo
        // dice el aviso de alcance bajo el buscador
        // (B4d-03). Sustituye al «Últ. 500» de F2F-07 en
        // esta variante corta.
        return '500';
    }
  }

  /// El campo de búsqueda (el de siempre, extraído para
  /// componer las cabeceras de ACT-IMPL-1/5/15).
  /// 1.50 (B4d-03): hueco FIJO del aviso de alcance bajo el
  /// buscador — la línea existe siempre (con su alto) para
  /// que la cabecera no salte al empezar a buscar, y la
  /// embebida la enseña igual que la completa.
  Widget _avisoAlcanceBusqueda() {
    return SizedBox(
      key: const ValueKey('actividad-aviso-alcance'),
      height: 18,
      child: _busqueda.isNotEmpty
          ? Text(
              _feedRecortado
                  ? 'en las últimas 500 acciones'
                  : 'en toda la actividad cargada',
              style: AppTexto.metadato.copyWith(
                  color: AppColores.textoSecundario(context)),
            )
          : null,
    );
  }

  Widget _campoBusqueda() {
    return TextField(
      controller: _busquedaCtrl,
      decoration: InputDecoration(
        // 1.50 (B4d-03): hint DINÁMICO — con el feed
        // recortado, el propio campo dice su ámbito.
        hintText: _feedRecortado
            ? 'Buscar en las últimas 500 acciones…'
            : 'Buscar por cliente, suplemento…',
        prefixIcon: const Icon(Icons.search_rounded),
        // 1.50 (B4d-04): la × depende del CONTROLADOR, no
        // de _busqueda (que llega tras el debounce de
        // 180 ms): aparece en la primera tecla.
        suffixIcon: ValueListenableBuilder<TextEditingValue>(
          valueListenable: _busquedaCtrl,
          builder: (context, valor, _) => valor.text.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.clear_rounded),
                  onPressed: () {
                    _busquedaDebounce?.cancel();
                    _busquedaCtrl.clear();
                    setState(() => _busqueda = '');
                  },
                )
              : const SizedBox.shrink(),
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadio.md),
        ),
        contentPadding: const EdgeInsets.symmetric(
            horizontal: AppEspacio.md, vertical: AppEspacio.sm),
      ),
      onChanged: (v) {
        // Debounce 3ª-O2: el filtro se aplica a los
        // 180 ms de pausa, no por tecla.
        _busquedaDebounce?.cancel();
        _busquedaDebounce = Timer(const Duration(milliseconds: 180), () {
          if (mounted) setState(() => _busqueda = v);
        });
      },
    );
  }

  /// ACT-IMPL-1: botón de filtros de 48×48 con la cuenta de
  /// secundarios activos como insignia (suelo táctil 48 dp).
  Widget _botonFiltrosIcono() {
    final n = _filtrosSecundariosActivos;
    return IconButton(
      iconSize: 24,
      padding: const EdgeInsets.all(12),
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      tooltip: n > 0 ? 'Filtros ($n activos)' : 'Filtros',
      icon: Badge(
        isLabelVisible: n > 0,
        label: Text('$n'),
        child: const Icon(IconosCasa.filtros),
      ),
      onPressed: _abrirPanelFiltros,
    );
  }

  /// ACT-IMPL-1: el total cobrado de la ventana activa,
  /// tocable (abre la hoja Resumen). Sin permiso de cifras
  /// no se pinta nada.
  Widget _bloqueTotal(List<Map<String, dynamic>> filtrados) {
    if (!_puedeVerCifras()) return const SizedBox.shrink();
    final kpi = _kpi(filtrados);
    final totalCup = kpi.$2.values.fold(0.0, (s, v) => s + v);
    final totalTxt = montoTxtActividad(totalCup, kpi.$4);
    // F2F-07 (103-04): el total se lee TOCABLE: diana de
    // 48 dp y chevron (antes InkWell con 4 dp de padding
    // vertical, sin mínimo ni señal, menos accionable que
    // el botón de periodo de al lado).
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadio.md),
      onTap: () => _abrirResumen(filtrados),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: AppEspacio.sm, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Total cobrado',
                      style: AppTexto.metadato.copyWith(
                          color: AppColores.textoSecundario(context))),
                  // F2F-04 (103-02): cargando o sin cobros en
                  // el filtro, esto no es «0 CUP».
                  // 1.50 (B4d-12): el verde es solo para
                  // DINERO REAL — «Cargando…» y «Sin cobros»
                  // van en neutro, no en éxito.
                  Text(
                      totalTxt.isEmpty
                          ? (_cargando ? 'Cargando…' : 'Sin cobros')
                          : totalTxt,
                      style: AppTexto.cifraFila.copyWith(
                          color: totalTxt.isEmpty
                              ? AppColores.textoSecundario(context)
                              : AppColores.exito)),
                ],
              ),
              const SizedBox(width: 2),
              Icon(Icons.chevron_right_rounded,
                  size: 18, color: AppColores.textoSecundario(context)),
            ],
          ),
        ),
      ),
    );
  }

  /// ACT-IMPL-1: botón del periodo con el nombre de la
  /// ventana; un toque abre la hoja de Periodo.
  Widget _botonPeriodo({bool corto = false}) {
    // 1.50 (B4d-04): la variante corta va SIN icono (la fila
    // embebida de 60 dp no da para icono + texto + filtros).
    if (corto) {
      return OutlinedButton(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(
              horizontal: AppEspacio.md, vertical: AppEspacio.sm),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadio.lg),
          ),
        ),
        onPressed: _abrirHojaPeriodo,
        child: Text(_etiquetaVentanaCorta, style: AppTexto.metadato),
      );
    }
    return OutlinedButton.icon(
      icon: const Icon(Icons.expand_more_rounded, size: 18),
      label: Text(_etiquetaVentana,
          style: AppTexto.metadato),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(
            horizontal: AppEspacio.md, vertical: AppEspacio.sm),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadio.lg),
        ),
      ),
      onPressed: _abrirHojaPeriodo,
    );
  }

  /// ACT-IMPL-1: hoja de Periodo — un toque aplica y cierra,
  /// sin botón de aplicar y sin persistir nada; arranca con
  /// la ventana vigente marcada (por defecto «Últimas 500»).
  Future<void> _abrirHojaPeriodo() async {
    const opciones = <(String, String)>[
      ('todo', 'Últimas 500'),
      ('hoy', 'Hoy'),
      ('ayer', 'Ayer'),
      ('7dias', '7 días'),
      ('mes', 'Este mes'),
      ('rango', 'Rango de fechas…'),
    ];
    final sel = await showModalBottomSheet<String>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadio.xl)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Text('Periodo', style: AppTexto.titulo),
            ),
            for (final (valor, etiqueta) in opciones)
              ListTile(
                title: Text(etiqueta),
                trailing: _filtroFecha == valor
                    ? const Icon(Icons.check_rounded, color: AppColores.naranja)
                    : null,
                onTap: () => Navigator.of(ctx).pop(valor),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (sel == null || !mounted) return;
    if (sel != 'rango') {
      setState(() => _filtroFecha = sel);
      return;
    }
    // Rango: dos selectores de fecha, como en la hoja de
    // filtros; cancelar cualquiera deja la ventana como está.
    final ini = await showDatePicker(
      context: context,
      initialDate: _rangoIni ?? ahoraHabana(),
      firstDate: DateTime(2020),
      lastDate: ahoraHabana(),
      helpText: 'Fecha inicial',
    );
    if (ini == null || !mounted) return;
    final fin = await showDatePicker(
      context: context,
      // A10-20·c: inicial clampada a firstDate (= ini).
      initialDate: fechaInicialPickerFin(ini, _rangoFin, ahoraHabana()),
      firstDate: ini,
      lastDate: ahoraHabana(),
      helpText: 'Fecha final',
    );
    if (fin == null || !mounted) return;
    setState(() {
      _filtroFecha = 'rango';
      _rangoIni = ini;
      _rangoFin = fin;
    });
  }

  /// ACT-IMPL-1: hoja Resumen (85 % de la pantalla) con los
  /// totales DE LA VENTANA (feed + cola ya fusionados y
  /// filtrados), los pendientes de subir por separado, la
  /// comparativa con su guarda honesta y la gráfica
  /// declarada global.
  Future<void> _abrirResumen(List<Map<String, dynamic>> filtrados) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadio.xl)),
      ),
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(ctx).height * 0.85,
          child: SingleChildScrollView(
            // ACT-153 P-08: el padding de la hoja es 16.
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: _contenidoResumen(filtrados),
          ),
        ),
      ),
    );
  }

  /// ACT-153 P-08: una fila de desglose del Resumen —
  /// etiqueta a la izquierda y cifra a la derecha (la
  /// moneda principal en cifraFila; la segunda, debajo en
  /// secundario 13, sin convertir). [cifraSecundaria]
  /// pinta la cifra principal también en secundario (el
  /// fiado: no es dinero cobrado).
  Widget _filaDesgloseResumen(String nombre, double cup, double usd,
      {required bool conMas, bool cifraSecundaria = false}) {
    final signo = conMas ? '+' : '';
    final colorCifra =
        cifraSecundaria ? AppColores.textoSecundario(context) : null;
    final principal = cup > 0
        ? '$signo${fmtMonto(cup)} CUP'
        : '$signo${fmtMonto(usd)} USD';
    final secundaria = (cup > 0 && usd > 0)
        ? '$signo${fmtMonto(usd)} USD'
        : '';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(nombre, style: AppTexto.cuerpo)),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(principal,
                  style: AppTexto.cifraFila.copyWith(color: colorCifra)),
              if (secundaria.isNotEmpty)
                Text(secundaria,
                    style: AppTexto.secundario.copyWith(
                        color: AppColores.textoSecundario(context))),
            ],
          ),
        ],
      ),
    );
  }

  Widget _contenidoResumen(List<Map<String, dynamic>> filtrados) {
    final kpi = _kpi(filtrados);
    final porCat = kpi.$2;
    final porCatUsd = kpi.$3;
    final usd = kpi.$4;
    final totalCup = porCat.values.fold(0.0, (s, v) => s + v);
    final pendientes = filtrados.where((a) => a['_en_cola'] == true).length;
    // ACT-153 P-08: «con problema» con la noción de P-09
    // (error + a revisar + rechazadas en cola).
    final conProblema =
        filtrados.where(conProblemaDeSubidaActividad).length;
    // Por categoría (las líneas de hoy: solo > 0, mismo
    // orden, Inscripciones plegada en Mensualidades).
    final cats = <(String, double, double)>[];
    void lineaCat(String clave, String nombre) {
      // 20×20 T2 · S01-189: la categoría puede no venir
      // en el mapa (sin movimiento): vale cero.
      final c = porCat[clave] ?? 0;
      final u = porCatUsd[clave] ?? 0;
      if (c > 0 || u > 0) cats.add((nombre, c, u));
    }

    lineaCat('mensualidades', 'Mensualidades');
    lineaCat('diarios', 'Diarios');
    lineaCat('suplementos', 'Suplementos');
    lineaCat('servicios', 'Servicios');
    // ACT-153 P-08: Por método — la MISMA función del
    // desglose de la cabecera (P-07), en el orden fijo
    // Efectivo · Transferencia · Fiado; la fila en cero
    // no aparece.
    final dm = desgloseMetodoActividad(filtrados);
    final metodos = <(String, double, double, bool)>[
      ('Efectivo', dm.efectivo.$1, dm.efectivo.$2, true),
      ('Transferencia', dm.transferencia.$1, dm.transferencia.$2, true),
      ('Fiado', dm.fiado.$1, dm.fiado.$2, false),
    ].where((m) => m.$2 > 0 || m.$3 > 0).toList();
    // Comparativa con guarda de cobertura. ACT-153 A-06:
    // la guarda vieja solo saltaba si el periodo anterior
    // quedaba ENTERO fuera; si el historial cubre el
    // periodo actual y solo PARTE del anterior, salía un
    // porcentaje inventado. Ahora la frontera es el día
    // más viejo DEL FEED: si el inicio del periodo
    // anterior es anterior a ese dato, la cobertura es
    // parcial y se dice, sin porcentaje.
    Widget? comp;
    final ant = _rangoAnterior();
    if (ant != null) {
      final previo = _totalEnRango(_items, ant.$1, ant.$2);
      final iniAnt = DateTime(ant.$1.year, ant.$1.month, ant.$1.day);
      final viejo = DateTime.tryParse(_diaMasViejoFeed);
      var fuera = false;
      var parcial = false;
      if (viejo != null) {
        parcial = viejo.isAfter(iniAnt);
        fuera = viejo.isAfter(DateTime(ant.$2.year, ant.$2.month,
            ant.$2.day, 23, 59, 59));
      } else if (previo <= 0 && _items.isNotEmpty) {
        // Sin frontera de feed conocida, la guarda
        // histórica (el ítem más viejo contra el fin del
        // periodo anterior).
        final masViejo =
            instanteComparableActividad('${_items.last['ts'] ?? ''}');
        final finAnt = DateTime.utc(ant.$2.year, ant.$2.month, ant.$2.day,
            ant.$2.hour, ant.$2.minute, ant.$2.second);
        fuera = masViejo.isAfter(finAnt);
      }
      if (fuera || parcial) {
        comp = Text(
          fuera
              ? 'El periodo anterior cae fuera del historial '
                  'rápido: no hay datos para comparar.'
              : 'El periodo anterior solo está cubierto en '
                  'parte por el historial rápido: no hay '
                  'datos completos para comparar.',
          style: AppTexto.secundario
              .copyWith(color: AppColores.textoSecundario(context)),
        );
      } else if (previo <= 0) {
        // F2F-06 (102-12): sin base no se pinta comparativa.
        comp = null;
      } else {
        final actualCup = totalCup + (_tasaUsd > 1.0 ? usd * _tasaUsd : 0);
        final hayFiltros = _filtro != 'todo' ||
            _filtroActor != 'todos' ||
            _busqueda.trim().isNotEmpty ||
            _filtroMonto != 'todo' ||
            // F2F-04 (103-17): la ruta también filtra el total
            // que se compara contra el global anterior.
            _rutaFiltroActivo;
        final r = textoComparativa(
            actualCup, previo, hayFiltros ? '${ant.$3} (global)' : ant.$3);
        // ACT-153 P-08: la comparativa es una línea
        // discreta en secundario — bajar NO es un error
        // (el texto y su flecha no cambian: textoComparativa
        // es compartida y no se toca, matiz M-7).
        comp = Text(r.$1,
            style: AppTexto.secundario
                .copyWith(color: AppColores.textoSecundario(context)));
      }
    }
    final haySerie = _serie.length >= 7 &&
        _serie.any((d) => ((d['total'] as num?)?.toInt() ?? 0) > 0);
    final estiloSecundario13 = AppTexto.secundario
        .copyWith(color: AppColores.textoSecundario(context));
    final desdeTxt = segmentoDesdeActividad(
        _diaMasViejoFeed, ahoraHabana().year);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Center(
          child: Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: AppColores.borde(context),
              borderRadius: BorderRadius.circular(AppRadio.sm),
            ),
          ),
        ),
        const SizedBox(height: 12),
        // F2F-04 (103-17): el título decía «· ventana» pero
        // el total sale de los FILTRADOS: si hay filtros (o
        // ruta) activos, el título lo declara.
        Text(
            'Resumen · $_etiquetaVentana'
            '${(_filtro != 'todo' || _filtroActor != 'todos' || _filtroMonto != 'todo' || _busqueda.trim().isNotEmpty || _rutaFiltroActivo) ? ' · con los filtros actuales' : ''}',
            style: AppTexto.titulo),
        // ACT-153 P-08: la COBERTURA va PRIMERO (la nota
        // vieja al final del bloque desaparece: no se
        // duplica). Solo si el feed está recortado.
        if (_feedRecortado && _items.isNotEmpty && desdeTxt.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('Datos locales desde el $desdeTxt',
              style: estiloSecundario13),
        ],
        const SizedBox(height: AppEspacio.xl),
        // Conteo: los segmentos en cero se omiten; «con
        // problema» va en semibold error cuando es > 0.
        Text.rich(
          TextSpan(
            style: estiloSecundario13,
            children: [
              TextSpan(text: '${kpi.$1} acciones'),
              if (pendientes > 0)
                TextSpan(text: ' · $pendientes pendientes de subir'),
              if (conProblema > 0)
                TextSpan(
                  text: ' · $conProblema con problema',
                  style: const TextStyle(
                      color: AppColores.error,
                      fontWeight: FontWeight.w600),
                ),
            ],
          ),
        ),
        const SizedBox(height: AppEspacio.xl),
        // El Total cobrado, PROTAGONISTA: rótulo discreto
        // y la cifra en metrica 22 en verde; la segunda
        // moneda debajo en cifraFila 14. «Sin cobros» en
        // neutro, como hoy (F2F-04: nada de «0 CUP»).
        Text('Total cobrado', style: estiloSecundario13),
        const SizedBox(height: 2),
        if (totalCup <= 0 && usd <= 0)
          Text('Sin cobros',
              style: AppTexto.metrica.copyWith(
                  color: AppColores.textoSecundario(context)))
        else ...[
          Text(
              totalCup > 0
                  ? '+${fmtMonto(totalCup)} CUP'
                  : '+${fmtMonto(usd)} USD',
              style: AppTexto.metrica.copyWith(color: AppColores.exito)),
          if (totalCup > 0 && usd > 0)
            Text('+${fmtMonto(usd)} USD',
                style: AppTexto.cifraFila
                    .copyWith(color: AppColores.exito)),
        ],
        if (comp != null) ...[
          const SizedBox(height: 8),
          comp,
        ],
        // Por método ANTES que Por categoría (P-08).
        if (metodos.isNotEmpty) ...[
          const SizedBox(height: AppEspacio.xl),
          Text('Por método',
              style: AppTexto.subtitulo
                  .copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          for (final m in metodos)
            _filaDesgloseResumen(m.$1, m.$2, m.$3,
                conMas: m.$4, cifraSecundaria: !m.$4),
        ],
        if (cats.isNotEmpty) ...[
          const SizedBox(height: AppEspacio.xl),
          Text('Por categoría',
              style: AppTexto.subtitulo
                  .copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          for (final c in cats)
            _filaDesgloseResumen(c.$1, c.$2, c.$3, conMas: false),
        ],
        // El Ritmo, al final y subordinado, como hoy.
        if (haySerie) ...[
          const Divider(height: 24),
          Text(
            'Ritmo del gym · últimos 30 días · todas las '
            'acciones del servidor, sin filtros',
            style: estiloSecundario13,
          ),
          const SizedBox(height: 8),
          GraficoBarrasDiarias(datos: _serie, altura: 56),
        ],
      ],
    );
  }

  /// ACT-IMPL-5: barra de la vista honesta del entrenador
  /// cuando hay registros esperando conexión.
  Widget _barraPendientesEntrenador() {
    final enCola = _items.where((a) => a['_en_cola'] == true).toList();
    final n = enCola.length;
    if (n == 0) return const SizedBox.shrink();
    // F2F-05 (residuo de 103-06): la barra cuenta y nombra el
    // estado REAL con las mismas palabras de la fila
    // (_indicadorEstadoCola): esperando conexión no es lo
    // mismo que en error ni que a revisar, y antes todo se
    // contaba como «esperando conexión».
    final nError =
        enCola.where((a) => '${a['_estado_op'] ?? ''}' == 'error').length;
    final nRevision = enCola
        .where((a) => '${a['_estado_op'] ?? ''}' == 'necesita_revision')
        .length;
    // 1.54 (H4): las rechazadas cuentan en su propia parte;
    // sin esto caían en «esperando conexión».
    final nRechazadas = enCola
        .where((a) => '${a['_estado_op'] ?? ''}' == 'rechazada')
        .length;
    final nEsperando = n - nError - nRevision - nRechazadas;
    final textoBarra = textoBarraPendientesEntrenador(
      esperando: nEsperando,
      error: nError,
      revision: nRevision,
      rechazadas: nRechazadas,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppEspacio.lg, 4, AppEspacio.lg, 4),
      child: Tarjeta(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            const Icon(Icons.cloud_upload_rounded,
                size: 20, color: AppColores.alerta),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                textoBarra,
                style: AppTexto.cuerpo,
              ),
            ),
            TextButton(
              onPressed: _cargando || _subiendoAhora ? null : _sincronizar,
              child: _subiendoAhora
                  ? const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 8),
                        Text('Subiendo…'),
                      ],
                    )
                  : const Text('Subir ahora'),
            ),
          ],
        ),
      ),
    );
  }

  /// ACT-IMPL-1/5/15: la cabecera según el modo. Con feed:
  /// dos filas (buscador + filtros; periodo + total) que
  /// suman 116 dp en visita limpia, más la fila condicional
  /// de chips secundarios solo cuando los hay. Embebida: una
  /// sola fila de 60 dp (buscador, periodo corto, filtros) y
  /// la cinta del total va dentro del scroll. Sin feed
  /// (entrenador): solo la barra de pendientes — sin
  /// buscador global, ni periodo, ni resumen, ni filtros.
  Widget _cabecera(List<Map<String, dynamic>> filtrados,
      {required List<Map<String, dynamic>> base}) {
    if (_sinFeed) {
      // ACT-IMPL-5 (§4): sin buscador global, sin filtros,
      // sin periodo ni resumen: solo la barra de pendientes.
      // 1.50 (B4d-13): buscador LOCAL sobre los pendientes
      // del propio entrenador — filtra SOLO sus filas en
      // cola (las que esta pantalla ya cargó, sin servidor
      // y sin tocar el feed global, que sigue sin buscador
      // para él). El filtro de texto de _filtrados ya
      // operaba sobre sus ítems; faltaba el campo.
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _barraPendientesEntrenador(),
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppEspacio.lg, 4, AppEspacio.lg, 4),
            child: _campoBusqueda(),
          ),
        ],
      );
    }
    if (widget.embebida) {
      // F2F-04 (103-03): la embebida enseña los MISMOS chips
      // de filtros activos que la completa (antes se perdían
      // y el total de su cinta no se podía explicar).
      // ACT-153 P-10: la fila unificada (rápidos + hoja).
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 60,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: AppEspacio.lg, vertical: 6),
              child: Row(
                children: [
                  Expanded(child: _campoBusqueda()),
                  const SizedBox(width: 8),
                  _botonPeriodo(corto: true),
                  _botonFiltrosIcono(),
                ],
              ),
            ),
          ),
          // 1.50 (B4d-03): la embebida también enseña el
          // aviso de alcance, en su hueco fijo.
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppEspacio.lg, 0, AppEspacio.lg, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: _avisoAlcanceBusqueda(),
            ),
          ),
          _filaChips(base),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding:
              const EdgeInsets.fromLTRB(AppEspacio.lg, 8, AppEspacio.lg, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _campoBusqueda(),
                    // M3 (recortada): con texto en el buscador,
                    // su ámbito se dice — con la verdad de
                    // ESTA carga. 1.50 (B4d-03): en hueco fijo
                    // (la cabecera ya no salta al teclear).
                    _avisoAlcanceBusqueda(),
                  ],
                ),
              ),
              _botonFiltrosIcono(),
            ],
          ),
        ),
        Padding(
          padding:
              const EdgeInsets.fromLTRB(AppEspacio.lg, 2, AppEspacio.lg, 0),
          child: Row(
            children: [
              _botonPeriodo(),
              const Spacer(),
              _bloqueTotal(filtrados),
            ],
          ),
        ),
        // ACT-153 P-10: la fila unificada (rápidos + hoja).
        _filaChips(base),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    // ACT-153 P-10: la base se calcula UNA vez por build:
    // alimenta la lista (con el chip rápido aplicado) y
    // los contadores de la fila de chips (sin él).
    final base = _filtradosBase;
    final filtrados = _chipRapido == null
        ? base
        : base
            .where((a) => pasaChipRapidoActividad(a, _chipRapido))
            .toList();
    // v1.2.1: agrupar por día o por entrenador.
    final grupos = _agruparPor == 'dia'
        ? _agruparPorDia(filtrados)
        : _agruparPorEntrenador(filtrados);
    // ACT-IMPL-6: la cabecera de grupo crece con la escala
    // de texto del sistema (a 1,45 ya no recorta el rótulo).
    final escala = MediaQuery.textScalerOf(context).scale(1);
    final alturaCabeceraGrupo = (40 * escala).clamp(40.0, 68.0);
    return Scaffold(
      appBar: widget.embebida
          ? null
          : appBarIron(
              // ACT-IMPL-5: la vista honesta del entrenador se
              // titula por lo que es.
              _sinFeed ? 'Mis pendientes de subir' : 'Actividad reciente',
              acciones: [
                IconButton(
                  // 1.36 H-C3 (136-1004, GF-038): durante la
                  // carga, el refresco se deshabilita y muestra
                  // el giro en curso.
                  icon: _cargando
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded),
                  tooltip: 'Actualizar',
                  // ACT-IMPL-7 (E4): «Actualizar» ACTUALIZA —
                  // sincroniza y después relee, como el botón del
                  // estado vacío (antes solo releía la caché).
                  onPressed: _cargando ? null : _sincronizar,
                ),
              ],
            ),
      body: Column(
        children: [
          // ACT-IMPL-1/5/15: la cabecera compacta (116 dp en
          // visita limpia con feed; 60 dp embebida; buscador
          // + barra de pendientes en la vista del entrenador).
          // La serie, el desglose y la nota de corte viven en
          // la hoja Resumen; el pie de lista marca el fin del
          // historial rápido.
          _cabecera(filtrados, base: base),
          // 1.45 (Avisos P-5): el filtro de ruta se VE y se
          // puede quitar — llegar desde la notificación no
          // esconde el resto de la actividad para siempre.
          if (_rutaFiltroActivo)
            Padding(
              padding:
                  const EdgeInsets.fromLTRB(AppEspacio.lg, 0, AppEspacio.lg, 8),
              child: AvisoEstado(
                tipo: TipoAviso.info,
                texto: widget.autorSistemaFiltro
                    ? 'Mostrando la actividad sin autor desde tu última visita'
                    : 'Mostrando la actividad de '
                        '${_rutaAutorNombre ?? 'este entrenador'} '
                        'desde tu última visita',
                acciones: [
                  TextButton(
                    onPressed: () => setState(() => _rutaFiltroActivo = false),
                    child: const Text('Quitar filtro'),
                  ),
                ],
              ),
            ),
          // A10-22·c: filtro de ruta SIN RESOLVER — aviso
          // explícito sobre la lista y elección del
          // usuario (ver todo o reintentar), nunca un
          // vacío silencioso.
          if (_rutaFiltroActivo && _rutaSinResolver)
            Padding(
              padding:
                  const EdgeInsets.fromLTRB(AppEspacio.lg, 0, AppEspacio.lg, 8),
              child: AvisoEstado(
                tipo: TipoAviso.aviso,
                texto: 'No se pudo resolver el autor de este aviso',
                detalle: 'El filtro por autor puede estar '
                    'dejando la lista vacía. Puedes ver toda '
                    'la actividad o reintentar la resolución.',
                acciones: [
                  TextButton(
                    onPressed: () => setState(() {
                      _rutaFiltroActivo = false;
                      _rutaSinResolver = false;
                    }),
                    child: const Text('Ver todo'),
                  ),
                  TextButton(
                    onPressed: () => unawaited(_resolverRutaAutor()),
                    child: const Text('Reintentar'),
                  ),
                ],
              ),
            ),
          // F02-z02_sync_2-3: con ítems en caché, un fallo de
          // recarga NO puede presentarse como contenido
          // corriente: aviso no bloqueante sobre la lista
          // (que sigue visible, en estado 'contenido') con
          // su Reintentar.
          if (_errorCarga != null && _items.isNotEmpty)
            Padding(
              padding:
                  const EdgeInsets.fromLTRB(AppEspacio.lg, 0, AppEspacio.lg, 8),
              child: AvisoEstado(
                tipo: TipoAviso.error,
                texto: 'No se pudo actualizar la actividad',
                detalle: _errorCarga,
                acciones: [
                  TextButton.icon(
                    onPressed: _cargar,
                    style: TextButton.styleFrom(foregroundColor: Colors.white),
                    icon: const Icon(Icons.refresh_rounded,
                        color: Colors.white, size: 18),
                    label: const Text('Reintentar'),
                  ),
                ],
              ),
            ),
          // 20×20 T3 · S01-140: el feed oculto por el
          // doble fallo de espejo se anuncia como lo
          // que es — no como un vacío cualquiera.
          if (_feedOcultoSinVerificar && _items.isEmpty)
            Padding(
              padding:
                  const EdgeInsets.fromLTRB(AppEspacio.lg, 0, AppEspacio.lg, 8),
              child: AvisoEstado(
                tipo: TipoAviso.error,
                texto: 'No se pudo verificar la actividad',
                detalle: 'El espejo de clientes no se pudo '
                    'leer dos veces seguidas: por seguridad '
                    'no se muestra el registro en esta carga.',
                acciones: [
                  TextButton.icon(
                    onPressed: _cargar,
                    style: TextButton.styleFrom(foregroundColor: Colors.white),
                    icon: const Icon(Icons.refresh_rounded,
                        color: Colors.white, size: 18),
                    label: const Text('Reintentar'),
                  ),
                ],
              ),
            ),
          Expanded(
            // 1.22 Diseño Bloque 1 (T7+T4): cruce entre
            // estados con key por TIPO de estado y esqueletos
            // en la carga inicial. Un refresco CON datos
            // mantiene 'contenido' (antes volvía al spinner y
            // se perdía el scroll).
            child: CruceEstados(
              // 1.50 (B4d-08): sincronizando sin ítems, el
              // estado es «en curso» (esqueleto), no el error
              // viejo; y el reintento del error SINCRONIZA
              // (_sincronizar), como el vacío y el tirón —
              // antes solo releía lo local.
              estado: (_cargando || _subiendoAhora) && _items.isEmpty
                  ? 'cargando'
                  // G08-2: el error es un estado propio,
                  // no el vacío.
                  : _errorCarga != null && _items.isEmpty
                      ? 'error'
                      : filtrados.isEmpty
                          ? 'vacio'
                          : 'contenido',
              child: (_cargando || _subiendoAhora) && _items.isEmpty
                  ? const SingleChildScrollView(
                      padding: EdgeInsets.all(AppEspacio.lg),
                      // ACT-153 P-12: esqueleto con la
                      // anatomía de la fila nueva (local a
                      // esta pantalla), no el genérico.
                      // 1.53 (cierre de cadena): el esqueleto
                      // va en scroll — sus 5 tarjetas miden
                      // ~390 dp y en el hueco de 386 del Centro
                      // de control a 800×600 desbordaba 4 px
                      // en el primer frame (G-G-04).
                      child: _EsqueletoActividad(),
                    )
                  : _errorCarga != null && _items.isEmpty
                      ? EstadoError(
                          titulo: 'No se pudo cargar la actividad',
                          detalle: _errorCarga,
                          onReintentar: _sincronizar,
                        )
                      : filtrados.isEmpty
                          // v1.3.5 (Fase 1, F1): distinguir "sin datos" de
                          // "filtros sin resultados".
                          ? (_items.isEmpty
                              // ACT-IMPL-5: el vacío del entrenador es
                              // una buena noticia con su nombre.
                              ? (_sinFeed
                                  // 1.50 (B4d-07): «Todo al día»
                                  // ya no ofrece «Sincronizar»:
                                  // sin nada pendiente era una
                                  // acción muerta.
                                  ? const EstadoVacio(
                                      icono: Icons.check_circle_outline_rounded,
                                      titulo: 'Todo al día',
                                      subtitulo: 'No tienes registros '
                                          'pendientes de subir.',
                                    )
                                  // 1.50 (B4d-07): la caché
                                  // ilegible tiene su PROPIA
                                  // rama — el título ya no dice
                                  // «Sin actividad» mientras el
                                  // subtítulo lo contradice.
                                  : _cacheIlegible
                                      ? EstadoVacio(
                                          icono: Icons.warning_amber_rounded,
                                          titulo:
                                              'No se pudo leer la actividad guardada',
                                          subtitulo: 'La copia local de '
                                              'la actividad no se pudo '
                                              'leer. Sincroniza para '
                                              'reconstruirla.',
                                          textoAccion: 'Sincronizar',
                                          onAccion: _sincronizar,
                                        )
                                      : EstadoVacio(
                                          icono: Icons.history_rounded,
                                          titulo: 'Sin actividad reciente',
                                          subtitulo:
                                              'Sincroniza para actualizar.',
                                          textoAccion: 'Sincronizar',
                                          // 1.39 (G11-12): el botón SINCRONIZA
                                          // de verdad (antes solo releía lo
                                          // local pese a su nombre).
                                          onAccion: _sincronizar,
                                        ))
                              // 1.50 (B4d-06): el vacío NOMBRA
                              // la causa — si hay búsqueda, la
                              // cita y su acción es borrarla;
                              // si no, nombra el periodo y la
                              // acción es limpiar los filtros.
                              // ACT-153 P-12: si la causa es el
                              // chip rápido (la base tiene
                              // filas y el chip las deja en
                              // cero), el vacío lo nombra y su
                              // acción retira el chip.
                              : EstadoVacio(
                                  icono: Icons.search_off_rounded,
                                  titulo: _vacioPorChip(base)
                                      ? 'Nada con estos filtros'
                                      : _busqueda.trim().isNotEmpty
                                          ? 'Sin resultados para '
                                              '«${_busqueda.trim()}»'
                                          : 'Sin resultados con estos filtros',
                                  subtitulo: _vacioPorChip(base)
                                      ? _textoVacioChip
                                      : _busqueda.trim().isNotEmpty
                                          ? 'Nada coincide en '
                                              '${_etiquetaVentana.toLowerCase()}. '
                                              'Borra la búsqueda o limpia '
                                              'los filtros.'
                                          : 'Nada coincide en '
                                              '${_etiquetaVentana.toLowerCase()}. '
                                              'Prueba con otros filtros o '
                                              'límpialos.',
                                  textoAccion: _vacioPorChip(base)
                                      ? 'Borrar filtros'
                                      : _busqueda.trim().isNotEmpty
                                          ? 'Borrar búsqueda'
                                          : 'Limpiar filtros',
                                  onAccion: _vacioPorChip(base)
                                      ? _retirarChipYLimpiar
                                      : _busqueda.trim().isNotEmpty
                                          ? _borrarBusqueda
                                          : _limpiarFiltros,
                                ))
                          : RefrescoIron(
                              // ACT-IMPL-7 (E4): el tirón también
                              // sincroniza antes de releer.
                              onRefresh: _sincronizar,
                              // v1.3.7 (Fase 2, A2): CustomScrollView con
                              // SliverPersistentHeader por grupo — el encabezado
                              // de fecha ("Hoy", "Ayer"…) queda fijo arriba
                              // mientras su grupo está visible.
                              child: CustomScrollView(
                                // ACT-153 P-11: el scroll
                                // cierra el panel abierto.
                                controller: _scrollLista,
                                slivers: [
                                  // ACT-IMPL-15: en la variante
                                  // embebida, la cinta del Resumen va
                                  // DENTRO del scroll como primer
                                  // sliver (la cabecera es una sola
                                  // fila de 60 dp).
                                  if (widget.embebida && !_sinFeed)
                                    SliverToBoxAdapter(
                                      child: Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                            AppEspacio.lg, 4, AppEspacio.lg, 0),
                                        child: Row(
                                          children: [
                                            // F2F-04 (103-03):
                                            // solo la ventana:
                                            // «Total cobrado» ya
                                            // lo rotula _bloqueTotal
                                            // (antes salía dos veces).
                                            Text(
                                              _etiquetaVentana,
                                              style: AppTexto.metadato,
                                            ),
                                            const Spacer(),
                                            _bloqueTotal(filtrados),
                                          ],
                                        ),
                                      ),
                                    ),
                                  for (final grupo in grupos) ...[
                                    SliverPersistentHeader(
                                      pinned: true,
                                      delegate: _EncabezadoFechaSticky(
                                        titulo: grupo.key,
                                        total: grupo.value.length,
                                        // ACT-IMPL-6: subtotal del
                                        // grupo (en la vista del
                                        // entrenador no se enseña:
                                        // su lista es de pendientes,
                                        // no de cobros).
                                        subtotal: _sinFeed
                                            ? ''
                                            : _subtotalGrupo(grupo.value),
                                        // ACT-153 P-07: el
                                        // desglose por método del
                                        // grupo y su altura por
                                        // la fórmula ampliada
                                        // ((40 + 16×líneas) ×
                                        // escala, sin tope que
                                        // recorte dinero).
                                        segmentos: _sinFeed
                                            ? const []
                                            : segmentosDesgloseActividad(
                                                grupo.value),
                                        altura: _sinFeed
                                            ? alturaCabeceraGrupo
                                            : _alturaCabeceraConDesglose(
                                                grupo.value,
                                                alturaCabeceraGrupo),
                                      ),
                                    ),
                                    SliverList(
                                      delegate: SliverChildBuilderDelegate(
                                        (ctx, i) =>
                                            _tarjetaActividad(grupo.value[i]),
                                        childCount: grupo.value.length,
                                      ),
                                    ),
                                  ],
                                  // ACT-IMPL-1 (M1): el pie de lista
                                  // marca el fin del historial rápido.
                                  if (_feedRecortado && !_sinFeed)
                                    SliverToBoxAdapter(
                                      child: Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                            AppEspacio.lg,
                                            12,
                                            AppEspacio.lg,
                                            20),
                                        child: Text(
                                          'Fin del historial rápido · '
                                          'últimas 500 acciones del '
                                          'servidor',
                                          textAlign: TextAlign.center,
                                          style: AppTexto.etiqueta.copyWith(
                                              color: AppColores.textoSecundario(
                                                  context)),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
            ),
          ),
        ],
      ),
    );
  }

  /// v1.3.7 (Fase 2, B4): Text con el término buscado resaltado.
  /// Sin término activo devuelve el Text idéntico al original
  /// (cero costo, render sin cambios).
  // 1.49 (A10-02·c): la consulta normalizada del resaltado se
  // calcula una vez por valor de _busqueda (antes: sinTildes
  // completo en CADA _textoResaltado, ×3 por tarjeta). Es
  // función pura del texto buscado: misma q, mismo resaltado.
  String? _qResaltadoFuente;
  String _qResaltadoCache = '';
  // ACT-153 R-04: los tokens del resaltado viajan con la
  // caché de la consulta (antes: split + RegExp nuevo en
  // CADA _textoResaltado, ×3 por tarjeta).
  List<String> _tokensResaltadoCache = const [];

  String get _qResaltado {
    if (_qResaltadoFuente != _busqueda) {
      _qResaltadoFuente = _busqueda;
      _qResaltadoCache = sinTildes(_busqueda.trim().toLowerCase());
      _tokensResaltadoCache = _qResaltadoCache.isEmpty
          ? const []
          : _qResaltadoCache
              .split(_reEspaciosActividad)
              .where((t) => t.isNotEmpty)
              .toList();
    }
    return _qResaltadoCache;
  }

  Widget _textoResaltado(String texto, TextStyle? estilo, int maxLines) {
    final q = _qResaltado;
    if (q.isEmpty) {
      return Text(texto,
          style: estilo, maxLines: maxLines, overflow: TextOverflow.ellipsis);
    }
    final norm = sinTildes(texto.toLowerCase());
    final spans = <TextSpan>[];
    var ini = 0;
    // 1.50 (B4d-12): resaltado MENTA en ambos temas (fuera
    // el naranja 0,35 en oscuro y el amarillo 0,7 en claro).
    final esOscuro = Theme.of(context).brightness == Brightness.dark;
    final fondo = AppColores.esmeralda
        .withValues(alpha: esOscuro ? 0.35 : 0.30);
    // 1.50 (B4d-02): resaltado MULTI-TOKEN — se enciende la
    // primera aparición de cualquiera de las palabras de la
    // consulta, una tras otra. ACT-153 R-04: los tokens son
    // los cacheados con la consulta, no un split por tarjeta.
    final tokens = _tokensResaltadoCache;
    while (true) {
      var idx = -1;
      var largo = 0;
      for (final t in tokens) {
        final i = norm.indexOf(t, ini);
        if (i >= 0 && (idx < 0 || i < idx)) {
          idx = i;
          largo = t.length;
        }
      }
      if (idx < 0) break;
      if (idx > ini) {
        spans.add(TextSpan(text: texto.substring(ini, idx)));
      }
      spans.add(TextSpan(
        text: texto.substring(idx, idx + largo),
        style: TextStyle(backgroundColor: fondo),
      ));
      ini = idx + largo;
    }
    if (ini < texto.length) {
      spans.add(TextSpan(text: texto.substring(ini)));
    }
    return Text.rich(
      TextSpan(children: spans, style: estilo),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
    );
  }

  /// v1.3.7 (Fase 2, A2): tarjeta unificada extraída del itemBuilder
  /// para reutilizarla en SliverList (sticky headers). Idéntica a Fase 1.
  Widget _tarjetaActividad(Map<String, dynamic> a) {
    final accion = '${a['accion'] ?? ''}';
    final cliId = _clienteIdDe(a);
    final color = _colorAccion(context, accion);
    final categoria = _categoriaDe(accion);
    // v1.3.5 (Fase 1, A3): tarjeta unificada.
    // Título: nombre del cliente o concepto.
    // PROHIBIDO repetir nombre/monto/hora.
    final nombreCli = cliId != null ? _nombres[cliId] : null;
    final titulo = nombreRealActividad(nombreCli) ??
        // ACT-IMPL-16: la inscripción en cola titula con
        // el nombre de su payload.
        (a['_nombre_op'] as String?) ??
        _tituloAccion(accion);
    final subtitulo = _subtituloNuevo(a, titulo);
    final fotoPath = cliId != null ? _fotos[cliId] : null;
    // Monto único (C2): solo a la derecha.
    // ACT-153 P-02: el importe se compone para TODO ítem
    // que trae dinero en el dato (como ya recompone el
    // detalle), no solo para los cobros: la anulación
    // enseña lo que deshace y el gasto lo que salió. El
    // VESTIDO (signo, color, tachado) lo decide
    // vestidoImporteActividad: el principio monetario.
    double badgeCup = 0, badgeUsd = 0;
    if (a['_en_cola'] == true) {
      badgeCup = (a['_monto_cup'] as num?)?.toDouble() ?? 0;
      badgeUsd = (a['_monto_usd'] as num?)?.toDouble() ?? 0;
      // AUD-ACT-152 A-08: la venta fiada en cola trae su
      // importe como dato informativo (_monto_fiado_*): la
      // insignia lo pinta con su marca «· fiado» (abajo,
      // esFiadoItem), SIN tocar _monto_* — el KPI y los
      // subtotales no lo suman: no es cobro.
      if (badgeCup <= 0 && badgeUsd <= 0 && _esFiado(a)) {
        badgeCup = (a['_monto_fiado_cup'] as num?)?.toDouble() ?? 0;
        badgeUsd = (a['_monto_fiado_usd'] as num?)?.toDouble() ?? 0;
      }
    } else {
      final m = _montosDe(a);
      badgeCup = m.$1;
      badgeUsd = m.$2;
    }
    final tieneMonto = badgeCup > 0 || badgeUsd > 0;
    // ACT-IMPL-2 (H5.4 i): una fila FIADA del servidor no se
    // pinta como cobrada (sin «+», sin verde de cobrado, con
    // su marca): la fila y el total cuentan la misma historia.
    // F2F-07: el fiado LOCAL se pinta fiado igual que el del
    // servidor (antes la condición lo eximía y salía cobrado).
    final esFiadoItem = _esFiado(a);
    final vestido = vestidoImporteActividad(a);
    // ACT-153 P-02: una línea por moneda, CUP primero, y
    // nunca se parte una cifra (antes las dos monedas iban
    // en un solo texto que se cortaba a 2 líneas).
    final signoMonto = switch (vestido) {
      VestidoImporte.cobrado => '+',
      VestidoImporte.gasto => '−',
      _ => '',
    };
    final lineasMonto = <String>[
      if (badgeCup > 0) '$signoMonto${fmtMonto(badgeCup)} CUP',
      if (badgeUsd > 0) '$signoMonto${fmtMonto(badgeUsd)} USD',
    ];
    // ACT-153 P-01: R2 — el método bajo el importe, siempre
    // nombrado en las operaciones de dinero (fuera de R1 el
    // sufijo «· fiado»: lo dice R2). El fiado manda y va en
    // alerta; sin método en el dato, un cobro se lee
    // Efectivo (defecto VISIBLE, no ausencia); en las
    // operaciones sin cobro, R2 solo aparece si el dato
    // trae método explícito; en la fila de anulación, nunca
    // (su método es el de la operación original).
    final esAnulacionFila = accion.toLowerCase().contains('anular_');
    var metodoR2 = '';
    if (esFiadoItem) {
      metodoR2 = 'Fiado';
    } else if (!esAnulacionFila) {
      final mItem = _metodoItem(a);
      if (mItem.isNotEmpty) {
        metodoR2 = mItem;
      } else if (tieneMonto &&
          (vestido == VestidoImporte.cobrado ||
              vestido == VestidoImporte.enCola ||
              vestido == VestidoImporte.gasto)) {
        metodoR2 = 'Efectivo';
      }
    }
    final colorMetodoR2 = switch (metodoR2) {
      'Fiado' => AppColores.alerta,
      'Transferencia' => AppColores.azulAgua,
      _ => AppColores.textoSecundario(context),
    };
    // La forma compacta «Transf.» solo cuando el ancho y la
    // escala la exigen (≤360 dp con texto ≥1,15).
    final metodoR2Pintado =
        (metodoR2 == 'Transferencia' &&
                MediaQuery.sizeOf(context).width <= 360 &&
                MediaQuery.textScalerOf(context).scale(1) >= 1.15)
            ? 'Transf.'
            : metodoR2;
    // v1.3.5 (Fase 1, C4): lookup O(1).
    final pendiente = _pendienteSync(a);
    // ACT-IMPL-18: la línea de detalle se calcula UNA vez
    // por fila (antes: dos llamadas por fila y dos más al
    // abrir el detalle).
    // ACT-153 P-04: el «pagado hasta» resuelto en la carga
    // ABRE la línea (primer segmento, sin línea nueva); el
    // detalle sigue detrás si queda algo. Sin derivación,
    // la línea es la de siempre.
    final segHasta = segmentoPagadoHastaActividad(
        '${a['_pagado_hasta'] ?? ''}', ahoraHabana().year);
    final lineaDetBase =
        lineaDetalleActividad('${a['detalle'] ?? ''}', titulo);
    final lineaDet = segHasta.isEmpty
        ? lineaDetBase
        : (lineaDetBase.isEmpty
            ? segHasta
            : '$segHasta · $lineaDetBase');
    // 1.50 (B4d-09, MATIZADA): la fila vive en una Tarjeta
    // (superficie de la casa) — antes era un InkWell suelto
    // sobre el fondo, sin superficie.
    final tarjeta = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Tarjeta(
        padding: EdgeInsets.zero,
        child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => _abrirDetalle(a),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _avatarActividad(fotoPath, color, accion, categoria,
                  // UI136-10: el nombre solo si es un nombre
                  // real (no el «Cliente N» de relleno).
                  nombreCliente:
                      nombreRealActividad(nombreCli) != null
                          ? nombreCli
                          : null),
              const SizedBox(width: AppEspacio.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // v1.3.7 (Fase 2, B4): resalta el término buscado.
                    // ACT-153 P-05: si la operación está
                    // ANULADA, su distintivo va en esta
                    // misma línea, a la derecha del título:
                    // el título se trunca antes que la
                    // pastilla (texto + borde en error,
                    // fondo de superficie, SIN icono — el
                    // bloqueo ya significa «Rechazada»).
                    Row(
                      children: [
                        Expanded(
                          child: _textoResaltado(
                            titulo,
                            AppTexto.subtitulo
                                .copyWith(fontWeight: FontWeight.bold),
                            1,
                          ),
                        ),
                        if (a['_anulada'] == true) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColores.superficie(context),
                              border: Border.all(color: AppColores.error),
                              borderRadius:
                                  BorderRadius.circular(AppRadio.sm),
                            ),
                            child: Text(
                              'Anulada',
                              style: AppTexto.etiqueta
                                  .copyWith(color: AppColores.error),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (subtitulo.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      _textoResaltado(
                        subtitulo,
                        AppTexto.etiqueta.copyWith(
                          color: AppColores.textoSecundario(context),
                        ),
                        1,
                      ),
                    ],
                    // Mejora Actividad 1: el detalle del servidor
                    // (producto, período, etc.) por fin visible.
                    // En cola, a['detalle'] ya es el detalle local.
                    if (lineaDet.isNotEmpty)
                      _textoResaltado(
                        lineaDet,
                        AppTexto.etiqueta.copyWith(
                          color: AppColores.textoSecundario(context),
                        ),
                        2,
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (tieneMonto)
                    // F2F-07 (103-10): importe con sitio
                    // garantizado y corte propio: una línea,
                    // ellipsis, sin empujar el detalle.
                    ConstrainedBox(
                      // 1.50 (B4d-10, MATIZADA): fuera el
                      // tope de 150 dp que truncaba el monto
                      // BIMONEDA con ellipsis: la columna
                      // derecha se colapsa a lo que el monto
                      // necesita (hasta 210 dp, dos líneas).
                      constraints: const BoxConstraints(maxWidth: 210),
                      // ACT-153 P-02: una línea por moneda
                      // (CUP primero), cada una con el
                      // vestido del principio monetario: el
                      // verde con «+» es solo lo publicado y
                      // cobrado; la cola va en principal sin
                      // «+»; la anulada, tachada.
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (final linea in lineasMonto)
                            _textoResaltado(
                              linea,
                              AppTexto.cifraFila.copyWith(
                                color: switch (vestido) {
                                  VestidoImporte.cobrado =>
                                    AppColores.exito,
                                  VestidoImporte.fiado ||
                                  VestidoImporte.anulada ||
                                  VestidoImporte.sinCobro =>
                                    AppColores.textoSecundario(context),
                                  _ => null,
                                },
                                decoration:
                                    vestido == VestidoImporte.anulada
                                        ? TextDecoration.lineThrough
                                        : null,
                              ),
                              1,
                            ),
                        ],
                      ),
                    ),
                  // ACT-153 P-01: R2 — el método bajo el
                  // importe (etiqueta 12 semibold, con su
                  // color: el fiado en alerta, la
                  // transferencia en azulAgua, el efectivo
                  // en secundario). También se resalta al
                  // buscar: el método es buscable y se ve.
                  if (metodoR2.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    _textoResaltado(
                      metodoR2Pintado,
                      AppTexto.etiqueta.copyWith(color: colorMetodoR2),
                      1,
                    ),
                  ],
                  // ACT-IMPL-6: fuera el check verde y el
                  // chevron, que no informan. Queda solo la
                  // marca cuando la fila espera subida; en la
                  // vista del entrenador (ACT-IMPL-5), el
                  // estado de su op con nombre.
                  if (_sinFeed && a['_en_cola'] == true) ...[
                    const SizedBox(height: 4),
                    _indicadorEstadoCola(a),
                  ] else if (pendiente) ...[
                    const SizedBox(height: 4),
                    // 1.50 (B4d-10): el feed usa el MISMO
                    // indicador con nombre que la vista del
                    // entrenador (_indicadorEstadoCola), no
                    // el relojito de 14 px sin texto.
                    _indicadorEstadoCola(a),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
      ),
    );
    // ACT-153 P-11: el panel de deslizamiento de la fila,
    // con la acción que su prioridad manda (accionPanel-
    // Actividad). Sin acción, la fila es la de siempre.
    final waNumFila = cliId != null
        ? normalizarTelefonoWaMe(_telefonos[cliId] ?? '')
        : '';
    final reciboViableFila = cliId != null &&
        !_protegidosIds.contains(cliId) &&
        waNumFila.isNotEmpty &&
        !pendiente &&
        _esCobroServidor(accion) &&
        tieneMonto;
    final accionPanel =
        accionPanelActividad(a, reciboViable: reciboViableFila);
    if (accionPanel == AccionPanelActividad.ninguna) return tarjeta;
    final idFila =
        '${a['op_uuid'] ?? a['_op_uuid'] ?? ''}|${a['ts'] ?? ''}|$accion';
    final (etiquetaPanel, iconoPanel) = switch (accionPanel) {
      AccionPanelActividad.reintentar =>
        ('Reintentar', Icons.refresh_rounded),
      AccionPanelActividad.verMotivo =>
        ('Ver motivo', Icons.visibility_rounded),
      AccionPanelActividad.whatsapp =>
        ('WhatsApp', Icons.chat_rounded),
      AccionPanelActividad.ninguna => ('', Icons.block_rounded),
    };
    return _FilaAccionActividad(
      etiqueta: etiquetaPanel,
      icono: iconoPanel,
      abierta: _filaAbiertaId == idFila,
      alAbrir: () => setState(() => _filaAbiertaId = idFila),
      alCerrar: () => setState(() {
        if (_filaAbiertaId == idFila) _filaAbiertaId = null;
      }),
      alAccion: () => _ejecutarAccionPanel(
          accionPanel, a, titulo, badgeCup, badgeUsd, waNumFila),
      child: tarjeta,
    );
  }

  /// ACT-153 P-11: ejecuta la acción del panel de una
  /// fila. Reintentar llama la reintentada persistida de
  /// la op (no crea otra) y sincroniza; Ver motivo abre
  /// el detalle de siempre; WhatsApp reenvía el recibo
  /// con la misma función del detalle.
  Future<void> _ejecutarAccionPanel(
      AccionPanelActividad accion,
      Map<String, dynamic> a,
      String titulo,
      double cup,
      double usd,
      String waNum) async {
    switch (accion) {
      case AccionPanelActividad.reintentar:
        final uuid = '${a['_op_uuid'] ?? ''}';
        if (uuid.isNotEmpty) {
          await LocalDb.instance.reintentarOp(uuid);
        }
        await _sincronizar();
      case AccionPanelActividad.verMotivo:
        await _abrirDetalle(a);
      case AccionPanelActividad.whatsapp:
        await _compartirRecibo(
            a, titulo, montoTxtActividad(cup, usd), waNum);
      case AccionPanelActividad.ninguna:
        break;
    }
  }

  /// v1.3.7 (Fase B §6.2): ¿el item es una venta en estado "fiado"?
  /// Regla de negocio: el fiado NO suma al "Total cobrado" hasta que
  /// se pague. Lee el campo estructurado `es_fiado`; el chequeo por
  /// texto queda como respaldo con límite de palabra (\bfiado\b)
  /// para no capturar "confiado" (nota de Argón).
  /// Delega en la función pura [esFiadoActividad].
  bool _esFiado(Map<String, dynamic> a) => esFiadoActividad(a);

  /// v1.3.7 (Fase 2, D2): total cobrado en CUP de los items en [ini, fin].
  /// Misma base que _kpi (solo cobros reales, sin fiados).
  double _totalEnRango(
      List<Map<String, dynamic>> items, DateTime ini, DateTime fin) {
    var total = 0.0;
    for (final a in items) {
      // A10-21·c: el rango se juzga por el día del HECHO
      // (captura_ts ?? ts), como _filtrados y la agrupación
      // por día — no por el ts de SUBIDA: un cobro offline
      // de ayer subido hoy descuadraba la comparativa.
      final cap = '${a['captura_ts'] ?? ''}'.trim();
      final ts = cap.isNotEmpty ? cap : '${a['ts'] ?? ''}';
      if (!tsEnRangoHabana(ts, ini, fin)) continue;
      double cup = 0, usd = 0;
      // F2F-04 (103-01): fiado fuera del total en ambas ramas.
      if (_esFiado(a)) continue;
      // ACT-153 P-09: la op con problema tampoco suma.
      if (conProblemaDeSubidaActividad(a)) continue;
      // ACT-153 P-05: la cobrada y luego ANULADA tampoco:
      // el dinero volvió atrás.
      if (a['_anulada'] == true) continue;
      if (a['_en_cola'] == true) {
        cup = (a['_monto_cup'] as num?)?.toDouble() ?? 0;
        usd = (a['_monto_usd'] as num?)?.toDouble() ?? 0;
      } else {
        final accion = '${a['accion'] ?? ''}';
        if (!_esCobroServidor(accion)) continue;
        final m = _montosDe(a);
        cup = m.$1;
        usd = m.$2;
      }
      total += cup + (_tasaUsd > 1.0 ? usd * _tasaUsd : 0);
    }
    return total;
  }

  /// v1.3.7 (Fase 2, D2): rango del período anterior según el filtro
  /// de fecha activo. Devuelve (ini, fin, etiqueta) o null si no aplica.
  /// ARG136-07: la lógica vive en la función pura
  /// [rangoAnteriorActividad]; esto solo le pasa el estado.
  (DateTime, DateTime, String)? _rangoAnterior() =>
      rangoAnteriorActividad(_filtroFecha, ahoraHabana(),
          rangoIni: _rangoIni, rangoFin: _rangoFin);

  /// v1.3.5 (Fase 1, D1): calcula (n_acciones, mapa categoría→CUP,
  /// mapa categoría→USD, usd total) sobre los items filtrados.
  /// O(N) en memoria, cero costo de BD.
  /// 'inscripciones' se pliega en 'mensualidades' (la inscripción cobra
  /// la primera mensualidad).
  /// Servidor: montos precargados al cargar (solo cobros reales).
  /// Local: montos del payload ya calculados al cargar.
  /// ACT-IMPL-8 (H5.5): el USD también se acumula POR CATEGORÍA:
  /// antes una categoría cobrada solo en USD desaparecía del
  /// desglose porque su CUP era 0.
  (int, Map<String, double>, Map<String, double>, double) _kpi(
      List<Map<String, dynamic>> items) {
    final porCat = <String, double>{
      'mensualidades': 0,
      'diarios': 0,
      'suplementos': 0,
      'servicios': 0,
    };
    final porCatUsd = <String, double>{
      'mensualidades': 0,
      'diarios': 0,
      'suplementos': 0,
      'servicios': 0,
    };
    var usd = 0.0;
    for (final a in items) {
      // ACT-153 P-05: la original anulada no suma al KPI:
      // su dinero se deshizo (la guarda es nueva: la fila
      // del feed seguía contando como cobro).
      if (a['_anulada'] == true) continue;
      double cup = 0, u = 0;
      String cat;
      if (a['_en_cola'] == true) {
        // F2F-04 (103-01): el fiado LOCAL tampoco suma: antes
        // la rama en cola sumaba sin pasar por _esFiado y la
        // fila pintaba el fiado con «+» verde mientras el del
        // servidor se excluía. Dinero mal rotulado.
        if (_esFiado(a)) continue;
        // ACT-153 P-09: error / a revisar / rechazada no
        // suman (la pendiente y la enviada sanas sí).
        if (conProblemaDeSubidaActividad(a)) continue;
        cup = (a['_monto_cup'] as num?)?.toDouble() ?? 0;
        u = (a['_monto_usd'] as num?)?.toDouble() ?? 0;
        cat = _categoriaDe('${a['accion'] ?? ''}');
      } else {
        final accion = '${a['accion'] ?? ''}';
        if (!_esCobroServidor(accion)) continue;
        // v1.3.7 (Fase 2, D2): el fiado no suma al total cobrado.
        if (_esFiado(a)) continue;
        final m = _montosDe(a);
        cup = m.$1;
        u = m.$2;
        cat = _categoriaDe(accion);
      }
      if (cat == 'inscripciones') cat = 'mensualidades';
      if (porCat.containsKey(cat)) {
        porCat[cat] = porCat[cat]! + cup;
        porCatUsd[cat] = porCatUsd[cat]! + u;
      }
      usd += u;
    }
    // 20×20 T2 · S01-189: las categorías sin movimiento
    // en ninguna moneda no viajan en el mapa — la siembra
    // en cero quedaba «lista para pintar» en cualquier
    // desglose que consumiera el mapa sin guarda.
    porCat.removeWhere((k, v) => v == 0 && (porCatUsd[k] ?? 0) == 0);
    porCatUsd.removeWhere((k, v) => v == 0 && (porCat[k] ?? 0) == 0);
    return (items.length, porCat, porCatUsd, usd);
  }

  /// P2#2 (Argón): ¿puede ver cifras quien mira? El dueño siempre
  /// (PermisosEntrenador); si la resolución falla, no se muestran.
  bool _puedeVerCifras() {
    try {
      return PermisosEntrenador().canVerCifras;
    } catch (_) {
      return false;
    }
  }

  /// ACT-153 P-07: la altura de la cabecera de un grupo
  /// con su desglose por método: sin desglose, la fórmula
  /// de hoy ([base]); con desglose, la altura se MIDE —
  /// padding (16) + línea 1 + separación (4) + las líneas
  /// del desglose, cada texto medido con TextPainter a la
  /// escala real y las líneas del Wrap contadas por
  /// segmentos completos sobre el ancho real. Es la
  /// fórmula del diseño ((40 + 16×líneas) × escala) con
  /// las alturas reales de los estilos en vez de las
  /// nominales: ningún tope recorta dinero.
  double _alturaCabeceraConDesglose(
      List<Map<String, dynamic>> items, double base) {
    final segmentos = segmentosDesgloseActividad(items);
    if (segmentos.isEmpty) return base;
    final scaler = MediaQuery.textScalerOf(context);
    double altoDe(TextStyle estilo) {
      final tp = TextPainter(
        text: TextSpan(text: 'Ag', style: estilo),
        textScaler: scaler,
        textDirection: TextDirection.ltr,
      )..layout();
      final h = tp.height;
      tp.dispose();
      return h;
    }

    final ancho = MediaQuery.sizeOf(context).width - 32;
    var lineas = 1;
    var usado = 0.0;
    for (final s in segmentos) {
      final tp = TextPainter(
        text: TextSpan(text: s, style: AppTexto.metadato),
        textScaler: scaler,
        textDirection: TextDirection.ltr,
      )..layout();
      final w = tp.width;
      tp.dispose();
      if (usado > 0 && usado + 8 + w > ancho) {
        lineas++;
        usado = w;
      } else {
        usado = usado == 0 ? w : usado + 8 + w;
      }
    }
    final h = 16 +
        altoDe(AppTexto.subtitulo) +
        4 +
        lineas * altoDe(AppTexto.metadato) +
        (lineas - 1) * 2 +
        // Margen de redondeo de la medición (1 px medido
        // en banco de tests: la fila base con baseline se
        // come un píxel que TextPainter no declara).
        2;
    return h < 40 ? 40 : h;
  }

  /// ACT-IMPL-6: subtotal cobrado de un grupo, ya formateado
  /// (mismas reglas que el KPI: solo cobros reales, sin
  /// fiados; la cola vale por sus montos del payload).
  String _subtotalGrupo(List<Map<String, dynamic>> items) {
    var cup = 0.0;
    var usd = 0.0;
    for (final a in items) {
      // A10-13·c (SOL): la guarda de fiado va ANTES de la
      // rama de cola — un fiado aún en cola se sumaba como
      // cobrado en la cabecera del grupo, contra el propio
      // comentario de esta función y contra _kpi y
      // _totalEnRango, que sí lo excluyen primero.
      if (_esFiado(a)) continue;
      // ACT-153 P-09: la op con problema no suma tampoco
      // en la cabecera del grupo.
      if (conProblemaDeSubidaActividad(a)) continue;
      // ACT-153 P-05: ni la original anulada.
      if (a['_anulada'] == true) continue;
      if (a['_en_cola'] == true) {
        cup += (a['_monto_cup'] as num?)?.toDouble() ?? 0;
        usd += (a['_monto_usd'] as num?)?.toDouble() ?? 0;
        continue;
      }
      if (!_esCobroServidor('${a['accion'] ?? ''}')) continue;
      final m = _montosDe(a);
      cup += m.$1;
      usd += m.$2;
    }
    if (cup <= 0 && usd <= 0) return '';
    // F2F-07 (103-15): el subtotal del grupo usa el MISMO
    // formato multimoneda que la fila («+X CUP + Y USD»),
    // no el «·» de montoTxtActividad.
    return (cup > 0 && usd > 0)
        ? '+${fmtMonto(cup)} CUP + ${fmtMonto(usd)} USD'
        : usd > 0
            ? '+${fmtMonto(usd)} USD'
            : '+${fmtMonto(cup)} CUP';
  }

  /// v1.3.3: título legible a partir de la acción
  /// ("pago_sync" -> "Pago mensual", "venta_suplemento" -> "Venta").
  String _tituloAccion(String accion) {
    final a = accion.toLowerCase();
    if (a.contains('inscripcion_venta')) return 'Inscripción + venta';
    if (a.contains('inscri')) return 'Inscripción';
    if (a.contains('pago_diario') || a == 'diario') {
      return 'Pago diario';
    }
    if (a.contains('regalo_cumpleanos') || a.contains('regalar_mes')) {
      return 'Mes gratis (cumpleaños)';
    }
    if (a.contains('pago') && !a.contains('diario')) {
      return 'Pago mensual';
    }
    if (a.contains('venta_suplemento')) return 'Venta suplemento';
    if (a.contains('suplemento')) return 'Suplemento';
    if (a.contains('confirmar_entrega')) return 'Entrega confirmada';
    if (a.contains('categoria')) return 'Categoría';
    final t = accion.replaceAll('_sync', '').replaceAll('_', ' ').trim();
    if (t.isEmpty) return 'Actividad';
    return t[0].toUpperCase() + t.substring(1);
  }
}

/// ACT-153 P-11: la fila con panel de acción por
/// deslizamiento corto (diseño §8). El panel (84 dp,
/// fondo naranja de marca, recortado por el radio 20 de
/// la tarjeta) vive DETRÁS de la tarjeta: arrastrar a la
/// izquierda lo revela; soltar antes de 40 dp lo devuelve,
/// soltar a 40+ lo deja abierto (con snap a 84); tocar el
/// panel ejecuta; tocar el centro de una fila abierta
/// solo la cierra (la capa de cierre captura el toque y
/// el detalle no se abre). El gesto horizontal compite en
/// la arena con el scroll vertical: el vertical gana si
/// el gesto es principalmente vertical, y la pantalla
/// cierra el panel al empezar cualquier scroll.
class _FilaAccionActividad extends StatefulWidget {
  final Widget child;
  final String etiqueta;
  final IconData icono;
  final bool abierta;
  final VoidCallback alAbrir;
  final VoidCallback alCerrar;
  final VoidCallback alAccion;

  const _FilaAccionActividad({
    required this.child,
    required this.etiqueta,
    required this.icono,
    required this.abierta,
    required this.alAbrir,
    required this.alCerrar,
    required this.alAccion,
  });

  @override
  State<_FilaAccionActividad> createState() => _FilaAccionActividadState();
}

class _FilaAccionActividadState extends State<_FilaAccionActividad>
    with SingleTickerProviderStateMixin {
  static const double _anchoPanel = 84;
  static const double _umbralCierre = 40;
  late final AnimationController _ctrl;
  double _revelado = 0;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: AppMovimiento.reveladoFila);
    _ctrl.addListener(() {
      setState(() => _revelado = _ctrl.value * _anchoPanel);
    });
    if (widget.abierta) _revelado = _anchoPanel;
  }

  @override
  void didUpdateWidget(_FilaAccionActividad old) {
    super.didUpdateWidget(old);
    // Otra fila se abrió, o el scroll mandó cerrar: esta
    // vuelve a su sitio.
    if (!widget.abierta && _revelado > 0 && !_ctrl.isAnimating) {
      _animarA(0);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _animarA(double destino) {
    _ctrl.stop();
    _ctrl.value = _revelado / _anchoPanel;
    _ctrl.animateTo(destino / _anchoPanel, curve: Curves.easeOut);
  }

  void _alSoltar() {
    if (_revelado < _umbralCierre) {
      _animarA(0);
      if (widget.abierta) widget.alCerrar();
    } else {
      _animarA(_anchoPanel);
      if (!widget.abierta) widget.alAbrir();
    }
  }

  @override
  Widget build(BuildContext context) {
    final abierta = _revelado > 0;
    return Stack(
      children: [
        // El panel, detrás, alineado con la caja de la
        // tarjeta (su padding: 12 horizontal, 4 vertical).
        Positioned(
          top: 4,
          bottom: 4,
          right: 12,
          width: _anchoPanel,
          child: Material(
            color: AppColores.naranja,
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: abierta
                  ? () {
                      _animarA(0);
                      widget.alCerrar();
                      widget.alAccion();
                    }
                  : null,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(widget.icono,
                      size: 20, color: AppColores.sobreMarca),
                  const SizedBox(height: 4),
                  Text(widget.etiqueta,
                      textAlign: TextAlign.center,
                      style: AppTexto.etiqueta
                          .copyWith(color: AppColores.sobreMarca)),
                ],
              ),
            ),
          ),
        ),
        // La tarjeta, desplazada a la izquierda según el
        // revelado; el gesto horizontal vive sobre ella.
        Transform.translate(
          offset: Offset(-_revelado, 0),
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragStart: (_) => _ctrl.stop(),
            onHorizontalDragUpdate: (d) {
              setState(() {
                _revelado =
                    (_revelado - d.delta.dx).clamp(0, _anchoPanel);
              });
            },
            onHorizontalDragEnd: (_) => _alSoltar(),
            child: widget.child,
          ),
        ),
        // Fila abierta: el centro solo cierra (no abre el
        // detalle por accidente).
        if (abierta)
          Positioned(
            top: 4,
            bottom: 4,
            left: 0,
            right: 12 + _anchoPanel,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                _animarA(0);
                widget.alCerrar();
              },
            ),
          ),
      ],
    );
  }
}

/// ACT-153 P-12: el esqueleto de carga de Actividad con
/// la anatomía de la fila nueva — avatar 40, tres barras
/// centrales (título, subtítulo, detalle) y dos a la
/// derecha (importe y método), cinco tarjetas. Es LOCAL
/// a esta pantalla: SkeletonLista/SkeletonTarjeta son
/// compartidos por ~18 pantallas y no se tocan. Sin
/// textos falsos ni totales inventados.
class _EsqueletoActividad extends StatelessWidget {
  const _EsqueletoActividad();

  @override
  Widget build(BuildContext context) {
    return conPulsoEsqueleto(
      context,
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < 5; i++)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Tarjeta(
                padding: EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    BloqueEsqueleto(ancho: 40, alto: 40, circular: true),
                    SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SkeletonLinea(ancho: 130, alto: 14),
                          SizedBox(height: 6),
                          SkeletonLinea(ancho: 190, alto: 11),
                          SizedBox(height: 6),
                          SkeletonLinea(ancho: 100, alto: 11),
                        ],
                      ),
                    ),
                    SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SkeletonLinea(ancho: 74, alto: 14),
                        SizedBox(height: 6),
                        SkeletonLinea(ancho: 52, alto: 11),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// v1.3.7 (Fase 2, A2): encabezado de fecha fijo (sticky) para los
/// grupos de actividad. Mismo estilo que el separador anterior, con
/// fondo sólido para que el contenido no se transparente al fijarse.
class _EncabezadoFechaSticky extends SliverPersistentHeaderDelegate {
  final String titulo;

  /// 1.32 (O2F2): total del grupo, a la derecha de la
  /// cabecera con la plantilla del Día de Servicios («N
  /// movimientos»). Vale para los dos agrupamientos de la
  /// pantalla (por día y por entrenador).
  final int total;

  /// ACT-IMPL-6: subtotal COBRADO del grupo, ya formateado
  /// («6.000 CUP», «6.000 CUP · 25 USD»); '' si el grupo no
  /// cobró nada (la cabecera enseña solo el conteo).
  final String subtotal;

  /// ACT-153 P-07: los segmentos del desglose por método
  /// (línea 2 de la cabecera, alineada a la derecha en un
  /// Wrap de segmentos completos). Vacía = sin línea 2.
  final List<String> segmentos;

  /// ACT-IMPL-6: altura de la cabecera según la escala de
  /// texto del sistema: deja de ser un 40 fijo que recortaba
  /// el rótulo con la letra grande (1,45).
  final double altura;

  const _EncabezadoFechaSticky(
      {required this.titulo,
      this.total = 0,
      this.subtotal = '',
      this.segmentos = const [],
      this.altura = 40});

  @override
  double get minExtent => altura;

  @override
  double get maxExtent => altura;

  @override
  Widget build(
      BuildContext context, double shrinkOffset, bool overlapsContent) {
    return Container(
      // UI136-15: con contenido pasando por debajo
      // (overlapsContent), la cabecera se separa con borde
      // y sombra — antes lo ignoraba y el grupo se pegaba
      // a las filas sin decir dónde empezaba.
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        // 1.50 (B4d-09): sin sombra al solapar — la
        // separación la hace el borde inferior, como en el
        // resto de cabeceras de la casa.
        border: overlapsContent
            ? Border(bottom: BorderSide(color: AppColores.borde(context)))
            : null,
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      alignment: Alignment.centerLeft,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  titulo,
                  style: AppTexto.subtitulo.copyWith(
                      color: AppColores.textoSecundario(context)),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (total > 0)
                // F2F-07 (103-15): el subtotal va con peso de
                // DINERO (negrita), no perdido en el metadato.
                Text.rich(
                  TextSpan(
                    style: AppTexto.metadato,
                    children: [
                      TextSpan(
                          text: total == 1 ? '1 mov' : '$total mov'),
                      if (subtotal.isNotEmpty)
                        TextSpan(
                          text: ' · $subtotal',
                          style:
                              const TextStyle(fontWeight: FontWeight.w700),
                        ),
                    ],
                  ),
                ),
            ],
          ),
          // ACT-153 P-07: línea 2 — el desglose por método
          // en un Wrap de segmentos COMPLETOS alineado a la
          // derecha: un segmento salta entero a la siguiente
          // línea si no cabe; nunca se parte una cifra ni
          // se elipsa una palabra.
          if (segmentos.isNotEmpty) ...[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                spacing: 8,
                runSpacing: 2,
                alignment: WrapAlignment.end,
                children: [
                  for (final s in segmentos)
                    Text(s,
                        style: AppTexto.metadato.copyWith(
                            color:
                                AppColores.textoSecundario(context))),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _EncabezadoFechaSticky oldDelegate) =>
      oldDelegate.titulo != titulo ||
      oldDelegate.total != total ||
      oldDelegate.subtotal != subtotal ||
      oldDelegate.segmentos.join('|') != segmentos.join('|') ||
      oldDelegate.altura != altura;
}

/// Parseo de id numérico (A10-07·c): int directo o texto
/// parseable; cualquier otra forma, null.
int? idNumericoActividad(Object? v) {
  if (v is int) return v;
  if (v is String) return int.tryParse(v);
  return null;
}

final _reClienteEnDetalle = RegExp(r'cliente\s+(\d+)');

/// cliente_id de un ítem de actividad (A10-07·c): campo
/// directo o rescate «cliente N» del detalle — una sola
/// implementación para la lista, el detalle y el badge.
int? clienteIdDeActividad(Map<String, dynamic> a) {
  final directo = idNumericoActividad(a['cliente_id']);
  if (directo != null) return directo;
  final m = _reClienteEnDetalle.firstMatch('${a['detalle'] ?? ''}');
  return m == null ? null : int.tryParse(m.group(1)!);
}

/// 1.39 (G11-14): ¿este ítem del feed CUENTA para el badge de
/// no leídas de quien mira? Aplica LOS MISMOS filtros de
/// visibilidad que la lista de Actividad: un no-dueño no
/// cuenta lo que no verá al abrir (ni actividad ajena fuera
/// de sus clientes, ni nada de clientes protegidos). PURO.
bool actividadCuentaParaBadge(
  Map<String, dynamic> a, {
  required bool esDueno,
  required bool verTodosPagos,
  required Map<int, Map<String, dynamic>> porId,
  required Set<int> protegidosIds,
  required Set<String> nombresProtegidos,
  String? miActor,
  int? miTelegramId,
}) {
  if (esDueno) return true;
  final cid = clienteIdDeActividad(a);
  if (cid != null && protegidosIds.contains(cid)) return false;
  if (nombresProtegidos.isNotEmpty &&
      detalleNombraProtegido('${a['detalle'] ?? ''}', nombresProtegidos)) {
    return false;
  }
  if (verTodosPagos) return true;
  return actividadVisibleParaEntrenador(a,
      cliente: cid != null ? porId[cid] : null,
      miActor: miActor,
      miTelegramId: miTelegramId);
}

/// ACT-IMPL-4: ¿el [ts] del feed es posterior a la marca de
/// lectura [vistaIso]? El ts del servidor es hora de PARED
/// habanera (sin zona) y la marca se guarda con isoHabana:
/// ambos se juzgan por su instante comparable de pared
/// (instanteComparableActividad). La lectura anterior
/// reconstruía el ts como UTC: el badge despertaba 5 horas
/// tarde — lo de minutos después de la visita no contaba
/// hasta 5 horas después (H6.1). Pura.
/// A10-19·c: la clave de la marca de lectura de Actividad,
/// segmentada por CUENTA (como _claveGuardados): en un
/// teléfono compartido, un entrenador ya no borra los
/// no-leídos del dueño al abrir su Actividad. La marca
/// legacy global deja de leerse (privacidad primero, el
/// mismo criterio que los filtros guardados). Pura.
String claveActividadVista(String username) =>
    'actividad_vista_ts_${username.isEmpty ? 'anon' : username}';

/// A10-20·c (pura): fecha inicial del segundo selector de
/// rango — nunca por debajo de la fecha inicial elegida
/// (firstDate): si el fin guardado de un rango anterior
/// quedó antes, se clampa a la inicial (el assert del
/// picker tumbaba la hoja).
DateTime fechaInicialPickerFin(
    DateTime ini, DateTime? finGuardado, DateTime hoy) {
  final candidata = finGuardado ?? hoy;
  return candidata.isBefore(ini) ? ini : candidata;
}

bool actividadPosteriorALectura(String ts, String vistaIso) {
  if (vistaIso.isEmpty) return true;
  return instanteComparableActividad(ts)
      .isAfter(instanteComparableActividad(vistaIso));
}

/// Cuenta las actividades no leídas (para el badge).
Future<int> actividadNoLeidas() async {
  try {
    var esDuenoBadge = false;
    String? miActorBadge;
    int? miTelegramIdBadge;
    try {
      esDuenoBadge = AuthService().isOwner;
      miActorBadge = AuthService().displayName;
      miTelegramIdBadge = AuthService().telegramId;
    } catch (_) {}
    // ACT-IMPL-4 (H4.2): el badge del ENTRENADOR no hereda
    // el contador del dueño en teléfonos compartidos: cuenta
    // SUS ops en error o en revisión — las que exigen su
    // acción — e ignora el feed, que su sesión ni recibe.
    // La atribución es la fail-closed de Auditoría
    // (esOpMiaAuditoria): sin identidad acreditada, la op no
    // es de nadie.
    if (!esDuenoBadge) {
      try {
        final db = await LocalDb.instance.db;
        final ops = await db.query('ops_queue',
            where: "estado IN ('error', 'necesita_revision')");
        var n = 0;
        for (final op in ops) {
          if (esOpMiaAuditoria(op,
              miActor: miActorBadge, miTelegramId: miTelegramIdBadge)) {
            n++;
          }
        }
        // P-GES-81: el badge tiene UN solo significado —
        // ops que necesitan revisión de quien mira.
        return badgeActividad(necesitanRevision: n);
      } catch (_) {
        return 0;
      }
    }
    final p = await SharedPreferences.getInstance();
    var quienBadge = 'anon';
    try {
      quienBadge = AuthService().username;
    } catch (_) {}
    final vista =
        p.getString(claveActividadVista(quienBadge)) ?? '';
    final raw = await LocalDb.instance.getMeta('sync_estado_actividad');
    if (raw == null || raw.isEmpty) return 0;
    var n = 0;
    for (final a in jsonDecode(raw) as List) {
      final item = Map<String, dynamic>.from(a as Map);
      if (actividadPosteriorALectura('${item['ts'] ?? ''}', vista)) {
        n++;
      }
    }
    return n;
  } catch (_) {
    return 0;
  }
}

/// 1.30 (Oleada 7, clase B): diálogo «Guardar filtros» como
/// StatefulWidget propio: posee y dispone su controlador
/// (antes se creaba en el llamador y nunca se liberaba).
/// Devuelve el nombre escrito (recortado) o null si se cancela.
class _DialogoGuardarFiltro extends StatefulWidget {
  const _DialogoGuardarFiltro();

  @override
  State<_DialogoGuardarFiltro> createState() => _DialogoGuardarFiltroState();
}

class _DialogoGuardarFiltroState extends State<_DialogoGuardarFiltro> {
  final _ctrl = TextEditingController();

  // A10-12·c: listener CON nombre, retirable en dispose —
  // antes era una closure anónima imposible de retirar.
  void _alCambiarNombre() => setState(() {});

  @override
  void initState() {
    super.initState();
    // F2F-03 (103-23): «Guardar» se deshabilita con el
    // nombre vacío en vez de cerrar sin guardar nada.
    _ctrl.addListener(_alCambiarNombre);
  }

  @override
  void dispose() {
    _ctrl.removeListener(_alCambiarNombre);
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Guardar filtros'),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        // 20×20 T3 · S01-137: tope de nombre — un nombre
        // de guardado sin límite rompía los chips y las
        // listas (el trim ya lo hacía el botón).
        maxLength: 40,
        decoration:
            const InputDecoration(labelText: 'Nombre (ej. Cobros de Gabriel)'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _ctrl.text.trim().isEmpty
              ? null
              : () => Navigator.of(context).pop(_ctrl.text.trim()),
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}

/// Filtros secundarios de Actividad que devuelve la hoja
/// al tocar «Aplicar» (con «Limpiar» o cerrando sin aplicar
/// no hay resultado: la pantalla conserva los suyos).
typedef _FiltrosActividad = ({
  String tipo,
  String fecha,
  String actor,
  String agrupar,
  String monto,
  double? montoMin,
  double? montoMax,
  DateTime? rangoIni,
  DateTime? rangoFin,
});

/// 1.30 (Oleada 7, clase B): hoja de filtros secundarios
/// de Actividad como StatefulWidget dueño: crea los
/// controladores de monto en su estado y los libera en
/// dispose (antes nacían en _abrirPanelFiltros, dentro de
/// un StatefulBuilder, y nunca se liberaban). Los contactos
/// con la pantalla (filtros guardados) entran por
/// callbacks; el resultado viaja en el pop como
/// _FiltrosActividad.
class _HojaFiltrosActividad extends StatefulWidget {
  const _HojaFiltrosActividad({
    required this.tipo,
    required this.fecha,
    required this.actor,
    required this.agrupar,
    required this.monto,
    required this.montoMin,
    required this.montoMax,
    required this.rangoIni,
    required this.rangoFin,
    required this.actores,
    required this.guardados,
    required this.alAplicarGuardado,
    required this.alBorrarGuardado,
    required this.alGuardarActuales,
    // 1.36 H-C3 (136-999, GF-032): ¿hay tasa USD para
    // comparar montos en el filtro?
    // 20×20 T3 · S01-191: el default es FALSE — con
    // `true`, quien omita el parámetro ofrecía comparar
    // montos en USD sin tasa real. El llamador real lo
    // pasa siempre explícito (`_tasaUsd > 1.0`).
    this.tasaDisponible = false,
    // 1.50 (B4d-05): contador en vivo (predicado del padre).
    this.contarCon,
  });

  final String tipo;
  final String fecha;
  final String actor;
  final String agrupar;
  final String monto;
  final double? montoMin;
  final double? montoMax;
  final DateTime? rangoIni;
  final DateTime? rangoFin;
  final List<String> actores;
  final List<Map<String, dynamic>> guardados;
  final void Function(Map<String, dynamic>) alAplicarGuardado;
  final Future<void> Function(Map<String, dynamic>) alBorrarGuardado;

  /// ACT-IMPL-13: guardar recibe los filtros TAL COMO ESTÁN
  /// EN LA HOJA (su estado local), no los de la pantalla:
  /// guardar sin aplicar guarda lo editado.
  final Future<String?> Function(_FiltrosActividad) alGuardarActuales;
  final bool tasaDisponible;
  final int Function(_FiltrosActividad)? contarCon;

  @override
  State<_HojaFiltrosActividad> createState() => _HojaFiltrosActividadState();
}

class _HojaFiltrosActividadState extends State<_HojaFiltrosActividad> {
  /// 1.36 H-C3 (136-999, GF-032): error de validación del
  /// rango de monto, visible en la propia hoja.
  String? _errorRango;
  late String fTipo;
  late String fFecha;
  late String fActor;
  late String fAgrupar;
  // v1.3.7 (Fase 2, B2): filtro por monto.
  late String fMonto;
  late double? mMin;
  late double? mMax;
  late TextEditingController minCtrl;
  late TextEditingController maxCtrl;
  late DateTime? rIni;
  late DateTime? rFin;
  late List<Map<String, dynamic>> _guardadosLocales;

  @override
  void initState() {
    super.initState();
    fTipo = widget.tipo;
    fFecha = widget.fecha;
    fActor = widget.actor;
    fAgrupar = widget.agrupar;
    fMonto = widget.monto;
    mMin = widget.montoMin;
    mMax = widget.montoMax;
    // 20×20 T3 · S01-192: la siembra sale de fmtMontoEditable
    // (centavos fieles, re-parseable por parseMontoFiltro):
    // con toStringAsFixed(0) un filtro de 1500,50 reabría como
    // «1501» y el rango aplicado cambiaba sin tocarlo.
    minCtrl = TextEditingController(
        text: mMin == null ? '' : fmtMontoEditable(mMin));
    maxCtrl = TextEditingController(
        text: mMax == null ? '' : fmtMontoEditable(mMax));
    rIni = widget.rangoIni;
    rFin = widget.rangoFin;
    _guardadosLocales = List.of(widget.guardados);
  }

  @override
  void dispose() {
    minCtrl.dispose();
    maxCtrl.dispose();
    super.dispose();
  }

  /// F2F-03: día ISO de un DateTime de la hoja (para rotular
  /// el rango elegido en su chip).
  String _isoDiaHoja(DateTime d) => isoDiaActividad(d);

  @override
  Widget build(BuildContext context) {
    Widget seccion(String titulo, List<Widget> chips) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(titulo,
              style: AppTexto.subtitulo.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: chips),
          const SizedBox(height: 16),
        ],
      );
    }

    ChoiceChip chipSel(String etiqueta, bool sel, VoidCallback onTap) {
      return ChoiceChip(
        label: Text(etiqueta, style: AppTexto.metadato),
        selected: sel,
        onSelected: (_) {
          onTap();
          setState(() {});
        },
      );
    }

    Future<void> elegirRangoSheet() async {
      // F2F-03 (104-06): UN solo selector de rango (antes dos
      // showDatePicker seguidos: cancelar el 2º perdía el 1º y
      // el initialDate podía quedar antes del firstDate).
      // Cancelar conserva el rango que ya hubiera.
      final rango = await showDateRangePicker(
        context: context,
        initialDateRange: (rIni != null && rFin != null)
            ? DateTimeRange(start: rIni!, end: rFin!)
            : null,
        firstDate: DateTime(2020),
        lastDate: ahoraHabana(),
        helpText: 'Rango de fechas',
      );
      if (rango == null || !context.mounted) return;
      rIni = rango.start;
      rFin = rango.end;
      fFecha = 'rango';
      setState(() {});
    }

    // F2F-03 (104-02, la ALTA de la hoja): asa, título y la
    // barra de acciones (Limpiar/Aplicar) quedan FIJOS fuera
    // del scroll: en hoja larga o con teclado, «Aplicar» ya
    // no sale de pantalla.
    // F2F-03 (104-02, la ALTA de la hoja): asa, título y la
    // barra de acciones (Limpiar/Aplicar) quedan FIJOS fuera
    // del scroll: en hoja larga o con teclado, «Aplicar» ya
    // no sale de pantalla. La altura se acota al 90 % de la
    // pantalla para que el Expanded del scroll tenga caja.
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.9,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppColores.borde(context),
                        borderRadius: BorderRadius.circular(AppRadio.sm),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text('Filtros', style: AppTexto.titulo),
                  const SizedBox(height: 12),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(16, 0, 16,
                    16 + MediaQuery.viewInsetsOf(context).bottom),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
            // v1.4.1 (Pieza 7, B3): filtros guardados de este
            // dispositivo. Tocar aplica y cierra; la × borra.
            if (_guardadosLocales.isNotEmpty) ...[
              Text('Guardados',
                  style:
                      AppTexto.subtitulo.copyWith(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final g in _guardadosLocales)
                  InputChip(
                    label:
                        Text('${g['nombre'] ?? ''}', style: AppTexto.metadato),
                    deleteIcon: const Icon(Icons.close_rounded, size: 16),
                    onPressed: () {
                      widget.alAplicarGuardado(g);
                      Navigator.of(context).pop();
                    },
                    onDeleted: () async {
                      // F2F-03 (104-03): borrar un guardado
                      // pide confirmación (antes la × de
                      // 16 dp borraba sin confirmar ni
                      // deshacer).
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Borrar filtro guardado'),
                          content: Text(
                              'Se borra «${g['nombre'] ?? ''}» de este '
                              'dispositivo. Los filtros aplicados no '
                              'cambian.'),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.of(ctx).pop(false),
                              child: const Text('Cancelar'),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.of(ctx).pop(true),
                              child: const Text('Borrar'),
                            ),
                          ],
                        ),
                      );
                      if (ok != true) return;
                      setState(() => _guardadosLocales
                          .removeWhere((x) => x['nombre'] == g['nombre']));
                      await widget.alBorrarGuardado(g);
                    },
                  ),
              ]),
              const SizedBox(height: 4),
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.bookmark_add_rounded, size: 18),
                label: const Text('Guardar filtros actuales'),
                onPressed: () async {
                  // 1.36 H-C3 (136-1005, GF-039): la
                  // hoja NO se cierra antes del diálogo
                  // de guardar: si se cancela, la hoja
                  // sigue abierta con los filtros.
                  // ACT-IMPL-13: se guarda el estado
                  // EDITADO en la hoja (con la misma
                  // lectura de importes que «Aplicar»),
                  // no el que la pantalla tenga aplicado.
                  var sMin = mMin;
                  var sMax = mMax;
                  var sMonto = fMonto;
                  if (fMonto == 'rango') {
                    sMin = parseMontoFiltro(minCtrl.text);
                    sMax = parseMontoFiltro(maxCtrl.text);
                    // F2F-03 (104-08): guardar valida IGUAL
                    // que aplicar: rango invertido se avisa
                    // y no se guarda (antes guardar lo
                    // aceptaba y aplicar lo rechazaba).
                    if (sMin != null && sMax != null && sMin > sMax) {
                      setState(() => _errorRango =
                          'El mínimo no puede ser mayor que el máximo');
                      return;
                    }
                    if (sMin == null && sMax == null) {
                      sMonto = 'todo';
                    }
                  }
                  final nombreGuardado = await widget.alGuardarActuales((
                    tipo: fTipo,
                    fecha: fFecha,
                    actor: fActor,
                    agrupar: fAgrupar,
                    rangoIni: rIni,
                    rangoFin: rFin,
                    monto: sMonto,
                    montoMin: sMin,
                    montoMax: sMax,
                  ));
                  // F2F-03 (104-11): la hoja REFLEJA el
                  // guardado nuevo en su lista, sin reabrir.
                  if (nombreGuardado != null && mounted) {
                    setState(() {
                      _guardadosLocales.removeWhere(
                          (x) => x['nombre'] == nombreGuardado);
                      // A10-23·c: el chip local lleva el
                      // SNAPSHOT COMPLETO (la misma forma
                      // que _snapshotFiltros), no solo el
                      // nombre: con {'nombre': …} a secas,
                      // tocar el chip recién guardado
                      // aplicaba «todo» en vez de los
                      // criterios que se acababan de guardar.
                      _guardadosLocales.add({
                        'nombre': nombreGuardado,
                        'filtro': fTipo,
                        'filtroActor': fActor,
                        'filtroFecha': fFecha,
                        'rangoIni': rIni?.toIso8601String(),
                        'rangoFin': rFin?.toIso8601String(),
                        'agruparPor': fAgrupar,
                        'filtroMonto': sMonto,
                        'montoMin': sMin,
                        'montoMax': sMax,
                      });
                    });
                  }
                },
              ),
            ),
            seccion('Tipo de operación', [
              chipSel('Todos', fTipo == 'todo', () => fTipo = 'todo'),
              chipSel('Mensualidades', fTipo == 'mensualidades',
                  () => fTipo = 'mensualidades'),
              chipSel('Inscripciones', fTipo == 'inscripciones',
                  () => fTipo = 'inscripciones'),
              chipSel('Pagos diarios', fTipo == 'diarios',
                  () => fTipo = 'diarios'),
              chipSel('Suplementos', fTipo == 'suplementos',
                  () => fTipo = 'suplementos'),
              chipSel(
                  'Servicios', fTipo == 'servicios', () => fTipo = 'servicios'),
              chipSel(
                  'Entregas', fTipo == 'entregas', () => fTipo = 'entregas'),
              // F2F-03 (102-08): la categoría «otra» de
              // categoriaActividad por fin tiene chip: antes
              // ningún filtro la incluía y era inalcanzable.
              chipSel('Otras', fTipo == 'otra', () => fTipo = 'otra'),
            ]),
            seccion('Fecha', [
              chipSel('Todos', fFecha == 'todo', () => fFecha = 'todo'),
              chipSel('Hoy', fFecha == 'hoy', () => fFecha = 'hoy'),
              chipSel('Ayer', fFecha == 'ayer', () => fFecha = 'ayer'),
              chipSel('7 días', fFecha == '7dias', () => fFecha = '7dias'),
              chipSel('Este mes', fFecha == 'mes', () => fFecha = 'mes'),
              // F2F-03 (104-05): el rango elegido SE MUESTRA
              // en el chip (sin el «✓» duplicado: el propio
              // ChoiceChip ya marca la selección).
              chipSel(
                  fFecha == 'rango' && rIni != null && rFin != null
                      ? 'Rango: ${fmtFecha(_isoDiaHoja(rIni!))} – '
                          '${fmtFecha(_isoDiaHoja(rFin!))}'
                      : 'Rango de fechas…',
                  fFecha == 'rango',
                  elegirRangoSheet),
            ]),
            // F2F-03 (104-13): la sección no se oculta con un
            // filtro de entrenador ACTIVO aunque la lista de
            // actores venga con ≤1 (antes el filtro quedaba
            // aplicado e invisible, sin forma de quitarlo).
            if (widget.actores.length > 1 || fActor != 'todos')
              seccion('Entrenador', [
                chipSel('Todos', fActor == 'todos', () => fActor = 'todos'),
                for (final actor
                    in {...widget.actores, if (fActor != 'todos') fActor})
                  chipSel(actor, fActor == actor, () => fActor = actor),
              ]),
            // F2F-03 (104-12): agrupar no filtra: se rotula
            // como orden de la lista para no colisionar con
            // el filtro «Entrenador» de arriba.
            Text('Agrupar la lista (no filtra)',
                style:
                    AppTexto.subtitulo.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              chipSel('Por día', fAgrupar == 'dia', () => fAgrupar = 'dia'),
              chipSel('Por entrenador', fAgrupar == 'entrenador',
                  () => fAgrupar = 'entrenador'),
            ]),
            const SizedBox(height: 16),
            // v1.3.7 (Fase 2, B2): filtro por monto en CUP.
            // F2F-03 (104-10): el aviso de tasa va JUNTO al
            // control de Monto y dice el resultado: sin tasa,
            // los montos en dólares quedan FUERA del filtro.
            if (fMonto != 'todo' && !widget.tasaDisponible) ...[
              Text(
                  'Sin tasa USD: los montos en dólares quedan '
                  'fuera de este filtro (solo cuentan los CUP).',
                  style: AppTexto.secundario
                      .copyWith(color: AppColores.alertaTexto(context))),
              const SizedBox(height: 8),
            ],
            // F2F-03 (104-16/103-20): un solo convenio de
            // moneda: chips con separador de miles y «CUP».
            seccion('Monto', [
              chipSel('Todos', fMonto == 'todo', () => fMonto = 'todo'),
              chipSel('> 500 CUP', fMonto == 'm500', () => fMonto = 'm500'),
              chipSel(
                  '> 1.000 CUP', fMonto == 'm1000', () => fMonto = 'm1000'),
              chipSel(
                  '> 5.000 CUP', fMonto == 'm5000', () => fMonto = 'm5000'),
              chipSel('Rango de monto…', fMonto == 'rango', () {
                fMonto = 'rango';
                setState(() {});
              }),
            ]),
            if (fMonto == 'rango')
              Padding(
                padding: const EdgeInsets.only(bottom: AppEspacio.lg),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: minCtrl,
                        // F2F-03 (104-15): teclado DECIMAL:
                        // parseMontoFiltro admite la coma.
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: InputDecoration(
                          labelText: 'Mínimo (CUP)',
                          // F2F-03 (104-09): el error vive en
                          // el CAMPO, no en la fila de acciones,
                          // y se limpia al corregir.
                          errorText: _errorRango,
                          border: const OutlineInputBorder(),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: AppEspacio.md,
                              vertical: AppEspacio.sm),
                        ),
                        onChanged: (_) =>
                            setState(() => _errorRango = null),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: maxCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: InputDecoration(
                          labelText: 'Máximo (CUP)',
                          errorText: _errorRango,
                          border: const OutlineInputBorder(),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: AppEspacio.md,
                              vertical: AppEspacio.sm),
                        ),
                        onChanged: (_) =>
                            setState(() => _errorRango = null),
                      ),
                    ),
                  ],
                ),
              ),
                  ],
                ),
              ),
            ),
            // 1.50 (B4d-05): previsualización en vivo —
            // «N acciones» con los filtros TAL COMO ESTÁN
            // en la hoja, sobre la barra Limpiar/Aplicar.
            if (widget.contarCon != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    key: const ValueKey('hoja-filtros-conteo'),
                    '${widget.contarCon!((
                      tipo: fTipo,
                      fecha: fFecha,
                      actor: fActor,
                      agrupar: fAgrupar,
                      rangoIni: rIni,
                      rangoFin: rFin,
                      monto: fMonto,
                      montoMin: fMonto == 'rango'
                          ? parseMontoFiltro(minCtrl.text)
                          : mMin,
                      montoMax: fMonto == 'rango'
                          ? parseMontoFiltro(maxCtrl.text)
                          : mMax,
                    ))} acciones con estos filtros',
                    style: AppTexto.secundario,
                  ),
                ),
              ),
            Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16,
                  16 + MediaQuery.viewInsetsOf(context).bottom),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () {
                      fTipo = 'todo';
                      fFecha = 'todo';
                      fActor = 'todos';
                      fAgrupar = 'dia';
                      rIni = null;
                      rFin = null;
                      fMonto = 'todo';
                      mMin = null;
                      mMax = null;
                      minCtrl.clear();
                      maxCtrl.clear();
                      setState(() {});
                    },
                    child: const Text('Limpiar todo'),
                  ),
                  const Spacer(),
                  if (_errorRango != null)
                    Expanded(
                      child: Text(_errorRango!,
                          style: AppTexto.secundario
                              .copyWith(color: AppColores.error)),
                    ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColores.naranja,
                      foregroundColor: AppColores.sobreMarca,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadio.md),
                      ),
                    ),
                    onPressed: () {
                      var montoFinal = fMonto;
                      if (fMonto == 'rango') {
                        mMin = parseMontoFiltro(minCtrl.text);
                        mMax = parseMontoFiltro(maxCtrl.text);
                        if (mMin != null && mMax != null && mMin! > mMax!) {
                          setState(() => _errorRango =
                              'El mínimo no puede ser mayor que el máximo');
                          return;
                        }
                        if (mMin == null && mMax == null) {
                          montoFinal = 'todo';
                        }
                      }
                      setState(() => _errorRango = null);
                      Navigator.of(context).pop((
                        tipo: fTipo,
                        fecha: fFecha,
                        actor: fActor,
                        agrupar: fAgrupar,
                        rangoIni: rIni,
                        rangoFin: rFin,
                        monto: montoFinal,
                        montoMin: mMin,
                        montoMax: mMax,
                      ));
                    },
                    child: const Text('Aplicar'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 1.34 Campo 2 (P-4): círculo semántico del avatar de
/// Actividad, compartido por la fila y por el avatar con
/// foto (antes era método del State de la pantalla).
Widget _iconoAvatarActividad(Color color, IconData icono) {
  return Container(
    width: 40,
    height: 40,
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.14),
      shape: BoxShape.circle,
    ),
    child: Icon(icono, color: color, size: 20),
  );
}

/// 1.34 Campo 2 (P-4): avatar con foto de una fila de
/// Actividad. El futuro de `FotoCache.obtener` vive en el
/// State (patrón de `ClienteAvatarThumb` de Pagaron el mes):
/// se crea al montar y solo se recrea si cambia la ruta —
/// nunca dentro del build de la fila.
class _AvatarActividadFoto extends StatefulWidget {
  final String fotoPath;
  final Color color;
  final IconData icono;
  // 1.50 (B4d-11): el nombre llega también aquí — la
  // inicial es el respaldo en espera y en error.
  final String? nombre;
  const _AvatarActividadFoto(
      {required this.fotoPath,
      required this.color,
      required this.icono,
      this.nombre});

  @override
  State<_AvatarActividadFoto> createState() => _AvatarActividadFotoState();
}

class _AvatarActividadFotoState extends State<_AvatarActividadFoto> {
  late Future<File?> _futura;

  @override
  void initState() {
    super.initState();
    _futura = FotoCache.instance.obtener(widget.fotoPath);
  }

  @override
  void didUpdateWidget(_AvatarActividadFoto old) {
    super.didUpdateWidget(old);
    if (old.fotoPath != widget.fotoPath) {
      _futura = FotoCache.instance.obtener(widget.fotoPath);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<File?>(
      future: _futura,
      builder: (ctx, snap) {
        // F2F-07 (104-17): cargando no es «sin foto»: mientras
        // el futuro no resuelve sale un círculo neutro, no el
        // icono final (antes los tres estados —cargando,
        // fallo y sin foto— pintaban el mismo avatar).
        // 1.50 (B4d-11): con nombre, la inicial manda en
        // espera y en error (helper único); el círculo
        // vacío y el icono de categoría quedan solo para
        // filas sin cliente.
        final nombreF = (widget.nombre ?? '').trim();
        if (snap.connectionState == ConnectionState.waiting) {
          if (nombreF.isNotEmpty) {
            return avatarInicialActividad(nombreF, widget.color);
          }
          return Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: widget.color.withValues(alpha: 0.08),
              shape: BoxShape.circle,
            ),
          );
        }
        final f = snap.data;
        if (f != null) {
          return ClipRRect(
            borderRadius: BorderRadius.circular(AppRadio.circular),
            child: Image.file(f,
                width: 40,
                height: 40,
                fit: BoxFit.cover,
                cacheWidth: 120,
                errorBuilder: (_, __, ___) => nombreF.isNotEmpty
                    ? avatarInicialActividad(nombreF, widget.color)
                    : _iconoAvatarActividad(widget.color, widget.icono)),
          );
        }
        if (nombreF.isNotEmpty) {
          return avatarInicialActividad(nombreF, widget.color);
        }
        return _iconoAvatarActividad(widget.color, widget.icono);
      },
    );
  }
}
