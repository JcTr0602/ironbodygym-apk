import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:sqflite/sqflite.dart' show DatabaseExecutor;
import 'package:uuid/uuid.dart';

import 'auth.dart';
import 'estadisticas_servicios.dart'
    show esCasaTolerante, parseIdToleranteEst;
import 'localdb.dart';
import 'negocio.dart' show fechaNacDeCarnet;
import 'nomina_calc.dart' show NominaCalc;
import 'sync.dart';
import 'tiempo.dart';

/// v1.8.0: Servicios por dosis (pre-entreno C4 y futuros) — capa de
/// negocio de Gestión. Diseños 🟢 Argón 2026-10-23.
///
/// Modelo: el dueño abre un BOTE del catálogo y lo reparte en LOTES
/// (pomos) por vendedor. El saldo de un lote SIEMPRE se deriva
/// (iniciales + reposiciones − ventas − salidas), nunca se guarda.
/// El agua es stock común con costo promedio ponderado (CPP). Las
/// ventas NO se insertan en el espejo local: viven en ops_queue hasta
/// que el servidor las confirma y bajan por pull (mismo patrón que
/// ventas_suplementos); los cálculos locales suman espejo + ops
/// pendientes aún no espejadas (por op_uuid, sin doble conteo).
///
/// v1.13.0 (Bloque 4, Argón AMARILLO):
/// - `dosis_repuestas` (reponer_lote, solo dueño) suma al saldo; el
///   «sin repartir» del bote resta las reposiciones de sus lotes.
///   La reposición se refleja optimista en el espejo local al
///   encolar (el espejo ES la fuente del saldo); si el servidor la
///   rechaza, el gancho de rechazo la revierte (ver sync.dart).
/// - Venta múltiple: 1 op por subtipo con `venta_grupo_id` común
///   (dosis_con_agua × M + dosis_sin_agua × (N−M) cuando 0 < M < N).
/// - Deshacer (E3): 15 s exactos + op aún 'pendiente' (la venta de
///   dosis nace retenida 15 s por retenerHastaIso, como el cobro del
///   Bloque 1); si no, solo cabe Reversión (D3, motivo obligatorio).
///
/// 1.15 (pomos, rediseño Argón 🟢 con ajustes): el modelo de LOTES
/// queda como historia (las estadísticas por lote_id se conservan).
/// El stock vivo son POMOS: uno PRINCIPAL del dueño (ya abierto,
/// se alimenta al abrir cada bote) + uno por entrenador. Rellenar =
/// mover dosis del principal al pomo del entrenador (op
/// `reponer_pomo`, solo dueño, atómica en el servidor). El saldo de
/// un pomo SIEMPRE se deriva (asignadas − repartidas − ventas −
/// salidas + rellenos pendientes), NUNCA se escribe la fila espejo
/// en local: el optimista de un relleno pendiente vive SOLO en la
/// derivación desde ops_queue (si el servidor lo rechaza, la
/// derivación deja de contarlo sin tocar el espejo). Los
/// entrenadores NO ven su saldo (ciego, como el lote ciego 1.9.0):
/// solo «Agua común: X pomos» + aviso «menos de 5» que nunca
/// bloquea; el dueño ve todos los saldos exactos.
/// Las ventas viejas con lote_id y pomo_id NULL NO restan de ningún
/// pomo (el servidor tampoco las resta: su saldo ya quedó migrado).
///
/// Reglas de la casa aplicadas aquí (el servidor las re-impone):
/// - En el teléfono se bloquea vender si el saldo local es 0
///   (del lote o del agua); el servidor NUNCA rechaza una venta ya
///   hecha por stock teórico (Argón A3): aplica y marca descuadre.
/// - Comisión 0 en agua suelta y en ventas del dueño (A5).
/// - Casa (sin cobro): SOLO el consumo propio del dueño
///   (beneficiario 'dueno', sin cliente); precio 0, sin método,
///   fuera de caja y de comisión. A un cliente —también con
///   cuenta_casa— la venta se cobra como a cualquiera
///   (rectificación de Jc 2026-11-23: la Casa exime la
///   mensualidad, no las ventas).
/// - Dosis a cliente identificado menor de 15 años: bloqueada.

const kTiposVentaServicio = {
  'dosis_sin_agua',
  'dosis_con_agua',
  'agua_suelta',
};

// ------------------------------------------------------------------
// Precios vigentes
// ------------------------------------------------------------------

/// Precios y comisión de servicios desde los ajustes (con los
/// defaults de lanzamiento: 600 sin agua / 900 con agua; el agua
/// suelta nace en 0 = «sin fijar» hasta que el dueño la fije —
/// bloqueo intencional, no un precio).
/// 1.23 S-6 (Argón H-05): la comisión por defecto pasa de 0 a
/// 50 (la vigente de Jc): si la clave falta en ajustes, antes
/// las ventas de los entrenadores nacían con comisión 0 en
/// silencio y la nómina salía corta sin que nadie lo notara.
Future<({
  double sinAgua,
  double conAgua,
  double agua,
  double comision
})> preciosServicios(
    {DatabaseExecutor? txn, Map<String, dynamic>? ajustes}) async {
  // 1.49 (A8a-01): el llamador que ya leyó los ajustes dentro
  // de su transacción puede pasarlos y ahorrarse la relectura
  // (antes _payloadVentaServicio leía ajustes dos veces por
  // subventa: aquí dentro y otra para precio/método).
  final aj = ajustes ?? await LocalDb.instance.getAjustes(txn: txn);
  // 1.28 (M3-A9): parseo tolerante de la casa. Un precio como
  // TEXTO en los ajustes ('600' de un ajuste editado a mano o
  // de una migración vieja) lanzaba TypeError con el cast
  // directo y la pantalla de Servicios se quedaba en
  // «Cargando…» para siempre. montoTolerante acepta num y
  // texto numérico y devuelve null ante basura (→ default).
  double v(String k, double d) => NominaCalc.montoTolerante(aj[k]) ?? d;
  return (
    sinAgua: v('servicio_precio_sin_agua', _defPrecioSinAgua),
    conAgua: v('servicio_precio_con_agua', _defPrecioConAgua),
    agua: v('servicio_precio_agua', _defPrecioAgua),
    comision: v('servicio_comision_dosis', _defComisionDosis),
  );
}

/// 1.49 (A8b-11): texto de error «limpio» para avisos de
/// Servicios (fuera el prefijo `Exception: `), en un solo
/// sitio — antes lo replicaban las tres pantallas del área.
String textoErrorLimpio(Object e) =>
    e.toString().replaceFirst('Exception: ', '');

/// 1.49 (A8b-09): personas conocidas desde la meta
/// `usuarios_apk` (telegram_id → nombre), en un solo sitio —
/// la pantalla principal y la de administración parseaban la
/// misma meta con el mismo bucle. El llamador siembra su
/// propia etiqueta («Yo…») antes o después, como siempre.
Future<Map<int, String>> personasDesdeMetaUsuariosApk() async {
  final personas = <int, String>{};
  try {
    final rawApk = await LocalDb.instance.getMeta('usuarios_apk');
    if (rawApk != null && rawApk.isNotEmpty) {
      for (final u in jsonDecode(rawApk) as List) {
        final m = Map<String, dynamic>.from(u as Map);
        final utid = LocalDb.normalizarTelegramId(m['telegram_id']);
        final nombre = '${m['nombre'] ?? ''}'.trim();
        if (utid != null && nombre.isNotEmpty) {
          personas.putIfAbsent(utid, () => nombre);
        }
      }
    }
  } catch (_) {}
  return personas;
}

// 1.49 (A8a-11): precios/comisión POR DEFECTO en un solo sitio
// (antes los literales 600/900/0/50 se repetían en
// preciosServicios, precioServicioMetodo y metodoServicioActivo
// vía sus cadenas de fallback, con riesgo de divergencia).
const _defPrecioSinAgua = 600.0;
const _defPrecioConAgua = 900.0;
const _defPrecioAgua = 0.0;
const _defComisionDosis = 50.0;

/// Ítem 7 (post-1.8.0, Argón): nombre de producto en las claves de
/// precios por método — ración = dosis sin agua, combo = dosis con
/// agua, agua = agua suelta.
const kStemServicio = {
  'dosis_sin_agua': 'racion',
  'dosis_con_agua': 'combo',
  'agua_suelta': 'agua',
};

/// Precio vigente de (tipo, método) desde el mapa de ajustes. El
/// servidor publica `servicio_precios_metodo` YA resuelto (cadena:
/// clave del método → clave de efectivo → precio único legacy); si la
/// estructura no está (servidor viejo o ajustes sin sincronizar), se
/// cae al precio único de siempre para ambos métodos. PURO.
double precioServicioMetodo(
    Map<String, dynamic> ajustes, String tipo, String metodo) {
  final pub = ajustes['servicio_precios_metodo'];
  if (pub is Map) {
    final prod = pub[kStemServicio[tipo]];
    if (prod is Map) {
      // 1.28 (M3-A9): también el precio por método puede venir
      // como texto: montoTolerante en vez de exigir `is num`.
      final v = NominaCalc.montoTolerante(prod[metodo]);
      if (v != null) return v;
    }
  }
  // 1.39 (Argón M3A-03a): sin la estructura resuelta, la clave
  // suelta por método que escribe el guardado optimista de la
  // pantalla de Precios (servicio_precio_<stem>_<metodo>) manda
  // sobre el legacy: sin esta lectura, un precio guardado sin
  // conexión (la estructura aún no bajó) se perdía en local y
  // la venta cobraba el precio viejo hasta el próximo pull.
  final suelto = NominaCalc.montoTolerante(
      ajustes['servicio_precio_${kStemServicio[tipo]}_$metodo']);
  if (suelto != null) return suelto;
  double v(String k, double d) =>
      NominaCalc.montoTolerante(ajustes[k]) ?? d;
  return switch (tipo) {
    'dosis_sin_agua' => v('servicio_precio_sin_agua', _defPrecioSinAgua),
    'dosis_con_agua' => v('servicio_precio_con_agua', _defPrecioConAgua),
    _ => v('servicio_precio_agua', _defPrecioAgua),
  };
}

/// ¿El método está habilitado para el producto? Sin la estructura por
/// método, todo habilitado (comportamiento histórico). PURO.
bool metodoServicioActivo(
    Map<String, dynamic> ajustes, String tipo, String metodo) {
  final pub = ajustes['servicio_precios_metodo'];
  if (pub is Map) {
    final prod = pub[kStemServicio[tipo]];
    if (prod is Map) {
      final v = prod['activo_$metodo'];
      if (v is bool) return v;
      // 1.28 (M3-A9): la bandera también puede venir como
      // texto ('0'/'1'): un '0' en texto caía al «todo
      // habilitado» de abajo y el método se ofrecía igual.
      final n = NominaCalc.montoTolerante(v);
      if (n != null) return n != 0;
    }
  }
  // 1.39 (Argón M3A-03a): la clave suelta del guardado
  // optimista (servicio_activo_<stem>_<metodo>), como en
  // precioServicioMetodo: un interruptor apagado sin conexión
  // no puede volver a «activo» al releer los ajustes.
  final suelto = ajustes['servicio_activo_${kStemServicio[tipo]}_$metodo'];
  if (suelto is bool) return suelto;
  final n = NominaCalc.montoTolerante(suelto);
  if (n != null) return n != 0;
  return true;
}

/// 1.15 V5: el checkbox «polvo perdido» de la reversión solo lo
/// ve el dueño (patrón AuthService().isOwner en la pantalla).
/// La regla del servidor no cambia. PURO.
bool mostrarCheckboxPolvoPerdido(bool esDueno) => esDueno;

/// 1.15 V7: totales que muestra el diálogo de venta múltiple.
/// Casa (solo el consumo propio del dueño, rectificación
/// 2026-11-23): total cero y comisión cero; en otro caso, la
/// suma por variantes y la comisión unitaria por dosis. PURO.
({double total, double comision}) totalesVentaMultipleServicio({
  required bool esCasa,
  required int dosisN,
  required int pomosM,
  required double precioSinAgua,
  required double precioConAgua,
  required double comisionUnitaria,
}) {
  if (esCasa) return (total: 0.0, comision: 0.0);
  return (
    total: (dosisN - pomosM) * precioSinAgua + pomosM * precioConAgua,
    comision: comisionUnitaria * dosisN,
  );
}

/// Entradas normalizadas del Historial de Servicios (pantalla
/// ServiciosHistorialScreen, pedido de Jc 2026-10-28): ventas de los
/// 3 tipos (ración = dosis_sin_agua, combo = dosis_con_agua, agua
/// suelta) + salidas sin venta, ordenadas de nuevas a viejas
/// (fecha desc, id desc). PURO. Las ventas reversadas quedan
/// marcadas (yaReversada) y los reversos como tales (esReverso).
/// El llamador ya filtra por rol antes de pasar las listas (el
/// dueño ve todo; el entrenador solo lo suyo; las salidas solo las
/// registra el dueño, así que al entrenador no le llega ninguna).
/// Nombre del comprador de una venta de servicio PARA MOSTRARLO
/// (PURO; nota de campo G-2, 2026-11-09): el espejo trae
/// `cliente_nombre` como cadena VACÍA cuando la venta no
/// identificó cliente (el puente rellena '' desde gym.db, que no
/// guarda nombre) o cuando el cliente ya no existe — y el
/// `?? 'Sin identificar'` de las pantallas solo caza el null, así
/// que el detalle pintaba «Cliente» en blanco y el historial una
/// línea vacía. Orden: nombre propio no vacío → «Cliente <id>»
/// si hay id sin nombre (mismo criterio que el ranking) →
/// 'Sin identificar' (venta de mostrador, legítima: identificar
/// al comprador es opcional en el flujo de venta).
/// 1.31 (Mejoras · nombres únicos): el trío de productos se
/// llama IGUAL en toda la app, como se dice en el mostrador:
/// «Dosis», «Dosis con agua», «Agua». Antes cada pantalla
/// traducía a su manera (Ración/Combo/Pomo de agua/Solo agua/
/// Dosis sin agua…) y el mismo producto tenía cuatro nombres.
String etiquetaTipoServicio(String tipo) => switch (tipo) {
      'dosis_sin_agua' => 'Dosis',
      'dosis_con_agua' => 'Dosis con agua',
      'agua_suelta' => 'Agua',
      _ => tipo,
    };

/// SL-7 (G06-4): etiqueta del método de pago de una venta de
/// Servicios, la de la casa (capitalizada). El código crudo
/// ('efectivo'/'transferencia') nunca llega a pantalla.
/// 1.36 H-B3 (136-732): un método DESCONOCIDO se mapea a
/// «Otro método» en vez de pintarse crudo.
String etiquetaMetodoServicio(String? metodo) => switch (metodo) {
      'efectivo' => 'Efectivo',
      'transferencia' => 'Transferencia',
      null || '' => '',
      _ => 'Otro método',
    };

/// 1.36 H-B3 (136-726): texto de búsqueda de Servicios —
/// minúsculas y sin tildes («pena» encuentra «Peña»). Mapeo
/// 1:1, como el sinTildes de Actividad. PURO.
// 1.49 (A8a-06): memoización acotada — los buscadores
// normalizan los mismos textos por fila y por pulsación.
// Función pura: el resultado por texto es estable.
final _cacheTextoBusquedaServicios = <String, String>{};

String textoBusquedaServicios(String s) {
  final cache = _cacheTextoBusquedaServicios[s];
  if (cache != null) return cache;
  const con = 'áéíóúüñÁÉÍÓÚÜÑ';
  const sin = 'aeiouunAEIOUUN';
  final buf = StringBuffer();
  final bajo = s.toLowerCase();
  for (var i = 0; i < bajo.length; i++) {
    final c = bajo[i];
    final idx = con.indexOf(c);
    buf.write(idx >= 0 ? sin[idx] : c);
  }
  final r = buf.toString();
  if (_cacheTextoBusquedaServicios.length >= 512) {
    _cacheTextoBusquedaServicios.clear();
  }
  _cacheTextoBusquedaServicios[s] = r;
  return r;
}

/// 1.36 H-B3 (136-730): parseo ÚNICO del cliente_id de una
/// venta de Servicios — el espejo puede traerlo como número
/// o como TEXTO y cada lector lo casteaba por su cuenta (con
/// texto, el nombre caía a «Sin identificar» y el ranking
/// descartaba la venta). PURO.
int? parseIdClienteServicio(dynamic crudo) {
  // 1.49 (A8a-10): delega en la implementación única
  // (parseIdToleranteEst, en estadisticas_servicios.dart):
  // num → toInt; texto → parseo recortado; el resto, la
  // stringificación+parseo da el mismo null de antes.
  return parseIdToleranteEst(crudo);
}

/// 1.50 A8a-14: lecturas tolerantes de filas espejo. Una fila
/// con id/monto/cantidad stringificados («12», «350.5») se
/// parsea en vez de tumbar historial, nómina, cuadre o ranking
/// con un TypeError; el camino feliz (num nativo) no cambia.
int enteroToleranteServicio(dynamic v, [int defecto = 0]) {
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim()) ?? defecto;
  return defecto;
}

int? enteroToleranteONullServicio(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim());
  return null;
}

/// 1.50 A8b-21 (PURO): monto ESTRICTO — num pasa, texto
/// numérico recuperable se parsea, y todo lo demás es
/// null (sin confirmar): en precio, comisión y saldo no se
/// supone ninguna cifra. El llamador bloquea solo la
/// operación afectada con su motivo visible.
double? montoEstrictoServicio(dynamic v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v.trim().replaceAll(',', '.'));
  return null;
}

double montoToleranteServicio(dynamic v, [double defecto = 0]) =>
    NominaCalc.montoTolerante(v) ?? defecto;

/// 1.50 A8a-14: texto o null — un valor no textual en una
/// columna de texto ya no revienta el cast.
String? textoONullServicio(dynamic v) => v is String ? v : null;

String nombreClienteVentaServicio(Map<String, dynamic> v) {
  final propio = '${v['cliente_nombre'] ?? ''}'.trim();
  if (propio.isNotEmpty) return propio;
  final cid = parseIdClienteServicio(v['cliente_id']);
  if (cid != null) return 'Cliente $cid';
  return 'Sin identificar';
}

/// Yunque 2.34 (E-2): resolución de nombre de los pomos para
/// el Historial, con las claves REALES del espejo
/// servicio_pomos (`suplemento_id`, `titular_telegram_id`,
/// `es_principal`) — la misma resolución de ServiciosScreen.
/// La copia del Historial leía `producto_id`/`responsable_id`,
/// claves que la fila no trae: todo pomo se llamaba
/// «Suplemento» y toda salida se atribuía a «Mío (dueño)».
/// «Mío (dueño)» SOLO para el pomo principal (es_principal=1);
/// el titular se resuelve por telegram_id contra [personas].
/// PURO.
List<Map<String, dynamic>> resolverPomosHistorial(
  List<Map<String, dynamic>> pomosCrudos,
  Map<int, Map<String, dynamic>> supPorId,
  Map<int, String> personas,
) {
  return <Map<String, dynamic>>[
    for (final p in pomosCrudos)
      {
        ...p,
        'producto_nombre':
            '${supPorId[(p['suplemento_id'] as num?)?.toInt()]?['nombre'] ?? 'Suplemento'}',
        'responsable_nombre': (p['es_principal'] as num?)?.toInt() == 1
            ? 'Mío (dueño)'
            : (personas[LocalDb.normalizarTelegramId(
                    p['titular_telegram_id'])] ??
                // 1.36 H-B3 (136-732): el titular sin resolver
                // se nombra con su id, no «Entrenador» genérico.
                (LocalDb.normalizarTelegramId(p['titular_telegram_id']) !=
                        null
                    ? 'Entrenador #${LocalDb.normalizarTelegramId(p['titular_telegram_id'])}'
                    : 'Entrenador')),
      },
  ];
}

