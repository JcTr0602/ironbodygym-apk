/// 1.29 (Oleada 8, FB-23 · Auditoría Total): la actividad
/// que la app de Clientes deja registrada en el SERVIDOR,
/// consultable solo por el dueño.
///
/// El servidor unifica las TRES fuentes que ya dejan rastro
/// en Supabase detrás de la RPC `admin_actividad_cliente`
/// (guarda `es_admin()` DENTRO de la propia función: la
/// autorización vive en el servidor, no en esta pantalla):
///   · `auditoria` — privado.cliente_app_auditoria
///     (activaciones y accesos; el detalle sale del servidor
///     ya saneado por LISTA BLANCA: ip, nombre, teléfono y
///     modelo de dispositivo nunca bajan),
///   · `sesion` — sesiones de entreno subidas (rutina,
///     duración y conteo de ejercicios; el contenido de las
///     series no viaja),
///   · `vale` — vales de Premios leídos de la tabla base.
/// `accesos_app_avisos` queda FUERA por diseño (A2-1/P-08):
/// es la cola transitoria de PINs en claro que se borra al
/// enviarse; no es una fuente de auditoría.
///
/// Caché (decisión P-08): NO es un espejo de sync ni entra
/// en el manifiesto. Vive en metadatos, acotada a 200
/// filas por persona consultada y 20 personas retenidas
/// (sale la consulta menos reciente), y se PURGA al cerrar
/// sesión (higiene en teléfono compartido: se engancha en
/// la purga general de LocalDb.purgaAlCerrarSesion).
library;

import 'dart:async';
import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'localdb.dart';
import 'tiempo.dart';

/// Una fila de actividad tal como la devuelve la RPC
/// (detalle ya saneado en el servidor).
class ActividadCliente {
  final String fuente; // auditoria | sesion | vale
  final int idOrigen;
  final String? actor;
  final String accion;
  final Map<String, dynamic> detalle;
  final DateTime creadoEn; // instante UTC

  const ActividadCliente({
    required this.fuente,
    required this.idOrigen,
    required this.actor,
    required this.accion,
    required this.detalle,
    required this.creadoEn,
  });

  factory ActividadCliente.desdeRpc(Map<String, dynamic> f) {
    var det = <String, dynamic>{};
    final d = f['detalle'];
    if (d is Map) det = Map<String, dynamic>.from(d);
    if (d is String && d.isNotEmpty) {
      try {
        final dec = jsonDecode(d);
        if (dec is Map) det = Map<String, dynamic>.from(dec);
      } catch (_) {}
    }
    return ActividadCliente(
      fuente: '${f['fuente'] ?? ''}',
      idOrigen: (f['id_origen'] as num?)?.toInt() ?? 0,
      // 1.50 (A3b-30): actor tolerante — un actor no textual
      // ya no revienta la fila entera con un cast.
      actor: f['actor'] == null ? null : '${f['actor']}',
      accion: '${f['accion'] ?? ''}',
      detalle: det,
      creadoEn:
          parseFecha('${f['creado_en'] ?? ''}') ?? DateTime.utc(1970),
    );
  }

  /// 1.50 (A3b-30): versión ESTRICTA de [desdeRpc] para la
  /// respuesta viva de la RPC: devuelve null si la fila es
  /// ILEGIBLE (su instante no se puede leer), en vez de
  /// fabricar un `DateTime.utc(1970)` que presentaría una
  /// auditoría parcial como válida. El llamador cuenta las
  /// omitidas y la pantalla lo señala.
  static ActividadCliente? desdeRpcSegura(Map<String, dynamic> f) {
    if (parseFecha('${f['creado_en'] ?? ''}') == null) return null;
    return ActividadCliente.desdeRpc(f);
  }

  Map<String, dynamic> aJson() => {
        'fuente': fuente,
        'id_origen': idOrigen,
        'actor': actor,
        'accion': accion,
        'detalle': detalle,
        // El instante se guarda en UTC: la caché no debe
        // reinterpretarlo al leer en otra zona.
        'creado_en': creadoEn.toUtc().toIso8601String(),
      };

