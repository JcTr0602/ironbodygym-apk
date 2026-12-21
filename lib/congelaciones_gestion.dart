/// Congelación de mensualidad (0.5) — lado Gestión.
///
/// Modelo + servicio de las solicitudes de congelación. La
/// bandeja y la ficha leen el ESPEJO local
/// `cliente_congelaciones` (solo baja en el teléfono del dueño:
/// RLS es_dueno() + manifiesto + tablasProhibidasEntrenador —
/// el motivo puede traer datos de salud). Resolver y cerrar
/// van por RPC directa con timeout de 12 s
/// (admin_resolver_congelacion / admin_cerrar_congelacion):
/// la aprobación exige es_dueno() en el servidor; el cierre
/// admite dueño o entrenador (es_staff()) pero la UI de esta
/// pieza solo lo ofrece donde el diseño lo fija.
library;

import 'package:supabase_flutter/supabase_flutter.dart';

import 'localdb.dart';
import 'tiempo.dart';

/// Categorías del motivo (las mismas claves que valida el
/// servidor en cliente_congelaciones.motivo_categoria).
const Map<String, String> kCategoriasCongelacion = {
  'viaje': 'Viaje',
  'enfermedad_lesion': 'Enfermedad o lesión',
  'trabajo': 'Trabajo',
  'otro': 'Otro',
};

String etiquetaCategoriaCongelacion(String? clave) =>
    kCategoriasCongelacion[clave] ?? 'Otro';

/// Yunque Exhaustivo P-01: ramas amables ÚNICAS para los
/// fallos de las RPC de congelaciones en la bandeja. El
/// error del servidor (res['error']) y las excepciones
/// NUNCA se pintan crudos — códigos PostgREST/SQL y claves
/// internas no son texto para el dueño —: la rama amable
/// es la misma para todos los fallos de cada operación,
/// con el mismo patrón que mensajeCierreCongelacionFallido
/// de la ficha (lib/ui/ficha_congelacion.dart, SL-2
/// G03-11). Viven aquí, en la capa de servicio, porque la
/// ficha importa la bandeja (congelaciones.dart) y no al
/// revés: así ambas pantallas pueden usarlas sin ciclo.
/// El detalle técnico lo conserva quien llama si lo
/// registra en bitácora (AppLog), nunca la pantalla.
String mensajeListarCongelacionesFallido(Object? errorServidor) =>
    'No se pudieron cargar las congelaciones. '
    'Inténtalo de nuevo.';

String mensajeResolverCongelacionFallido(Object? errorServidor) =>
    'No se pudo resolver la solicitud. Inténtalo de nuevo.';

String mensajeCerrarCongelacionFallido(Object? errorServidor) =>
    'No se pudo cerrar la congelación. Inténtalo de nuevo.';

/// Días de un rango cerrado [desde, hasta] contando por
/// componentes UTC (inmune al DST de La Habana).
int diasRangoCongelacion(DateTime desde, DateTime hasta) {
  final d = DateTime.utc(desde.year, desde.month, desde.day);
  final h = DateTime.utc(hasta.year, hasta.month, hasta.day);
  return h.difference(d).inDays + 1;
}

DateTime? _fecha(Object? v) {
  if (v == null) return null;
  // 1.50 (A3b-32): validación de calendario real
  // (fechaIsoEstricta) — el tryParse a secas convertía
  // 2026-02-31 en 3 de marzo. Se construye la medianoche
  // LOCAL de siempre (fechaIsoEstricta devuelve UTC y la
  // igualdad de DateTime distingue la zona).
  final f = fechaIsoEstricta('$v');
  if (f == null) return null;
  return DateTime(f.year, f.month, f.day);
}

class CongelacionGestion {
  final String id;
  final int clienteId;
  final String? clienteNombre;
  final String? clienteTelefono;
  final String? clientePagadoHasta;
  final String motivoCategoria;
  final String motivo;
  final String estado; // pendiente|aprobada|rechazada|cancelada
  final DateTime? desde;
  final DateTime? hasta;
  final DateTime? inicioEfectivo;
  final DateTime? hastaEfectivo;
  final String? creadoEn;
  final String? resueltoEn;
  final String? resueltoPorNombre;
  final String? motivoResolucion;
  final bool excepcionDueno;
  final String? cerradoPorNombre;
  final String? cerradoEn;
  final int? diasAExtender;
  final int? diasMaterializados;