List<Map<String, dynamic>> entradasHistorialServicios({
  required List<Map<String, dynamic>> ventas,
  required List<Map<String, dynamic>> salidas,
  required Set<int> reversadas,
  // X4-04 (Y4): clientes protegidos para la vista del
  // no-dueño (el llamador solo lo puebla cuando quien mira
  // NO es el dueño). Su entrada nace enmascarada: nombre
  // «Cliente protegido 🔒» y monto 0 — ni la fila ni los
  // totales del día del historial enseñan su importe
  // (mismo blindaje que fiados e historial de suplementos).
  Set<int> clientesProtegidosIds = const {},
}) {
  final entradas = <Map<String, dynamic>>[];
  for (final v in ventas) {
    final id = enteroToleranteServicio(v['id']);
    final protegida = clientesProtegidosIds
        .contains(parseIdClienteServicio(v['cliente_id']));
    entradas.add({
      'kind': 'venta',
      'id': id,
      'fecha': '${v['fecha'] ?? ''}',
      'hora': '${v['hora'] ?? ''}',
      'tipo': '${v['tipo'] ?? ''}',
      'cantidad': enteroToleranteServicio(v['cantidad'], 1),
      'cliente': protegida
          ? 'Cliente protegido 🔒'
          : nombreClienteVentaServicio(v),
      'protegida': protegida,
      'vendedorId': v['vendedor_id'],
      'registradoPorId': v['registrado_por'],
      'registradoPor': '${v['registrado_por_nombre'] ?? ''}',
      'monto': protegida
          ? 0.0
          : montoToleranteServicio(v['precio_unitario']) *
              montoToleranteServicio(v['cantidad']),
      'metodo': '${v['metodo'] ?? ''}',
      'casa': esCasaTolerante(v['casa']),
      'esReverso': v['reverso_de'] != null,
      'yaReversada': reversadas.contains(id),
      // 1.31 (Mejoras): el pomo viaja en la entrada: la fila
      // de salida lo nombra y el detalle único lo resuelve.
      'pomoId': enteroToleranteONullServicio(v['pomo_id']),
      // La fila cruda del espejo, para el detalle único del
      // historial (misma forma que usa «Ventas de hoy»).
      'cruda': v,
    });
  }
  for (final s in salidas) {
    entradas.add({
      'kind': 'salida',
      'id': enteroToleranteServicio(s['id']),
      'fecha': '${s['fecha'] ?? ''}',
      // 1.36 H-B3 (136-732): la salida conserva su hora cruda
      // (o «—» si no trae) y su fila/nota para el detalle —
      // antes nacía con hora vacía y sin cruda, y la nota
      // registrada no se podía mostrar.
      'hora': '${s['hora'] ?? ''}'.trim().isEmpty
          ? '—'
          : '${s['hora']}',
      'tipo': '${s['tipo_item'] ?? ''}',
      'cantidad': enteroToleranteServicio(s['dosis']),
      'motivo': '${s['motivo'] ?? ''}',
      'nota': '${s['nota'] ?? s['motivo'] ?? ''}',
      'cruda': s,
      'monto': 0.0,
      'casa': false,
      'esReverso': false,
      'yaReversada': false,
      'pomoId': enteroToleranteONullServicio(s['pomo_id']),
    });
  }
  String f10(Map<String, dynamic> e) {
    // 1.23 AT-07: ordenar por la fecha de negocio (Habana).
    final f = '${e['fecha']}';
    final n = fechaNegocioHabana(e['fecha']);
    return n.isNotEmpty ? n : f;
  }

  entradas.sort((a, b) {
    final porFecha = f10(b).compareTo(f10(a));
    if (porFecha != 0) return porFecha;
    return enteroToleranteServicio(b['id'])
        .compareTo(enteroToleranteServicio(a['id']));
  });
  return entradas;
}

/// 1.31 (Mejoras · Historial elevado): totales de UN día del
/// historial (PURO). Operaciones = todas las entradas del día
/// (ventas, reversos y salidas sin venta). Importe = suma de
/// los montos CON SU SIGNO: el monto del reverso ya nace
/// negativo en `entradasHistorialServicios` (cantidad
/// negativa × precio positivo, convención del servidor), así
/// que netea sumando — la misma regla del cuadre
/// (`_cuadreServiciosDia`). Yunque 3 (K6-1): la rama que
/// volvía a negar el reverso lo SUMABA al día (venta 900 +
/// reverso el mismo día daban 1800 en vez de 0). Las salidas
/// no mueven dinero. Es el número que el encabezado de día
/// enseña.
({int operaciones, double importe, int protegidas})
    totalesDiaHistorialServicios(
        List<Map<String, dynamic>> entradasDelDia) {
  var importe = 0.0;
  var protegidas = 0;
  for (final e in entradasDelDia) {
    if (e['kind'] != 'venta') continue;
    // P-GES-52: las entradas protegidas nacen con monto 0
    // (blindaje X4-04): el importe es el TOTAL VISIBLE y la
    // cabecera lo dice separando cuántas filas son
    // protegidas, en vez de presentar el visible como total.
    if (e['protegida'] == true) {
      protegidas++;
      continue;
    }
    importe += montoToleranteServicio(e['monto']);
  }
  return (
    operaciones: entradasDelDia.length,
    importe: importe,
    protegidas: protegidas
  );
}

/// Buscador del historial de servicios (11/25, PURO): el texto
/// coincide con el cliente, el vendedor, el tipo (en palabras:
/// dosis/dosis con agua/agua — con los alias ración/combo —
/// y también el código crudo) o,
/// en salidas, el motivo. Sin mayúsculas.
bool coincideBusquedaHistorialServicio(
    Map<String, dynamic> e, String texto, String nombreVendedor) {
  // F1F-24: la búsqueda normaliza SIN TILDES en consulta y
  // campos (el contrato de textoBusquedaServicios: «pena»
  // encuentra «Peña»); antes solo bajaba a minúsculas.
  final q = textoBusquedaServicios(texto.trim());
  if (q.isEmpty) return true;
  // 1.31 (Mejoras · nombres únicos): se busca por el nombre
  // nuevo («dosis», «dosis con agua», «agua») y TAMBIÉN por
  // los de antes («ración», «combo», «agua suelta»): la
  // memoria del personal no se reentrena por decreto.
  final tipoTxt = switch ('${e['tipo']}') {
    'dosis_sin_agua' => 'dosis ración',
    'dosis_con_agua' => 'dosis con agua combo',
    'agua_suelta' => 'agua agua suelta',
    _ => '${e['tipo']}',
  };
  final campos = e['kind'] == 'venta'
      ? [
          '${e['cliente']}',
          nombreVendedor,
          tipoTxt,
          '${e['tipo']}',
          '${e['registradoPor']}',
        ]
      : ['${e['motivo']}', tipoTxt, '${e['tipo']}'];
  return textoBusquedaServicios(campos.join(' ')).contains(q);
}

/// Hora de una venta de servicio para su ficha (PURO): la columna
/// `hora` si viene; si no, la hora dentro de `fecha` (filas viejas
/// con fecha ISO completa); si no hay ninguna, '—'.
String horaVentaServicio(Map<String, dynamic> v) {
  final h = '${v['hora'] ?? ''}'.trim();
  if (h.isNotEmpty) return h.length >= 5 ? h.substring(0, 5) : h;
  final f = '${v['fecha'] ?? ''}';
  if (f.length >= 16) return f.substring(11, 16);
  return '—';
}

/// Nombre del pomo de una venta para su ficha (PURO): la etiqueta
/// «Nombre · Categoría» si el pomo está en [pomos] (pomos activos
/// con producto_nombre ya resuelto); sin pomo → época de lotes;
/// pomo no resuelto → 'Pomo #id'.
String nombrePomoVenta(
    Map<String, dynamic> v, List<Map<String, dynamic>> pomos) {
  final pomoId = (v['pomo_id'] as num?)?.toInt();
  if (pomoId == null) return 'Época de lotes (sin pomo)';
  for (final p in pomos) {
    if ((p['id'] as num?)?.toInt() == pomoId) {
      return '${p['producto_nombre'] ?? 'Pomo $pomoId'}';
    }
  }
  return 'Pomo $pomoId';
}

/// Venta original de un reverso (PURO): la fila de [todas] con
/// id == reverso_de, o null si no es reverso o no está.
/// Primer método habilitado del producto (efectivo antes que
/// transferencia) o null si ambos están deshabilitados. Lo usan el
/// formulario de venta y el speed dial (ítems 5 y 7). PURO.
String? primerMetodoServicioActivo(
    Map<String, dynamic> ajustes, String tipo) {
  for (final m in const ['efectivo', 'transferencia']) {
    if (metodoServicioActivo(ajustes, tipo, m)) return m;
  }
  return null;
}

/// 1.39 (Argón M3A-03c): precio que enseña el botón de venta
/// de [tipo] — el del primer método ACTIVO con precio > 0
/// (efectivo antes que transferencia); 0 si ningún método
/// activo tiene precio. Antes se resolvía el primer método
/// activo a secas: con efectivo activo en 0 y transferencia
/// en 400 el botón moría en «Precio sin fijar» siendo
/// vendible, y con ambos métodos apagados caía al legacy y
/// el botón se habilitaba para rebotar al tocarlo. PURO.
double precioBotonVentaServicio(
    Map<String, dynamic> ajustes, String tipo) {
  for (final m in const ['efectivo', 'transferencia']) {
    if (!metodoServicioActivo(ajustes, tipo, m)) continue;
    final precio = precioServicioMetodo(ajustes, tipo, m);
    if (precio > 0) return precio;
  }
  return 0;
}

/// 1.39 (Argón M3A-08): ¿el payload [p] de una venta en cola
/// «parece» la venta SIMPLE que se está registrando? (el
/// predicado de confirmarSiPareceDuplicado, T16). Entre
/// dosis avisa aunque cambie el subtipo; sin cliente
/// identificado no avisa (comercio normal) — SALVO el
/// Consumo Casa del dueño, que no lleva cliente: casa contra
/// casa del dueño sí avisa (antes esa rama era inalcanzable
/// y el doble registro del consumo propio nunca avisaba).
/// Entre dosis con cantidad > 1 no se exige igualdad exacta
/// de cantidad: una múltiple mixta previa deja ops parciales
/// (M y N−M) que nunca igualan a N. PURO.
bool pareceDuplicadaVentaSimple(
  Map<String, dynamic> p, {
  required String tipo,
  required int cantidad,
  required int? clienteId,
  required bool casa,
}) {
  final tipoOk = tipo.startsWith('dosis')
      ? '${p['tipo']}'.startsWith('dosis')
      : '${p['tipo']}' == tipo;
  if (!tipoOk) return false;
  final cantidadOk = (tipo.startsWith('dosis') && cantidad > 1) ||
      (p['cantidad'] as num?)?.toInt() == cantidad;
  if (!cantidadOk) return false;
  if (casa) {
    return p['casa'] == true && p['beneficiario'] == 'dueno';
  }
  if (clienteId == null) return false;
  return (p['cliente_id'] as num?)?.toInt() == clienteId &&
      (p['casa'] == true) == casa;
}

/// 1.39 (Argón M3A-08): la gemela de la venta MÚLTIPLE —
/// mismo trato al Consumo Casa del dueño sin cliente (la
/// múltiple nunca exigió igualdad de cantidad). PURO.
bool pareceDuplicadaVentaMultiple(
  Map<String, dynamic> p, {
  required int? clienteId,
  required bool casa,
}) {
  if (!'${p['tipo']}'.startsWith('dosis')) return false;
  if (casa) {
    return p['casa'] == true && p['beneficiario'] == 'dueno';
  }
  if (clienteId == null) return false;
  return (p['cliente_id'] as num?)?.toInt() == clienteId &&
      (p['casa'] == true) == casa;
}

// ------------------------------------------------------------------
// Cálculos puros (testeables sin BD)
// ------------------------------------------------------------------

// 1.49 (A8a-03): caché de payloads decodificados por IDENTIDAD
// de la fila de la cola. Las derivaciones (lote, pomo, agua,
// cuadre, nómina…) recorren la MISMA lista de ops una y otra
// vez y cada paseo volvía a hacer jsonDecode del mismo texto.
// La fila de la cola es inmutable mientras vive el objeto (el
// payload se escribe al encolar y no se muta en memoria), así
// que decodificar una vez por objeto es exacto.
final _cachePayloadOp =
    Expando<Map<String, dynamic>>('payloadDeOp');

Map<String, dynamic> _payloadDeOp(Map<String, dynamic> op) {
  final cache = _cachePayloadOp[op];
  if (cache != null) return cache;
  Map<String, dynamic> p;
  try {
    final d = jsonDecode(op['payload'] as String);
    if (d is Map<String, dynamic>) {
      p = d;
    } else {
      // 1.49 DIN2-4-26 (b): un payload ilegible ya no se traga en
      // silencio como «1 unidad a 0» en los cuadres: queda
      // bitácora con la identidad de la op para poder rastrearla.
      developer.log(
        'payload de op ilegible (no es un mapa JSON)',
        name: 'servicios.payloadDeOp',
        error: 'op_uuid=${op['op_uuid']} tipo=${op['tipo']}',
      );
      _payloadOpIlegible[op] = true;
      p = <String, dynamic>{};
    }
  } catch (e) {
    developer.log(
      'payload de op ilegible (JSON no decodifica)',
      name: 'servicios.payloadDeOp',
      error: 'op_uuid=${op['op_uuid']} tipo=${op['tipo']}: $e',
    );
    _payloadOpIlegible[op] = true;
    p = <String, dynamic>{};
  }
  _cachePayloadOp[op] = p;
  return p;
}

/// 1.50 A8a-15: marca de payload ILEGIBLE por identidad de
/// fila (la pone [_payloadDeOp] cuando el JSON no decodifica
/// o no es un mapa: su `{}` de cortesía es indistinguible
/// de un payload vacío legítimo sin esta marca).
final _payloadOpIlegible = Expando<bool>('payloadOpIlegible');

/// 1.50 A8a-15: ¿el payload de esta op es ilegible? (Fuerza
/// la decodificación si aún no pasó por [_payloadDeOp].)
bool esPayloadOpIlegible(Map<String, dynamic> op) {
  _payloadDeOp(op);
  return _payloadOpIlegible[op] ?? false;
}

/// 1.50 A8a-15: el payload de la op o NULL si es ilegible —
/// la vía para los cálculos de dinero/stock: lo ilegible se
/// EXCLUYE de todos los totales (saldo, cuadre, ventas de
/// hoy y nómina), nunca se inventa «1 unidad a 0».
Map<String, dynamic>? payloadDeOpONull(Map<String, dynamic> op) =>
    esPayloadOpIlegible(op) ? null : _payloadDeOp(op);

/// 1.50 A8a-15: cuántas ops de la lista son ilegibles —
/// alimenta el aviso visible «ops no contadas:
/// ilegibles/sin fecha» de las pantallas de Servicios.
int contarOpsIlegiblesServicios(List<Map<String, dynamic>> ops) =>
    ops.where(esPayloadOpIlegible).length;

/// 1.49 (A8a-08): construcción ÚNICA del conjunto de op_uuid ya
/// espejados (ventas + salidas) que usan las tres derivaciones
/// de saldo (lote, pomo, agua). La dedup es la de F1F-22 (1.48)
/// y su forma exacta se conserva tal cual; antes cada
/// derivación reconstruía el conjunto por su cuenta y podían
/// divergir. 1.50 A8a-18: el '' de una fila sin op_uuid YA NO
/// entra en el conjunto — una op pendiente sin UUID se creía
/// espejada por ese '' y desaparecía de los derivados.
Set<String> _uuidsEspejoDe(
  List<Map<String, dynamic>> ventas,
  List<Map<String, dynamic>> salidas,
) {
  return <String>{
    for (final v in ventas)
      if ('${v['op_uuid'] ?? ''}'.isNotEmpty) '${v['op_uuid']}',
    for (final s in salidas)
      if ('${s['op_uuid'] ?? ''}'.isNotEmpty) '${s['op_uuid']}',
  };
}

/// 1.49 (A8a-08): ventas ya reversadas en el espejo (por
/// venta_id), base de la dedup F1F-22 de reversos compartida
/// por las derivaciones de lote, pomo y agua.
Set<int> _reversosEspejadosDe(List<Map<String, dynamic>> ventas) {
  return <int>{
    for (final v in ventas)
      if ((v['reverso_de'] as num?) != null)
        (v['reverso_de'] as num).toInt(),
  };
}

/// 1.49 (A8a-09): fecha de negocio de una op en cola, en UN
/// sitio. La política histórica (F1F-21): fecha del payload →
/// creada_ts de la fila → (solo si [sinFechaEsHoy]) hoy. Las
/// tres lecturas que recorren la cola (conteo del sello,
/// ventas de hoy y cuadre) comparten esta cadena; la nómina
/// usa su propia regla y NO pasa por aquí.
/// 1.50 A8a-16: los tres llamadores (conteo, ventas de hoy
/// y cuadre) piden ya sinFechaEsHoy: false — la op sin
/// ninguna fecha NO se imputa a «hoy» (contaba hoy cada día
/// en el cuadre); queda fuera de los totales diarios y la
/// cuenta el aviso de ops no contadas de A8a-15.
String _fechaOpEnCola(
  Map<String, dynamic> op,
  Map<String, dynamic> p, {
  bool sinFechaEsHoy = true,
}) {
  var f = fechaNegocioHabana(p['fecha']);
  if (f.isEmpty) f = fechaNegocioHabana(op['creada_ts']);
  if (f.isEmpty && sinFechaEsHoy) f = hoyHabanaIso();
  return f;
}