  factory ActividadCliente.desdeCache(Map<String, dynamic> f) =>
      ActividadCliente.desdeRpc(f);

  /// La terna del cursor compuesto del servidor
  /// (creado_en, fuente, id_origen): la última fila de un
  /// bloque es el cursor del siguiente.
  ({DateTime ts, String fuente, int id}) get cursor =>
      (ts: creadoEn, fuente: fuente, id: idOrigen);
}

/// Traducción de la acción técnica a lenguaje humano.
/// Función pura.
String tituloActividadCliente(ActividadCliente a) {
  switch (a.accion) {
    case 'auto_activacion':
      return 'Activación de la app';
    case 'auto_activacion_completada':
      return 'Activación completada';
    case 'cerrar_sesion':
      return 'Cerró sesión en la app';
    case 'conversion_canje':
      return 'Invitado convertido en cliente';
    case 'reactivar':
      return 'Acceso reactivado';
    case 'resetear_pin':
      return 'PIN de acceso restablecido';
    case 'revocar':
      return 'Acceso revocado';
    case 'turno_manual_guardar':
      return 'Turno manual guardado';
    case 'turno_manual_borrar':
      return 'Turno manual borrado';
    case 'sesion_subida':
      return 'Sesión de entreno subida';
    // SL-X2 (G12-7, residual): la familia plus_* no tenía
    // mapa y caía a la rama por defecto, que devolvía la
    // clave transformada («plus quitar») — semi-cruda a
    // pantalla.
    case 'plus_quitar':
      return 'Plus retirado';
    case 'plus_otorgar':
      return 'Plus otorgado';
    case 'plus_cortesia':
      return 'Plus de cortesía otorgado';
    case 'plus_confirmar':
    case 'plus_confirmar_reporte':
      return 'Reporte de Plus confirmado';
    case 'plus_rechazar':
    case 'plus_rechazar_reporte':
      return 'Reporte de Plus rechazado';
    case 'plus_reportar':
      return 'Plus reportado por el cliente';
    case 'plus_extender':
      return 'Plus extendido';
    case 'vida_extender':
      return 'Vida de invitado extendida';
    default:
      if (a.accion.startsWith('vale_')) {
        // El detalle del vale solo se pinta si es una
        // palabra conocida y ya humana; un sufijo futuro
        // no se escupe transformado.
        const detallesVale = {
          'canjeado',
          'emitido',
          'anulado',
          'creado',
          'reclamado',
          'vencido',
        };
        final sub = a.accion.substring(5);
        return detallesVale.contains(sub)
            ? 'Vale de premio: $sub'
            : 'Vale de premio registrado';
      }
      // SL-X2 (G12-7): defecto de la casa — nunca la
      // clave cruda (como el traductor de SL-1).
      // 20×20 T3 · F-06: el genérico distingue la
      // FUENTE (sesión/vale/auditoría): filas de
      // fuentes distintas ya no se titulan todas
      // igual.
      return switch (a.fuente) {
        'sesion' => 'Sesión de entreno registrada',
        'vale' => 'Vale de premio registrado',
        'auditoria' => 'Acción de auditoría registrada',
        _ => 'Acción registrada',
      };
  }
}