  const CongelacionGestion({
    required this.id,
    required this.clienteId,
    this.clienteNombre,
    this.clienteTelefono,
    this.clientePagadoHasta,
    required this.motivoCategoria,
    required this.motivo,
    required this.estado,
    this.desde,
    this.hasta,
    this.inicioEfectivo,
    this.hastaEfectivo,
    this.creadoEn,
    this.resueltoEn,
    this.resueltoPorNombre,
    this.motivoResolucion,
    this.excepcionDueno = false,
    this.cerradoPorNombre,
    this.cerradoEn,
    this.diasAExtender,
    this.diasMaterializados,
  });

  factory CongelacionGestion.fromJson(Map<String, dynamic> m) {
    return CongelacionGestion(
      id: '${m['id'] ?? ''}',
      clienteId: (m['cliente_id'] as num?)?.toInt() ?? 0,
      clienteNombre: m['cliente_nombre'] as String?,
      clienteTelefono: m['cliente_telefono'] as String?,
      clientePagadoHasta: m['cliente_pagado_hasta'] as String?,
      motivoCategoria: '${m['motivo_categoria'] ?? 'otro'}',
      motivo: '${m['motivo'] ?? ''}',
      estado: '${m['estado'] ?? 'pendiente'}',
      desde: _fecha(m['desde']),
      hasta: _fecha(m['hasta']),
      inicioEfectivo: _fecha(m['inicio_efectivo']),
      hastaEfectivo: _fecha(m['hasta_efectivo']),
      creadoEn: m['creado_en'] as String?,
      resueltoEn: m['resuelto_en'] as String?,
      resueltoPorNombre: m['resuelto_por_nombre'] as String?,
      motivoResolucion: m['motivo_resolucion'] as String?,
      excepcionDueno: m['excepcion_dueno'] == true,
      cerradoPorNombre: m['cerrado_por_nombre'] as String?,
      cerradoEn: m['cerrado_en'] as String?,
      diasAExtender: (m['dias_a_extender'] as num?)?.toInt(),
      diasMaterializados: (m['dias_materializados'] as num?)?.toInt(),
    );
  }

  bool get esPendiente => estado == 'pendiente';
  bool get esAprobada => estado == 'aprobada';

  /// Fecha en la que la pausa termina según lo aprobado
  /// (el cierre anticipado manda sobre lo pedido).
  DateTime? get finEfectivo => hastaEfectivo ?? hasta;

  /// ¿La pausa está corriendo en `hoy`? (aprobada, ya empezó
  /// y aún no terminó). Una programada NO cuenta: su
  /// pagado_hasta aún no llegó al inicio.
  /// F1E-23 (F1-46-04): los derivados parten del rango
  /// ANUNCIADO (efectivo con respaldo en el pedido): con
  /// fechas efectivas nulas, `enCursoEn`,
  /// `esVigenteCerrable` y `etiquetaEstado` coinciden —
  /// antes la misma fila salía a la vez cerrable, no
  /// congelada para listados y etiquetada «Terminada».
  /// Sin fin conocido, una pausa ya empezada sigue en
  /// curso (abierta), no terminada.
  bool enCursoEn(DateTime hoy) {
    // 20×20 T5 · M18-02: una pausa CERRADA no está en
    // curso aunque el reloj caiga dentro de su rango
    // (esVigenteCerrable ya lo exigía: la misma fila
    // salía «En curso» y contaba como congelada).
    if (!esAprobada || cerrada) return false;
    final inicio = inicioAnunciado;
    if (inicio == null) return false;
    final h = DateTime.utc(hoy.year, hoy.month, hoy.day);
    final i = DateTime.utc(inicio.year, inicio.month, inicio.day);
    if (h.isBefore(i)) return false;
    final f = finAnunciado;
    if (f == null) return true;
    final fu = DateTime.utc(f.year, f.month, f.day);
    return !h.isAfter(fu);
  }

  bool get materializada => diasMaterializados != null;

  /// ¿La pausa aprobada fue cerrada anticipadamente?
  /// El cierre vive en la MISMA fila aprobada
  /// (cerrado_por_nombre / cerrado_en), no en un estado
  /// aparte.
  bool get cerrada =>
      cerradoEn != null || cerradoPorNombre != null;