/// Saldo derivado de un lote: espejo + ops pendientes cuyo op_uuid
/// aún no aparece en el espejo (las ya espejadas no se descuentan
/// dos veces). PURO.
/// v1.13.0: el saldo suma `dosis_repuestas` (espejo; la reposición
/// optimista local ya vive en la fila del espejo, así que las ops
/// `reponer_lote` pendientes NO se suman aquí: doble conteo si se
/// hiciera). Los reversos pendientes restauran por venta espejo.
int saldoLoteDesde({
  required Map<String, dynamic> lote,
  required List<Map<String, dynamic>> ventasEspejo,
  required List<Map<String, dynamic>> salidasEspejo,
  required List<Map<String, dynamic>> opsPendientes,
}) {
  var saldo = (lote['dosis_iniciales'] as num?)?.toInt() ?? 0;
  saldo += (lote['dosis_repuestas'] as num?)?.toInt() ?? 0;
  final uuidsEspejo = _uuidsEspejoDe(ventasEspejo, salidasEspejo);
  for (final v in ventasEspejo) {
    saldo -= (v['cantidad'] as num?)?.toInt() ?? 0;
  }
  for (final s in salidasEspejo) {
    saldo -= (s['dosis'] as num?)?.toInt() ?? 0;
  }
  final loteId = (lote['id'] as num?)?.toInt();
  // Para resolver reversos pendientes: venta espejo por id.
  final ventaPorId = <int, Map<String, dynamic>>{
    for (final v in ventasEspejo)
      if ((v['id'] as num?) != null) (v['id'] as num).toInt(): v,
  };
  // F1F-22: un reverso por venta_id entre espejados y
  // pendientes (dos reversos pendientes de la misma venta
  // — p. ej. el creado en otro teléfono — restauraban dos
  // veces el stock).
  final reversosYa = _reversosEspejadosDe(ventasEspejo);
  for (final op in opsPendientes) {
    final uuid = '${op['op_uuid'] ?? ''}';
    // 1.50 A8a-18: una op sin UUID nunca cuenta como espejada.
    if (uuid.isNotEmpty && uuidsEspejo.contains(uuid)) continue;
    final p = _payloadDeOp(op);
    // 1.50 A8a-15: la op ilegible queda FUERA de este
    // total (no inventa «1 unidad a 0» ni fecha de hoy).
    if (esPayloadOpIlegible(op)) continue;
    switch ('${op['tipo']}') {
      case 'venta_servicio':
        if ((p['lote_id'] as num?)?.toInt() == loteId) {
          saldo -= (p['cantidad'] as num?)?.toInt() ?? 1;
        }
      case 'salida_servicio':
        if ((p['lote_id'] as num?)?.toInt() == loteId) {
          saldo -= (p['dosis'] as num?)?.toInt() ?? 0;
        }
      case 'revertir_venta_servicio':
        final ventaId = (p['venta_id'] as num?)?.toInt();
        if (ventaId != null && reversosYa.add(ventaId)) {
          final orig = ventaPorId[ventaId];
          if (orig != null &&
              (orig['lote_id'] as num?)?.toInt() == loteId) {
            saldo += (orig['cantidad'] as num?)?.toInt() ?? 0;
          }
        }
    }
  }
  return saldo;
}

/// 1.15 (pomos): saldo derivado de un pomo — espejo + ops
/// pendientes cuyo op_uuid aún no aparece en el espejo. PURO.
/// Base: asignadas − repartidas (el principal reparte; el pomo del
/// entrenador nace con repartidas 0). Las ventas/salidas del espejo
/// filtran por pomo_id (las viejas con pomo_id NULL no restan: su
/// saldo ya quedó migrado). El relleno pendiente se deriva: al
/// principal le resta, al destino le suma; si el servidor lo
/// rechaza, la op desaparece de pendientes y la derivación deja de
/// contarla SIN tocar la fila espejo (ajuste Argón MEDIO).
({int asignadas, int repartidas, int ventas, int salidas, int saldo})
    _componentesPomo({
  required Map<String, dynamic> pomo,
  required List<Map<String, dynamic>> ventasEspejo,
  required List<Map<String, dynamic>> salidasEspejo,
  required List<Map<String, dynamic>> opsPendientes,
}) {
  // Paseo ÚNICO del pomo (espejo + ops en cola): el saldo de la
  // cabecera y el desglose del pie salen de ESTAS mismas cuentas
  // y no pueden volver a contradecirse (Argón Servicios #4: el
  // desglose leía solo el espejo y con una venta en cola la
  // cabecera decía 28 y el pie seguía sumando 30).
  final pomoId = (pomo['id'] as num?)?.toInt();
  var asignadas = (pomo['dosis_asignadas'] as num?)?.toInt() ?? 0;
  var repartidas = (pomo['dosis_repartidas'] as num?)?.toInt() ?? 0;
  // Filtro DENTRO (igual que siempre): una lista sin filtrar
  // jamás debe drenar el pomo. Las ventas viejas con pomo_id
  // NULL y las de otro pomo quedan fuera por construcción.
  final ventasFiltradas = ventasEspejo
      .where((v) => (v['pomo_id'] as num?)?.toInt() == pomoId)
      .toList();
  final salidasFiltradas = salidasEspejo
      .where((s) => (s['pomo_id'] as num?)?.toInt() == pomoId)
      .toList();
  var ventas = 0;
  for (final v in ventasFiltradas) {
    ventas += (v['cantidad'] as num?)?.toInt() ?? 0;
  }
  var salidas = 0;
  for (final s in salidasFiltradas) {
    salidas += (s['dosis'] as num?)?.toInt() ?? 0;
  }
  final uuidsEspejo =
      _uuidsEspejoDe(ventasFiltradas, salidasFiltradas);
  final ventaPorId = <int, Map<String, dynamic>>{
    for (final v in ventasFiltradas)
      if ((v['id'] as num?) != null) (v['id'] as num).toInt(): v,
  };
  // F1F-22: dedup de reversos por venta_id (espejados +
  // pendientes), como en saldoLoteDesde.
  final reversosYa = _reversosEspejadosDe(ventasFiltradas);
  final esPrincipal = (pomo['es_principal'] as num?)?.toInt() == 1;
  for (final op in opsPendientes) {
    final uuid = '${op['op_uuid'] ?? ''}';
    // 1.50 A8a-18: una op sin UUID nunca cuenta como espejada.
    if (uuid.isNotEmpty && uuidsEspejo.contains(uuid)) continue;
    final p = _payloadDeOp(op);
    // 1.50 A8a-15: la op ilegible queda FUERA de este
    // total (no inventa «1 unidad a 0» ni fecha de hoy).
    if (esPayloadOpIlegible(op)) continue;
    switch ('${op['tipo']}') {
      case 'venta_servicio':
        if ((p['pomo_id'] as num?)?.toInt() == pomoId) {
          ventas += (p['cantidad'] as num?)?.toInt() ?? 1;
        }
      case 'salida_servicio':
        if ((p['pomo_id'] as num?)?.toInt() == pomoId) {
          salidas += (p['dosis'] as num?)?.toInt() ?? 0;
        }
      case 'revertir_venta_servicio':
        final ventaId = (p['venta_id'] as num?)?.toInt();
        if (ventaId != null && reversosYa.add(ventaId)) {
          final orig = ventaPorId[ventaId];
          if (orig != null) {
            ventas -= (orig['cantidad'] as num?)?.toInt() ?? 0;
          }
        }
      case 'reponer_pomo':
        final dosis = (p['dosis'] as num?)?.toInt() ?? 0;
        // Solo el principal DEL MISMO producto: sin este chequeo,
        // un relleno pendiente de otro producto drenaba este
        // principal en local. El id del payload DEBE ser no nulo;
        // null == null es true en Dart y restaría sin producto.
        final supOp = (p['suplemento_id'] as num?)?.toInt();
        if (esPrincipal &&
            supOp != null &&
            supOp == (pomo['suplemento_id'] as num?)?.toInt()) {
          repartidas += dosis;
        } else if ((p['pomo_destino_id'] as num?)?.toInt() == pomoId) {
          asignadas += dosis;
        }
    }
  }
  return (
    asignadas: asignadas,
    repartidas: repartidas,
    ventas: ventas,
    salidas: salidas,
    saldo: asignadas - repartidas - ventas - salidas,
  );
}

int saldoPomoDesde({
  required Map<String, dynamic> pomo,
  required List<Map<String, dynamic>> ventasEspejo,
  required List<Map<String, dynamic>> salidasEspejo,
  required List<Map<String, dynamic>> opsPendientes,
}) {
  return _componentesPomo(
    pomo: pomo,
    ventasEspejo: ventasEspejo,
    salidasEspejo: salidasEspejo,
    opsPendientes: opsPendientes,
  ).saldo;
}

/// v1.8.1 (idea de Jc 2026-10-23): acumulado de servicios de UN
/// cliente para su ficha — detectar frecuentes («este cliente ha
/// comprado 15 raciones de pre-entreno») y hacerles ofertas o
/// regalos Casa. PURO. Los reversos llevan cantidad NEGATIVA
/// (convención del servidor), así que todo netea sumando con
/// signo. El importe excluye las filas Casa (no son compra); las
/// cantidades Casa SÍ cuentan como consumo recibido.
({int dosis, int pomos, double importe}) resumenServiciosDeCliente(
    List<Map<String, dynamic>> ventas) {
  var dosis = 0;
  var pomos = 0;
  var importe = 0.0;
  for (final v in ventas) {
    final cant = (v['cantidad'] as num?)?.toInt() ?? 0;
    final tipo = '${v['tipo']}';
    if (tipo == 'agua_suelta') {
      pomos += cant;
    } else if (tipo == 'dosis_sin_agua' || tipo == 'dosis_con_agua') {
      dosis += cant;
    }
    if (!esCasaTolerante(v['casa'])) {
      importe +=
          ((v['precio_unitario'] as num?)?.toDouble() ?? 0) * cant;
    }
  }
  return (dosis: dosis, pomos: pomos, importe: importe);
}

/// (saldo, CPP) del agua común: replay de movimientos espejo en
/// orden de id + ops pendientes en orden de cola. El CPP sigue la
/// fórmula de Argón E1: al entrar agua, CPP = (saldo×CPP +
/// cant×costo) / (saldo + cant); con saldo ≤ 0, CPP = costo nuevo.
/// PURO.
({int saldo, double cpp}) aguaDesde({
  required List<Map<String, dynamic>> movimientosEspejo,
  required List<Map<String, dynamic>> opsPendientes,
  // FIN-14 de Argón (1.20): ventas del espejo para resolver
  // los reversos pendientes (venta_id -> tipo/cantidad).
  List<Map<String, dynamic>> ventasEspejo = const [],
}) {
  var saldo = 0;
  var cpp = 0.0;
  final uuidsEspejo =
      _uuidsEspejoDe(movimientosEspejo, const <Map<String, dynamic>>[]);
  // F1F-22: reversos ya espejados (reverso_de en ventas).
  final reversosAguaYa = _reversosEspejadosDe(ventasEspejo);
  // 1.49 (A8a-03): índice por id construido UNA vez — antes
  // cada reverso pendiente rescaneba la lista de ventas
  // (_ventaPorIdAgua, escaneo lineal por reverso).
  final ventaPorIdAgua = <int, Map<String, dynamic>>{
    for (final v in ventasEspejo)
      if ((v['id'] as num?) != null) (v['id'] as num).toInt(): v,
  };
  final movs = [...movimientosEspejo]
    ..sort((a, b) => ((a['id'] as num?)?.toInt() ?? 0)
        .compareTo((b['id'] as num?)?.toInt() ?? 0));
  void entrada(int cant, double costo) {
    if (cant <= 0) return;
    cpp = saldo <= 0 ? costo : (saldo * cpp + cant * costo) / (saldo + cant);
    saldo += cant;
  }

  void salida(int cant) {
    // Solo para ops pendientes, donde la cantidad viaja POSITIVA.
    saldo -= cant;
  }

  for (final m in movs) {
    final cant = (m['cantidad'] as num?)?.toInt() ?? 0;
    if ('${m['tipo']}' == 'entrada') {
      entrada(cant, (m['costo_unitario'] as num?)?.toDouble() ?? 0);
    } else {
      // CONVENCIÓN DEL ESPEJO: las salidas ya traen la cantidad en
      // NEGATIVO (así las guarda gym.db); se suman tal cual.
      saldo += cant;
    }
  }
  for (final op in opsPendientes) {
    final uuid = '${op['op_uuid'] ?? ''}';
    // 1.50 A8a-18: una op sin UUID nunca cuenta como espejada.
    if (uuid.isNotEmpty && uuidsEspejo.contains(uuid)) continue;
    final p = _payloadDeOp(op);
    // 1.50 A8a-15: la op ilegible queda FUERA de este
    // total (no inventa «1 unidad a 0» ni fecha de hoy).
    if (esPayloadOpIlegible(op)) continue;
    switch ('${op['tipo']}') {
      case 'reponer_agua':
        entrada((p['cantidad'] as num?)?.toInt() ?? 0,
            (p['costo_unitario'] as num?)?.toDouble() ?? 0);
      case 'venta_servicio':
        // El subtipo de la venta viaja en el campo 'tipo' del
        // PAYLOAD (el 'tipo' de la fila ops_queue es 'venta_servicio').
        final subtipo = '${p['tipo'] ?? ''}';
        if (subtipo == 'dosis_con_agua' || subtipo == 'agua_suelta') {
          salida((p['cantidad'] as num?)?.toInt() ?? 1);
        }
      case 'salida_servicio':
        // Ítem 11: la salida de AGUA pendiente resta del stock común
        // (las de dosis no llevan tipo_item y no tocan el agua).
        if ('${p['tipo_item'] ?? ''}' == 'agua') {
          salida((p['cantidad'] as num?)?.toInt() ?? 0);
        }
      case 'revertir_venta_servicio':
        // FIN-14 de Argón (1.20): el reverso pendiente devuelve
        // el pomo que la venta original consumió (mismo patrón
        // que saldoPomoDesde/saldoLoteDesde). Sin esto, el stock
        // local de agua no se recuperaba hasta el pull.
        // F1F-22: una sola vez por venta_id.
        final ventaIdAgua = (p['venta_id'] as num?)?.toInt();
        final orig = (ventaIdAgua != null &&
                reversosAguaYa.add(ventaIdAgua))
            ? ventaPorIdAgua[ventaIdAgua]
            : null;
        if (orig != null) {
          final subtipo = '${orig['tipo'] ?? ''}';
          if (subtipo == 'dosis_con_agua' ||
              subtipo == 'agua_suelta') {
            saldo += (orig['cantidad'] as num?)?.toInt() ?? 0;
          }
        }
    }
  }
  return (saldo: saldo, cpp: cpp);
}

// 1.49 (A8a-03): _ventaPorIdAgua (escaneo lineal por reverso)
// desaparece: aguaDesde indexa las ventas por id una sola vez.

/// v1.13.0 (Bloque 4, Argón ajuste 1): bloqueo de stock SEPARADO
/// dosis vs pomos — nunca un interruptor único. PURO.
///
/// - Dosis sin agua: se apaga solo si el DUEÑO ve saldo 0 («No
///   quedan dosis en tu pomo»). Al entrenador ciego NUNCA se le
///   bloquea por saldo del pomo (regla pomo ciego, antes lote ciego
///   1.9.0 ítem 6: el servidor nunca rechaza por stock teórico);
///   su botón solo se apaga sin pomo o sin precio.
/// - Dosis con agua: igual que sin agua, y además se apaga sin pomos
///   («Sin pomos de agua en stock») para todos.
/// - Agua suelta: solo depende de los pomos (para todos).
/// Sin precio fijado, cualquier botón se apaga («Precio sin fijar»).
({bool habilitado, String? motivo}) estadoBotonVentaServicio({
  required String tipo,
  required bool tienePomo,
  required int dosisRestantes,
  required int pomos,
  required bool esDueno,
  required double precio,
}) {
  if (precio <= 0) {
    return (habilitado: false, motivo: 'Precio sin fijar');
  }
  if (tipo == 'agua_suelta') {
    if (pomos <= 0) {
      return (habilitado: false, motivo: 'Sin pomos de agua en stock');
    }
    return (habilitado: true, motivo: null);
  }
  if (!tienePomo) {
    return (habilitado: false, motivo: 'Sin pomo activo');
  }
  if (esDueno && dosisRestantes <= 0) {
    return (
      habilitado: false,
      motivo: 'No quedan dosis en tu pomo',
    );
  }
  if (tipo == 'dosis_con_agua' && pomos <= 0) {
    return (habilitado: false, motivo: 'Sin pomos de agua en stock');
  }
  return (habilitado: true, motivo: null);
}

/// 1.36 H-B3 (136-732): el estado del botón con el contrato
/// completo que la UI necesita — código estable, severidad y
/// etiqueta corta — sin romper el par (habilitado, motivo)
/// que ya consume la pantalla. PURO.
({bool habilitado, String codigo, String severidad, String etiquetaCorta, String? motivo})
    estadoBotonVentaServicioDetallado({
  required String tipo,
  required bool tienePomo,
  required int dosisRestantes,
  required int pomos,
  required bool esDueno,
  required double precio,
}) {
  final base = estadoBotonVentaServicio(
    tipo: tipo,
    tienePomo: tienePomo,
    dosisRestantes: dosisRestantes,
    pomos: pomos,
    esDueno: esDueno,
    precio: precio,
  );
  if (base.habilitado) {
    return (
      habilitado: true,
      codigo: 'ok',
      severidad: 'ok',
      etiquetaCorta: 'Vender',
      motivo: null,
    );
  }
  final (codigo, severidad, corta) = switch (base.motivo) {
    'Precio sin fijar' => ('precio_sin_fijar', 'aviso', 'Sin precio'),
    'Sin pomos de agua en stock' => ('sin_pomos_agua', 'bloqueo', 'Sin agua'),
    'Sin pomo activo' => ('sin_pomo', 'bloqueo', 'Sin pomo'),
    'No quedan dosis en tu pomo' => ('sin_dosis', 'bloqueo', 'Sin dosis'),
    _ => ('bloqueado', 'bloqueo', 'No disponible'),
  };
  return (
    habilitado: false,
    codigo: codigo,
    severidad: severidad,
    etiquetaCorta: corta,
    motivo: base.motivo,
  );
}

/// 1.36 H-B3 (136-732): excepción TIPADA de Servicios — las
/// validaciones de registrar/revertir lanzan esto (con
/// código) en vez de Exception sueltas sin clasificar.
/// [toString] devuelve solo el mensaje: los snacks que ya
/// pintaban `e.toString()` no cambian.
class ServicioError implements Exception {
  final String codigo;
  final String mensaje;
  const ServicioError(this.codigo, this.mensaje);
  @override
  String toString() => mensaje;
}

/// v1.13.0: desglose del saldo de un lote para la tarjeta del dueño
/// (iniciales + reposiciones − ventas − salidas). PURO: recibe las
/// filas del espejo ya filtradas por lote.
({int iniciales, int repuestas, int ventas, int salidas, int saldo})
    desgloseLote({
  required Map<String, dynamic> lote,
  required List<Map<String, dynamic>> ventasEspejo,
  required List<Map<String, dynamic>> salidasEspejo,
}) {
  var ventas = 0;
  for (final v in ventasEspejo) {
    ventas += (v['cantidad'] as num?)?.toInt() ?? 0;
  }
  var salidas = 0;
  for (final s in salidasEspejo) {
    salidas += (s['dosis'] as num?)?.toInt() ?? 0;
  }
  final iniciales = (lote['dosis_iniciales'] as num?)?.toInt() ?? 0;
  final repuestas = (lote['dosis_repuestas'] as num?)?.toInt() ?? 0;
  return (
    iniciales: iniciales,
    repuestas: repuestas,
    ventas: ventas,
    salidas: salidas,
    saldo: iniciales + repuestas - ventas - salidas,
  );
}

/// 1.15 (pomos): desglose del saldo de un pomo para la tarjeta del
/// dueño (asignadas − repartidas − ventas − salidas). PURO: filtra
/// por pomo_id dentro (las viejas con NULL no cuentan).
({int asignadas, int repartidas, int ventas, int salidas, int saldo})
    desglosePomo({
  required Map<String, dynamic> pomo,
  required List<Map<String, dynamic>> ventasEspejo,
  required List<Map<String, dynamic>> salidasEspejo,
  required List<Map<String, dynamic>> opsPendientes,
}) {
  // Argón Servicios #4: el desglose sale del MISMO paseo que el
  // saldo (espejo + cola); antes leía solo el espejo y el pie de
  // la tarjeta contradecía a la cabecera con ops en cola.
  return _componentesPomo(
    pomo: pomo,
    ventasEspejo: ventasEspejo,
    salidasEspejo: salidasEspejo,
    opsPendientes: opsPendientes,
  );
}