/// Línea de detalle legible de una fila (solo claves de la
/// lista blanca del servidor; cualquier otra clave que un
/// día aparezca NO se pinta: la pantalla no inventa campos).
/// Función pura.
/// 20×20 T3 · F-02: el orden es PROTAGONISTA primero
/// (rutina, duración, ejercicios, logro, premio, fecha,
/// turno, entrenador, nota) y los metadatos técnicos
/// (origen, versión, convertido el) al final, tras un
/// separador; la nota va con tope de 140 caracteres en
/// esta línea (entera en el detalle).
String detalleActividadCliente(ActividadCliente a) {
  final d = a.detalle;
  final partes = <String>[];
  void agrega(String etiqueta, Object? v) {
    final t = '${v ?? ''}'.trim();
    if (t.isNotEmpty && t != 'null') partes.add('$etiqueta: $t');
  }

  // F-03: una fecha del detalle se normaliza (ISO/UTC
  // del servidor → fecha de La Habana); si no parsea,
  // se pinta tal cual (no se inventa otra).
  String fechaDetalle(Object? v) {
    final t = '${v ?? ''}'.trim();
    if (t.isEmpty || t == 'null') return '';
    final f = parseFecha(t);
    return f == null ? t : fmtFechaHabana(f);
  }

  agrega('Rutina', d['rutina']);
  final dur = (d['duracion_seg'] as num?)?.toInt();
  if (dur != null && dur > 0) {
    // F-01: una sesión de 1–59 s no es «0 min»: se dice
    // en segundos.
    partes.add(dur < 60
        ? 'Duración: $dur s'
        : 'Duración: ${dur ~/ 60} min');
  }
  final nEj = (d['ejercicios'] as num?)?.toInt();
  // F-01: las filas en cero no aparecen (0 ejercicios).
  if (nEj != null && nEj > 0) {
    partes.add(nEj == 1 ? '1 ejercicio' : '$nEj ejercicios');
  }
  agrega('Logro', d['logro']);
  final dias = (d['premio_dias'] as num?)?.toInt();
  // F-01: tampoco «Premio: 0 días».
  if (dias != null && dias > 0) {
    partes.add(dias == 1 ? 'Premio: 1 día' : 'Premio: $dias días');
  }
  // 1.36 H-C3 (136-1002, GF-036): UNA sola línea de fecha,
  // con prioridad de `fecha_sesion` (la de la sesión) sobre
  // `fecha` (antes, si venían las dos, salían dos «Fecha:»).
  // F-03: normalizada como el resto de fechas.
  final fechaSesion = fechaDetalle(d['fecha_sesion']);
  if (fechaSesion.isNotEmpty) {
    partes.add('Fecha: $fechaSesion');
  } else {
    final f2 = fechaDetalle(d['fecha']);
    if (f2.isNotEmpty) partes.add('Fecha: $f2');
  }
  agrega('Turno', d['turno']);
  // 1.36 H-C3 (136-1002, GF-036): el entrenador va por
  // NOMBRE; si solo hay id, se omite (el id crudo no le
  // dice nada a quien lee el detalle).
  agrega('Entrenador', d['entrenador_nombre']);
  // F-02: la nota, con tope en esta línea.
  final nota = '${d['nota'] ?? ''}'.trim();
  if (nota.isNotEmpty && nota != 'null') {
    partes.add('Nota: ${nota.length > 140 ? '${nota.substring(0, 140)}…' : nota}');
  }
  final actor = (a.actor ?? '').trim();
  if (actor.isNotEmpty) partes.add('Por: $actor');
  // F-02: los metadatos técnicos cierran la línea, tras
  // el protagonista.
  final tecnicos = <String>[];
  void agregaTec(String etiqueta, Object? v) {
    final t = '${v ?? ''}'.trim();
    if (t.isNotEmpty && t != 'null') tecnicos.add('$etiqueta: $t');
  }

  agregaTec('Origen', d['origen']);
  agregaTec('Versión de la app', d['app_version']);
  final conv = fechaDetalle(d['convertido_en']);
  if (conv.isNotEmpty) tecnicos.add('Convertido el: $conv');
  if (tecnicos.isNotEmpty) {
    partes.add(tecnicos.join(' · '));
  }
  return partes.join(' · ');
}

/// La foto cacheada de UNA persona: sus filas (máx. 200,
/// el tope que también impone la RPC) y cuándo se descargó.
class CacheActividadCliente {
  final int clienteId;
  final List<ActividadCliente> filas;
  final DateTime descargadoEn; // instante UTC