  /// (1.39 corr G9-01 / nº35) Vigencia REAL de una pausa
  /// aprobada a efectos de la bandeja: solo es vigente —
  /// y por tanto «cerrable» — si no está materializada,
  /// no fue cerrada y su fin efectivo aún no pasó. Todo
  /// lo demás es historial, aunque el estado guardado
  /// siga diciendo 'aprobada'.
  bool esVigenteCerrable(DateTime hoy) {
    if (!esAprobada || materializada || cerrada) return false;
    // F1E-23: el fin es el ANUNCIADO (efectivo o, en su
    // defecto, el pedido): con el fin efectivo nulo y el
    // pedido ya pasado, la fila NO es vigente aunque
    // finEfectivo saliera nulo.
    final fin = finAnunciado;
    if (fin == null) return true;
    final h = DateTime.utc(hoy.year, hoy.month, hoy.day);
    final f = DateTime.utc(fin.year, fin.month, fin.day);
    return !f.isBefore(h);
  }

  /// (1.39 corr G9-07 / nº102) Rango que la tarjeta debe
  /// ANUNCIAR: en una aprobada manda el rango EFECTIVO
  /// (inicio/fin efectivos, que el cierre anticipado ya
  /// acortó); en el resto de estados, el rango pedido.
  DateTime? get inicioAnunciado =>
      esAprobada ? (inicioEfectivo ?? desde) : desde;
  DateTime? get finAnunciado => esAprobada ? finEfectivo : hasta;

  /// Etiqueta de estado para las listas (M2): la aprobada se
  /// desdobla en programada / en curso / terminada según el
  /// reloj, sin tocar el estado guardado.
  String etiquetaEstado(DateTime hoy) {
    switch (estado) {
      case 'pendiente':
        return 'Pendiente';
      case 'rechazada':
        return 'Rechazada';
      case 'cancelada':
        return 'Cancelada';
      case 'aprobada':
        if (materializada) return 'Terminada · días aplicados';
        // 20×20 T5 · M18-02: cerrada = terminada,
        // nunca «En curso».
        if (cerrada) return 'Terminada · cerrada';
        // F1E-23: el inicio es el ANUNCIADO (efectivo o
        // pedido): con el efectivo nulo la etiqueta ya no
        // cae a un «Aprobada» genérico que contradice a
        // enCursoEn/esVigenteCerrable.
        final inicio = inicioAnunciado;
        if (inicio == null) return 'Aprobada';
        final h = DateTime.utc(hoy.year, hoy.month, hoy.day);
        final i = DateTime.utc(
            inicio.year, inicio.month, inicio.day);
        if (h.isBefore(i)) return 'Programada';
        if (enCursoEn(hoy)) return 'En curso';
        return 'Terminada · sincronizando días';
      default:
        return estado;
    }
  }
}

/// (1.39 corr G9-01 / nº35) Partición de la bandeja por
/// VIGENCIA REAL: pendientes por un lado; de las
/// aprobadas, solo las vigentes/cerrables quedan en
/// «Aprobadas» — las materializadas, las cerradas y las
/// de fin efectivo pasado van a «Historial» junto a
/// rechazadas y canceladas, y sin acción de cierre.
({List<CongelacionGestion> pendientes,
    List<CongelacionGestion> aprobadas,
    List<CongelacionGestion> historial})
    partirCongelacionesBandeja(
        Iterable<CongelacionGestion> filas, DateTime hoy) {
  final pendientes = <CongelacionGestion>[];
  final aprobadas = <CongelacionGestion>[];
  final historial = <CongelacionGestion>[];
  for (final c in filas) {
    if (c.esPendiente) {
      pendientes.add(c);
    } else if (c.esVigenteCerrable(hoy)) {
      aprobadas.add(c);
    } else {
      historial.add(c);
    }
  }
  return (
    pendientes: pendientes,
    aprobadas: aprobadas,
    historial: historial
  );
}

/// ¿Hay una congelación en curso entre [filas] para este
/// cliente en `hoy`? (helper puro del cortocircuito de
/// listados: congelado ⇒ no vencido).
bool clienteCongeladoEnCurso(
    Iterable<CongelacionGestion> filas, int clienteId, DateTime hoy) {
  for (final f in filas) {
    if (f.clienteId == clienteId && f.enCursoEn(hoy)) return true;
  }
  return false;
}

class CongelacionesService {
  CongelacionesService._();
  static final CongelacionesService instance = CongelacionesService._();

  static const _timeout = Duration(seconds: 12);