/// v1.13.0 (E3): ¿sigue abierta la ventana de Deshacer? 15 segundos
/// exactos desde el cobro. PURO. La segunda condición (op aún
/// 'pendiente', synced == 0) la verifica [deshacerVentaServicio]
/// contra ops_queue: una op ya subida o con retención forzada no se
/// puede deshacer aunque no hayan pasado los 15 s.
bool puedeDeshacerVenta(DateTime cobradoEn, DateTime ahora) =>
    ahora.difference(cobradoEn) <= const Duration(seconds: 15) &&
    !ahora.isBefore(cobradoEn);

/// 1.36 H-B3 (136-732): segundos que quedan de la ventana de
/// Deshacer (15 s), para que la barra de deshacer muestre el
/// tiempo restante en vez de durar a ciegas. PURO.
int segundosRestantesDeshacer(DateTime cobradoEn, DateTime ahora) {
  final restantes =
      15 - ahora.difference(cobradoEn).inSeconds;
  if (restantes < 0) return 0;
  if (restantes > 15) return 15;
  return restantes;
}

/// 1.36 H-B3 (136-732): por qué el ranking salió vacío —
/// «sin ventas» no es lo mismo que «solo Casa/pendientes o
/// sin monto» y la UI lo distingue. PURO.
///
/// 1.39 G-A-36: con protegidos excluidos (vista del
/// no-dueño), el motivo se juzga sobre las ventas VISIBLES:
/// si solo compraron protegidos, para quien mira no hay
/// ventas — no se afirma que «solo hay Casa» ni se delata
/// que existe actividad oculta.
String motivoRankingVacio(
  List<Map<String, dynamic>> ventas,
  List<Map<String, dynamic>> ranking, {
  Set<int> clientesProtegidosIds = const {},
}) {
  if (ranking.isNotEmpty) return '';
  final visibles = clientesProtegidosIds.isEmpty
      ? ventas
      : ventas
          .where((v) => !clientesProtegidosIds
              .contains(parseIdClienteServicio(v['cliente_id'])))
          .toList();
  if (visibles.isEmpty) return 'sin_ventas';
  return 'solo_casa_o_sin_monto';
}

// ------------------------------------------------------------------
// Lecturas locales (espejo + pendientes)
// ------------------------------------------------------------------

/// Argón Servicios #6: ids de ventas con un reverso YA en la
/// cola (aún no espejado). Las pantallas los suman a las
/// reversadas del espejo para ocultar el botón de revertir:
/// sin esto, el botón seguía visible hasta sincronizar y se
/// podía encolar una segunda reversión (y su segunda merma).
Future<Set<int>> reversosPendientesVentaIds() async {
  final ids = <int>{};
  for (final op in await _opsServicioPendientes()) {
    if ('${op['tipo']}' != 'revertir_venta_servicio') continue;
    final vid = (_payloadDeOp(op)['venta_id'] as num?)?.toInt();
    if (vid != null) ids.add(vid);
  }
  return ids;
}

/// Ops de Servicios en cola (acceso público para las pantallas
/// que componen vistas con espejo + pendientes).
Future<List<Map<String, dynamic>>> opsPendientesServicios() =>
    _opsServicioPendientes();

/// 1.28 (M3-B4), PURO: conteo del SELLO DE FRESCURA — cuántas
/// ops de Servicios siguen en la cola con fecha de negocio
/// dentro de [desde, hasta] (ISO; null = sin cota) y cuántas
/// de ellas son VENTAS. 1.36 H-B3 (136-730): una op sin fecha
/// en el payload toma su fecha de la fila de la cola
/// (creada_ts) — ya no cuenta en cualquier período. Lo usan el cuadre («incluye N operaciones
/// por sincronizar», solo hoy) y las estadísticas («no
/// incluye N ventas por sincronizar», el período visible):
/// sin el sello, una cifra calculada solo del espejo parecía
/// definitiva llevando ventas sin subir dentro.
({int total, int ventas}) contarOpsServiciosEnCola(
  List<Map<String, dynamic>> ops, {
  String? desde,
  String? hasta,
}) {
  var total = 0;
  var ventas = 0;
  for (final op in ops) {
    final p = _payloadDeOp(op);
    // 1.50 A8a-15: la op ilegible queda FUERA de este
    // total (no inventa «1 unidad a 0» ni fecha de hoy).
    if (esPayloadOpIlegible(op)) continue;
    // 1.36 H-B3 (136-730): una op SIN fecha en el payload ya
    // no cuenta en cualquier período: su fecha es la de la
    // fila de la cola (creada_ts). 1.50 A8a-16: sin
    // creada_ts tampoco cuenta — ya no se imputa a «hoy».
    // La cadena vive en _fechaOpEnCola (A8a-09).
    final fechaP = _fechaOpEnCola(op, p, sinFechaEsHoy: false);
    if (desde != null && fechaP.compareTo(desde) < 0) continue;
    if (hasta != null && fechaP.compareTo(hasta) > 0) continue;
    total++;
    if ('${op['tipo']}' == 'venta_servicio') ventas++;
  }
  return (total: total, ventas: ventas);
}

/// 1.28 (M3-C5), PURO: las filas de «Ventas de hoy» que aún
/// viven SOLO en la cola (la venta se cobró en este teléfono
/// y el espejo todavía no la trae). Cada fila nace con la
/// MISMA forma que una fila del espejo más la marca
/// `'en_cola': true`, para que la lista la pinte con su chip
/// «Por sincronizar» y el predicado de visibilidad de la
/// pantalla la filtre con la misma regla que a las espejo.
/// Se descartan las que ya bajaron al espejo (por op_uuid) y
/// las de otro día. [nombresCliente] resuelve el nombre del
/// cliente por id (la pantalla lo trae del espejo de
/// clientes); [personas] nombra al que registró por su
/// telegram id, como hace la pantalla con las filas espejo.
List<Map<String, dynamic>> ventasHoyDesdeCola({
  required List<Map<String, dynamic>> ops,
  required Set<String> uuidsEspejo,
  required String fechaIso,
  required Map<int, String> nombresCliente,
  required Map<int, String> personas,
  // 1.39 (Argón M3A-07b): paridad con la regla S-4 del
  // cuadre (filasNominaDesdeCola): la op sin telegram_id
  // sellado (legada o sin sesión al encolar) se atribuye al
  // usuario de ESTE dispositivo; sin el respaldo, una venta
  // offline de agua del entrenador (sin vendedor_id en el
  // payload) no satisfacía visibleParaMi y desaparecía de
  // «Ventas de hoy» hasta sincronizar.
  int? tidSesion,
}) {
  final out = <Map<String, dynamic>>[];
  for (final op in ops) {
    if ('${op['tipo']}' != 'venta_servicio') continue;
    final uuid = '${op['op_uuid'] ?? ''}';
    if (uuid.isNotEmpty && uuidsEspejo.contains(uuid)) continue;
    final p = _payloadDeOp(op);
    // 1.50 A8a-15: la op ilegible queda FUERA de este
    // total (no inventa «1 unidad a 0» ni fecha de hoy).
    if (esPayloadOpIlegible(op)) continue;
    // F1F-21: fecha ausente o '' cae a creada_ts de la op
    // (antes '' se trataba como «hoy» y la venta contaba
    // en el día equivocado cada día que siguiera en cola).
    // La cadena vive en _fechaOpEnCola (A8a-09).
    final fechaP = _fechaOpEnCola(op, p, sinFechaEsHoy: false);
    if (fechaP != fechaIso) continue;
    final autor =
        LocalDb.normalizarTelegramId(op['telegram_id']) ?? tidSesion;
    final clienteId = (p['cliente_id'] as num?)?.toInt();
    out.add({
      'id': null,
      'en_cola': true,
      'op_uuid': uuid,
      'tipo': '${p['tipo'] ?? ''}',
      'cantidad': (p['cantidad'] as num?)?.toInt() ?? 1,
      'precio_unitario': (p['precio_unitario'] as num?)?.toDouble() ?? 0,
      'metodo': p['metodo'],
      'casa': p['casa'] == true ? 1 : 0,
      'cliente_id': clienteId,
      'cliente_nombre': clienteId == null
          ? 'Sin identificar'
          : (nombresCliente[clienteId] ?? 'Sin identificar'),
      'pomo_id': (p['pomo_id'] as num?)?.toInt(),
      'vendedor_id': (p['vendedor_id'] as num?)?.toInt() ?? autor,
      'registrado_por': autor,
      'registrado_por_nombre': personas[autor] ?? '',
      'responsable_efectivo_id':
          (p['responsable_efectivo_id'] as num?)?.toInt(),
      'comision_unitaria':
          (p['comision_unitaria'] as num?)?.toDouble() ?? 0,
      'fecha': fechaP,
      'hora': p['hora'],
      'reverso_de': null,
    });
  }
  return out;
}

/// 1.29 (Oleada 2, D-B2-01 + reglas H-05 de Argón), PURO:
/// las filas EXTRA que la foto de nómina suma al espejo de
/// ventas de servicios para no esperar a que el sync baje
/// lo que este teléfono ya vendió:
///
/// - Cada op `venta_servicio` aún en cola se convierte a
///   una fila con la MISMA forma que una del espejo, para
///   que pase por LA MISMA función de atribución del
///   espejo (`NominaCalc.comisionDosisDesdeVentas`): la
///   comisión es de quien la GANÓ. El payload de la venta
///   no trae comision_entrenador_id: quien gana es el
///   vendedor del payload y, si falta, el autor de la op
///   (su columna telegram_id; en su defecto [tidSesion],
///   porque las ops en cola son del usuario de ESTE
///   dispositivo — la regla S-4 del cuadre).
/// - Deduplicación por op_uuid (P-13): una venta que ya
///   bajó al espejo (su op_uuid está entre las filas del
///   espejo) NO se suma otra vez desde la cola.
/// - Cada op `revertir_venta_servicio` pendiente CANCELA
///   su venta objetivo antes de sumar: si el objetivo es
///   una venta del espejo, se emite la fila sintética del
///   reverso (cantidad y comisión negadas, fechada el día
///   de la op: el reverso resta en el mes en que ocurre,
///   la regla de `comisionDosisDesdeVentas`), con la
///   atribución copiada de la original. Si el reverso ya
///   bajó al espejo (hay fila con reverso_de = venta_id)
///   no se duplica, y dos reversos pendientes de la misma
///   venta netean una sola vez (el servidor rechaza el
///   segundo). Los reversos solo apuntan a ventas del
///   espejo (su payload trae el venta_id del espejo; una
///   venta aún en cola se retira con Deshacer, que borra
///   la op, no con reverso).
///
/// La VENTANA de mes no se aplica aquí: la aplica la
/// función de atribución sobre la fecha de cada fila con
/// su regla de calendario Habana — la fecha del payload
/// viaja cruda a propósito, para que la fila de cola y la
/// del espejo pasen por la MISMA conversión.
List<Map<String, dynamic>> filasNominaDesdeCola({
  required List<Map<String, dynamic>> ventasEspejo,
  required List<Map<String, dynamic>> ops,
  int? tidSesion,
}) {
  final uuidsEspejo = <String>{
    // 1.50 A8a-18: sin el '' (ver _uuidsEspejoDe).
    for (final v in ventasEspejo)
      if ('${v['op_uuid'] ?? ''}'.isNotEmpty) '${v['op_uuid']}',
  };
  final espejoPorId = <int, Map<String, dynamic>>{
    for (final v in ventasEspejo)
      if ((v['id'] as num?) != null) (v['id'] as num).toInt(): v,
  };
  final yaReversadas = <int>{
    for (final v in ventasEspejo)
      if ((v['reverso_de'] as num?) != null)
        (v['reverso_de'] as num).toInt(),
  };
  final out = <Map<String, dynamic>>[];
  // Primero los reversos: su neteo no depende de las
  // ventas en cola (solo apuntan al espejo).
  for (final op in ops) {
    if ('${op['tipo']}' != 'revertir_venta_servicio') continue;
    final uuid = '${op['op_uuid'] ?? ''}';
    if (uuid.isNotEmpty && uuidsEspejo.contains(uuid)) continue;
    final ventaId = (_payloadDeOp(op)['venta_id'] as num?)?.toInt();
    if (ventaId == null || yaReversadas.contains(ventaId)) continue;
    yaReversadas.add(ventaId);
    final orig = espejoPorId[ventaId];
    if (orig == null) continue;
    final comMonto = (orig['comision_monto'] as num?)?.toDouble();
    out.add({
      'id': null,
      'en_cola': true,
      'op_uuid': uuid,
      'tipo': '${orig['tipo'] ?? ''}',
      'cantidad': -((orig['cantidad'] as num?)?.toInt() ?? 0),
      'precio_unitario':
          (orig['precio_unitario'] as num?)?.toDouble() ?? 0,
      'metodo': orig['metodo'],
      'casa': orig['casa'],
      // F1F-23: el espejo puede traer cliente_id como TEXTO:
      // el cast a num lanzaba TypeError y tumbaba la foto
      // de nómina entera mientras el reverso siguiera
      // pendiente. Se parsea con el lector tolerante único.
      'cliente_id': parseIdClienteServicio(orig['cliente_id']),
      'vendedor_id': (orig['vendedor_id'] as num?)?.toInt(),
      'registrado_por': orig['registrado_por'],
      'comision_entrenador_id': orig['comision_entrenador_id'],
      'comision_unitaria':
          (orig['comision_unitaria'] as num?)?.toDouble() ?? 0,
      if (comMonto != null) 'comision_monto': -comMonto,
      // La fecha del reverso es la de su op (creada_ts):
      // resta en el mes en que se revierte, no en el de
      // la venta.
      'fecha': '${op['creada_ts'] ?? ''}',
      'reverso_de': ventaId,
    });
  }
  // Después las ventas que aún viven solo en la cola.
  for (final op in ops) {
    if ('${op['tipo']}' != 'venta_servicio') continue;
    final uuid = '${op['op_uuid'] ?? ''}';
    if (uuid.isNotEmpty && uuidsEspejo.contains(uuid)) continue;
    final p = _payloadDeOp(op);
    // 1.50 A8a-15: la op ilegible queda FUERA de este
    // total (no inventa «1 unidad a 0» ni fecha de hoy).
    if (esPayloadOpIlegible(op)) continue;
    final autor = (op['telegram_id'] as num?)?.toInt() ?? tidSesion;
    final vendedor = (p['vendedor_id'] as num?)?.toInt() ?? autor;
    out.add({
      'id': null,
      'en_cola': true,
      'op_uuid': uuid,
      'tipo': '${p['tipo'] ?? ''}',
      'cantidad': (p['cantidad'] as num?)?.toInt() ?? 1,
      'precio_unitario':
          (p['precio_unitario'] as num?)?.toDouble() ?? 0,
      'metodo': p['metodo'],
      'casa': p['casa'] == true ? 1 : 0,
      'cliente_id': (p['cliente_id'] as num?)?.toInt(),
      'vendedor_id': vendedor,
      'registrado_por': autor,
      // Quien gana la comisión de una venta en cola es su
      // vendedor (el payload no trae comision_entrenador_id;
      // es lo que el servidor fijará al aplicar la op).
      'comision_entrenador_id': vendedor,
      'comision_unitaria':
          (p['comision_unitaria'] as num?)?.toDouble() ?? 0,
      // 1.29 (ajuste de Argón al código, H-04): si el
      // payload trae comision_monto (el total del agua), la
      // fila lo propaga como hacen el reverso y el cuadre
      // del día; sin él, la atribución recalcularía la
      // comisión de memoria y podría no cuadrar con el
      // espejo cuando la venta baje.
      if ((p['comision_monto'] as num?) != null)
        'comision_monto': (p['comision_monto'] as num).toDouble(),
      // H-04: la fecha cae a la de creación de la op si el
      // payload no la trae — una fecha vacía dejaba la venta
      // FUERA del mes en la atribución de nómina hasta que
      // bajaba el espejo.
      // F1F-21: '' tampoco es fecha — el ?? no caía a
      // creada_ts con el string vacío presente.
      'fecha': (p['fecha'] != null && '${p['fecha']}'.isNotEmpty)
          ? '${p['fecha']}'
          : '${op['creada_ts'] ?? ''}',
      'reverso_de': null,
    });
  }
  return out;
}

/// 1.29 (Oleada 2, FB-14), PURO: cuántas ventas de
/// servicio en cola son atribuibles a [telegramId] con la
/// atribución de la foto de nómina (la de
/// [filasNominaDesdeCola]: gana el vendedor del payload;
/// si falta, el autor de la op; si falta, [tidSesion]).
/// Las ya espejadas no cuentan (por op_uuid). Es el N del
/// aviso honesto al liquidar la nómina: «en ESTE teléfono
/// quedan N ventas sin subir».
int ventasEnColaDeEntrenador({
  required List<Map<String, dynamic>> ops,
  required Set<String> uuidsEspejo,
  required int telegramId,
  int? tidSesion,
}) {
  var n = 0;
  for (final op in ops) {
    if ('${op['tipo']}' != 'venta_servicio') continue;
    final uuid = '${op['op_uuid'] ?? ''}';
    if (uuid.isNotEmpty && uuidsEspejo.contains(uuid)) continue;
    final p = _payloadDeOp(op);
    // 1.50 A8a-15: la op ilegible queda FUERA de este
    // total (no inventa «1 unidad a 0» ni fecha de hoy).
    if (esPayloadOpIlegible(op)) continue;
    final autor = (op['telegram_id'] as num?)?.toInt() ?? tidSesion;
    final gana = LocalDb.normalizarTelegramId(p['comision_entrenador_id']) ??
        (p['vendedor_id'] as num?)?.toInt() ??
        autor;
    if (gana == telegramId) n++;
  }
  return n;
}