  const CacheActividadCliente({
    required this.clienteId,
    required this.filas,
    required this.descargadoEn,
  });
}

/// Servicio de la actividad en la app de clientes: la RPC
/// con su timeout de 12 s y la caché acotada en metadatos.
class ActividadClienteService {
  static const int maxFilasPorPersona = 200;
  static const int maxPersonas = 20;
  static const String _prefijo = 'fb23_cache_';

  final LocalDb _db;
  final Future<List<ActividadCliente>> Function(
      ActividadClienteParams p)? _rpcParaTest;

  ActividadClienteService(
      {LocalDb? db,
      Future<List<ActividadCliente>> Function(ActividadClienteParams p)?
          rpcParaTest})
      : _db = db ?? LocalDb.instance,
        _rpcParaTest = rpcParaTest;

  /// La llamada real a la RPC (timeout de 12 s, el de la
  /// casa). Lanza si la red o el servidor fallan: quien
  /// llama decide la honestidad (caché fechada o vacío).
  /// 1.50 (A3b-30): filas omitidas por ilegibles en la
  /// ÚLTIMA consulta viva (no-Map o sin instante legible).
  /// La pantalla lo enseña: una auditoría parcial no se
  /// presenta como completa.
  int ultimasOmitidas = 0;

  Future<List<ActividadCliente>> _rpcReal(ActividadClienteParams p) async {
    ultimasOmitidas = 0;
    final params = <String, dynamic>{
      'p_cliente_id': p.clienteId,
      'p_limite': p.limite,
    };
    if (p.desde != null) {
      params['p_desde'] = p.desde!.toUtc().toIso8601String();
    }
    if (p.hasta != null) {
      params['p_hasta'] = p.hasta!.toUtc().toIso8601String();
    }
    if (p.cursor != null) {
      params['p_cursor_ts'] = p.cursor!.ts.toUtc().toIso8601String();
      params['p_cursor_fuente'] = p.cursor!.fuente;
      params['p_cursor_id'] = p.cursor!.id;
    }
    final res = await Supabase.instance.client
        .rpc('admin_actividad_cliente', params: params)
        .timeout(const Duration(seconds: 12));
    final filas = <ActividadCliente>[];
    // Yunque R3-M6-7: una respuesta que NO es una lista es un
    // fallo de contrato, no «sin actividad»: devolver [] aquí
    // lo cacheaba el llamador como actividad vacía real con
    // _sinConexion=false (error disfrazado de vacío). Se
    // lanza, como hacen marcas_cliente y panel_premios con la
    // respuesta malformada, y el catch del llamador lo pinta
    // como lo que es: no se pudo consultar.
    if (res is! List) {
      throw StateError(
          'admin_actividad_cliente: respuesta no es una lista');
    }
    for (final f in res) {
      if (f is! Map) {
        ultimasOmitidas++;
        continue;
      }
      final a = ActividadCliente.desdeRpcSegura(
          Map<String, dynamic>.from(f));
      if (a == null) {
        ultimasOmitidas++;
        continue;
      }
      filas.add(a);
    }
    return filas;
  }

  Future<List<ActividadCliente>> consultar(ActividadClienteParams p) =>
      (_rpcParaTest ?? _rpcReal)(p);