  /// Lee el espejo local (triestado de la casa: ok=false es
  /// FALLO de lectura, jamás «no hay solicitudes»).
  Future<({bool ok, List<CongelacionGestion> datos})> leerEspejo() async {
    try {
      final filas =
          await LocalDb.instance.allMirror('cliente_congelaciones');
      final out = [for (final f in filas) CongelacionGestion.fromJson(f)];
      out.sort((a, b) => (b.creadoEn ?? '').compareTo(a.creadoEn ?? ''));
      return (ok: true, datos: out);
    } catch (_) {
      return (ok: false, datos: const <CongelacionGestion>[]);
    }
  }

  // F1E-23: el wrapper legacy `deCliente` (que colapsaba
  // el fallo de lectura a «sin congelaciones») se retira:
  // queda solo deClienteTri, que propaga el triestado.

  /// 1.39 (Argón M2-05): deCliente con el triestado de la
  /// casa PROPAGADO: ok=false es FALLO de lectura del
  /// espejo, jamás «este cliente no tiene congelaciones».
  /// La sección de la ficha decide con esto entre pintar
  /// error + «Reintentar» o pintar el vacío real.
  Future<({bool ok, List<CongelacionGestion> datos})> deClienteTri(
      int clienteId) async {
    final r = await leerEspejo();
    if (!r.ok) {
      return (ok: false, datos: const <CongelacionGestion>[]);
    }
    return (
      ok: true,
      datos: [for (final f in r.datos) if (f.clienteId == clienteId) f],
    );
  }

  /// (1.39 G-A-57) Las congelaciones APROBADAS de un cliente
  /// según el espejo, con el triestado de la casa: ok=false
  /// es FALLO de lectura, jamás «no tiene ninguna». Quien
  /// descongela por la vía legada (cambiar_estado) decide
  /// con esto si primero hay que cerrar la pausa: sin poder
  /// comprobarlo no se puede afirmar «descongelado».
  /// (1.39 Argón M2-05) Las MATERIALIZADAS quedan FUERA:
  /// sus días ya están aplicados al pagado_hasta — no hay
  /// nada que cerrar en ellas y «cerrarlas» prometería
  /// devolver días ya entregados.
  Future<({bool ok, List<CongelacionGestion> datos})>
      aprobadasDeCliente(int clienteId) async {
    final r = await leerEspejo();
    if (!r.ok) return (ok: false, datos: const <CongelacionGestion>[]);
    return (
      ok: true,
      datos: [
        for (final f in r.datos)
          if (f.clienteId == clienteId && f.esAprobada && !f.materializada)
            f,
      ],
    );
  }

  /// (1.39 G-A-57) Cierra por la vía oficial
  /// (admin_cerrar_congelacion, la misma RPC de la bandeja
  /// y de la ficha) TODAS las aprobadas de la lista, en
  /// orden. La RPC es idempotente: una ya cerrada o ya
  /// terminada devuelve ok con ya_cerrada/ya_terminada y
  /// cuenta como cerrada. Al primer rechazo devuelve
  /// ok=false con la causa y el conteo de las ya cerradas:
  /// quien llama NO debe seguir con su vía (el estado
  /// legado) si esto sale mal — la pausa seguiría viva y
  /// materializaría sus días sobre un cliente ya activo.
  Future<({bool ok, int cerradas, String? error})> cerrarAprobadas(
    List<CongelacionGestion> aprobadas, {
    required String cerradoPorNombre,
  }) async {
    var n = 0;
    for (final f in aprobadas) {
      final res = await cerrar(id: f.id, cerradoPorNombre: cerradoPorNombre);
      if (res['ok'] != true) {
        return (ok: false, cerradas: n, error: '${res['error'] ?? ''}');
      }
      n++;
    }
    return (ok: true, cerradas: n, error: null);
  }

  /// Clientes con pausa EN CURSO hoy según el espejo. En el
  /// teléfono de un entrenador el espejo está vacío por
  /// diseño (prohibido): el conjunto sale vacío y sus
  /// listados no cambian (la exclusión es cosa del dueño).
  /// F1E-23 (F1-46-01): propaga el TRIESTADO de la casa —
  /// ok=false es FALLO de lectura del espejo, jamás «nadie
  /// congelado»: con el espejo ilegible, un cliente en
  /// pausa vigente podía cobrarse como vencido en listas,
  /// búsqueda y el diálogo de cobro. Esos llamadores
  /// pintan «sin verificar» ante ok=false.
  Future<({bool ok, Set<int> datos})> idsCongeladosEnCurso(
      DateTime hoy) async {
    final r = await leerEspejo();
    if (!r.ok) return (ok: false, datos: const <int>{});
    return (
      ok: true,
      datos: {
        for (final f in r.datos)
          if (f.enCursoEn(hoy)) f.clienteId,
      },
    );
  }