/// 1.28 (M3-B8): repite la ÚLTIMA venta de dosis registrada
/// en este teléfono (la meta `ultima_venta_servicio` que
/// guarda la pantalla de Servicios tras cada venta): mismo
/// producto, mismo pomo, mismo método y MISMA cantidad —
/// para el siguiente cliente del mostrador, en un toque
/// desde Mi Turno. Se repite también el cliente si la venta
/// original lo llevaba (p. ej. una venta a la Casa con su
/// cliente): sin él, la validación de la Casa la rechazaría.
/// El pomo ya inactivo o sin saldo hace fallar la llamada
/// con el error del servicio, que la UI enseña tal cual.
/// Devuelve los op_uuid creados.
Future<List<String>> repetirUltimaVentaServicio(
  Map<String, dynamic> ultima, {
  required int topePomosAgua,
  // 1.32 Compuertas (fila X-3): el actor de la repetición,
  // con el mismo criterio que en la venta original (la
  // guarda de la Casa mira a quien opera, no al vendedor
  // atribuido, que al repetir sigue sin ser el dueño).
  required bool actorEsDueno,
}) async {
  final metodo = textoONullServicio(ultima['metodo']);
  final pomoId = (ultima['pomo_id'] as num?)?.toInt();
  final clienteId = (ultima['cliente_id'] as num?)?.toInt();
  final casa = ultima['casa'] == true;
  // ARG136-12: los roles de la venta original viajan en el
  // descriptor y se propagan: antes vendedorEsDueno iba
  // fijo a false y vendedor/responsable se perdían (para
  // las ventas de entrenador de hoy false/null ES lo
  // correcto; un descriptor de venta del dueño repetía
  // con comisión y sin atribución). Descriptor legado sin
  // los campos = comportamiento de siempre.
  final vendedorEsDueno = ultima['vendedor_es_dueno'] == true;
  final vendedorId = (ultima['vendedor_id'] as num?)?.toInt();
  final responsableEfectivoId =
      (ultima['responsable_efectivo_id'] as num?)?.toInt();
  // 1.49 DIN2-4-17 (b): el beneficiario y la comisión pactada
  // también se propagan. Sin beneficiario, repetir un Consumo
  // Casa SIEMPRE lanzaba en el registrador (Casa exige
  // beneficiario 'dueno') y la dosis física quedaba sin
  // asiento; el descriptor que no lo trae lo deriva de la
  // propia marca Casa, que solo existe para el dueño.
  final beneficiario = textoONullServicio(ultima['beneficiario']) ??
      (casa ? 'dueno' : null);
  final comisionUnitaria =
      (ultima['comision_unitaria'] as num?)?.toDouble();
  if ('${ultima['forma'] ?? 'simple'}' == 'multiple') {
    return registrarVentaMultipleServicio(
      pomoId: pomoId ?? 0,
      dosisN: (ultima['dosis_n'] as num?)?.toInt() ?? 1,
      pomosM: (ultima['pomos_m'] as num?)?.toInt() ?? 0,
      metodo: metodo,
      vendedorEsDueno: vendedorEsDueno,
      actorEsDueno: actorEsDueno,
      vendedorId: vendedorId,
      responsableEfectivoId: responsableEfectivoId,
      clienteId: clienteId,
      casa: casa,
      beneficiario: beneficiario,
      comisionUnitaria: comisionUnitaria,
      // El entrenador no ve los saldos (regla dura): su tope
      // local de dosis es el centinela, como en el diálogo de
      // venta; el pomo valida lo suyo contra el espejo.
      topeDosis: 999999,
      topePomos: topePomosAgua,
    );
  }
  return [
    await registrarVentaServicio(
      tipo: '${ultima['tipo'] ?? 'dosis_sin_agua'}',
      pomoId: pomoId,
      cantidad: (ultima['cantidad'] as num?)?.toInt() ?? 1,
      metodo: metodo,
      vendedorEsDueno: vendedorEsDueno,
      actorEsDueno: actorEsDueno,
      vendedorId: vendedorId,
      responsableEfectivoId: responsableEfectivoId,
      clienteId: clienteId,
      casa: casa,
      beneficiario: beneficiario,
      comisionUnitaria: comisionUnitaria,
    ),
  ];
}

/// P-GES-23 (1.48): importe que costaría HOY repetir la venta
/// del descriptor de «Otra igual», con los precios VIGENTES
/// por método ([precioServicioMetodo] sobre los ajustes). Es
/// la cifra que la confirmación de Mi Turno nombra ANTES de
/// guardar la repetición: producto e importe a la vista, no
/// un snack después. Casa (consumo del dueño) = 0, como en
/// el registro. PURO.
double importeRepeticionOtraIgual(
    Map<String, dynamic> ultima, Map<String, dynamic> ajustes) {
  if (ultima['casa'] == true) return 0;
  final metodo = '${ultima['metodo'] ?? 'efectivo'}';
  if ('${ultima['forma'] ?? 'simple'}' == 'multiple') {
    final n = (ultima['dosis_n'] as num?)?.toInt() ?? 0;
    final m = (ultima['pomos_m'] as num?)?.toInt() ?? 0;
    return (n - m) *
            precioServicioMetodo(ajustes, 'dosis_sin_agua', metodo) +
        m * precioServicioMetodo(ajustes, 'dosis_con_agua', metodo);
  }
  final tipo = '${ultima['tipo'] ?? 'dosis_sin_agua'}';
  final cant = (ultima['cantidad'] as num?)?.toInt() ?? 1;
  return cant * precioServicioMetodo(ajustes, tipo, metodo);
}

Future<List<Map<String, dynamic>>> _opsServicioPendientes(
    {DatabaseExecutor? txn}) async {
  // 1.28 (M3-A2): lectura de DINERO (pendingOpsLectura:
  // pendiente + enviada + error), no la del push. Con
  // pendingOps, una op en estado 'enviada' (subida, aún sin
  // espejar) desaparecía de TODOS los derivados — saldos de
  // pomo/lote, stock de agua, cuadre — y la app dejaba vender
  // dosis que ya no quedaban (sobreventa «enviada» cazada por
  // las auditorías de la 1.28). La deduplicación por op_uuid
  // contra el espejo ya vive en las derivaciones puras
  // (saldoPomoDesde/saldoLoteDesde/aguaDesde/cuadre), así que
  // una op enviada que ya bajó al espejo no cuenta dos veces.
  final ops = await LocalDb.instance.pendingOpsLectura(txn: txn);
  const tipos = {
    'venta_servicio',
    'salida_servicio',
    'revertir_venta_servicio',
    'reponer_agua',
    'crear_lote_servicio',
    'reponer_pomo', // 1.15 (pomos)
    'abrir_bote_servicio',
    'cerrar_lote_servicio',
    'cerrar_bote_servicio',
  };
  return ops.where((o) => tipos.contains('${o['tipo']}')).toList();
}

Future<int> saldoLoteLocal(int loteId) async {
  final lotes = await LocalDb.instance.allMirror('servicio_lotes');
  final lote = lotes.where((l) => (l['id'] as num?)?.toInt() == loteId);
  if (lote.isEmpty) return 0;
  // 1.28 (M3-A11): filas del lote vía mirrorPorCampo (filtradas
  // en SQLite) en vez de decodificar los espejos enteros de
  // ventas y salidas para quedarse con un lote.
  final ventas = await LocalDb.instance
      .mirrorPorCampo('servicio_ventas', 'lote_id', loteId);
  final salidas = await LocalDb.instance
      .mirrorPorCampo('servicio_salidas', 'lote_id', loteId);
  return saldoLoteDesde(
    lote: lote.first,
    ventasEspejo: ventas,
    salidasEspejo: salidas,
    opsPendientes: await _opsServicioPendientes(),
  );
}

Future<({int saldo, double cpp})> stockAguaLocal(
    {DatabaseExecutor? txn}) async {
  final movs = await LocalDb.instance
      .allMirror('servicio_agua_movimientos', txn: txn);
  final ops = await _opsServicioPendientes(txn: txn);
  // 1.28 (M3-A11): aguaDesde solo usa el espejo de ventas para
  // resolver los reversos PENDIENTES por venta_id: se traen
  // solo esas ventas por PK en vez de decodificar el espejo
  // entero en cada lectura de stock.
  final idsReversos = <int>{
    for (final op in ops)
      if ('${op['tipo']}' == 'revertir_venta_servicio')
        if ((_payloadDeOp(op)['venta_id'] as num?)?.toInt() != null)
          (_payloadDeOp(op)['venta_id'] as num).toInt(),
  };
  // (A8a-03: el payload de cada op se decodifica una sola vez
  // gracias a la caché por identidad de _payloadDeOp.)
  // `var` y no `final`: DIN2-4-19 (b) reasigna abajo la lista
  // añadiendo las filas reverso ya espejadas.
  var ventas = idsReversos.isEmpty
      ? const <Map<String, dynamic>>[]
      : await LocalDb.instance.mirrorPorIds(
          'servicio_ventas', idsReversos.toList(),
          txn: txn);
  // 1.49 DIN2-4-19 (b): también las filas REVERSO ya espejadas
  // de esas ventas (reverso_de = id de la original). Sin ellas,
  // reversosAguaYa nacía vacío en esta ruta y un reverso ya
  // espejado con su op aún en cola devolvía el agua DOS veces.
  if (idsReversos.isNotEmpty) {
    final conReversos = [...ventas];
    for (final id in idsReversos) {
      conReversos.addAll(await LocalDb.instance.mirrorPorCampo(
          'servicio_ventas', 'reverso_de', id,
          txn: txn));
    }
    ventas = conReversos;
  }
  return aguaDesde(
    movimientosEspejo: movs,
    opsPendientes: ops,
    ventasEspejo: ventas,
  );
}

/// Lotes activos con su saldo local, del responsable indicado
/// (o todos si [responsableId] es null).
Future<List<Map<String, dynamic>>> lotesActivosLocal(
    {int? responsableId}) async {
  final lotes = await LocalDb.instance.allMirror('servicio_lotes');
  // 1.49 (A8a-02): ventas/salidas POR LOTE vía mirrorPorCampo
  // (filtradas en SQLite), como ya hace saldoLoteLocal — antes
  // se decodificaban los espejos COMPLETOS de ventas y salidas
  // y se filtraban en memoria por lote: el coste crecía con
  // todo el historial del gym en cada lectura.
  final ops = await _opsServicioPendientes();
  final out = <Map<String, dynamic>>[];
  for (final l in lotes) {
    if ('${l['estado']}' != 'activo') continue;
    if (responsableId != null &&
        LocalDb.normalizarTelegramId(l['responsable_id']) !=
            responsableId) {
      continue;
    }
    final id = (l['id'] as num?)?.toInt();
    if (id == null) continue;
    final saldo = saldoLoteDesde(
      lote: l,
      ventasEspejo: await LocalDb.instance
          .mirrorPorCampo('servicio_ventas', 'lote_id', id),
      salidasEspejo: await LocalDb.instance
          .mirrorPorCampo('servicio_salidas', 'lote_id', id),
      opsPendientes: ops,
    );
    out.add({...l, 'saldo_local': saldo});
  }
  return out;
}

/// Saldo local de un pomo (espejo + pendientes).
Future<int> saldoPomoLocal(int pomoId, {DatabaseExecutor? txn}) async {
  final pomos =
      await LocalDb.instance.allMirror('servicio_pomos', txn: txn);
  final pomo = pomos.where((l) => (l['id'] as num?)?.toInt() == pomoId);
  if (pomo.isEmpty) return 0;
  // 1.39 (G-D-01): sin contadores en la fila espejo (vista
  // recortada del no-dueño) el saldo no es derivable en
  // este teléfono: se devuelve 0 («sin conocimiento»), no
  // una cifra parcial. El único consumo que bloquea con
  // este valor es el del dueño (registrarVentaServicio),
  // y la fila del dueño siempre trae los contadores.
  // 1.39 (Argón M3A-05): la discriminación es por VALOR, no
  // por presencia de la clave: si una serialización trae
  // 'dosis_asignadas': null, containsKey daba «con
  // contadores» y el saldo salía −(ventas+salidas).
  if (pomo.first['dosis_asignadas'] == null) return 0;
  // 1.28 (M3-A11): ventas/salidas del pomo vía mirrorPorCampo
  // (filtradas en SQLite, con el mismo ejecutor) en vez de
  // decodificar los espejos enteros: esta lectura corre dentro
  // de la transacción de cada venta y con el historial crecido
  // el coste era lineal en TODAS las ventas del gym.
  final ventas = await LocalDb.instance
      .mirrorPorCampo('servicio_ventas', 'pomo_id', pomoId, txn: txn);
  final salidas = await LocalDb.instance
      .mirrorPorCampo('servicio_salidas', 'pomo_id', pomoId, txn: txn);
  return saldoPomoDesde(
    pomo: pomo.first,
    ventasEspejo: ventas,
    salidasEspejo: salidas,
    opsPendientes: await _opsServicioPendientes(txn: txn),
  );
}

/// 1.25 T95, PURO: fracción del medidor de un pomo =
/// saldo sobre asignadas. Sin asignadas conocidas o
/// sin saldo, medidor vacío (no se inventa el total).
double fraccionSaldoPomo({int? saldo, int? asignadas}) {
  if (saldo == null || asignadas == null || asignadas <= 0) {
    return 0;
  }
  final f = saldo / asignadas;
  if (f.isNaN || f < 0) return 0;
  return f > 1 ? 1 : f;
}

/// Pomos activos con su saldo local, del titular indicado
/// (o todos si [titularId] es null). El principal viaja con
/// es_principal = 1; los de entrenador, con su titular_telegram_id.
Future<List<Map<String, dynamic>>> pomosActivosLocal(
    {int? titularId}) async {
  final pomos = await LocalDb.instance.allMirror('servicio_pomos');
  // 1.49 (A8a-02): ventas/salidas POR POMO vía mirrorPorCampo
  // (filtradas en SQLite), como ya hace saldoPomoLocal — antes
  // se decodificaban los espejos COMPLETOS de ventas y salidas
  // y se filtraban en memoria por pomo: el coste crecía con
  // todo el historial del gym en cada lectura.
  final ops = await _opsServicioPendientes();
  final out = <Map<String, dynamic>>[];
  for (final l in pomos) {
    if ((l['activo'] as num?)?.toInt() != 1) continue;
    if (titularId != null &&
        LocalDb.normalizarTelegramId(l['titular_telegram_id']) !=
            titularId) {
      continue;
    }
    final id = (l['id'] as num?)?.toInt();
    if (id == null) continue;
    // 1.39 (G-D-01): si la fila espejo NO trae los
    // contadores (la vista del servidor los recorta para
    // el no-dueño), el saldo es DESCONOCIDO en este
    // teléfono y se publica como null — jamás como una
    // cifra derivada de sumandos parciales (antes salía
    // −(ventas+salidas), un número falso). El dueño
    // siempre recibe los contadores: su saldo no cambia.
    // 1.39 (Argón M3A-05): por VALOR, no por containsKey —
    // la clave presente en null también es «sin
    // contadores».
    final saldo = l['dosis_asignadas'] != null
        ? saldoPomoDesde(
            pomo: l,
            ventasEspejo: await LocalDb.instance
                .mirrorPorCampo('servicio_ventas', 'pomo_id', id),
            salidasEspejo: await LocalDb.instance
                .mirrorPorCampo('servicio_salidas', 'pomo_id', id),
            opsPendientes: ops,
          )
        : null;
    out.add({...l, 'saldo_local': saldo});
  }
  return out;
}

/// Dosis sin repartir de un bote (espejo): rendimiento − Σ lotes.
/// v1.13.0: las reposiciones también salen del «sin repartir» del
/// mismo bote (el lote repuesto crece a costa del pool sin asignar).
Future<int> sinRepartirLocal(int boteId, {DatabaseExecutor? txn}) async {
  final botes =
      await LocalDb.instance.allMirror('servicio_botes', txn: txn);
  final bote =
      botes.where((b) => (b['id'] as num?)?.toInt() == boteId).toList();
  if (bote.isEmpty) return 0;
  final rend = (bote.first['dosis_rendimiento'] as num?)?.toInt() ?? 0;
  var repartidas = 0;
  for (final l
      in await LocalDb.instance.allMirror('servicio_lotes', txn: txn)) {
    if ((l['bote_id'] as num?)?.toInt() == boteId) {
      repartidas += (l['dosis_iniciales'] as num?)?.toInt() ?? 0;
      repartidas += (l['dosis_repuestas'] as num?)?.toInt() ?? 0;
      // Los sobrantes de lotes cerrados vuelven a «sin repartir».
      repartidas -= (l['conteo_cierre'] as num?)?.toInt() ?? 0;
    }
  }
  // Auditoría 1.21 B-11: derivar también las ops crear_lote YA
  // encoladas para este bote — sin esto, dos creaciones seguidas
  // (o un doble toque) pasaban ambas el chequeo local porque la
  // primera aún no bajó al espejo, y el servidor rechazaba la
  // segunda a incidencias.
  for (final op in await _opsServicioPendientes(txn: txn)) {
    if ('${op['tipo']}' != 'crear_lote_servicio') continue;
    try {
      final p = jsonDecode(op['payload'] as String) as Map<String, dynamic>;
      if ((p['bote_id'] as num?)?.toInt() == boteId) {
        repartidas += (p['dosis'] as num?)?.toInt() ?? 0;
      }
    } catch (_) {}
  }
  return rend - repartidas;
}

/// Ventas de servicios de un cliente (ficha, solo lectura),
/// recientes primero.
Future<List<Map<String, dynamic>>> historialServiciosCliente(
    int clienteId) async {
  // v61 (P1): precorte por la columna cliente_id; el where
  // original se queda como residual exacto (solo acepta num,
  // la columna también normaliza ids en texto) y el orden
  // recientes-primero se sigue aplicando igual.
  final ventas = await LocalDb.instance
      .servicioVentasPorFiltro(clienteId: clienteId);
  // 1.36 H-B3 (136-730): el filtro usa el helper compartido
  // (ids en texto incluidos) y el orden es por la fecha de
  // NEGOCIO habanera — la misma que entradasHistorialServicios
  // — no por el texto crudo de fecha.
  // 1.49 (A8a-04): decorate-sort-undecorate — la fecha de
  // negocio se calcula UNA vez por fila antes de ordenar,
  // no en cada comparación del sort.
  final decoradas = <({Map<String, dynamic> v, String clave})>[
    for (final v in ventas)
      if (parseIdClienteServicio(v['cliente_id']) == clienteId)
        (
          v: v,
          clave: () {
            final f = fechaNegocioHabana(v['fecha']);
            return f.isNotEmpty ? f : '${v['fecha']}';
          }(),
        ),
  ]..sort((a, b) {
      final porFecha = b.clave.compareTo(a.clave);
      if (porFecha != 0) return porFecha;
      return ((b.v['id'] as num?)?.toInt() ?? 0)
          .compareTo((a.v['id'] as num?)?.toInt() ?? 0);
    });
  return [for (final d in decoradas) d.v];
}

/// Cuadre corto del día de un vendedor (diseño base §5): ventas del
/// día desde el espejo + sus ops de venta aún pendientes (las ops en
/// cola son del usuario del dispositivo por definición).
Future<Map<String, dynamic>> cuadreServiciosDia(
        int telegramId, String fechaIso) =>
    _cuadreServiciosDia(
      fechaIso,
      cuenta: (tid) => tid == telegramId,
      cuentaEfectivo: (tid) => tid == telegramId,
    );

/// Cuadre del gym (9/25): mismos totales sin filtrar por persona.
/// Ventas, comisiones y Casa cuentan para el gym sea quien sea el
/// rol (incluido null en reversos viejos). El efectivo solo cuenta
/// responsables NO null: el servidor deja responsable en null a
/// propósito cuando el dueño revierte una venta entregada porque
/// ese reverso NO mueve efectivo (el dinero ya se entregó);
/// contarlo en el gym pintaría un -1500 fantasma el día del reverso.
Future<Map<String, dynamic>> cuadreServiciosDiaGym(String fechaIso) =>
    _cuadreServiciosDia(
      fechaIso,
      cuenta: (_) => true,
      cuentaEfectivo: (tid) => tid != null,
    );