  /// Lee la caché de una persona (null si nunca se
  /// descargó). Una caché corrupta se trata como ausente,
  /// nunca como error que bloquee la pantalla.
  Future<CacheActividadCliente?> leerCache(int clienteId,
      {String? rangoClave}) async {
    final crudo = await _db.getMeta('$_prefijo$clienteId');
    if (crudo == null || crudo.isEmpty) return null;
    try {
      final dec = jsonDecode(crudo);
      if (dec is! Map) return null;
      // (1.36 H-B4 136-1000) la foto lleva su rango: una
      // foto de «todo» no se reutiliza para «esta semana»
      // (la consulta filtra por rango y la foto vieja
      // pintaba filas fuera del rango pedido). Una foto
      // legada sin rango vale SOLO para el rango por
      // defecto («todo»), que es el que la produjo.
      if (rangoClave != null) {
        final guardado = '${dec['rango'] ?? ''}';
        final efectivo = guardado.isEmpty ? 'todo' : guardado;
        if (efectivo != rangoClave) return null;
      }
      final filasCrudas = dec['filas'];
      if (filasCrudas is! List) return null;
      // 20×20 T2 · M12 F-04: la caché se lee con la
      // MISMA exigencia que la vía viva (desdeRpcSegura):
      // una fila no-Map o con fecha ilegible ya no se
      // descarta en silencio ni se le fabrica 1970 — la
      // foto es corrupta y vale como AUSENTE (la política
      // que este método ya declara arriba), nunca como
      // una foto parcial presentada por válida. Y el
      // «descargadoEn» ilegible tampoco cae a 1970.
      final filas = <ActividadCliente>[];
      for (final f in filasCrudas) {
        if (f is! Map) return null;
        final m = Map<String, dynamic>.from(f);
        if (parseFecha('${m['creado_en'] ?? ''}') == null) {
          return null;
        }
        filas.add(ActividadCliente.desdeCache(m));
      }
      final descargadoEn = parseFecha('${dec['descargado_en'] ?? ''}');
      if (descargadoEn == null) return null;
      return CacheActividadCliente(
        clienteId: clienteId,
        filas: filas,
        descargadoEn: descargadoEn,
      );
    } catch (_) {
      return null;
    }
  }

  /// Guarda la foto de una persona aplicando la cota:
  /// máx. 200 filas (las más recientes: la RPC ya viene
  /// ordenada) y máx. 20 personas (sale la consulta menos
  /// reciente). La escritura va en UNA transacción del
  /// almacén de metadatos: la foto y el índice quedan
  /// consistentes o no queda nada.
  Future<void> guardarCache(int clienteId,
      List<ActividadCliente> filas, DateTime descargadoEnUtc,
      {String? rangoClave}) async {
    final recorte = filas.length > maxFilasPorPersona
        ? filas.sublist(0, maxFilasPorPersona)
        : filas;
    final repo = _RepositorioCacheActividad(_db);
    final valor = jsonEncode({
      'descargado_en': descargadoEnUtc.toUtc().toIso8601String(),
      // (1.36 H-B4 136-1000) el rango de la foto.
      'rango': rangoClave ?? '',
      'filas': [for (final f in recorte) f.aJson()],
    });
    // F1E-24: el índice se calcula DENTRO de la misma
    // transacción que escribe foto+índice (ver
    // _RepositorioCacheActividad.guardarFoto): antes se
    // leía fuera y dos guardados solapados de personas
    // distintas se pisaban el índice — una entrada se
    // perdía y su foto quedaba huérfana para siempre.
    await repo.guardarFoto(
      clienteId: clienteId,
      valor: valor,
      maxPersonas: maxPersonas,
    );
  }

  /// Borra la caché de una persona y la saca del índice.
  Future<void> purgarPersona(int clienteId) async {
    final repo = _RepositorioCacheActividad(_db);
    // F1E-24: idem guardarCache — índice calculado dentro
    // de la transacción.
    await repo.guardarFoto(
      clienteId: clienteId,
      valor: null,
      maxPersonas: maxPersonas,
    );
  }

  /// Purga TODA la caché (cierre de sesión): la actividad
  /// de clientes no queda legible en el teléfono cuando
  /// entra otra cuenta. La invoca la purga general de
  /// LocalDb al cerrar sesión.
  Future<void> purgarTodo() async {
    final claves = await _db.metasConPrefijo(_prefijo);
    final repo = _RepositorioCacheActividad(_db);
    // 1.39 (G1-13, nº34 del consolidado): el índice de personas
    // retenidas (fb23_indice, con los ids de los últimos 20
    // clientes auditados — incluidos protegidos) también se
    // borra, y la purga ya no sale temprano cuando no hay
    // fotos en caché: el índice puede existir sin ninguna.
    await repo.borrarClaves(
        [...claves, _RepositorioCacheActividad._claveIndice]);
  }
}