  /// Desenvuelve el sobre de `admin_listar_congelaciones`.
  /// Contrato fijado contra la definición viva de la RPC:
  /// devuelve jsonb_build_object('ok', …, 'lista', […],
  /// 'hoy', …) — la lista viaja bajo la clave 'lista', NO
  /// 'congelaciones' (el Yunque Cruzado 2026-11-11 cazó que
  /// aquí se leía la clave inexistente y la bandeja del
  /// dueño se vaciaba con ok=true). Función pura para que
  /// el test de contrato la ejercite sin red.
  static ({bool ok, List<CongelacionGestion> datos, String? error})
      parsearRespuestaListar(Object? res) {
    if (res is Map && res['ok'] == true) {
      // F1E-23 (F1-46-03): la clave 'lista' debe estar
      // PRESENTE y ser una lista, y ninguna entrada puede
      // descartarse en silencio: con ok:true y 'lista'
      // ausente/nula o con entradas no-Map, el contrato
      // del servidor está roto y eso es FALLO (ok:false),
      // no una bandeja vacía sana.
      final cruda = res['lista'];
      if (cruda is! List || cruda.any((e) => e is! Map)) {
        return (
          ok: false,
          datos: const <CongelacionGestion>[],
          error: mensajeListarCongelacionesFallido(null),
        );
      }
      final parsed = [
        for (final e in cruda)
          CongelacionGestion.fromJson(
              Map<String, dynamic>.from(e as Map)),
      ];
      // 20×20 T5 · M18-04: una entrada sin id o sin
      // cliente parseaba a una «pendiente» accionable
      // fantasma (id '', clienteId 0): eso es contrato
      // roto del servidor, no una congelación — FALLO
      // visible, como las entradas no-Map de F1E-23.
      if (parsed.any((c) => c.id.isEmpty || c.clienteId <= 0)) {
        return (
          ok: false,
          datos: const <CongelacionGestion>[],
          error: mensajeListarCongelacionesFallido(null),
        );
      }
      return (ok: true, datos: parsed, error: null);
    }
    return (
      ok: false,
      datos: const <CongelacionGestion>[],
      // Yunque Exhaustivo 1.35 (P-01) + adjudicación de
      // Jc 2026-11-17 (1.36, bloque J-2b): el error del
      // sobre {ok:false} NO viaja tal cual — sale la rama
      // amable única del listado, saneado EN LA FUENTE
      // para que ninguna pantalla reciba el texto del
      // servidor. Esto MUEVE el contrato que fijaba
      // test/congelacion_gestion_test.dart (el mensaje de
      // dominio «Solo el dueño ve las congelaciones.»
      // pasaba directo); ese test y el grupo del sobre de
      // yunque_exh_p_test se actualizaron con constancia.
      // Una respuesta que no es el sobre sale con la
      // misma rama amable. Las EXCEPCIONES de la RPC
      // también salen traducidas (ver listarRemoto).
      error: mensajeListarCongelacionesFallido(
          res is Map ? res['error'] : null),
    );
  }

  /// Lista enriquecida del servidor (nombre, teléfono y
  /// pagado_hasta ACTUAL del cliente). Devuelve ok=false con
  /// el error si la RPC falla: la pantalla distingue el fallo
  /// del vacío.
  Future<({bool ok, List<CongelacionGestion> datos, String? error})>
      listarRemoto() async {
    try {
      final res = await Supabase.instance.client
          .rpc('admin_listar_congelaciones')
          .timeout(_timeout);
      return parsearRespuestaListar(res);
    } catch (e) {
      // P-01: antes aquí salía '$e' — la excepción de la
      // RPC con su código PostgREST en inglés — y la
      // bandeja lo pintaba tal cual como subtítulo. Sale
      // ya traducido por el traductor amable de la casa
      // (errores_sync.dart, sin ciclo: ese módulo no
      // importa esta capa ni Supabase).
      return (
        ok: false,
        datos: const <CongelacionGestion>[],
        // (1.36 H-B4 136-880) la rama amable del LISTADO.
        error: mensajeListarCongelacionesFallido(e),
      );
    }
  }