Future<Map<String, dynamic>> _cuadreServiciosDia(
  String fechaIso, {
  required bool Function(int?) cuenta,
  required bool Function(int?) cuentaEfectivo,
}) async {
  var dosisSin = 0, dosisCon = 0, aguas = 0, casaN = 0;
  var efectivo = 0.0, transferencia = 0.0, comision = 0.0;
  // Ítem 8: el cuadre se reparte por ROLES — las ventas cuentan al
  // VENDEDOR, el efectivo a entregar al RESPONSABLE y la comisión a
  // quien la gana. Sin columnas de roles (filas previas al ítem 8)
  // todo recae en quien registró, como antes.
  void sumar(
      String tipo,
      int cant,
      double precio,
      double com,
      double? montoCom,
      String? metodo,
      bool esCasa,
      int? vendedor,
      int? responsable,
      int? comisionero) {
    if (esCasa) {
      if (cuenta(vendedor)) casaN += cant;
      return;
    }
    if (cuenta(vendedor)) {
      switch (tipo) {
        case 'dosis_sin_agua':
          dosisSin += cant;
        case 'dosis_con_agua':
          dosisCon += cant;
        case 'agua_suelta':
          aguas += cant;
      }
      if (metodo == 'transferencia') {
        transferencia += precio * cant;
      }
    }
    if (metodo != 'transferencia' && cuentaEfectivo(responsable)) {
      efectivo += precio * cant;
    }
    if (cuenta(comisionero)) {
      comision += montoCom ?? com * cant;
    }
  }

  // 10/25 (rendimiento): solo las ventas del día, vía
  // mirrorPorFecha + el índice idx_servicio_ventas_fecha, en vez
  // de decodificar el espejo completo en Dart. La deduplicación
  // de ops pendientes sigue siendo exacta: una op con fecha del
  // día solo puede tener su fila espejo en el día, y una op sin
  // fecha que ya se espejó otro día no está en el conjunto del
  // día ni como espejo (no se cuenta dos veces).
  final uuidsEspejo = <String>{};
  // Para el reverso pendiente (más abajo): ventas del día por id
  // y originales ya neteadas por un reverso ESPEJADO del día.
  final ventasDiaPorId = <int, Map<String, dynamic>>{};
  final reversosEspejados = <int>{};
  for (final v in await LocalDb.instance
      .mirrorPorFecha('servicio_ventas', 'fecha', fechaIso, fechaIso)) {
    // 1.50 A8a-18: el '' no entra en el conjunto de espejados.
    if ('${v['op_uuid'] ?? ''}'.isNotEmpty) {
      uuidsEspejo.add('${v['op_uuid']}');
    }
    if (fechaNegocioHabana(v['fecha']) == fechaIso) {
      final vid = (v['id'] as num?)?.toInt();
      if (vid != null) ventasDiaPorId[vid] = v;
      final revDe = (v['reverso_de'] as num?)?.toInt();
      if (revDe != null) reversosEspejados.add(revDe);
      final reg = LocalDb.normalizarTelegramId(v['registrado_por']);
      // Reverso (2026-10-30, caso -1500): el servidor fija los roles
      // del reverso a propósito (copia del original o null deliberado:
      // el dueño que revierte una venta entregada deja responsable en
      // null porque el pendiente del entrenador no se toca). Jamás
      // inventar atribución con registrado_por: el fallback caía el
      // -1500 en el dueño. El fallback solo queda para filas viejas
      // sin columnas de roles (previas al ítem 8).
      final esReverso = (v['reverso_de'] as num?) != null;
      int? rol(Object? valor) {
        final id = LocalDb.normalizarTelegramId(valor);
        return id ?? (esReverso ? null : reg);
      }
      sumar(
        '${v['tipo']}',
        (v['cantidad'] as num?)?.toInt() ?? 0,
        (v['precio_unitario'] as num?)?.toDouble() ?? 0,
        (v['comision_unitaria'] as num?)?.toDouble() ?? 0,
        (v['comision_monto'] as num?)?.toDouble(),
        textoONullServicio(v['metodo']),
        esCasaTolerante(v['casa']),
        rol(v['vendedor_id']),
        rol(v['responsable_efectivo_id']),
        rol(v['comision_entrenador_id']),
      );
    }
  }
  final opsPendientes = await _opsServicioPendientes();
  for (final op in opsPendientes) {
    if ('${op['tipo']}' != 'venta_servicio') continue;
    if ('${op['op_uuid'] ?? ''}'.isNotEmpty &&
        uuidsEspejo.contains('${op['op_uuid']}')) {
      continue;
    }
    final p = _payloadDeOp(op);
    // 1.50 A8a-15: la op ilegible queda FUERA de este
    // total (no inventa «1 unidad a 0» ni fecha de hoy).
    if (esPayloadOpIlegible(op)) continue;
    // F1F-21: misma regla que ventasHoyDesdeCola — fecha
    // ausente o '' se resuelve desde creada_ts; 1.50
    // A8a-16: sin creada_ts ya no manda «hoy». La cadena
    // vive en _fechaOpEnCola (A8a-09).
    final fechaP = _fechaOpEnCola(op, p, sinFechaEsHoy: false);
    if (fechaP != fechaIso) {
      continue;
    }
    // 1.23 S-4 (Argón H-03): las filas locales de ops_queue no
    // siempre traen telegram_id; sin fallback, la venta
    // pendiente de un entrenador no se atribuía a nadie en su
    // propio cuadre hasta sincronizar. Las ops en cola son del
    // usuario de ESTE dispositivo.
    final reg = (op['telegram_id'] as num?)?.toInt() ??
        AuthService().telegramId;
    final vend = (p['vendedor_id'] as num?)?.toInt() ?? reg;
    sumar(
      '${p['tipo']}',
      (p['cantidad'] as num?)?.toInt() ?? 1,
      (p['precio_unitario'] as num?)?.toDouble() ?? 0,
      (p['comision_unitaria'] as num?)?.toDouble() ?? 0,
      (p['comision_monto'] as num?)?.toDouble(),
      textoONullServicio(p['metodo']),
      p['casa'] == true,
      vend,
      (p['responsable_efectivo_id'] as num?)?.toInt() ?? vend,
      vend,
    );
  }
  // Lag del reverso pendiente (§14, 1.20): un reverso encolado
  // aún no existe en el espejo y la venta original seguía
  // contando entera en el cuadre hasta sincronizar. Aquí se
  // suma la fila sintética EXACTA que el servidor creará al
  // aplicar la op (cantidad negativa, precio/comisión de la
  // original, comision_monto negado, roles del reverso según
  // las reglas del handler: vendedor y comisionero copian a
  // la original SIN fallback; el responsable sigue la tabla
  // casa/transferencia→null, entregada→dueño null o el actor,
  // no entregada→el de la original). La fecha del reverso es
  // la de su creación (el servidor fecha el reverso el día en
  // que lo aplica; salvo un cruce de medianoche en cola, es
  // el día de la op). Al bajar el reverso real al espejo, la
  // guarda por op_uuid y por venta ya espejada apaga esta vía.
  // 1.49 (A8a-07): las originales fuera del día se traen en
  // UNA sola lectura por ids antes del bucle (antes, un
  // mirrorPorIds por reverso dentro del bucle). Primera
  // pasada: candidatos en el mismo orden y con la misma
  // dedup de siempre; segunda: el neteo, idéntico.
  final candidatosReverso = <({Map<String, dynamic> op, int ventaId})>[];
  final idsFueraDelDia = <int>{};
  for (final op in opsPendientes) {
    if ('${op['tipo']}' != 'revertir_venta_servicio') continue;
    if ('${op['op_uuid'] ?? ''}'.isNotEmpty &&
        uuidsEspejo.contains('${op['op_uuid']}')) {
      continue;
    }
    if (fechaNegocioHabana(op['creada_ts']) != fechaIso) {
      continue;
    }
    final p = _payloadDeOp(op);
    // 1.50 A8a-15: la op ilegible queda FUERA de este
    // total (no inventa «1 unidad a 0» ni fecha de hoy).
    if (esPayloadOpIlegible(op)) continue;
    final ventaId = (p['venta_id'] as num?)?.toInt();
    if (ventaId == null || reversosEspejados.contains(ventaId)) {
      continue;
    }
    // Dos reversos pendientes de la misma venta: el servidor
    // rechaza el segundo; se netea una sola vez.
    reversosEspejados.add(ventaId);
    candidatosReverso.add((op: op, ventaId: ventaId));
    if (!ventasDiaPorId.containsKey(ventaId)) {
      idsFueraDelDia.add(ventaId);
    }
  }
  final fueraDelDiaPorId = <int, Map<String, dynamic>>{};
  if (idsFueraDelDia.isNotEmpty) {
    for (final f in await LocalDb.instance
        .mirrorPorIds('servicio_ventas', idsFueraDelDia.toList())) {
      final fid = (f['id'] as num?)?.toInt();
      if (fid != null) fueraDelDiaPorId.putIfAbsent(fid, () => f);
    }
  }
  for (final cand in candidatosReverso) {
    final op = cand.op;
    final ventaId = cand.ventaId;
    final orig = ventasDiaPorId[ventaId] ?? fueraDelDiaPorId[ventaId];
    if (orig == null) continue;
    final oMetodo = textoONullServicio(orig['metodo']);
    final oCasa = esCasaTolerante(orig['casa']);
    final int? responsable;
    if (oCasa || oMetodo == 'transferencia') {
      responsable = null;
    } else if ((orig['entregado'] as num?)?.toInt() == 1) {
      // Las ops en cola son del usuario de ESTE dispositivo:
      // si es el dueño, el reverso no mueve efectivo (null);
      // si es un entrenador, devuelve de su gaveta (él mismo).
      responsable = AuthService().isOwner
          ? null
          : ((op['telegram_id'] as num?)?.toInt() ??
              AuthService().telegramId);
    } else {
      responsable =
          LocalDb.normalizarTelegramId(orig['responsable_efectivo_id']);
    }
    final comMonto = (orig['comision_monto'] as num?)?.toDouble();
    sumar(
      '${orig['tipo']}',
      -((orig['cantidad'] as num?)?.toInt() ?? 0),
      (orig['precio_unitario'] as num?)?.toDouble() ?? 0,
      (orig['comision_unitaria'] as num?)?.toDouble() ?? 0,
      comMonto == null ? null : -comMonto,
      oMetodo,
      oCasa,
      LocalDb.normalizarTelegramId(orig['vendedor_id']),
      responsable,
      LocalDb.normalizarTelegramId(orig['comision_entrenador_id']),
    );
  }
  return {
    'dosis_sin_agua': dosisSin,
    'dosis_con_agua': dosisCon,
    'agua_suelta': aguas,
    'casa': casaN,
    'efectivo': efectivo,
    'transferencia': transferencia,
    'comision': comision,
  };
}

// ------------------------------------------------------------------
// Acciones (encolan la op y disparan push)
// ------------------------------------------------------------------

Future<String> _encolar(String tipo, Map<String, dynamic> payload,
    {String? retenerHastaIso, DatabaseExecutor? txn}) async {
  final opUuid = const Uuid().v4();
  await LocalDb.instance.queueOp(
      opUuid: opUuid,
      tipo: tipo,
      payload: payload,
      retenerHastaIso: retenerHastaIso,
      txn: txn);
  // 1.22 PF-6: dentro de una transacción el push lo dispara
  // el llamador AL SALIR (empujar a mitad de transacción
  // leería una cola aún no confirmada).
  if (txn == null) {
    unawaited(SyncEngine.instance.push().then((_) {}, onError: (_) {}));
  }
  return opUuid;
}

/// v1.13.0 (E3): Deshacer de una venta de dosis (simple o múltiple).
/// Borra TODAS las ops del grupo de la cola si y solo si: no pasaron
/// 15 s exactos desde el cobro Y cada op sigue sin enviar
/// ('pendiente' o 'error': 1.28 M3-A3 — la comprobación exigía
/// 'pendiente' pero el borrado aceptaba también 'error', y la
/// discrepancia hacía el Deshacer imposible justo en el caso
/// del error recuperable; 'enviada' NUNCA: puede estar ya
/// aplicada en el servidor). Si alguna ya subió, no se toca
/// nada y solo cabe Reversión (D3). Devuelve true si deshizo.
Future<bool> deshacerVentaServicio(
    List<String> opUuids, DateTime cobradoEn) async {
  if (!puedeDeshacerVenta(cobradoEn, ahoraHabana())) return false;
  // Panel de cierre 1.21: comprobación y borrados en UNA
  // transacción, leyendo y borrando SOLO por txn (leer por
  // LocalDb.instance.db dentro de una transacción bloquea
  // sqflite para siempre). Antes eran dos pasadas sueltas: si
  // una op subía entre la comprobación y su borrado, las ya
  // borradas no volvían y la venta quedaba deshecha a medias
  // aunque aquí se devolviera false. Con la transacción, un
  // fallo revierte TODOS los borrados.
  final raw = await LocalDb.instance.db;
  try {
    return await raw.transaction((txn) async {
      for (final uuid in opUuids) {
        final rows = await txn.query('ops_queue',
            columns: ['estado'],
            where: 'op_uuid = ?',
            whereArgs: [uuid]);
        final estOp = rows.isEmpty ? '' : '${rows.first['estado']}';
        if (estOp != 'pendiente' && estOp != 'error') {
          throw StateError('deshacer: op no pendiente');
        }
      }
      for (final uuid in opUuids) {
        final n = await txn.delete('ops_queue',
            where: "op_uuid = ? AND estado IN ('pendiente','error')",
            whereArgs: [uuid]);
        if (n == 0) throw StateError('deshacer: borrado en 0');
      }
      return true;
    });
  } on StateError {
    return false;
  }
}

/// Solo dueño (lo impone el servidor): abre un bote del catálogo.
Future<String> abrirBoteServicio({
  required int suplementoId,
  required int dosisRendimiento,
  double? costoBote,
}) async {
  if (dosisRendimiento < 1) {
    throw Exception('El rendimiento debe ser al menos 1 dosis');
  }
  // 1.50 A8a-19: el costo del bote, si viene, debe ser finito
  // y positivo (NaN/Infinity no llegan a la cola de sync).
  if (costoBote != null && (!costoBote.isFinite || costoBote <= 0)) {
    throw Exception('El costo del bote debe ser mayor que 0');
  }
  return _encolar('abrir_bote_servicio', {
    'suplemento_id': suplementoId,
    'dosis_rendimiento': dosisRendimiento,
    if (costoBote != null) 'costo_bote': costoBote,
  });
}

/// Solo dueño: reparte dosis de un bote a un responsable.
Future<String> crearLoteServicio({
  required int boteId,
  required int dosis,
  required String responsableTipo, // 'entrenador' | 'dueno'
  required int responsableId,
}) async {
  if (dosis < 1) throw Exception('El lote debe tener al menos 1 dosis');
  // Autoauditoría 1.22 #2 (D2-02, patrón PF-6): la comprobación
  // de «sin repartir» y el encolado en UNA transacción (la
  // lectura por el ejecutor ya descuenta los crear_lote
  // encolados dentro de ella). Fuera, dos creaciones
  // concurrentes pasaban ambas contra el mismo pool.
  final conn = await LocalDb.instance.db;
  late final String opUuid;
  await conn.transaction((txn) async {
    final sinRepartir = await sinRepartirLocal(boteId, txn: txn);
    if (dosis > sinRepartir) {
      throw Exception('Solo quedan $sinRepartir dosis sin repartir');
    }
    opUuid = await _encolar(
        'crear_lote_servicio',
        {
          'bote_id': boteId,
          'dosis': dosis,
          'responsable_tipo': responsableTipo,
          'responsable_id': responsableId,
        },
        txn: txn);
  });
  unawaited(SyncEngine.instance.push().then((_) {}, onError: (_) {}));
  return opUuid;
}

/// Edad del cliente identificado desde su carnet (null si no se
/// puede saber). Única fuente: [fechaNacDeCarnet] de negocio.dart.
int? _edadCliente(Map<String, dynamic> cliente) {
  // Auditoría 1.21 B-12: parseo tolerante — un carnet numérico
  // (JSON de otra vía) reventaba la venta entera con TypeError.
  final nac = fechaNacDeCarnet(cliente['carnet']?.toString());
  if (nac == null) return null;
  final hoy = ahoraHabana();
  var edad = hoy.year - nac.year;
  if (hoy.month < nac.month ||
      (hoy.month == nac.month && hoy.day < nac.day)) {
    edad--;
  }
  return edad;
}