/// Parámetros de una consulta a la RPC (la costura pura de
/// la llamada: persona, rango opcional, cursor opcional y
/// tamaño de bloque).
class ActividadClienteParams {
  final int clienteId;
  final DateTime? desde; // instante UTC, inclusivo
  final DateTime? hasta; // instante UTC, exclusivo
  final ({DateTime ts, String fuente, int id})? cursor;
  final int limite;

  const ActividadClienteParams({
    required this.clienteId,
    this.desde,
    this.hasta,
    this.cursor,
    this.limite = ActividadClienteService.maxFilasPorPersona,
  });
}

/// Repositorio de la caché sobre el almacén de metadatos:
/// el índice de personas retenidas vive en su propia clave
/// y cada foto en la suya. Toda escritura pasa por UNA
/// transacción de la conexión (nunca se lee por el getter
/// de la conexión principal dentro de ella).
class _RepositorioCacheActividad {
  final LocalDb _db;
  const _RepositorioCacheActividad(this._db);

  static const String _claveIndice = 'fb23_indice';
  static const String _prefijo = ActividadClienteService._prefijo;

  // 1.49 S-A3 (A3b-15): fuera leerIndice() — sin llamadores
  // (grep en lib/ y test/: solo su definición); la vía viva es
  // _leerIndiceEn(txn) desde guardarFoto (F1E-24).

  Future<List<int>> _leerIndiceEn(DatabaseExecutor txn) async {
    final crudo = await _db.getMeta(_claveIndice, txn: txn);
    if (crudo == null || crudo.isEmpty) return const [];
    try {
      final dec = jsonDecode(crudo);
      if (dec is List) {
        return [for (final e in dec) if (e is num) e.toInt()];
      }
    } catch (_) {}
    return const [];
  }

  /// valor == null borra la foto de [clienteId].
  /// F1E-24 (F1-32-05): el índice se lee y se calcula
  /// DENTRO de esta transacción: la lectura fuera de la
  /// transacción dejaba una ventana en la que dos
  /// guardados solapados de personas distintas partían
  /// del mismo índice viejo y el segundo pisaba la
  /// entrada del primero (foto huérfana, inalcanzable e
  /// impurgable por la cota de personas).
  Future<void> guardarFoto({
    required int clienteId,
    required String? valor,
    required int maxPersonas,
  }) async {
    final d = await _db.db;
    await d.transaction((txn) async {
      final indice = await _leerIndiceEn(txn);
      final List<int> expulsadas;
      final List<int> indiceFinal;
      if (valor == null) {
        expulsadas = [clienteId];
        indiceFinal = [
          for (final id in indice)
            if (id != clienteId) id,
        ];
      } else {
        final orden = <int>[
          for (final id in indice)
            if (id != clienteId) id,
          clienteId,
        ];
        final sobran = orden.length - maxPersonas;
        expulsadas = sobran > 0 ? orden.sublist(0, sobran) : <int>[];
        indiceFinal = sobran > 0 ? orden.sublist(sobran) : orden;
      }
      for (final id in expulsadas) {
        await txn.delete('meta', where: 'k = ?', whereArgs: ['$_prefijo$id']);
      }
      if (valor == null) {
        await txn.delete('meta',
            where: 'k = ?', whereArgs: ['$_prefijo$clienteId']);
      } else {
        await _db.setMetaEn(txn, '$_prefijo$clienteId', valor);
      }
      await _db.setMetaEn(txn, _claveIndice, jsonEncode(indiceFinal));
    });
  }

  Future<void> borrarClaves(List<String> claves) async {
    final d = await _db.db;
    await d.transaction((txn) async {
      for (final k in claves) {
        await txn.delete('meta', where: 'k = ?', whereArgs: [k]);
      }
    });
  }
}