  // F1E-23: el wrapper legacy `vigenteStaff` (que
  // colapsaba el fallo a null = «sin aprobada») se retira:
  // queda solo vigenteStaffTri. La vía del entrenador en
  // la ficha lee la congelación aprobada vigente de un
  // cliente SIN motivo ni categoría (RPC
  // congelacion_vigente_staff): puede ver la pausa y
  // cerrarla, jamás el porqué.

  /// 1.39 (Argón M2-05): vigenteStaff con el fallo
  /// PROPAGADO: ok=false es que la RPC no respondió
  /// (red/timeout) — la sección de la ficha pinta error +
  /// «Reintentar» en vez de desaparecer en silencio, que
  /// era indistinguible de «no hay pausa». El servidor SÍ
  /// respondió ⇒ ok=true y datos null dice «sin aprobada».
  Future<({bool ok, Map<String, dynamic>? datos})> vigenteStaffTri(
      int clienteId) async {
    try {
      final res = await Supabase.instance.client.rpc(
        'congelacion_vigente_staff',
        params: {'p_cliente_id': clienteId},
      ).timeout(_timeout);
      // F1E-23 (F1-46-02): un sobre {ok:false} o una
      // respuesta que no es el sobre es FALLO (ok:false),
      // no «sin aprobada»: antes ambos mapeaban a
      // (ok:true, datos:null) y la sección desaparecía
      // como si no hubiera pausa.
      if (res is Map && res['ok'] == true) {
        // 20×20 T5 · M18-01 (MATIZADO): «sin aprobada»
        // es la clave AUSENTE o null (diseño
        // documentado); una 'aprobada' PRESENTE pero
        // malformada (no-Map) es contrato roto: FALLO,
        // no «sin pausa».
        if (!res.containsKey('aprobada') ||
            res['aprobada'] == null) {
          return (ok: true, datos: null);
        }
        final a = res['aprobada'];
        if (a is Map) {
          return (ok: true, datos: Map<String, dynamic>.from(a));
        }
        return (ok: false, datos: null);
      }
      return (ok: false, datos: null);
    } catch (_) {
      return (ok: false, datos: null);
    }
  }

  /// Aprueba o rechaza. El servidor revalida TODO en
  /// transacción y devuelve el resultado SIN lanzar por
  /// reglas: {ok:false, error:'Fuera de reglas: …',
  /// reglas_rotas:[...]} cuando el rango confirmado rompe
  /// alguna — la UI ofrece entonces «Aprobar como excepción».
  /// Puede devolver ya_resuelta:true con lo persistido si
  /// otro dispositivo resolvió primero (no es un error).
  Future<Map<String, dynamic>> resolver({
    required String id,
    required bool aprobar,
    DateTime? desde,
    DateTime? hasta,
    String? motivoResolucion,
    bool forzarExcepcion = false,
  }) async {
    String iso(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    try {
      final res = await Supabase.instance.client.rpc(
        'admin_resolver_congelacion',
        params: {
          'p_id': id,
          'p_aprobar': aprobar,
          'p_desde': desde == null ? null : iso(desde),
          'p_hasta': hasta == null ? null : iso(hasta),
          'p_motivo_resolucion': motivoResolucion,
          'p_forzar_excepcion': forzarExcepcion,
        },
      ).timeout(_timeout);
      if (res is Map) return Map<String, dynamic>.from(res);
      return {'ok': false, 'error': 'Respuesta inesperada del servidor'};
    } catch (e) {
      // (1.36 H-B4 136-880) la excepción no escapa: sobre
      // {ok:false} con el mensaje amable de la operación.
      return {'ok': false, 'error': mensajeResolverCongelacionFallido(e)};
    }
  }

  /// Cierra una congelación aprobada (la pausa termina ayer;
  /// si aún no empezaba, la cancela con 0 días). Devuelve el
  /// resultado del servidor.
  Future<Map<String, dynamic>> cerrar({
    required String id,
    required String cerradoPorNombre,
  }) async {
    try {
      final res = await Supabase.instance.client.rpc(
        'admin_cerrar_congelacion',
        params: {'p_id': id, 'p_cerrado_por_nombre': cerradoPorNombre},
      ).timeout(_timeout);
      if (res is Map) return Map<String, dynamic>.from(res);
      return {'ok': false, 'error': 'Respuesta inesperada del servidor'};
    } catch (e) {
      // (1.36 H-B4 136-880) idem resolver.
      return {'ok': false, 'error': mensajeCerrarCongelacionFallido(e)};
    }
  }
}