/// Registra una venta de servicio (o consumo Casa). Único punto de
/// venta de servicios de la app, como manda el patrón de la casa.
///
/// v1.13.0: [cantidad] > 1 en dosis solo con [ventaGrupoId] (venta
/// múltiple B2: 1 op por subtipo con el mismo grupo). Las ventas de
/// dosis nacen RETENIDAS 15 s (retenerHastaIso, como el cobro del
/// Bloque 1): es la ventana de Deshacer E3; al vencer, el push las
/// Payload de una venta de servicio: TODAS las validaciones y
/// lecturas, SIN escribir nada.
/// Corrección panel 1.13 (2º intento): la 1ª versión pasaba la
/// transacción a registrarVentaServicio, pero sus lecturas por
/// `LocalDb.instance.db` dentro del callback se bloqueaban con
/// la transacción abierta (deadlock de sqflite: el test de
/// bloque4 se quedó colgado sin CPU).
/// Autoauditoría 1.22 #2 (D2-02): el deadlock era por el HANDLE
/// principal, no por leer en transacción: desde PF-6 los
/// helpers aceptan el ejecutor (txn) y leer por él es seguro.
/// registrarVentaServicio y la múltiple ahora calculan el
/// payload DENTRO de su transacción pasando [txn], así la
/// validación de saldo y el encolado son atómicos. Sin txn
/// (llamadores de solo lectura/preview) el comportamiento es el
/// de siempre: lecturas por el handle principal, sin escribir.
Future<({Map<String, dynamic> payload, String? retener})>
    _payloadVentaServicio({
  required String tipo, // dosis_sin_agua | dosis_con_agua | agua_suelta
  int? pomoId,
  int cantidad = 1,
  int? clienteId,
  String? metodo, // 'efectivo' | 'transferencia' (no Casa)
  bool casa = false,
  String? beneficiario, // 'dueno' si Casa para el dueño
  // Ítem 8: «vendedorEsDueno» describe al VENDEDOR (no a quien
  // registra): true si quien vende es el dueño. Los demás roles
  // solo los envía el dueño al vender «a nombre de» otro.
  required bool vendedorEsDueno,
  // 1.32 Compuertas (fila X-3, defecto de campo 2026-11-12):
  // «actorEsDueno» describe a quien OPERA la pantalla (la
  // sesión), distinto del vendedor atribuido. Solo lo consume
  // la guarda de la Casa para el dueño: el consumo propio lo
  // marca el dueño esté operando desde el pomo que esté.
  required bool actorEsDueno,
  int? vendedorId,
  int? responsableEfectivoId,
  double? comisionUnitaria,
  // v1.13.0 (B2): grupo de venta múltiple; obligatorio si cantidad
  // > 1 en dosis. Viaja en el payload para Deshacer y servidor.
  String? ventaGrupoId,
  // Autoauditoría 1.22 #2 (D2-02, patrón PF-6): ejecutor de la
  // transacción que va a encolar la venta. Con txn, TODAS las
  // lecturas de validación van por él: validar fuera y encolar
  // dentro dejaba la ventana de PF-6 abierta en ventas (dos
  // llamadas concurrentes validaban contra el mismo saldo).
  DatabaseExecutor? txn,
}) async {
  if (!kTiposVentaServicio.contains(tipo)) {
    throw ServicioError('validacion', 'Tipo de servicio inválido');
  }
  if (cantidad < 1) throw ServicioError('validacion', 'Cantidad inválida');
  if (tipo != 'agua_suelta' && cantidad != 1 && ventaGrupoId == null) {
    throw ServicioError('validacion', 
        'La dosis se vende de una en una; para varias usa venta múltiple');
  }
  final db = LocalDb.instance;
  Map<String, dynamic>? cliente;
  if (clienteId != null) {
    final filas =
        await db.mirrorPorIds('clientes', [clienteId], txn: txn);
    if (filas.isEmpty) throw ServicioError('validacion', 'Cliente no encontrado');
    cliente = filas.first;
  }
  // Bloqueo <15 en dosis identificada (regla de venta responsable).
  if (tipo != 'agua_suelta' && cliente != null) {
    final edad = _edadCliente(cliente);
    if (edad != null && edad < 15) {
      throw ServicioError('validacion', 
          'Venta bloqueada: ${cliente['nombre']} tiene $edad años '
          '(no se vende pre-entreno a menores de 15)');
    }
  }
  if (casa) {
    // Panel Grupo B V7: beneficiario 'dueno' solo sin cliente y
    // marcándolo el dueño (defensa en profundidad: la UI ya lo
    // impide, pero el helper no debe confiar en el llamador).
    // 1.32 Compuertas (fila X-3, defecto de campo 2026-11-12):
    // la guarda miraba vendedorEsDueno — el vendedor ATRIBUIDO
    // (el titular del pomo) — y bloqueaba en falso al dueño
    // que marca su consumo propio operando desde el pomo de un
    // entrenador: la dosis sale del pomo abierto en el
    // mostrador, pero quien consume y marca es el dueño, y el
    // servidor acepta la op (con 'dueno' solo limpia
    // cliente_id). La restricción de la Casa es sobre el
    // ACTOR; vendedorEsDueno sigue mandando en saldo y
    // comisión, no aquí.
    if (beneficiario == 'dueno') {
      if (cliente != null) {
        throw ServicioError('validacion', 
            'Casa para el dueño: el consumo propio del dueño '
            'no lleva cliente');
      }
      if (!actorEsDueno) {
        throw ServicioError('validacion', 
            'Solo el dueño puede marcar su propio consumo '
            'a la Casa');
      }
    }
    if (beneficiario != 'dueno') {
      // Rectificación de Jc (2026-11-23, en campo sobre la
      // 1.38): la Cuenta a la Casa exime SOLO la mensualidad y
      // da la app de Clientes completa — las VENTAS a una
      // cuenta Casa se cobran como a cualquier cliente. El
      // modo Casa (sin cobro) queda únicamente para el consumo
      // propio del dueño (beneficiario 'dueno', sin cliente).
      // Antes un cliente con cuenta_casa pasaba esta guarda y
      // su dosis nacía a precio 0, sin método ni comisión: no
      // sumaba en caja, ni en ingresos, ni en la nómina.
      throw ServicioError('validacion',
          'La Cuenta a la Casa solo aplica al consumo propio '
          'del dueño: a un cliente se le cobra la venta '
          'como a cualquiera');
    }
  } else {
    if (metodo != 'efectivo' && metodo != 'transferencia') {
      throw ServicioError('validacion', 'Elige el método de cobro');
    }
  }
  // Pomo y saldo local (bloqueo en el teléfono si el saldo es 0).
  if (tipo != 'agua_suelta') {
    if (pomoId == null) throw ServicioError('validacion', 'Falta el pomo de venta');
    final pomos = await db.allMirror('servicio_pomos', txn: txn);
    final pomo =
        pomos.where((l) => (l['id'] as num?)?.toInt() == pomoId).toList();
    if (pomo.isEmpty || (pomo.first['activo'] as num?)?.toInt() != 1) {
      throw ServicioError('validacion', 'El pomo no está activo');
    }
    // 1.39 (Argón M3A-02): el saldo solo se lee si el ACTOR
    // es el dueño (el único que puede bloquear con él); para
    // el entrenador ni se consulta su cifra.
    final saldo =
        actorEsDueno ? await saldoPomoLocal(pomoId, txn: txn) : 0;
    // Ítem 6 (pomo ciego): el bloqueo por saldo local solo aplica
    // cuando opera el DUEÑO (él sí conoce la cantidad de todos
    // los pomos). Al entrenador no se le bloquea ni se le revela
    // el saldo: el servidor nunca rechaza la venta por stock
    // teórico (A3). Las guardas miran al ACTOR, no al vendedor
    // atribuido (misma clase que el fix X-3 de la Casa): con el
    // vendedor, el dueño vendiendo «a nombre de» un entrenador
    // — o marcando su Consumo Casa — desde el pomo ajeno
    // quedaba SIN guarda y podía dejar ese pomo en negativo.
    if (saldo <= 0 && actorEsDueno) {
      throw ServicioError('validacion', 'El pomo no tiene dosis disponibles');
    }
    // Autoauditoría 1.22 #2 (D2-02): el dueño tampoco puede
    // vender MÁS dosis de las que quedan. La venta simple vende
    // de 1 en 1 (saldo <= 0 ya cubre su caso); quien lo necesita
    // es la venta MÚLTIPLE, que antes solo se fiaba del
    // topeDosis que trae la UI — una foto del saldo tomada en
    // _cargar(): si otra venta/salida consumía dosis entre la
    // carga y la confirmación, la múltiple se encolaba por
    // encima del saldo real y el pomo quedaba negativo. Dentro
    // de la transacción, el saldo ya descuenta las subventas
    // hermanas encoladas antes en el mismo grupo.
    if (actorEsDueno && cantidad > saldo) {
      throw ServicioError('validacion', 'Solo quedan $saldo dosis en el pomo');
    }
  }
  // Agua común: se bloquea la variante si no hay pomos.
  if (tipo == 'dosis_con_agua' || tipo == 'agua_suelta') {
    final agua = await stockAguaLocal(txn: txn);
    if (agua.saldo < cantidad) {
      throw ServicioError('validacion', 'Sin pomos de agua en el stock común');
    }
  }
  // 1.49 (A8a-01): UNA sola lectura de ajustes por subventa —
  // la misma foto alimenta preciosServicios y el precio/método
  // de abajo (antes se leía dos veces dentro de la transacción,
  // y la múltiple lo repetía por cada subventa del grupo).
  final aj = await LocalDb.instance.getAjustes(txn: txn);
  final pr = await preciosServicios(txn: txn, ajustes: aj);
  // Ítem 7: el precio sale del (producto, método) vigente y viaja
  // como snapshot en la op — si el dueño cambia precios o deshabilita
  // el método después, el servidor acepta la venta tal cual se cobró.
  if (!casa && !metodoServicioActivo(aj, tipo, metodo!)) {
    throw ServicioError('validacion', 
        'Ese método de cobro está deshabilitado para este producto');
  }
  final double precio =
      casa ? 0 : precioServicioMetodo(aj, tipo, metodo!);
  if (!casa && precio <= 0) {
    throw ServicioError('validacion', 
        'El precio de este servicio aún no está fijado '
        '(Servicios → Precios y comisión)');
  }
  // A5: comisión 0 en agua suelta y cuando el VENDEDOR es el dueño.
  // Ítem 8: la UI del dueño puede fijar otra comisión para esta
  // venta «a nombre de» (comisionUnitaria ya la trae calculada).
  // 1.39 (Argón M3A-01): en Casa, agua suelta y venta del
  // propio dueño la comisión es 0 SIEMPRE, aunque llegue un
  // override: el diálogo precargaba el campo con la comisión
  // estándar también para el agua «a nombre de» un entrenador
  // y la venta nacía con 50 por pomo sumando a su nómina,
  // contra la regla A5 (el agua es stock común, sin comisión).
  final comision = (casa || tipo == 'agua_suelta' || vendedorEsDueno)
      ? 0.0
      : (comisionUnitaria ?? pr.comision);
  // 1.23 S-3 (Argón H-02): la comisión que viaja en el payload
  // se valida SIEMPRE aquí, venga del campo editable o del
  // default: finita y entre 0 y el precio de la venta (en Casa
  // el precio es 0, así que la comisión debe ser 0). Antes un
  // negativo, un valor mayor que el precio o un Infinity
  // pasaban tal cual y contaminaban cuadre, estadísticas y
  // nómina (y el Infinity rompía el jsonEncode de la op).
  if (!comision.isFinite || comision < 0 || comision > precio) {
    throw ServicioError('validacion', 
        'Comisión inválida: debe estar entre 0 y el precio de '
        'la venta (${precio.toStringAsFixed(0)} CUP)');
  }
  // F1F-24: UN solo instante para retener/hora/fecha —
  // antes eran tres llamadas y cruzando la medianoche el
  // payload podía llevar fecha del día siguiente con hora
  // 23:59 (la venta se imputaba a otro día de caja).
  final ahora = ahoraHabana();
  // v1.13.0 (E3): la venta de dosis nace retenida 15 s exactos para
  // la ventana de Deshacer; el agua suelta sube de inmediato (sin
  // Deshacer especificado para ella).
  final retener = tipo == 'agua_suelta'
      ? null
      : isoHabana(ahora.add(const Duration(seconds: 15)));
  // v1.13.0 (Estadísticas C): la hora Habana de la venta viaja en el
  // payload para la agrupación por franja (las ventas viejas no la
  // traen y caen en «Sin hora registrada»).
  final horaTxt =
      '${ahora.hour.toString().padLeft(2, '0')}:${ahora.minute.toString().padLeft(2, '0')}';
  final fechaTxt = '${ahora.year.toString().padLeft(4, '0')}-'
      '${ahora.month.toString().padLeft(2, '0')}-'
      '${ahora.day.toString().padLeft(2, '0')}';
  return (
    payload: {
      if (tipo != 'agua_suelta') 'pomo_id': pomoId,
      'tipo': tipo,
      'cantidad': cantidad,
      if (clienteId != null) 'cliente_id': clienteId,
      if (casa) 'casa': true,
      if (casa && beneficiario != null) 'beneficiario': beneficiario,
      if (!casa) 'metodo': metodo,
      'precio_unitario': precio,
      'comision_unitaria': comision,
      if (vendedorId != null) 'vendedor_id': vendedorId,
      if (responsableEfectivoId != null)
        'responsable_efectivo_id': responsableEfectivoId,
      if (ventaGrupoId != null) 'venta_grupo_id': ventaGrupoId,
      'fecha': fechaTxt,
      'hora': horaTxt,
    },
    retener: retener,
  );
}

/// toma normal. Devuelve el op_uuid de la op encolada.
Future<String> registrarVentaServicio({
  required String tipo,
  int? pomoId,
  int cantidad = 1,
  int? clienteId,
  String? metodo,
  bool casa = false,
  String? beneficiario,
  required bool vendedorEsDueno,
  required bool actorEsDueno,
  int? vendedorId,
  int? responsableEfectivoId,
  double? comisionUnitaria,
  String? ventaGrupoId,
}) async {
  // Autoauditoría 1.22 #2 (D2-02, patrón PF-6): payload y
  // encolado en UNA transacción, con las lecturas del payload
  // por el ejecutor. Antes el payload se calculaba fuera y dos
  // ventas concurrentes validaban contra el mismo saldo.
  final db = await LocalDb.instance.db;
  late final String opUuid;
  await db.transaction((txn) async {
    final calc = await _payloadVentaServicio(
      tipo: tipo,
      pomoId: pomoId,
      cantidad: cantidad,
      clienteId: clienteId,
      metodo: metodo,
      casa: casa,
      beneficiario: beneficiario,
      vendedorEsDueno: vendedorEsDueno,
      actorEsDueno: actorEsDueno,
      vendedorId: vendedorId,
      responsableEfectivoId: responsableEfectivoId,
      comisionUnitaria: comisionUnitaria,
      ventaGrupoId: ventaGrupoId,
      txn: txn,
    );
    opUuid = const Uuid().v4();
    await LocalDb.instance.queueOp(
        opUuid: opUuid,
        tipo: 'venta_servicio',
        payload: calc.payload,
        retenerHastaIso: calc.retener,
        txn: txn);
  });
  unawaited(SyncEngine.instance.push().then((_) {}, onError: (_) {}));
  return opUuid;
}

/// v1.13.0 (B2): venta múltiple de dosis desde Servicios.
/// N dosis (2 ≤ N ≤ topeDosis) con M pomos (0 ≤ M ≤ N, topado a
/// topePomos). En sync_ops es UN grupo transaccional con
/// `venta_grupo_id` común: 1 op si M == 0 (sin agua × N) o M == N
/// (con agua × N); 2 ops si 0 < M < N (con agua × M + sin agua ×
/// (N−M)). Deshacer E3 borra el grupo completo. Devuelve los
/// op_uuids del grupo.
Future<List<String>> registrarVentaMultipleServicio({
  required int pomoId,
  required int dosisN,
  required int pomosM,
  int? clienteId,
  String? metodo,
  bool casa = false,
  String? beneficiario,
  required bool vendedorEsDueno,
  required bool actorEsDueno,
  int? vendedorId,
  int? responsableEfectivoId,
  double? comisionUnitaria,
  required int topeDosis,
  required int topePomos,
}) async {
  if (dosisN < 2) {
    throw ServicioError('validacion', 'La venta múltiple es de 2 dosis en adelante');
  }
  if (dosisN > topeDosis) {
    throw ServicioError('validacion', 'Solo quedan $topeDosis dosis en el pomo');
  }
  if (pomosM < 0 || pomosM > dosisN) {
    throw ServicioError('validacion', 'Los pomos van de 0 a $dosisN');
  }
  if (pomosM > topePomos) {
    throw ServicioError('validacion', 'Solo quedan $topePomos pomos de agua');
  }
  final grupo = const Uuid().v4();
  // Corrección panel 1.13 (BLOQUEANTE): si un payload falla, no
  // se encola ninguno del grupo; el push va una sola vez al
  // final. Antes cada subventa encolaba y empujaba por su lado:
  // una caída entre ambas dejaba el grupo a medias y el Deshacer
  // no podía garantizar borrarlo completo.
  // Autoauditoría 1.22 #2 (D2-02): los payloads se calculan
  // DENTRO de la transacción y cada subventa se encola al
  // calcularse, por el ejecutor: la segunda subventa ya
  // descuenta a la primera al validar su saldo (y una múltiple
  // concurrente no valida contra el mismo saldo que esta). Si
  // un payload lanza, la transacción revierte las subventas ya
  // encoladas: el grupo sigue siendo todo o nada.
  final plan = <(String, int)>[
    if (pomosM == 0)
      ('dosis_sin_agua', dosisN)
    else if (pomosM == dosisN)
      ('dosis_con_agua', dosisN)
    else ...[
      ('dosis_con_agua', pomosM),
      ('dosis_sin_agua', dosisN - pomosM),
    ],
  ];
  final uuids = <String>[];
  final db = await LocalDb.instance.db;
  await db.transaction((txn) async {
    for (final (tipoSub, cant) in plan) {
      final c = await _payloadVentaServicio(
        tipo: tipoSub,
        pomoId: pomoId,
        cantidad: cant,
        clienteId: clienteId,
        metodo: metodo,
        casa: casa,
        beneficiario: beneficiario,
        vendedorEsDueno: vendedorEsDueno,
        actorEsDueno: actorEsDueno,
        vendedorId: vendedorId,
        responsableEfectivoId: responsableEfectivoId,
        comisionUnitaria: comisionUnitaria,
        ventaGrupoId: grupo,
        txn: txn,
      );
      final opUuid = const Uuid().v4();
      await LocalDb.instance.queueOp(
          opUuid: opUuid,
          tipo: 'venta_servicio',
          payload: c.payload,
          retenerHastaIso: c.retener,
          txn: txn);
      uuids.add(opUuid);
    }
  });
  unawaited(SyncEngine.instance.push().then((_) {}, onError: (_) {}));
  return uuids;
}

/// Salida sin venta contra un pomo. Cortesía y consumo de staff los
/// impone el servidor como solo-dueño; la UI también los gatea.
/// (1.36 H-A2 136-731) motivos de salida que el servidor
/// acepta en la op `salida_servicio`. Validar ANTES de encolar:
/// un motivo fuera del enum nacía condenado a rebotar.
const motivosSalidaServicio = <String>{
  'merma',
  'cortesia',
  'consumo_staff',
  'ajuste',
};

Future<String> registrarSalidaServicio({
  required int pomoId,
  required int dosis,
  required String motivo, // merma | cortesia | consumo_staff | ajuste
  String? nota,
}) async {
  if (!motivosSalidaServicio.contains(motivo)) {
    throw ServicioError('validacion', 'Motivo de salida no válido: $motivo');
  }
  if (dosis < 1) throw ServicioError('validacion', 'La salida debe ser de al menos 1 dosis');
  // Argón Servicios #10: la salida no puede superar el saldo
  // local del pomo (un dedo de más —22 por 2— dejaba el saldo
  // en -19 y apagaba los botones de venta del dueño).
  // 1.22 PF-6: validación y encolado DENTRO de una
  // transacción (saldoPomoLocal/stockAguaLocal aceptan el
  // ejecutor): dos salidas programáticas concurrentes ya no
  // pueden validar ambas contra el mismo saldo y
  // sobre-vender el pomo entre la lectura y el encolado.
  final db = await LocalDb.instance.db;
  late final String opUuid;
  await db.transaction((txn) async {
    final saldoPomo = await saldoPomoLocal(pomoId, txn: txn);
    if (dosis > saldoPomo) {
      throw ServicioError('validacion', 'Solo quedan $saldoPomo dosis en el pomo');
    }
    opUuid = await _encolar(
        'salida_servicio',
        {
          'pomo_id': pomoId,
          'dosis': dosis,
          'motivo': motivo,
          if (nota != null && nota.isNotEmpty) 'nota': nota,
          'fecha': hoyHabanaIso(),
        },
        txn: txn);
  });
  unawaited(SyncEngine.instance.push().then((_) {}, onError: (_) {}));
  return opUuid;
}

/// Ítem 11 (post-1.8.0, Argón): salida sin venta del stock común de
/// AGUA (merma, rotura, cortesía...). Solo el dueño — el servidor lo
/// re-impone. La op viaja con tipo_item='agua' y sin lote_id: el
/// servidor la registra en servicio_salidas (lote NULL) enlazada a su
/// movimiento de kardex.
Future<String> registrarSalidaAguaServicio({
  required int cantidad,
  required String motivo, // merma | cortesia | consumo_staff | ajuste
  String? nota,
}) async {
  if (!motivosSalidaServicio.contains(motivo)) {
    throw ServicioError('validacion', 'Motivo de salida no válido: $motivo');
  }
  if (cantidad < 1) throw ServicioError('validacion', 'La salida debe ser de al menos 1 pomo');
  // Argón Servicios #10: tampoco del agua común.
  // 1.22 PF-6: validación + encolado en una transacción.
  final db = await LocalDb.instance.db;
  late final String opUuid;
  await db.transaction((txn) async {
    final agua = await stockAguaLocal(txn: txn);
    if (cantidad > agua.saldo) {
      throw ServicioError('validacion', 'Solo quedan ${agua.saldo} pomos de agua');
    }
    opUuid = await _encolar(
        'salida_servicio',
        {
          'tipo_item': 'agua',
          'cantidad': cantidad,
          'motivo': motivo,
          if (nota != null && nota.isNotEmpty) 'nota': nota,
          'fecha': hoyHabanaIso(),
        },
        txn: txn);
  });
  unawaited(SyncEngine.instance.push().then((_) {}, onError: (_) {}));
  return opUuid;
}

/// Reverso auditable de una venta ya espejada (la UI solo lo ofrece
/// sobre filas del espejo; el servidor valida el resto).
///
/// v1.13.0 (D3, Híbrido A de la 1.9.0): [motivo] OBLIGATORIO y viaja
/// en el payload (el servidor lo guarda con el reverso). El servidor
/// debe: descontar caja, restar la comisión (50 × cantidad), devolver
/// la dosis al lote activo y el pomo al agua común, y BLOQUEAR el
/// reverso si el pomo ya fue desactivado por el dueño (la UI también lo
/// bloquea con el motivo visible). Si [polvoPerdido] es true, la
/// dosis no volvió físicamente: tras el reverso se encola una salida
/// no vendida (merma) por la misma cantidad, así el lote queda neto
/// en cero y la pérdida queda registrada.
Future<List<String>> revertirVentaServicio({
  required int ventaId,
  required String motivo,
  bool polvoPerdido = false,
  // Solo para polvoPerdido: pomo y cantidad de la venta original
  // (la UI los tiene de la fila del espejo).
  int? pomoId,
  int? cantidad,
}) async {
  if (motivo.trim().isEmpty) {
    throw ServicioError('validacion', 'La reversión exige un motivo');
  }
  // Corrección panel 1.13 (BLOQUEANTE/ALTO): validar ANTES de
  // encolar. Antes el reverso se encolaba (y empujaba) primero y
  // la validación de lote/cantidad venía después: si faltaban,
  // la excepción dejaba el reverso encolado sin su merma.
  if (polvoPerdido &&
      (pomoId == null || cantidad == null || cantidad < 1)) {
    throw ServicioError('validacion', 
        'Para registrar la pérdida hace falta el pomo y la cantidad');
  }
  // Argón Servicios #5: reverso y merma se encolan en UNA
  // transacción con un solo push al final (antes eran dos
  // _encolar separados, cada uno con su push: si el proceso
  // moría entre ambos, quedaba el reverso sin su merma y el
  // polvo volvía al pomo aunque se hubiera perdido).
  final uuidReverso = const Uuid().v4();
  final uuidSalida = polvoPerdido ? const Uuid().v4() : null;
  final conn = await LocalDb.instance.db;
  await conn.transaction((txn) async {
    // Guarda anti-doble reversión (Argón Servicios #6, reforzada
    // por el Panel final 1.21, Terra por Zen): vive DENTRO de la
    // transacción y mira TAMBIÉN el espejo. Fuera de ella, dos
    // llamadas concurrentes leían la cola antes de que ninguna
    // insertara y encolaban dos reversos (las transacciones de
    // sqflite se serializan: la segunda ya ve la op de la
    // primera). Y un reverso ya sincronizado vive en el espejo
    // como fila con reverso_de = ventaId, invisible para la
    // guarda vieja de solo-cola: la segunda merma enlazada
    // podía aplicar contra el primer reverso y descontar el
    // polvo dos veces. La UI también lo oculta con
    // reversosPendientesVentaIds, pero la guarda de fondo es
    // esta. Lanzar dentro de la transacción la revierte entera:
    // no queda ni reverso ni merma a medias.
    final opsCola = await txn.query('ops_queue',
        columns: ['tipo', 'payload'],
        where: "tipo = 'revertir_venta_servicio' AND "
            "estado IN ('pendiente', 'error', 'enviada', 'aplicada')");
    final yaEnCola = opsCola.any((op) =>
        (_payloadDeOp(op)['venta_id'] as num?)?.toInt() == ventaId);
    if (yaEnCola) {
      throw ServicioError('validacion', 'Esta venta ya tiene una reversión en cola');
    }
    // El espejo guarda cada fila como JSON en `data` (sin
    // columnas por campo). 1.28 (M3-A11): el reverso espejado
    // se busca con el filtro en SQLite (mirrorPorCampo por
    // reverso_de, con el mismo ejecutor): antes se decodificaba
    // el espejo ENTERO dentro de la transacción de escritura
    // para encontrar una fila. Si JSON1 no estuviera en el
    // teléfono, se cae al escaneo decodificando, como antes.
    bool yaEspejado;
    try {
      final reversos = await LocalDb.instance.mirrorPorCampo(
          'servicio_ventas', 'reverso_de', ventaId,
          txn: txn);
      yaEspejado = reversos.isNotEmpty;
    } catch (_) {
      final filasEspejo =
          await txn.query('servicio_ventas', columns: ['data']);
      yaEspejado = filasEspejo.any((f) {
        try {
          final m =
              jsonDecode(f['data'] as String) as Map<String, dynamic>;
          return (m['reverso_de'] as num?)?.toInt() == ventaId;
        } catch (_) {
          return false;
        }
      });
    }
    if (yaEspejado) {
      throw ServicioError('validacion', 'Esta venta ya fue revertida');
    }
    if (polvoPerdido) {
      // F1F-24: el pomo/cantidad de la merma se contrastan
      // contra la venta ORIGINAL del espejo dentro de la
      // transacción (antes se fiaban de lo que trajera el
      // llamador sin comprobar).
      final originales = await LocalDb.instance
          .mirrorPorIds('servicio_ventas', [ventaId], txn: txn);
      if (originales.isEmpty) {
        throw ServicioError(
            'validacion', 'La venta original no está en el espejo');
      }
      final orig = originales.first;
      if ((orig['pomo_id'] as num?)?.toInt() != pomoId ||
          (orig['cantidad'] as num?)?.toInt() != cantidad) {
        throw ServicioError('validacion',
            'El pomo o la cantidad no coinciden con la venta original');
      }
    }
    await LocalDb.instance.queueOp(
      opUuid: uuidReverso,
      tipo: 'revertir_venta_servicio',
      payload: {
        'venta_id': ventaId,
        'motivo': motivo.trim(),
        if (polvoPerdido) 'polvo_perdido': true,
      },
      txn: txn,
    );
    if (polvoPerdido) {
      await LocalDb.instance.queueOp(
        opUuid: uuidSalida!,
        tipo: 'salida_servicio',
        payload: {
          'pomo_id': pomoId,
          'dosis': cantidad,
          'motivo': 'merma',
          'nota': 'Pérdida física tras reversión de venta #$ventaId',
          'fecha': hoyHabanaIso(),
          // Corrección panel 1.13: la merma va ligada a su venta.
          // El servidor la rechaza si el reverso aún no se aplicó
          // (lote cerrado entre tanto, reverso rechazado): sin este
          // enlace, la merma podía aplicarse sola, fantasma.
          'venta_id': ventaId,
        },
        txn: txn,
      );
    }
  });
  unawaited(SyncEngine.instance.push().then((_) {}, onError: (_) {}));
  return [uuidReverso, if (uuidSalida != null) uuidSalida];
}

/// v1.13.0 (Bloque 4, Argón ajuste 3): reponer un lote SOLO el dueño,
/// desde el «sin repartir» del MISMO bote. Op nueva `reponer_lote`
/// (CHECK previo, otra vía) + reflejo optimista inmediato en el
/// espejo local: la fila del lote suma X a `dosis_repuestas`, así el
/// saldo y el «sin repartir» se actualizan sin esperar al pull.
/// Op y espejo se escriben en UNA transacción (si el proceso muere
/// entre ambos, no queda ni op sin espejo ni espejo sin op). Si el
/// servidor rechaza la op, el gancho de rechazo (sync.dart)
/// revierte el optimismo.
Future<String> reponerLoteServicio({
  required int loteId,
  required int dosis,
}) async {
  if (dosis < 1) throw Exception('La reposición debe ser de al menos 1 dosis');
  final db = LocalDb.instance;
  final opUuid = const Uuid().v4();
  final conn = await db.db;
  await conn.transaction((txn) async {
    // Autoauditoría 1.22 #2 (D2-02): la validación vivía FUERA
    // de esta transacción: lote y «sin repartir» se leen ahora
    // por el ejecutor, dentro, junto al encolado y al reflejo.
    final lotes = await db.allMirror('servicio_lotes', txn: txn);
    final lote =
        lotes.where((l) => (l['id'] as num?)?.toInt() == loteId).toList();
    if (lote.isEmpty || '${lote.first['estado']}' != 'activo') {
      throw Exception('El lote no está activo');
    }
    final boteId = (lote.first['bote_id'] as num?)?.toInt();
    if (boteId == null) throw Exception('El lote no tiene bote');
    final sinRepartir = await sinRepartirLocal(boteId, txn: txn);
    if (dosis > sinRepartir) {
      throw Exception('Solo quedan $sinRepartir dosis sin repartir');
    }
    await db.queueOp(
      opUuid: opUuid,
      tipo: 'reponer_lote',
      payload: {
        'lote_id': loteId,
        'bote_id': boteId,
        'dosis': dosis,
        'fecha': hoyHabanaIso(),
      },
      txn: txn,
    );
    await db.actualizarDosisRepuestasLote(loteId, dosis, txn: txn);
  });
  unawaited(SyncEngine.instance.push().then((_) {}, onError: (_) {}));
  return opUuid;
}

/// 1.15 (pomos): rellenar el pomo de un entrenador SOLO el dueño.
/// Op `reponer_pomo` (CHECK 87): el servidor mueve N dosis del
/// principal al destino en una transacción y rechaza si el
/// principal no alcanza. SIN reflejo optimista en el espejo: el
/// saldo local deriva el relleno pendiente desde ops_queue
/// (saldoPomoDesde), así un rechazo no deja espejo que revertir.
/// La pre-comprobación local replica el rechazo del servidor para
/// avisar al dueño antes de encolar (mismo mensaje exacto).
Future<String> reponerPomoServicio({
  required int pomoDestinoId,
  required int dosis,
}) async {
  if (dosis < 1) throw Exception('El relleno debe ser de al menos 1 dosis');
  final db = LocalDb.instance;
  // Autoauditoría 1.22 #2 (D2-02, patrón PF-6): lecturas,
  // validación del saldo del principal y encolado en UNA
  // transacción. Fuera, dos rellenos concurrentes de 20 con el
  // principal en 25 pasaban ambos y el segundo lo rechazaba el
  // servidor (incidencia evitable, principal local negativo).
  final conn = await db.db;
  late final String opUuid;
  await conn.transaction((txn) async {
    final pomos = await db.allMirror('servicio_pomos', txn: txn);
    final destino = pomos
        .where((l) => (l['id'] as num?)?.toInt() == pomoDestinoId)
        .toList();
    if (destino.isEmpty || (destino.first['activo'] as num?)?.toInt() != 1) {
      throw Exception('El pomo destino no está activo');
    }
    if ((destino.first['es_principal'] as num?)?.toInt() == 1) {
      throw Exception('No se rellena el propio principal');
    }
    final suplementoId = (destino.first['suplemento_id'] as num?)?.toInt();
    final principal = pomos
        .where((l) =>
            (l['es_principal'] as num?)?.toInt() == 1 &&
            (l['suplemento_id'] as num?)?.toInt() == suplementoId)
        .toList();
    if (principal.isEmpty) {
      throw Exception('No hay pomo principal para este producto');
    }
    final saldoPrincipal = await saldoPomoLocal(
        (principal.first['id'] as num).toInt(),
        txn: txn);
    if (dosis > saldoPrincipal) {
      throw Exception('El principal solo tiene $saldoPrincipal dosis');
    }
    opUuid = await _encolar(
        'reponer_pomo',
        {
          'pomo_destino_id': pomoDestinoId,
          'dosis': dosis,
          // Panel Luna: sin el producto, un relleno pendiente restaba
          // del principal de CUALQUIER producto al derivar saldos.
          'suplemento_id': suplementoId,
          'fecha': hoyHabanaIso(),
        },
        txn: txn);
  });
  unawaited(SyncEngine.instance.push().then((_) {}, onError: (_) {}));
  return opUuid;
}

/// Solo dueño: repone el stock común de agua con su costo (CPP).
Future<String> reponerAguaServicio({
  required int cantidad,
  required double costoUnitario,
}) async {
  if (cantidad < 1) throw Exception('La reposición debe ser de al menos 1 pomo');
  // 1.50 A8a-19: NaN/Infinity pasaban el <= 0 y envenenaban la
  // cola de sync; el costo debe ser finito y positivo.
  if (!costoUnitario.isFinite || costoUnitario <= 0) {
    throw Exception('El costo debe ser mayor que 0');
  }
  return _encolar('reponer_agua', {
    'cantidad': cantidad,
    'costo_unitario': costoUnitario,
  });
}

/// Solo dueño: cierra el lote con conteo físico (Argón A1).
Future<String> cerrarLoteServicio({
  required int loteId,
  required int conteoFisico,
}) async {
  if (conteoFisico < 0) throw Exception('El conteo no puede ser negativo');
  return _encolar('cerrar_lote_servicio', {
    'lote_id': loteId,
    'conteo_fisico': conteoFisico,
  });
}

/// Solo dueño: sella el bote (Argón A2).
Future<String> cerrarBoteServicio({required int boteId}) async {
  return _encolar('cerrar_bote_servicio', {'bote_id': boteId});
}

/// post-1.8.0 (ítem 9, Argón): ranking de compradores de Servicios.
/// PURO (testeable): recibe las filas del espejo `servicio_ventas`.
///
/// Reglas: solo ventas identificadas (`cliente_id` no nulo); los
/// reversos (cantidad negativa) netean contra su cliente; queda
/// fuera quien netee ≤ 0 CUP; orden por monto neto desc y, a
/// igualdad, por unidades netas desc. Las columnas cuentan UNIDADES
/// netas por subtipo: raciones solas, combos y agua suelta (en la
/// ficha del cliente el combo cuenta además como dosis + pomo: son
/// dos lecturas distintas, no una discrepancia).
/// [desde] (prefijo 'YYYY-MM-DD') limita a ventas con fecha >= desde.
/// 1.14 (D13): [nombresPorId] es el padrón local (espejo clientes)
/// para resolver el nombre cuando la fila de venta no lo trae: sin
/// él, las ventas viejas (anteriores al enriquecimiento del puente)
/// quedaban como «Cliente 121» anónimo. Patrón de
/// detalle_entrenador.dart. Las fotos en el ranking quedan para
/// después (lista de Argón): aquí solo se arregla el nombre.
/// Ventas de servicio sin reversos ni ventas ya reversadas (Argón #9,
/// ALTO parcial). El servidor crea el reverso con cantidad NEGATIVA y
/// el mismo lote_id, así que las sumas de una misma ventana ya netean
/// solas; pero un reverso cae en su propio día (fecha = hoy), no en
/// el de la venta original: en estadísticas por periodo/semana/día y
/// en el extracto, la ventana de la original quedaba sobreestimada
/// (y la del reverso, en negativo sola). Para estadísticas, una
/// venta reversada es como si no hubiera ocurrido: fuera la fila de
/// reverso (reverso_de != null) y fuera la original reversada.
/// PURO. La pista de auditoría completa sigue viva en ServiciosScreen
/// (fila original + fila «Reverso»).
List<Map<String, dynamic>> ventasServicioSinReversos(
    List<Map<String, dynamic>> ventas,
    {Set<int> reversadasExtra = const {}}) {
  final reversadas = <int>{
    // G#21 (Hy4): las reversiones aún en la cola de este
    // teléfono (sin espejar) también retiran su venta —
    // Servicios e Historial ya fusionaban
    // reversosPendientesVentaIds(); quien llame sin el
    // conjunto extra conserva el comportamiento anterior.
    ...reversadasExtra,
    for (final v in ventas)
      if ((v['reverso_de'] as num?) != null)
        (v['reverso_de'] as num).toInt(),
  };
  return ventas.where((v) {
    if ((v['reverso_de'] as num?) != null) return false;
    final id = (v['id'] as num?)?.toInt();
    if (id != null && reversadas.contains(id)) return false;
    return true;
  }).toList();
}

List<Map<String, dynamic>> rankingServicios(
  List<Map<String, dynamic>> ventas, {
  String? desde,
  Map<int, String>? nombresPorId,
  // 1.39 G-A-36: clientes protegidos para la vista del
  // no-dueño (el llamador solo lo puebla cuando quien mira
  // NO es el dueño, como en X4-04). A diferencia del
  // historial —que enmascara—, aquí la venta se EXCLUYE
  // entera: en un ranking, un nombre enmascarado con monto,
  // posición y conteos identificaría igual al protegido.
  Set<int> clientesProtegidosIds = const {},
}) {
  String nombreDe(int cid, Map<String, dynamic> v) {
    final propio = '${v['cliente_nombre'] ?? ''}'.trim();
    if (propio.isNotEmpty) return propio;
    final local = nombresPorId?[cid];
    if (local != null && local.trim().isNotEmpty) return local;
    return 'Cliente $cid';
  }

  final porCliente = <int, Map<String, dynamic>>{};
  for (final v in ventas) {
    // 1.36 H-B3 (136-730): helper compartido — una venta con
    // cliente_id en TEXTO ya no se descarta del ranking.
    final cid = parseIdClienteServicio(v['cliente_id']);
    if (cid == null) continue;
    // 1.39 G-A-36: el protegido no entra en el ranking del
    // no-dueño en ninguna forma: ni fila, ni posición, ni
    // totales (la agregación ni siquiera lo acumula).
    if (clientesProtegidosIds.contains(cid)) continue;
    // Argón #9 (BAJO): el ranking mide compradores COMERCIALES.
    // Las cortesías Casa (casa == 1, precio 0) no suman unidades ni
    // raciones/combos: un cliente con compras + cortesías veía sus
    // cortesías inflando el ranking. (resumenServiciosDeCliente sí
    // las cuenta como consumo recibido; aquí no.)
    if (esCasaTolerante(v['casa'])) continue;
    if (desde != null && '${v['fecha'] ?? ''}'.compareTo(desde) < 0) {
      continue;
    }
    final cant = enteroToleranteServicio(v['cantidad']);
    final monto = montoToleranteServicio(v['precio_unitario']) * cant;
    final e = porCliente.putIfAbsent(cid, () => {
          'cliente_id': cid,
          'cliente_nombre': nombreDe(cid, v),
          'monto': 0.0,
          'unidades': 0,
          'raciones': 0,
          'combos': 0,
          'aguas': 0,
        });
    e['monto'] = (e['monto'] as double) + monto;
    e['unidades'] = (e['unidades'] as int) + cant;
    switch ('${v['tipo']}') {
      case 'dosis_con_agua':
        e['combos'] = (e['combos'] as int) + cant;
      case 'agua_suelta':
        e['aguas'] = (e['aguas'] as int) + cant;
      default:
        e['raciones'] = (e['raciones'] as int) + cant;
    }
    // La fila propia manda si trae nombre; si no, el padrón local
    // rescata una fila que nació anónima — pero una fila vacía
    // jamás debe tapar un nombre ya resuelto con «Cliente $cid».
    final propio = '${v['cliente_nombre'] ?? ''}'.trim();
    if (propio.isNotEmpty) {
      e['cliente_nombre'] = propio;
    } else {
      final local = nombresPorId?[cid]?.trim() ?? '';
      if (local.isNotEmpty && e['cliente_nombre'] == 'Cliente $cid') {
        e['cliente_nombre'] = local;
      }
    }
  }
  final lista = porCliente.values
      .where((e) => (e['monto'] as double) > 0)
      .toList()
    ..sort((a, b) {
      final c = (b['monto'] as double).compareTo(a['monto'] as double);
      if (c != 0) return c;
      return (b['unidades'] as int).compareTo(a['unidades'] as int);
    });
  return lista;
}
